<img src="docs/images/icon.png" width="96" alt="Leftover's icon: a takeaway box with a file in it">

# Leftover

Leftover is a macOS app that finds what uninstalled apps and developer tools leave behind: app data, caches,
old toolchain versions and project build output. It explains each item in plain language and suggests
**Safe to remove**, **Check first** or **Keep**.

Nothing is moved until you confirm. Removed items go to the Trash, and **Put Back** restores them.

![Leftover's main window: suggestions in the sidebar, a sortable list of items, and the reason for the selected one](docs/images/main-window.png)

- **Explainable.** Every suggestion comes from facts it measured (is the app installed? running? does a project
  use this version? does Git ignore this folder?) and a table of known apps. No black box.
- **Careful by default.** Safe to remove needs a positive reason. See [Safety](#safety).
- **Private.** Everything runs on your Mac. There's no network access and no analytics.
- **Optional Apple Intelligence.** It can reword explanations on-device. It never changes a suggestion.

> Status: early version. The known-apps table covers common apps and grows with reports.
> Feedback and table additions are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Download

Get **Leftover-x.y.z.zip** from the [latest release](https://github.com/frengky-devs/leftover/releases/latest),
unzip it and move Leftover to Applications. It needs macOS 26 or later and runs on Apple silicon and Intel Macs.

The app isn't notarized by Apple, so the first time you open it macOS says it can't verify the developer.
Click **Done**, then open **System Settings › Privacy & Security** and click **Open Anyway** next to Leftover.

**Open Anyway** means that macOS cannot confirm who built the app, and you choose to run it anyway. If you don't
want that, build it from source as described below.

## Requirements to build

- macOS 26 or later
- Xcode 26 (Swift 6.2) to build

## Build and run

```bash
scripts/build-app.sh
open build/Leftover.app
```

During the first scan, macOS asks for access to your Documents folder. Leftover uses it to find project build output and to
see which tool versions your projects use. macOS keeps some folders private, so Leftover can't measure them. It tells you
how many, with a button to System Settings › Privacy & Security › Full Disk Access, where you can allow it.
Because the app isn't notarized yet, macOS may ask you to allow it again after an update.

### Command-line tool

`leftover` runs the same scan without a window. It never moves or deletes anything.

```bash
swift run leftover                         # summary and largest items
swift run leftover --verdict review        # only "Check first" items
swift run leftover --csv out.csv --json out.json
```

## What it looks at

| Where | Examples |
|---|---|
| `~/Library` | Application Support, Caches, Containers, Group Containers, Logs, Preferences, Saved Application State, HTTPStorages, WebKit |
| Login programs | `~/Library/LaunchAgents`, suggested only when the program they start no longer exists |
| Xcode | DerivedData, device support files, simulator devices and caches. Archives are never listed |
| Hidden folders in your home folder | `~/.gradle`, `~/.npm`, `~/.windsurf` |
| Developer tool versions and caches | `~/.nvm/versions/node/*`, `~/.rustup/toolchains/*`, `~/.konan/*`, `~/.android/avd/*`, Android SDK |
| Project build output | `build/`, `node_modules/`, `Pods/`, `.venv/`, `target/`, `DerivedData/` under `~/Documents`, `~/Developer`, `~/Projects`, `~/Code` and similar |

## How it decides

1. **Scan.** Measures facts about each item: size, last change, file types, installed and running apps,
   macOS components, command-line tools, and Git status. For tool versions it also checks whether it's the
   active version, the newest one, and how often your projects use it.
2. **Rules.** Turn those facts into a suggestion, for example: a cache of a non-system app is Safe to remove,
   app data with no installed app is Check first, and the active Node version is Keep.
3. **Known-apps table** ([`known_apps.json`](Sources/LeftoverCore/Resources/known_apps.json)). Names the app,
   says what data the folder may hold and how it is rebuilt, and corrects the suggestion when needed.
4. **Explanation.** Built from the facts and the table, so every sentence can be traced to its source.

How the code is organized: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
Why rules decide and a model does not: [docs/RESEARCH.md](docs/RESEARCH.md).

## Safety

- Nothing is moved or deleted until you confirm.
- **Safe to remove** needs a positive reason: a readable folder in `~/Library/Caches` or `~/Library/Logs` that is not
  known to hold your own data, a known tool cache, build output that sits next to its build file and is ignored by
  Git, or the saved window state of an app that is gone.
- Cookies, web storage, unknown folders and anything Leftover could not read are **Check first**.
- Items marked **Keep** can't be moved. A folder that holds a Keep item can't be moved either.
- Only Safe to remove items can skip the Trash.
- Nothing outside your home folder is touched, also not through a symlink.
- A folder that changed since the scan is refused.

No set of rules knows every app. Read the explanation before you remove something, and prefer the Trash.

## Using the app

| | |
|---|---|
| Sidebar | Groups by suggestion with total sizes, plus a disk-space meter |
| Headline | How much is safe to remove. **Review** selects those items; nothing moves yet |
| Table | App name and icon, what it is, size and last change; sortable and searchable |
| By App | Groups everything from one app, with one checkbox for all of it. Items marked Keep are never selected |
| Inspector | Explanation, measured facts, Show in Finder, Keep, Move to Trash |
| Move to Trash… | Opens a confirmation listing each item. It warns about Check-first items and running apps. **Put Back (⌘Z)** undoes the last batch, and **Open Trash** lets you empty it to free the space. |
| Delete Immediately… | Only for Safe to remove items, with a separate "can't be undone" confirmation |
| Keep | Remembers your choice; the item is never suggested again, and folders that hold it can't be removed |
| Keyboard | Space: preview. ⌘K: keep. ⌘⌫: move to Trash, after confirming. ⌘1 and ⌘2: List and By App. More in the Item menu |

![Confirmation before moving items to the Trash](docs/images/confirm-trash.png)

### Your last scan

Leftover remembers the last scan and shows it when you open the app. Before it moves or deletes anything from a scan older
than 10 minutes, it measures the selected items again. What is now in use, gone or no longer safe is left out.
The list is saved in `~/Library/Application Support/LeftoverAI/last-scan.json`, which only you can read. To stop
remembering it and delete the file, turn off **Remember the last scan** in Settings.

### Demo mode

`open -n build/Leftover.app --args --demo` scans a made-up home folder instead of yours (`-n` so that a running copy
is not reused). It's useful for trying the app or taking screenshots without showing your own files. The screenshots
above come from it.

## What Leftover reads, writes and never sends

**Reads:** names, sizes and dates of folders and files under your home folder, and the list of installed apps. To
decide, it also looks at which programs are running, which command-line tools are installed, which login programs
start what, the files in your projects that pin tool versions (such as `package.json` or `.nvmrc`), and what Git ignores.

**Writes:**

| What | Where | How to delete it |
|---|---|---|
| Log of your Keep, Trash and Delete choices, with the facts about each item | `~/Library/Application Support/LeftoverAI/decisions.jsonl` | Delete the file |
| The remembered scan, which only your user account can read | `~/Library/Application Support/LeftoverAI/last-scan.json` | Turn off **Remember the last scan** in Settings |
| Preferences, including the items you keep | `~/Library/Preferences/dev.frengky.leftover.plist` | `defaults delete dev.frengky.leftover` |

The command-line tool writes CSV or JSON files only where you ask it to. These files and the two files above contain
your folder paths, so check them before you share them.

**Never sends:** there is no network access and no analytics. The Help menu opens GitHub pages in your browser.

## Not covered

- System-level leftovers: `/Library`, launch daemons, kernel extensions and system extensions.
- macOS versions before 26.

## Updating

Download the new release and replace the app in Applications. Leftover doesn't update itself.

## Removing Leftover

Quit it and move the app to the Trash. Then delete its data: the folder `~/Library/Application Support/LeftoverAI`
and the preferences (`defaults delete dev.frengky.leftover`).

## Development

```bash
swift build          # everything
swift test           # unit tests (they use temporary folders and never touch your files)
swift run leftover   # try the scanner
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for adding known apps and changing rules,
and [docs/RELEASING.md](docs/RELEASING.md) for versions and releases.

## License

[MIT](LICENSE)
