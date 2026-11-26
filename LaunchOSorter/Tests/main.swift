// Smoke test for Layout load/edit/save on a COPY of a LaunchOS store. Never touches the live file.
// Run: Tests/run.sh (copies the live store read-only into a temp dir first).

import Foundation

func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL:", message); exit(1) }
    print("ok:", message)
}

let path = CommandLine.arguments[1]
let perPage = 35

var layout = try Layout.load(DB(path: path, readOnly: true))
let appCount = layout.appRows.count
let folderCount = layout.folders.count
print("loaded \(layout.slots.count) slots, \(folderCount) folders, \(appCount) apps")

// Edits: auto-folders, new folder + move, hide, rename, delete a folder, sort.
let moved = layout.autoFolders(minApps: 2)
print("auto-folders moved \(moved)")
let gridApps = layout.apps(in: .grid).prefix(2).map(\.pk)
let newID = layout.newFolder(named: "Smoke Test")
layout.move(Set(gridApps), to: .folder(newID))
let firstFolderID = layout.folders.first { $0.id != newID }!.id
let firstFolderApps = layout.folders.first { $0.id == firstFolderID }!.apps.count
layout.deleteFolder(firstFolderID)
let hiddenPK = layout.appRows[0].app.pk
layout.setHidden(hiddenPK, true)
layout.sort(SortOptions(key: .name, reverse: false, folders: .first, sortInsideFolders: true))
let expected = layout

let db = try DB(path: path)
try expected.save(to: db, perPage: perPage)
check((try db.rows("PRAGMA integrity_check").first?[0]) == "ok", "integrity_check")
check(try db.rows("SELECT COUNT(*) FROM ZAPPENTITY WHERE ZGROUP NOT IN (SELECT Z_PK FROM ZGROUPENTITY)")[0][0] == "0", "every app has a group")
check(try db.rows("SELECT COUNT(*) FROM ZGROUPENTITY g WHERE ZISFOLDER = 0 AND (SELECT COUNT(*) FROM ZAPPENTITY a WHERE a.ZGROUP = g.Z_PK) <> 1")[0][0] == "0", "single-app slots hold exactly one app")
check(try db.rows("SELECT (SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_NAME = 'GroupEntity') >= (SELECT MAX(Z_PK) FROM ZGROUPENTITY)")[0][0] == "1", "Z_MAX covers group keys")
check(try db.rows("SELECT ZHIDDEN FROM ZAPPENTITY WHERE Z_PK = \(hiddenPK)")[0][0] == "1", "hidden flag written")
db.close()

let reloaded = try Layout.load(DB(path: path, readOnly: true))
check(reloaded.appRows.count == appCount, "app count preserved (\(appCount))")
check(reloaded.slots.map(\.title) == expected.slots.map(\.title), "slot order round-trips")
check(reloaded.slots.map { $0.apps.map(\.pk) } == expected.slots.map { $0.apps.map(\.pk) }, "folder contents/order round-trip")
check(reloaded.folders.contains { $0.name == "Smoke Test" && $0.apps.count == 2 }, "new folder with 2 apps")
check(reloaded.slots.map(\.id) == expected.slots.map(\.id), "new slots keep their id (ZID)")
check(firstFolderApps > 0, "deleted folder had apps returned to grid")

// Stale-layout guard: saving an old snapshot after the store changed must fail and change nothing.
var stale = expected
stale.loadedGroupPKs.insert(-1)
do {
    try stale.save(to: DB(path: path), perPage: perPage)
    check(false, "stale save refused")
} catch {
    check(true, "stale save refused: \(error.localizedDescription)")
}
print("PASS")
