# Changelog

All notable changes. Versions follow [Semantic Versioning](https://semver.org): while the version starts with 0,
anything may change between minor versions.

## [Unreleased]

## [0.1.0]

First release of Leftover, a Mac app for macOS 26 or later, on Apple silicon and Intel.

- Scans `~/Library`, hidden folders in your home folder, login programs, Xcode and iOS Simulator folders,
  developer tool versions and caches, and project build output.
- Suggests **Safe to remove**, **Check first** or **Keep** for each item, with a plain-language explanation.
- **By App** groups what each app left in different places, with one checkbox and the total size.
- The last scan is remembered and shown when you open the app. Older results are measured again before anything is
  moved or deleted. You can turn this off in Settings.
- Move to Trash with **Put Back**. **Delete Immediately** is only for Safe to remove items. Both ask for
  confirmation first.
- Remembers the items you choose to keep.
- A notice when macOS keeps folders private, with a button to the Full Disk Access settings.
- Menus and shortcuts: Quick Look (Space), Show in Finder (⇧⌘R), Keep (⌘K), Move to Trash (⌘⌫),
  Delete Immediately (⌥⌘⌫), List and By App (⌘1, ⌘2).
- Demo mode (`--demo`) that scans a made-up home folder.
- `leftover` command-line tool for read-only scans, with CSV and JSON export.
- Optional on-device rewording of explanations with Apple Intelligence. It never changes a suggestion.
