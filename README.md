<p align="center">
  <img src="screenshots/AppIcon.png" width="128" alt="LaunchOSorter icon">
</p>

<h1 align="center">LaunchOSorter</h1>

<p align="center">
  A small native macOS app that sorts and organizes the layout of the
  <b>LaunchOS</b> launcher, one of the best alternatives for bringing back the classic Launchpad,
  which Apple removed in macOS Tahoe.<br>
  Sort, <b>automatic folders by category</b>, hidden apps and snapshots. SwiftUI + SQLite, no dependencies.
</p>

<p align="center">
  <img src="screenshots/main.png" width="760" alt="LaunchOSorter – Sort tab">
</p>

> **Unofficial, personal project.** LaunchOSorter is not affiliated with or endorsed by LaunchOS or Remix Design Studio.
> It does not modify, patch or decompile LaunchOS, and it does not touch its license check. It only reads and writes
> your own layout data in LaunchOS's private store, so a LaunchOS update can break it.
>
> LaunchOS Pro includes its own sorting. If you use LaunchOS, please buy Pro and support its developer.
> If the LaunchOS developers would rather this project not exist, open an issue and I'll take it down.

## Features

### Auto-folders by category
One click groups your main-grid apps into folders by their App Store category
(`LSApplicationCategoryType`, e.g. *Developer Tools*, *Graphics & Design*, *Games*).
- Set the minimum number of apps a new folder needs.
- An existing folder with the same name absorbs matching apps instead of creating a duplicate.
- Like every change, nothing is saved until **Apply Changes**.

### Sort
- Sort the whole grid by **Name** (Finder-style natural order) or by **Date added**, optionally reversed.
- Folders **mixed in**, **first** or **last**.
- Optionally sort the apps **inside** each folder too.
- **Items per page** is detected from your current layout and can be adjusted.
- Changing a sort option re-sorts the pending layout, shown page by page.

### Folders
- **New Folder…**, **Rename…**, **Delete Folder** (its apps go back to the main grid, in its place).
- Move apps between the main grid and any folder from the context menu.

### Apps
- Search all apps and mark them **Hidden** (or show hidden apps only).
  Hidden apps keep their place in the layout; LaunchOS decides how they are shown.

### Snapshots
- **Save Current…** makes a full copy of the saved LaunchOS layout; works while LaunchOS is running.
- **Load** a snapshot, **Delete** it (moves to Trash), **Restore Backup…** from any automatic backup, **Show in Finder**.

### Safe by design
- Nothing is written until you click **Apply Changes**; **Revert** discards everything.
- Before writing, LaunchOSorter quits LaunchOS (never force-quits), takes an automatic backup,
  writes in a single SQLite transaction, then relaunches LaunchOS if it was running.
- If LaunchOS added or removed apps since the layout was loaded, the save is refused (click **Revert** and redo).

## Requirements
- macOS 14 or later
- LaunchOS installed at `/Applications/LaunchOS.app`
- To build: **Xcode** (the Command Line Tools alone lack the SwiftUI macros)

## Build

```zsh
git clone <this repo> LaunchOSorter
cd LaunchOSorter/LaunchOSorter
./build.sh                       # → ~/Applications/LaunchOSorter.app
open ~/Applications/LaunchOSorter.app
```

`build.sh` compiles `Sources/*.swift` with `swiftc`, copies `AppIcon.icns`,
writes `Info.plist` and ad-hoc signs the app. No Xcode project, no packages.
If `xcode-select` points to the Command Line Tools, the script uses `/Applications/Xcode.app` automatically.

Optional smoke test (runs on a temporary **copy** of your LaunchOS store, the original is only read; needs `sqlite3`):

```zsh
LaunchOSorter/Tests/run.sh
```

## Files it uses

| Path | Purpose |
|---|---|
| `~/Library/Application Support/LaunchOS/LaunchOS.sqlite` | LaunchOS layout store (read, and written on Apply/Restore) |
| `~/Library/Application Support/LaunchOS-backups/` | Automatic backups before every Apply / Restore |
| `~/Library/Application Support/LaunchOS-backups/Snapshots/` | Your named snapshots |

Backups and snapshots are never deleted automatically.

## Project layout

| File | Contents |
|---|---|
| `LaunchOSorter/Sources/App.swift` | App entry point, asks to apply unsaved changes on quit |
| `LaunchOSorter/Sources/Views.swift` | SwiftUI tabs: Sort, Folders, Apps, Snapshots |
| `LaunchOSorter/Sources/Model.swift` | App state, Apply / Restore, LaunchOS quit & relaunch, paths |
| `LaunchOSorter/Sources/Layout.swift` | In-memory grid, sort / folder / hide operations, load & save |
| `LaunchOSorter/Sources/DB.swift` | Minimal SQLite wrapper (system `libsqlite3`) |
| `LaunchOSorter/AppIcon.icns` | App icon |
| `LaunchOSorter/build.sh` | Build script |
| `LaunchOSorter/Tests/` | Smoke test on a copy of the live store |
| `screenshots/` | README images |

## Known limitations
- Relies on LaunchOS's private database schema.
- Loading an old snapshot also restores that snapshot's app list.
- Whether LaunchOS honours the *Hidden* flag is up to LaunchOS.
