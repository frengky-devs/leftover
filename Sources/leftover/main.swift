import Foundation
import LeftoverCore

/// `leftover` — scans this Mac and prints what could be removed. Read-only: it never moves or deletes anything.
let usage = """
usage: leftover [--csv FILE | --json FILE] [--verdict safe|review|keep] [--force] [--quiet]

Scans ~/Library, hidden folders in your home folder, developer tool folders and project build output,
then prints a summary. Nothing is moved or deleted.

  --csv FILE      write every item as CSV (path, verdict, app, size_mb, days, explanation)
  --json FILE     write every item as JSON, including all measured features
  --force         replace the CSV or JSON file if it already exists
  --verdict V     only list items with this verdict in the summary
  --quiet         no progress messages
  --version       print the version
  -h, --help      show this help
"""

var csvPath: String?
var jsonPath: String?
var only: Verdict?
var quiet = false
var force = false
var args = CommandLine.arguments.dropFirst().makeIterator()
while let a = args.next() {
    switch a {
    case "--csv": csvPath = fileName(for: a)
    case "--json": jsonPath = fileName(for: a)
    case "--verdict":
        guard let v = args.next().flatMap(Verdict.init(rawValue:)) else { fail("--verdict needs safe, review or keep") }
        only = v
    case "--force": force = true
    case "--quiet": quiet = true
    case "-h", "--help": print(usage); exit(0)
    case "--version":
        // Release builds embed an Info.plist (see scripts/package-release.sh); `swift run` builds don't.
        print("leftover " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"))
        exit(0)
    default: fail("unknown option \(a)\n\n\(usage)")
    }
}

/// The value after `option`. Another option there means the name was forgotten.
func fileName(for option: String) -> String {
    guard let name = args.next(), !name.isEmpty, !name.hasPrefix("--") else { fail("\(option) needs a file name") }
    return name
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("leftover: \(message)\n".utf8))
    exit(1)
}

func log(_ message: String) {
    if !quiet { FileHandle.standardError.write(Data((message + "\n").utf8)) }
}

/// Writes a report. Without --force it never replaces a file, also not one that appeared during the scan.
func write(_ data: Data, to path: String) {
    do {
        try data.write(to: URL(fileURLWithPath: path), options: force ? .atomic : .withoutOverwriting)
    } catch CocoaError.fileWriteFileExists {
        fail("\(path) already exists; use --force to replace it")
    } catch {
        fail(error.localizedDescription)
    }
    log("Wrote \(path)")
}

// Before the scan, which takes a while.
for path in [csvPath, jsonPath].compactMap({ $0 }) where !force {
    if (try? FileManager.default.attributesOfItem(atPath: path)) != nil {
        fail("\(path) already exists; use --force to replace it")
    }
}

let explainer: Explainer
do { explainer = try Explainer.bundled() } catch { fail("\(error)") }

let start = Date()
let result = LeftoverScanner().scanAll(progress: { p in
    switch p {
    case .status(let s): log(s)
    case .measured(let done, let total) where done % 200 == 0 || done == total: log("Measured \(done) of \(total)")
    default: break
    }
})
let items = KeptPaths.ofApp.apply(to: result.features.map(explainer.item(for:))).sorted { $0.sizeMB > $1.sizeMB }

if let csvPath { write(Data(Report.csv(items).utf8), to: csvPath) }
if let jsonPath {
    do { write(try Report.json(items), to: jsonPath) } catch { fail("\(error)") }
}

let groups = Dictionary(grouping: items, by: \.verdict)
let seconds = Int(Date().timeIntervalSince(start))
print("Scanned \(items.count) items in \(seconds)s.")
for v in Verdict.allCases {
    let list = groups[v] ?? []
    print(String(format: "  %-24@ %5d items  %10@", v.title as NSString, list.count,
                 Format.size(Item.topLevel(list).reduce(0) { $0 + $1.sizeMB }) as NSString))
}
if !result.unreadableRoots.isEmpty {
    print("\nThe result is incomplete. Leftover couldn't look in:")
    for root in result.unreadableRoots { print("  \(root.path) (\(root.message))") }
}
for v in only.map({ [$0] }) ?? [.safe, .review] {
    let list = groups[v] ?? []
    let top = list.prefix(15)
    guard !top.isEmpty else { continue }
    print("\n\(v.title), largest first" + (list.count > top.count ? ", showing \(top.count) of \(list.count):" : ":"))
    for it in top {
        print(String(format: "  %10@  %-28@ %@", it.sizeText as NSString,
                     String(it.app.prefix(28)) as NSString, it.features.path as NSString))
    }
}
