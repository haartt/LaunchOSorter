// In-memory model of the LaunchOS grid, its edits (sort, folders, hiding), and how it is
// read from / written to the LaunchOS Core Data store.
//
// Store layout: ZGROUPENTITY = one row per grid slot (ZISFOLDER 0 = single-app wrapper,
// 1 = folder), positioned by ZPAGE/ZORDER. ZAPPENTITY.ZGROUP points to its slot; ZORDER and
// Z_FOK_GROUP (Core Data ordered-relationship key) give the order inside the slot.

import Foundation

struct AppItem: Identifiable, Hashable {
    let pk: Int
    let name: String
    let date: Date
    let category: String?
    var hidden: Bool
    /// ZHIDDEN as stored (nil = NULL), so untouched apps keep NULL rather than gaining 0.
    let hiddenRaw: String?
    var id: Int { pk }
}

struct Slot: Identifiable {
    /// ZID of the group; new slots get a fresh UUID that is saved as their ZID.
    var id = UUID().uuidString
    /// nil = not in the store yet.
    var groupPK: Int?
    var isFolder: Bool
    var name: String
    var apps: [AppItem]

    var title: String { isFolder ? name : (apps.first?.name ?? "") }
    var date: Date { apps.map(\.date).max() ?? .distantPast }
}

enum SortKey: String, CaseIterable, Identifiable {
    case name = "Name"
    case dateAdded = "Date added"
    var id: Self { self }
}

enum FolderPlacement: String, CaseIterable, Identifiable {
    case mixed = "Mixed in"
    case first = "First"
    case last = "Last"
    var id: Self { self }
}

struct SortOptions {
    var key: SortKey
    var reverse: Bool
    var folders: FolderPlacement
    var sortInsideFolders: Bool
}

enum Place: Hashable {
    case grid
    case folder(String)
}

struct AppRow: Identifiable {
    let app: AppItem
    let location: String
    var id: Int { app.pk }
}

/// Stable sort by name or date added; ties keep their current order.
func order<T>(_ items: [T], key: SortKey, reverse: Bool, name: (T) -> String, date: (T) -> Date) -> [T] {
    items.enumerated().sorted { a, b in
        var result = name(a.element).localizedStandardCompare(name(b.element))
        let (da, db) = (date(a.element), date(b.element))
        if key == .dateAdded, da != db { result = da < db ? .orderedAscending : .orderedDescending }
        if result == .orderedSame { return a.offset < b.offset }
        return reverse ? result == .orderedDescending : result == .orderedAscending
    }.map(\.element)
}

func addedDate(_ url: URL?) -> Date {
    guard let values = try? url?.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey]) else {
        return .distantPast
    }
    return values.addedToDirectoryDate ?? values.creationDate ?? .distantPast
}

/// Folder name for an app's LSApplicationCategoryType, e.g. "public.app-category.developer-tools" → "Developer Tools".
func categoryLabel(_ type: String?) -> String? {
    let prefix = "public.app-category."
    guard let type = type?.lowercased(), type.hasPrefix(prefix) else { return nil }
    let slug = String(type.dropFirst(prefix.count))
    if slug == "games" || slug.hasSuffix("-games") { return "Games" }
    let special = ["graphics-design": "Graphics & Design", "healthcare-fitness": "Health & Fitness"]
    return special[slug] ?? slug.split(separator: "-").map(\.capitalized).joined(separator: " ")
}

func appCategory(_ url: URL?) -> String? {
    guard let url, let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) else { return nil }
    return categoryLabel(info["LSApplicationCategoryType"] as? String)
}

struct Layout {
    var slots: [Slot] = []
    /// Row sets seen at load time; saving refuses if LaunchOS changed them meanwhile.
    var loadedAppPKs = Set<Int>()
    var loadedGroupPKs = Set<Int>()

    // MARK: Store I/O

    static func load(_ db: DB) throws -> Layout {
        let rows = try db.rows("""
            SELECT g.Z_PK, g.ZISFOLDER, COALESCE(g.ZNAME, ''), g.ZID, a.Z_PK, COALESCE(a.ZNAME, ''), a.ZURL, a.ZHIDDEN
            FROM ZGROUPENTITY g LEFT JOIN ZAPPENTITY a ON a.ZGROUP = g.Z_PK
            ORDER BY g.ZPAGE, g.ZORDER, a.ZORDER, a.Z_FOK_GROUP
            """)
        var layout = Layout()
        var index: [Int: Int] = [:]
        for r in rows {
            guard let groupPK = Int(r[0] ?? "") else { continue }
            if index[groupPK] == nil {
                index[groupPK] = layout.slots.count
                layout.slots.append(Slot(id: r[3] ?? "group-\(groupPK)", groupPK: groupPK,
                                         isFolder: r[1] == "1", name: r[2] ?? "", apps: []))
            }
            if let appPK = Int(r[4] ?? ""), let i = index[groupPK] {
                let url = r[6].flatMap(URL.init(string:))
                layout.slots[i].apps.append(AppItem(pk: appPK, name: r[5] ?? "", date: addedDate(url),
                                                    category: appCategory(url), hidden: r[7] == "1", hiddenRaw: r[7]))
            }
        }
        layout.loadedAppPKs = try pkSet(db, "ZAPPENTITY")
        layout.loadedGroupPKs = try pkSet(db, "ZGROUPENTITY")
        return layout
    }

    private static func pkSet(_ db: DB, _ table: String) throws -> Set<Int> {
        Set(try db.rows("SELECT Z_PK FROM \(table)").compactMap { Int($0[0] ?? "") })
    }

    /// Writes the whole layout in one transaction: slot positions, folder names, app membership,
    /// order and hidden flags; inserts new groups and deletes groups no longer used.
    func save(to db: DB, perPage: Int) throws {
        try db.exec("BEGIN IMMEDIATE")
        do {
            guard try Layout.pkSet(db, "ZAPPENTITY") == loadedAppPKs,
                  try Layout.pkSet(db, "ZGROUPENTITY") == loadedGroupPKs else {
                throw AppError("LaunchOS changed its apps or folders since they were loaded. Click Revert, then redo your changes.")
            }
            let keys = try db.rows("SELECT Z_ENT, Z_MAX FROM Z_PRIMARYKEY WHERE Z_NAME = 'GroupEntity'").first
            guard let entity = Int(keys?[0] ?? "") else { throw AppError("Unknown LaunchOS database format (no GroupEntity).") }
            var maxPK = max(Int(keys?[1] ?? "") ?? 0, loadedGroupPKs.max() ?? 0)
            var used = Set<Int>()

            for (i, slot) in slots.enumerated() {
                let name = slot.isFolder ? slot.name : ""
                let pk: Int
                if let existing = slot.groupPK {
                    pk = existing
                    try db.run("UPDATE ZGROUPENTITY SET ZISFOLDER = ?, ZPAGE = ?, ZORDER = ?, ZNAME = ?, Z_OPT = Z_OPT + 1 WHERE Z_PK = ?",
                               [slot.isFolder ? 1 : 0, i / perPage, i % perPage, name, pk])
                } else {
                    maxPK += 1
                    pk = maxPK
                    try db.run("INSERT INTO ZGROUPENTITY (Z_PK, Z_ENT, Z_OPT, ZISFOLDER, ZPAGE, ZORDER, ZID, ZNAME) VALUES (?, ?, 1, ?, ?, ?, ?, ?)",
                               [pk, entity, slot.isFolder ? 1 : 0, i / perPage, i % perPage, slot.id, name])
                }
                used.insert(pk)
                for (j, app) in slot.apps.enumerated() {
                    let hidden: Int? = app.hidden ? 1 : (app.hiddenRaw == nil ? nil : 0)
                    try db.run("UPDATE ZAPPENTITY SET ZGROUP = ?, ZORDER = ?, Z_FOK_GROUP = ?, ZHIDDEN = ?, Z_OPT = Z_OPT + 1 WHERE Z_PK = ?",
                               [pk, j, (j + 1) * 1024, hidden, app.pk])
                }
            }
            for pk in loadedGroupPKs.subtracting(used) {
                try db.run("DELETE FROM ZGROUPENTITY WHERE Z_PK = ?", [pk])
            }
            try db.run("UPDATE Z_PRIMARYKEY SET Z_MAX = ? WHERE Z_NAME = 'GroupEntity'", [maxPK])
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
    }

    // MARK: Queries

    var folders: [Slot] { slots.filter(\.isFolder) }

    func apps(in place: Place) -> [AppItem] {
        switch place {
        case .grid: return slots.filter { !$0.isFolder }.flatMap(\.apps)
        case .folder(let id): return slots.first { $0.id == id }?.apps ?? []
        }
    }

    var appRows: [AppRow] {
        slots.flatMap { slot in
            slot.apps.map { AppRow(app: $0, location: slot.isFolder ? slot.name : "Main grid") }
        }
    }

    // MARK: Edits

    func sorted(_ o: SortOptions) -> Layout {
        var copy = self
        copy.sort(o)
        return copy
    }

    mutating func sort(_ o: SortOptions) {
        let all = order(slots, key: o.key, reverse: o.reverse, name: \.title, date: \.date)
        switch o.folders {
        case .mixed: slots = all
        case .first: slots = all.filter(\.isFolder) + all.filter { !$0.isFolder }
        case .last: slots = all.filter { !$0.isFolder } + all.filter(\.isFolder)
        }
        if o.sortInsideFolders {
            for i in slots.indices where slots[i].isFolder {
                slots[i].apps = order(slots[i].apps, key: o.key, reverse: o.reverse, name: \.name, date: \.date)
            }
        }
    }

    mutating func setHidden(_ pk: Int, _ hidden: Bool) {
        for i in slots.indices {
            if let j = slots[i].apps.firstIndex(where: { $0.pk == pk }) { slots[i].apps[j].hidden = hidden }
        }
    }

    @discardableResult
    mutating func newFolder(named name: String) -> String {
        let folder = Slot(isFolder: true, name: name, apps: [])
        slots.append(folder)
        return folder.id
    }

    mutating func rename(folder id: String, to name: String) {
        if let i = slots.firstIndex(where: { $0.id == id }) { slots[i].name = name }
    }

    /// Removes the folder; its apps take its place on the grid.
    mutating func deleteFolder(_ id: String) {
        guard let i = slots.firstIndex(where: { $0.id == id && $0.isFolder }) else { return }
        slots.replaceSubrange(i...i, with: slots[i].apps.map { Slot(isFolder: false, name: "", apps: [$0]) })
    }

    /// Moves apps to the end of a folder, or to the end of the main grid. Apps already there stay put.
    mutating func move(_ pks: Set<Int>, to place: Place) {
        let alreadyThere = Set(apps(in: place).map(\.pk))
        let toMove = pks.subtracting(alreadyThere)
        guard !toMove.isEmpty else { return }
        var moving: [AppItem] = []
        for i in slots.indices {
            moving += slots[i].apps.filter { toMove.contains($0.pk) }
            slots[i].apps.removeAll { toMove.contains($0.pk) }
        }
        slots.removeAll { !$0.isFolder && $0.apps.isEmpty }
        switch place {
        case .grid:
            slots += moving.map { Slot(isFolder: false, name: "", apps: [$0]) }
        case .folder(let id):
            if let i = slots.firstIndex(where: { $0.id == id }) { slots[i].apps += moving }
        }
    }

    /// Groups main-grid apps into folders by App Store category. A category gets a new folder
    /// (placed where its first app was) when it has at least `minApps` apps; apps join an existing
    /// folder of the same name regardless. Returns the number of apps moved.
    @discardableResult
    mutating func autoFolders(minApps: Int) -> Int {
        var byCategory: [String: [Int]] = [:]
        var categories: [String] = []
        for (i, slot) in slots.enumerated() where !slot.isFolder && slot.apps.count == 1 {
            guard let category = slot.apps[0].category else { continue }
            if byCategory[category] == nil { categories.append(category) }
            byCategory[category, default: []].append(i)
        }
        var removed = Set<Int>()
        var moved = 0
        for category in categories {
            let indices = byCategory[category] ?? []
            let apps = indices.map { slots[$0].apps[0] }
            if let existing = slots.firstIndex(where: { $0.isFolder && $0.name.localizedCaseInsensitiveCompare(category) == .orderedSame }) {
                slots[existing].apps += apps
                removed.formUnion(indices)
            } else if indices.count >= minApps {
                slots[indices[0]] = Slot(isFolder: true, name: category, apps: apps)
                removed.formUnion(indices.dropFirst())
            } else {
                continue
            }
            moved += apps.count
        }
        slots = slots.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
        return moved
    }
}
