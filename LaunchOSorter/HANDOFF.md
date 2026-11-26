# Launch Sorter — state of 2026-11-22

## Purpose
A small native macOS app that manages the layout of the **LaunchOS** launcher (`/Applications/LaunchOS.app`, bundle id `app.remixdesign.LaunchOS`). It does this by editing LaunchOS's Core Data SQLite store. It covers sorting, folders, hiding apps and snapshots, with no Python and no dependencies. It never touches LaunchOS licensing or Pro features; it only edits Fabio's own layout data.

## Status / version
- v1.1 (`CFBundleShortVersionString` 1.1, build 2). It has four tabs: Sort, Folders (manager + auto-folders), Apps (hide/unhide), and Snapshots.
- Verified: the build, the app launching, and `Tests/run.sh`. That smoke test runs load, auto-folders, new folder, move, delete folder, hide, sort, save and reload on a **copy** of the live store. It also checks integrity, app count, the round-trip and the stale-save guard.
- **Not yet tested on the live store:** Apply Changes and Restore/Load. It is also unverified whether LaunchOS honours `ZHIDDEN` and whether it accepts groups inserted from outside.
- A one-off manual sort was done earlier with the `sqlite3` CLI: A–Z, folders mixed in. Its backup is in `~/Library/Application Support/LaunchOS-backup-20261122-003238/` (3 files).

## How it works
### LaunchOS data
- Store: `~/Library/Application Support/LaunchOS/LaunchOS.sqlite`, plus `-wal` and `-shm`. Recent changes sit in the WAL file. LaunchOS rewrites rows itself (`Z_OPT` rises), and the earlier external sort survived a relaunch.
- Settings only (no layout): `~/Library/Preferences/app.remixdesign.LaunchOS.plist`.
- Tables:
  - `ZGROUPENTITY(Z_PK, Z_ENT=2, Z_OPT, ZISFOLDER, ZORDER, ZPAGE, ZID uuid-string, ZNAME)` holds one row per grid slot. `ZISFOLDER=0` is a single-app wrapper (name `''`). `ZISFOLDER=1` is a folder.
  - `ZAPPENTITY(Z_PK, Z_ENT=1, Z_OPT, ZHIDDEN (NULL today), ZORDER, ZGROUP→group, Z_FOK_GROUP, ZNAME, ZURL, ZBUNDLEID, ZID…)`. The order inside a group is given by `ZORDER` and by `Z_FOK_GROUP`, the Core Data ordered-relationship key, which increases in steps of 1024.
  - `Z_PRIMARYKEY(Z_ENT, Z_NAME, Z_MAX)`: inserting a group requires bumping `Z_MAX` for `GroupEntity`.
  - `ZSOURCEENTITY` holds the scanned source folders. It is not touched.
- Grid position = `ZPAGE` plus `ZORDER`, both 0-based. Today there are about 116 slots, 6 folders and 202 apps, at 35 per page.

### Architecture (`Sources/`)
- **`Layout`** (a value type) is the in-memory grid. It holds `[Slot]`; each `Slot` has `id` = ZID, `groupPK?`, `isFolder`, `name` and `[AppItem]`. All edits are pure mutations:
  - `sort`, `autoFolders(minApps:)`, `newFolder`, `rename` and `setHidden`.
  - `deleteFolder`: the folder's apps take its place on the grid.
  - `move(pks, to: .grid/.folder(id))`: removes emptied wrappers and appends the apps at the end.
- **`Layout.save(to:perPage:)`** runs as one `BEGIN IMMEDIATE` transaction:
  1. Refuse if the `Z_PK` sets of apps or groups differ from load time, which means LaunchOS changed something.
  2. UPDATE existing groups (`ZISFOLDER/ZPAGE/ZORDER/ZNAME`, `Z_OPT+1`).
  3. INSERT new groups (`Z_PK = ++Z_MAX`, `ZID` = slot id).
  4. UPDATE every app (`ZGROUP`, `ZORDER=j`, `Z_FOK_GROUP=(j+1)*1024`, and `ZHIDDEN` = 1, or keep NULL/0).
  5. DELETE unused groups and update `Z_MAX`, then COMMIT, or ROLLBACK on error.
- **`Model`** (`@MainActor`) holds the layout, a `dirty` flag, the status and the snapshots. Every UI edit goes through `model.edit { }`, and **nothing is written until Apply Changes**. `applyChanges`:
  1. `quitLaunchOS()`: terminate, wait up to 5 s, never force-kill.
  2. `VACUUM INTO` backup `before-apply`.
  3. `save`, then checkpoint.
  4. Reload, and relaunch LaunchOS if it was running.
- **Restore / Load snapshot** (`restore(from:)`):
  1. Stage the copy (plus its `-wal`) as `.restoring` and validate it (`ZGROUPENTITY` must exist).
  2. Quit LaunchOS and take a `before-restore` backup.
  3. Remove the live `-wal`/`-shm` and swap the file in with `replaceItemAt`.
  4. Reload and relaunch.
- **Snapshots** are full DB copies made with `VACUUM INTO` from a read-only connection, which works while LaunchOS runs. They are saved to `LaunchOS-backups/Snapshots/<name>.sqlite`. Saving is disabled while there are unapplied edits. Delete moves the file to the Trash.
- **Auto-folders**: the category comes from each app's `Contents/Info.plist` `LSApplicationCategoryType`, converted to a label (`*-games` → Games, `graphics-design` → Graphics & Design, otherwise Title Case).
  - Only single main-grid apps are grouped.
  - A new folder needs at least `minApps` apps and takes the place of its first app.
  - An existing folder with the same name (case-insensitive) always absorbs matching apps.
- **Sort** is a stable sort by `localizedStandardCompare` or by date added (`addedToDirectoryDate`, falling back to `creationDate`; a folder uses its newest app's date). The folder placement can be mixed, first or last, with optional sorting inside folders. The Sort tab shows a live preview, and "Use This Order" applies it to the in-memory layout.
- UserDefaults (`local.launchsorter`) stores `sortKey`, `reverse`, `folders`, `sortInsideFolders` and `perPage`, which is auto-detected on first run.

## File map (`~/Developer/LaunchSorter/`)
- `Sources/DB.swift` — SQLite wrapper: `exec`, `rows`, `run` (Int/String/nil binding), `copy(to:)` via `VACUUM INTO`, and `AppError`.
- `Sources/Layout.swift` — the data model, the sort/category helpers, `Layout.load`/`save`, and all edit operations. It has no UI code.
- `Sources/Model.swift` — paths and constants, `DB.backup`, quit/relaunch of LaunchOS, and `Model` (apply, restore, snapshots).
- `Sources/Views.swift` — `ContentView` (tabs plus the Revert/Apply bar), `SortTab`, `PagesList`, `FoldersTab`, `AppsTab` and `SnapshotsTab`.
- `Sources/App.swift` — `@main`, and quitting when the window closes.
- `Tests/main.swift` and `Tests/run.sh` — the smoke test on a temporary copy of the live store (the original is only read).
- `build.sh` — compiles `Sources/*.swift`, generates the icon if needed, writes `Info.plist`, and ad-hoc signs.
- `icon.swift` and `AppIcon.icns` — the icon drawing code (gradient squircle, 3×3 tiles A–I) and its generated output, made with sips + iconutil when missing or older than `icon.swift`.
- `HANDOFF.md` — this file.
- `~/Applications/Launch Sorter.app` — the build output.

## Libraries
- SwiftUI / AppKit / UniformTypeIdentifiers — system frameworks (UI, process control, open panel). Uses `Table`, `contextMenu(forSelectionType:)` and `Window`, which need macOS 13 or later.
- SQLite3 — the system `libsqlite3` (`-lsqlite3`). `VACUUM INTO` needs SQLite 3.27 or later.
- There are no third-party dependencies and no Python.

## Requirements
- macOS 14+ (`LSMinimumSystemVersion`). Developed on macOS 27.0.1, arm64.
- Xcode toolchain: `swiftc` (Swift 6.4).
- LaunchOS at `/Applications/LaunchOS.app` (hardcoded in `launchOSAppURL`).

## Build / run / install
```zsh
~/Developer/LaunchSorter/build.sh      # → ~/Applications/Launch Sorter.app
~/Developer/LaunchSorter/Tests/run.sh  # smoke test on a temp copy of the live store
open ~/Applications/Launch\ Sorter.app
```
Manual restore of the earlier CLI backup (quit LaunchOS first):
```zsh
cp -p ~/Library/Application\ Support/LaunchOS-backup-20261122-003238/LaunchOS.sqlite* ~/Library/Application\ Support/LaunchOS/
```

## Configuration
These are hardcoded constants at the top of `Sources/Model.swift`: `launchOSBundleID`, `launchOSAppURL`, `dbURL`, `backupDir` and `snapshotDir`.

## Known issues
- Apply, Restore and Load have not been tested on the live DB, and `ZHIDDEN` may not be honoured by LaunchOS.
- The app relies on LaunchOS's private Core Data schema, so a LaunchOS update could break it.
- If LaunchOS adds or removes apps between Load and Apply, the save is refused and you must click Revert and redo.
- A snapshot is a full DB copy, so loading an old one also restores its old app list. LaunchOS presumably rescans its sources afterwards; this is unverified.
- The app `[untitled].app` sorts first, which is expected because `[` sorts before letters.
- Backups and snapshots are never pruned automatically.
- Do **not** put project files inside `/Applications/LaunchOS.app`: files at a bundle root break its code signature.

## Next steps
- On the live store: Apply a sort, then auto-folders, then hide an app. After each step, check what LaunchOS shows after relaunch.
- Test Load snapshot and Restore Backup….
- Optional: backup pruning, and drag-and-drop reordering in the Folders tab.

## Appendices
(none)
