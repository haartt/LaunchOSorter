import AppKit
import SwiftUI

struct ContentView: View {
    @StateObject private var model = Model()
    @AppStorage("perPage") private var perPage = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                SortTab(model: model, perPage: $perPage).tabItem { Text("Sort") }
                FoldersTab(model: model).tabItem { Text("Folders") }
                AppsTab(model: model).tabItem { Text("Apps") }
                SnapshotsTab(model: model).tabItem { Text("Snapshots") }
            }
            .padding([.horizontal, .top])

            HStack {
                Text(model.dirty ? "Unsaved changes. \(model.status)" : model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Revert") { model.reload() }
                    .disabled(!model.dirty)
                Button("Apply Changes") { Task { await model.applyChanges(perPage: max(1, perPage)) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.dirty)
            }
            .padding()
            .disabled(model.busy)
        }
        .frame(minWidth: 640, minHeight: 640)
        .task {
            model.reload()
            if perPage == 0 { perPage = model.detectedPerPage }
        }
    }
}

// MARK: - Sort

struct SortTab: View {
    @ObservedObject var model: Model
    @Binding var perPage: Int
    @AppStorage("sortKey") private var key: SortKey = .name
    @AppStorage("reverse") private var reverse = false
    @AppStorage("folders") private var folders: FolderPlacement = .mixed
    @AppStorage("sortInsideFolders") private var sortInsideFolders = true

    private var options: SortOptions {
        SortOptions(key: key, reverse: reverse, folders: folders, sortInsideFolders: sortInsideFolders)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Sort by", selection: $key) {
                    ForEach(SortKey.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(key == .name ? "Reverse (Z to A)" : "Reverse (newest first)", isOn: $reverse)
                Picker("Folders", selection: $folders) {
                    ForEach(FolderPlacement.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Sort apps inside folders", isOn: $sortInsideFolders)
                Stepper("Items per page: \(max(1, perPage))", value: $perPage, in: 1...200)
            }
            HStack {
                Text("Preview").font(.headline)
                Spacer()
                Button("Use This Order") { model.edit { $0.sort(options) } }
            }
            PagesList(slots: model.layout.sorted(options).slots, perPage: max(1, perPage))
        }
        .padding()
    }
}

struct PagesList: View {
    let slots: [Slot]
    let perPage: Int

    var body: some View {
        List {
            ForEach(Array(stride(from: 0, to: slots.count, by: perPage)), id: \.self) { start in
                Section("Page \(start / perPage + 1)") {
                    ForEach(slots[start..<min(start + perPage, slots.count)]) { slot in
                        Label(slot.isFolder ? "\(slot.title) (\(slot.apps.count))" : slot.title,
                              systemImage: slot.isFolder ? "folder" : "app")
                    }
                }
            }
        }
    }
}

// MARK: - Folders

struct FoldersTab: View {
    @ObservedObject var model: Model
    @State private var place: Place? = .grid
    @State private var selection = Set<Int>()
    @State private var minApps = 2
    @State private var folderName = ""
    @State private var askingNew = false
    @State private var askingRename = false

    private var folderID: String? {
        if case .folder(let id) = place { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Auto-folders by category")
                        Text("Groups main-grid apps by their App Store category.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Stepper("At least \(minApps) apps", value: $minApps, in: 1...20)
                    Button("Create Folders") {
                        let moved = model.edit { $0.autoFolders(minApps: minApps) }
                        model.status = "Auto-folders moved \(moved) apps."
                    }
                }
                .padding(4)
            }

            HStack(spacing: 12) {
                List(selection: $place) {
                    Label("Main grid", systemImage: "square.grid.3x3").tag(Place.grid)
                    Section("Folders") {
                        ForEach(model.layout.folders) { folder in
                            Label("\(folder.name) (\(folder.apps.count))", systemImage: "folder")
                                .tag(Place.folder(folder.id))
                        }
                    }
                }
                .frame(width: 230)

                List(model.layout.apps(in: place ?? .grid), selection: $selection) { app in
                    Label(app.name, systemImage: app.hidden ? "eye.slash" : "app")
                        .foregroundStyle(app.hidden ? .secondary : .primary)
                }
                .contextMenu(forSelectionType: Int.self) { pks in
                    Menu("Move To") { moveButtons(pks) }
                }
            }

            HStack {
                Button("New Folder…") {
                    folderName = ""
                    askingNew = true
                }
                Button("Rename…") {
                    folderName = model.layout.folders.first { $0.id == folderID }?.name ?? ""
                    askingRename = true
                }
                .disabled(folderID == nil)
                Button("Delete Folder") {
                    if let id = folderID { model.edit { $0.deleteFolder(id) } }
                    place = .grid
                }
                .disabled(folderID == nil)
                .help("The folder's apps go back to the main grid, in its place.")
                Spacer()
                Menu("Move Selected To") { moveButtons(selection) }
                    .fixedSize()
                    .disabled(selection.isEmpty)
            }
        }
        .padding()
        .onChange(of: place) { selection = [] }
        .alert("New Folder", isPresented: $askingNew) {
            TextField("Name", text: $folderName)
            Button("Create") {
                let name = folderName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                let id = model.edit { $0.newFolder(named: name) }
                place = .folder(id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The folder is added at the end of the grid. Move apps into it from the main grid.")
        }
        .alert("Rename Folder", isPresented: $askingRename) {
            TextField("Name", text: $folderName)
            Button("Rename") {
                let name = folderName.trimmingCharacters(in: .whitespaces)
                if let id = folderID, !name.isEmpty { model.edit { $0.rename(folder: id, to: name) } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func moveButtons(_ pks: Set<Int>) -> some View {
        Button("Main grid") { move(pks, to: .grid) }
        Divider()
        ForEach(model.layout.folders) { folder in
            Button(folder.name) { move(pks, to: .folder(folder.id)) }
        }
    }

    private func move(_ pks: Set<Int>, to destination: Place) {
        model.edit { $0.move(pks, to: destination) }
        selection = []
    }
}

// MARK: - Apps (hide / unhide)

struct AppsTab: View {
    @ObservedObject var model: Model
    @State private var search = ""
    @State private var hiddenOnly = false

    private var rows: [AppRow] {
        model.layout.appRows
            .filter { search.isEmpty || $0.app.name.localizedCaseInsensitiveContains(search) }
            .filter { !hiddenOnly || $0.app.hidden }
            .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search apps", text: $search)
                    .textFieldStyle(.roundedBorder)
                Toggle("Hidden only", isOn: $hiddenOnly)
            }
            Table(rows) {
                TableColumn("Hidden") { row in
                    Toggle("Hidden", isOn: Binding(
                        get: { row.app.hidden },
                        set: { hidden in model.edit { $0.setHidden(row.app.pk, hidden) } }
                    ))
                    .labelsHidden()
                }
                .width(50)
                TableColumn("Name") { row in Text(row.app.name) }
                TableColumn("Location") { row in Text(row.location) }
                TableColumn("Category") { row in Text(row.app.category ?? "—") }
            }
            Text("Hidden apps keep their place in the layout. LaunchOS decides how they are shown.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}

// MARK: - Snapshots

struct SnapshotsTab: View {
    @ObservedObject var model: Model
    @State private var selected: URL?
    @State private var name = ""
    @State private var askingName = false
    @State private var confirmingLoad = false
    @State private var confirmingDelete = false

    private var selectedName: String { selected?.deletingPathExtension().lastPathComponent ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A snapshot is a full copy of the LaunchOS layout as currently saved. Loading one replaces the current layout; a backup is taken first.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(model.snapshots, id: \.self, selection: $selected) { url in
                HStack {
                    Label(url.deletingPathExtension().lastPathComponent, systemImage: "square.stack.3d.up")
                    Spacer()
                    Text(model.modified(url).formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Save Current…") {
                    name = ""
                    askingName = true
                }
                .disabled(model.dirty)
                .help(model.dirty ? "Apply or revert your changes first." : "Save the current layout as a snapshot.")
                Button("Load") { confirmingLoad = true }
                    .disabled(selected == nil)
                Button("Delete") { confirmingDelete = true }
                    .disabled(selected == nil)
                Spacer()
                Button("Restore Backup…") { Task { await model.restoreBackup() } }
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(backupDir)
                }
            }
        }
        .padding()
        .onAppear { model.refreshSnapshots() }
        .alert("Save Snapshot", isPresented: $askingName) {
            TextField("Name", text: $name)
            Button("Save") { model.saveSnapshot(named: name) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Load snapshot “\(selectedName)”?", isPresented: $confirmingLoad) {
            Button("Load") {
                if let url = selected { Task { await model.restore(from: url) } }
            }
        } message: {
            Text("The current layout is replaced and unapplied changes are lost. A backup of the current layout is saved first.")
        }
        .confirmationDialog("Delete snapshot “\(selectedName)”?", isPresented: $confirmingDelete) {
            Button("Move to Trash", role: .destructive) {
                if let url = selected { model.deleteSnapshot(url) }
                selected = nil
            }
        }
    }
}
