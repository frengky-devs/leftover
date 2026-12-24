# Architecture

```
Sources/
  LeftoverCore/            library: everything except UI. Unit-tested.
    Model/                 Verdict, Location, Features, Item, AppGroup (rows of the By App list)
    Scanning/              read-only: finds candidates and measures them
      ScanRoots            where to look (injectable for tests)
      ScanContext          installed/running apps, system names, CLI tools, active versions
      CandidateFinder      lists folders worth measuring
      FolderWalker         size, file count, newest change, file-type mix
      FeatureExtractor     candidate + context → Features
      LeftoverScanner      runs the above in parallel; progress and stop support;
                           measures single items again
      SavedScan            the last scan, kept in a file on this Mac
    Rules/
      Rules                Features (+ known-app entry) → Verdict. Pure functions.
      KnownApps            loads and matches known_apps.json
    Explaining/
      Explainer            Features → Item (verdict, app name, explanation)
      Report               CSV / JSON export
    Actions/               the only code that changes files
      Cleaner              Trash, permanent delete (Safe only), Put Back; re-checks every rule
      KeptPaths            the user's Keep choices; a kept folder keeps everything inside it
      ProtectedPaths       what the current scan marked Keep
      DecisionLog          local JSON-lines log of choices
    Demo/DemoHome          made-up home folder and context for `--demo`
    Resources/known_apps.json
  leftover/                command-line tool (read-only)
  LeftoverApp/             SwiftUI app
    Store                  app state; connects Core to views; confirm-first flow
    ListState              filter, search and highlighted row, shared by views and menus
    Commands               menu bar and shortcuts
    AppIcons               icons of the apps that items belong to
    AIRewriter             optional Apple Intelligence rewording
    RunningApps            which apps run now, read again when the confirmation opens
    AccessNotice           what macOS kept private, for the Full Disk Access notice
    Views/                 one file per part of the window
Tests/LeftoverCoreTests/   Swift Testing; temporary folders only
Tests/LeftoverAppTests/    the app's Store, with a fake Trash
scripts/build-app.sh       builds build/Leftover.app
```

## Data flow

```
ScanRoots ──► CandidateFinder ──► [Candidate]
                                     │
ScanContext ──► FeatureExtractor ◄───┘  (FolderWalker for each)
                     │
                 [Features] ──► Explainer ──► [Item] ──► KeptPaths.apply ──► UI / CLI
                                  │
                       Rules + KnownApps
```

User actions go `View → Store.request… → confirmation sheet → Store.confirm → Cleaner`.
When the results are older than 10 minutes, `Store` first measures the selected items again.

## Design rules

- **Scanning is read-only.** Only `Cleaner` moves or deletes, and it re-checks every rule itself.
  It resolves links before it compares paths, so nothing outside the home folder is touched. It refuses the main
  folders themselves, Keep items, folders that hold something marked Keep, anything inside a folder the user chose
  to keep, and a folder that is no longer the one that was scanned. Only Safe items can skip the Trash.
  Each item is checked again just before it is touched.
- **Safe needs a reason.** A location alone is not enough outside `~/Library/Caches` and `~/Library/Logs`, and
  there a table entry that names user data, or a folder that could not be read, makes it Check first.
  The UI checks too, but `Cleaner` doesn't rely on it.
- **Old facts never move a file.** The last scan is shown again at launch, but only facts from the last 10 minutes can
  lead to a move or delete. Items that got a stricter suggestion since then are left out.
- **Decisions are pure.** `Rules` and `Explainer` take values and return values. No disk, no clock, no globals.
  That's why most tests need no setup.
- **The system is a value.** `ScanContext` is a plain struct. Tests build one by hand instead of reading the
  Mac they run on.
- **Knowledge lives in data.** App-specific knowledge goes in `known_apps.json`, not in code. The rules stay
  general: location, installed, running, version, Git.
- **Every sentence has a source.** Explanation text comes from either a measured fact or the table. The optional
  AI rewording can only reword; it never decides.

## Adding a new scan location

1. Add a case to `Location` with its `displayPath` and `genericDescription`.
2. List it in `Layout.libraryLocations`, `Layout.toolchainParents` or `Layout.xcodeParents`, or add a loop to `CandidateFinder`.
3. Handle it in `Rules.baseVerdict`. The `switch` has no default case, so the compiler points you there.
4. Add tests in `RulesTests` and `ScanningTests`.
