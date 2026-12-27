# Whiskling

A free macOS app that shows what's taking up disk space and helps you reclaim it
safely. SwiftUI, macOS 14 or newer, Apple silicon and Intel.

**[Download Whiskling](https://yasiruab.github.io/mac-cleaner/)**

It's free and comes as is, without any warranty. It has no accounts, ads or tracking,
and sends nothing from your Mac.

## What it does

- **Space Map**: scans your home folder, any folder, or the whole disk and shows
  folders and files by size, drawn as the bristles of a broom. Click to drill in.
  A home scan also counts your apps, with Apps and App data (the files they keep in
  `~/Library`) as separate items. Also shows how much of the disk is free.
  "System and hidden" covers the rest of the disk (macOS, shared folders, and what macOS
  keeps private), so the map adds up to the space in use.
- **Growing**: compares the last scan with an earlier one of the same folder and lists
  what got bigger or smaller. A small summary of each scan is kept in
  `~/Library/Application Support/Whiskling/scans`: all of them for a week, then one a
  day for 90 days.
- **Low space warning**: when less than a tenth of the disk is free (50 GB at most),
  every screen says so. Tick *Warn me when space runs low* on the Growing screen to also
  get a notification when Whiskling is closed. It's off until you turn it on.
- **Cleanup**: measures the usual space hogs and lets you tick what to remove:
  - App caches (`~/Library/Caches`) and logs (`~/Library/Logs`)
  - Xcode: DerivedData, old Archives, device support files, simulator caches
  - Developer caches: npm, Homebrew, pip, CocoaPods, Yarn, pnpm, Gradle, Cargo, Go
  - Downloads: installers/archives (.dmg, .pkg, .zip, …) and items older than N days
  - Shows how big your Trash is
- **Apps**: installed apps by size, counting the data each keeps in Application Support
  and Caches, with when it was last used. Tick apps to move them and
  their data to the Trash. macOS updates can
  wipe the system's own record of use, so older dates are estimated from when an app last
  changed its files. Hardly used means no sign of use for 90 days.
- **Files**: single files from the last scan, in three lists.
  - *Biggest*: filterable by size.
  - *Unopened*: big files with no sign of use for 3 months or more. macOS doesn't record
    every opening, so files without a date are judged by when they were last changed or
    added. Files that belong to apps and tools are left out.
  - *Copies*: files over 1 MB with exactly the same contents, compared in full. One copy
    of each always stays. Copies that share their space on disk (as Finder's Duplicate
    makes them) are marked, because removing one frees nothing. Files inside apps, hidden
    folders, `~/Library` and Git projects are left out.
- **History**: a log of everything the app moved to the Trash.

## Safety

- **Nothing is deleted.** Items are moved to the Trash with macOS's own API, so you
  can put them back. Space is freed only when you empty the Trash yourself.
- **You always review first.** Every action opens a list of exact paths and sizes
  and waits for you to confirm.
- **Removing an app** moves only the app itself and folders that match it in
  `~/Library/Application Support` and `~/Library/Caches`. Open apps, folders another app
  also uses, and data macOS keeps private are left alone. macOS stops apps from
  changing each other, so Whiskling asks Finder to move most apps, which needs your OK
  the first time.
- **Protected locations** are never touched otherwise (see `SafetyGuard.swift`): anything
  outside your home folder, Documents, Desktop, iCloud Drive, cloud storage
  folders, Mail, Messages, Keychains, app containers, Preferences, iPhone backups,
  Photos libraries, `.ssh`. Key folders like `~/Library` or `~/Downloads` can't be
  trashed themselves, only things inside them.
- Every move is logged to
  `~/Library/Application Support/Whiskling/trash-log.json`.

## Build it yourself

Needs Xcode 15 or newer (or its command line tools).

**Quick try (from Xcode):** open `Package.swift` in Xcode, pick the *MacCleaner*
scheme and *My Mac*, press ⌘R.

**As a real app (recommended):**

```bash
./build-app.sh
open "build/Whiskling.app"
```

Then move it to `/Applications`. The app works without Full Disk Access: it
measures everything it can reach and marks private folders (Mail, Safari, app
containers, the Trash) as unreachable due to disk access restrictions. Turning it on in **System Settings ›
Privacy & Security › Full Disk Access** is optional and lets those be measured too.

`build-app.sh` signs the app with your Apple Development certificate (the one
Xcode creates) when it finds one, so Full Disk Access stays on across rebuilds.
The first time, macOS may ask to let `codesign` use the key: choose Always Allow.
Without a certificate it signs ad hoc, and Full Disk Access has to be switched
on again after each rebuild.

## Release a new version

1. Raise `VERSION` and `BUILD` in `build-app.sh`. Never change `BUNDLE_ID`.
2. Run `./release.sh` on a Mac where Xcode is signed in to the paid developer team. It
   signs the app, has Apple check it and makes `build/release/Whiskling.dmg`.
3. Open that file on a Mac and try the app.
4. Create a GitHub release tagged `v` plus the version, with `Whiskling.dmg` attached.
   Keep that file name: the download button always fetches it from the newest release.
5. Update the version on the download page, `docs/index.html`.

## Name and icon

The app was first called Mac Cleaner, and the Swift target still is. Version 1.0 moved
the data folder from `MacCleaner` to `Whiskling` and changed the bundle identifier from
`local.maccleaner.app`, so permissions given to earlier builds have to be given again.

`Resources/AppIcon.svg` is the icon's source and `Resources/AppIcon.icns` is what
ships in the app.

## Not included yet

Docker image cleanup, deleting unavailable
simulators (`xcrun simctl delete unavailable`), scheduled scans.
