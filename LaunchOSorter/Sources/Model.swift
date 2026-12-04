// App state and every action that touches LaunchOS or its files. Each write quits LaunchOS
// first (so it cannot overwrite the store), takes a backup, and relaunches it if it was running.

import AppKit
import UniformTypeIdentifiers

let launchOSBundleID = "app.remixdesign.LaunchOS"
let launchOSAppURL = URL(fileURLWithPath: "/Applications/LaunchOS.app")
let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let dbURL = supportDir.appendingPathComponent("LaunchOS/LaunchOS.sqlite")
let backupDir = supportDir.appendingPathComponent("LaunchOS-backups")
let snapshotDir = backupDir.appendingPathComponent("Snapshots")

extension DB {
    convenience init(readOnly: Bool = false) throws { try self.init(path: dbURL.path, readOnly: readOnly) }

    func backup(label: String) throws -> URL {
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        let url = backupDir.appendingPathComponent("LaunchOS-\(stamp)-\(label).sqlite")
        try copy(to: url)
        return url
    }
}

/// Quits LaunchOS so it cannot overwrite the store. Returns whether it was running.
@MainActor
func quitLaunchOS() async throws -> Bool {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: launchOSBundleID)
    guard !apps.isEmpty else { return false }
    apps.forEach { $0.terminate() }
    for _ in 0..<50 {
        if apps.allSatisfy(\.isTerminated) { return true }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw AppError("LaunchOS did not quit. Quit it manually and try again.")
}

func relaunchLaunchOS() {
    NSWorkspace.shared.openApplication(at: launchOSAppURL, configuration: .init())
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var layout = Layout()
    @Published private(set) var dirty = false
    @Published private(set) var detectedPerPage = 35
    @Published private(set) var snapshots: [URL] = []
    @Published var status = ""
    /// Shown as an alert; set to nil to dismiss.
    @Published var errorMessage: String?
    @Published private(set) var busy = false

    func reload() {
        do {
            let db = try DB(readOnly: true)
            layout = try Layout.load(db)
            let counts = try db.rows("SELECT COUNT(*) FROM ZGROUPENTITY GROUP BY ZPAGE").compactMap { Int($0[0] ?? "") }
            detectedPerPage = counts.max() ?? 35
            dirty = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Changes the in-memory layout; nothing is written until `applyChanges`.
    @discardableResult
    func edit<T>(_ change: (inout Layout) -> T) -> T {
        dirty = true
        status = ""
        return change(&layout)
    }

    /// Returns whether the layout was saved.
    @discardableResult
    func applyChanges(perPage: Int) async -> Bool {
        busy = true
        defer { busy = false }
        var wasRunning = false
        var saved = false
        do {
            wasRunning = try await quitLaunchOS()
            let db = try DB()
            let backup = try db.backup(label: "before-apply")
            try layout.save(to: db, perPage: perPage)
            try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
            db.close()
            reload()
            status = "Saved. Backup: \(backup.lastPathComponent)"
            saved = true
        } catch {
            errorMessage = error.localizedDescription
        }
        if wasRunning { relaunchLaunchOS() }
        return saved
    }

    // MARK: Backups and snapshots

    func restoreBackup() async {
        let panel = NSOpenPanel()
        panel.directoryURL = backupDir
        panel.allowedContentTypes = [UTType(filenameExtension: "sqlite") ?? .data]
        panel.message = "Choose a LaunchOS backup to restore"
        guard panel.runModal() == .OK, let source = panel.url else { return }
        await restore(from: source)
    }

    /// Replaces the live store with `source` (plus its -wal if present) after validating it
    /// and saving the current store as a safety backup.
    func restore(from source: URL) async {
        busy = true
        defer { busy = false }
        let fm = FileManager.default
        let staged = dbURL.appendingPathExtension("restoring")
        var wasRunning = false
        do {
            try? fm.removeItem(at: staged)
            try fm.copyItem(at: source, to: staged)
            let sourceWAL = URL(fileURLWithPath: source.path + "-wal")
            if fm.fileExists(atPath: sourceWAL.path) {
                try? fm.removeItem(atPath: staged.path + "-wal")
                try fm.copyItem(at: sourceWAL, to: URL(fileURLWithPath: staged.path + "-wal"))
            }
            do {
                let check = try DB(path: staged.path)
                _ = try check.rows("SELECT COUNT(*) FROM ZGROUPENTITY")
                try check.exec("PRAGMA wal_checkpoint(TRUNCATE)")
                check.close()
            } catch {
                throw AppError("Not a LaunchOS database: \(source.lastPathComponent)")
            }

            wasRunning = try await quitLaunchOS()
            let current = try DB()
            let safety = try current.backup(label: "before-restore")
            current.close()
            for suffix in ["-wal", "-shm"] {
                try? fm.removeItem(atPath: dbURL.path + suffix)
                try? fm.removeItem(atPath: staged.path + suffix)
            }
            _ = try fm.replaceItemAt(dbURL, withItemAt: staged)
            reload()
            status = "Loaded \(source.deletingPathExtension().lastPathComponent). Previous layout saved as \(safety.lastPathComponent)"
        } catch {
            try? fm.removeItem(at: staged)
            errorMessage = error.localizedDescription
        }
        if wasRunning { relaunchLaunchOS() }
    }

    func refreshSnapshots() {
        let files = (try? FileManager.default.contentsOfDirectory(at: snapshotDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        snapshots = files.filter { $0.pathExtension == "sqlite" }.sorted { modified($0) > modified($1) }
    }

    func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Saves the layout as stored now (not unapplied edits). Safe while LaunchOS runs.
    func saveSnapshot(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty else { return }
        let url = snapshotDir.appendingPathComponent(name + ".sqlite")
        do {
            guard !FileManager.default.fileExists(atPath: url.path) else { throw AppError("A snapshot named “\(name)” already exists.") }
            try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
            try DB(readOnly: true).copy(to: url)
            status = "Saved snapshot “\(name)”."
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshSnapshots()
    }

    func deleteSnapshot(_ url: URL) {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            status = "Moved “\(url.deletingPathExtension().lastPathComponent)” to the Trash."
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshSnapshots()
    }
}
