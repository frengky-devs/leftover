import Foundation
import Testing
@testable import LeftoverCore

/// What the last check before a file is touched must catch. Runs only inside temporary folders with a fake Trash.
@Suite struct CleanerSafetyTests {
    private let fm = FileManager.default

    private func keptPaths(_ tmp: TempDir) throws -> KeptPaths {
        KeptPaths(defaults: try #require(UserDefaults(suiteName: tmp.path + "/settings")))
    }

    // MARK: Where it really is

    @Test func itemsBehindALinkOutOfTheRootAreRefused() throws {
        let tmp = try TempDir()
        let outside = try tmp.file("volume/Caches/com.x.App/data.bin")
        try tmp.dir("home/Library")
        try fm.createSymbolicLink(atPath: tmp.path + "/home/Library/Caches", withDestinationPath: tmp.path + "/volume/Caches")
        let cleaner = Cleaner(allowedRoot: tmp.path + "/home", log: nil)
        let it = item(tmp.path + "/home/Library/Caches/com.x.App", .safe)

        #expect(cleaner.trashRefusal(it) == .outsideRoot)
        #expect(cleaner.deletePermanently([it]).done.isEmpty)
        #expect(fm.fileExists(atPath: outside))
    }

    @Test @MainActor func theResolvedPathIsActedOnAndALinkItselfIsNotFollowed() async throws {
        let tmp = try TempDir()
        let target = try tmp.file("real/target/data.bin")
        try fm.createSymbolicLink(atPath: tmp.path + "/alias", withDestinationPath: tmp.path + "/real")
        try fm.createSymbolicLink(atPath: tmp.path + "/real/link", withDestinationPath: tmp.path + "/real/target")
        let trash = try tmp.dir("trash")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, recycle: { url in
            let dest = URL(fileURLWithPath: trash + "/" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        })
        let r = await cleaner.moveToTrash([item(tmp.path + "/alias/link", .safe)])
        #expect(r.done.first?.original.path.hasSuffix("/real/link") == true)
        #expect(FileIdentity(of: tmp.path + "/real/link") == nil)
        #expect(fm.fileExists(atPath: target))
    }

    @Test(arguments: ["", "/Library", "/Documents", "/Desktop", "/Downloads", "/Pictures", "/Movies", "/Music",
                      "/Applications", "/Public", "/documents", "/Library/Caches", "/Library/Application Support",
                      "/Library/Preferences", "/Library/Containers", "/Library/Group Containers",
                      "/Library/Developer/Xcode/DerivedData", "/Library/Developer/CoreSimulator"])
    func bigFoldersAreNeverTouched(folder: String) throws {
        let tmp = try TempDir()
        try tmp.dir("home" + folder)
        try tmp.dir("home" + folder + "/inside")
        let cleaner = Cleaner(allowedRoot: tmp.path + "/home", log: nil)
        let it = item(tmp.path + "/home" + folder, .safe)
        #expect(cleaner.trashRefusal(it) == (folder.isEmpty ? .outsideRoot : .topLevelFolder))
        #expect(cleaner.deletePermanently([it]).done.isEmpty)
        #expect(fm.fileExists(atPath: it.id))
    }

    // MARK: Keep

    @Test func keepingAFolderProtectsEverythingInside() throws {
        let tmp = try TempDir()
        let inner = try tmp.file("tools/versions/one/data.bin")
        let kept = try keptPaths(tmp)
        kept.add(tmp.path + "/tools")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, kept: kept)
        let it = item(tmp.path + "/tools/versions/one", .safe)
        #expect(cleaner.trashRefusal(it) == .insideKept(tmp.path + "/tools"))
        #expect(!cleaner.mayTrash(it) && !cleaner.mayDelete(it))
        #expect(cleaner.deletePermanently([it]).done.isEmpty)
        #expect(fm.fileExists(atPath: inner))
    }

    @Test func foldersHoldingSomethingKeptByRuleAreRefused() throws {
        let tmp = try TempDir()
        let toolchain = try tmp.dir(".konan/kotlin-native-prebuilt-2.0.21")
        let old = try tmp.dir(".konan/kotlin-native-prebuilt-1.9.0")
        let scan = [item(tmp.path + "/.konan", .safe), item(toolchain, .keep), item(old, .safe)]
        var cleaner = Cleaner(allowedRoot: tmp.path, log: nil)
        #expect(cleaner.mayTrash(scan[0]))
        cleaner.protected = ProtectedPaths(keptIn: scan)

        #expect(cleaner.trashRefusal(scan[0]) == .holdsProtected(toolchain))
        #expect(cleaner.mayTrash(scan[2]))
        let r = cleaner.deletePermanently([scan[0]])
        #expect(r.done.isEmpty)
        #expect(r.failed.first?.reason == "it holds kotlin-native-prebuilt-2.0.21, which is marked Keep")
        #expect(fm.fileExists(atPath: toolchain))
    }

    @Test @MainActor func keepMadeDuringABatchIsHonoured() async throws {
        let tmp = try TempDir()
        let first = try tmp.file("first"), second = try tmp.file("second/x")
        let kept = try keptPaths(tmp)
        let folder = (second as NSString).deletingLastPathComponent
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, kept: kept, recycle: { url in
            kept.add(folder)
            let dest = url.appendingPathExtension("trashed")
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        })
        let r = await cleaner.moveToTrash([item(first, .safe), item(folder, .safe)])
        #expect(r.done.map(\.item.name) == ["first"])
        #expect(r.failed.map(\.name) == ["second"])
        #expect(fm.fileExists(atPath: second))
    }

    // MARK: Same thing as scanned

    @Test @MainActor func somethingElseUnderTheSameNameIsRefused() async throws {
        let tmp = try TempDir()
        let path = try tmp.dir("cache")
        let scanned = item(path, .safe)
        try fm.moveItem(atPath: path, toPath: tmp.path + "/moved")
        let mine = try tmp.file("cache/mine.txt")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, recycle: { _ in Issue.record("moved"); return nil })

        #expect(cleaner.deletePermanently([scanned]).failed.map(\.reason) == ["it changed since the scan"])
        #expect(await cleaner.moveToTrash([scanned]).failed.map(\.reason) == ["it changed since the scan"])
        #expect(fm.fileExists(atPath: mine))
    }

    @Test @MainActor func factsWithoutIdentityAllowOnlyTheTrash() async throws {
        let tmp = try TempDir()
        let path = try tmp.file("cache")
        var f = features("cache", at: .caches)
        f.path = path
        let old = Item(features: f, verdict: .safe, app: "", known: false, what: "", explanation: "")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, recycle: { $0 })
        #expect(cleaner.deletePermanently([old]).done.isEmpty)
        #expect(fm.fileExists(atPath: path))
        #expect(await cleaner.moveToTrash([old]).done.count == 1)
    }

    @Test func scanRecordsIdentityAndOldFactsStillDecode() throws {
        let tmp = try TempDir()
        let path = try tmp.dir("Library/Caches/com.x.App")
        let f = try #require(LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
            .scan(context: ScanContext()).first)
        #expect(f.identity == FileIdentity(of: path) && f.identity != nil)
        let old = try JSONEncoder().encode(features("x", at: .caches))
        for key in ["identity", "partlyUnreadable", "valuableFiles", "vendorInstalled", "projectListIncomplete"] {
            #expect(!String(decoding: old, as: UTF8.self).contains("\"\(key)\""))
        }
        #expect(try JSONDecoder().decode(Features.self, from: old).identity == nil)
    }

    // MARK: Partly deleted

    @Test func deleteThatStopsPartWaySaysSo() throws {
        let tmp = try TempDir()
        let folder = try tmp.dir("cache")
        for i in 0..<10 { try tmp.file("cache/\(i)/data.bin") }
        // Folders are deleted in the order they are listed, so the last one is still there when it fails.
        let last = folder + "/" + (try #require(try fm.contentsOfDirectory(atPath: folder).last))
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: last)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: last) }
        let log = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/log.jsonl"))

        let r = Cleaner(allowedRoot: tmp.path, log: log).deletePermanently([item(folder, .safe)])

        #expect(r.partlyDeleted.map(\.item.name) == ["cache"])
        #expect(r.done.isEmpty && r.failed.isEmpty)
        #expect(log.entries().map(\.action) == [.partialDelete])
        #expect(fm.fileExists(atPath: last + "/data.bin"))
    }

    @Test func deleteThatNeverStartedIsNotCalledPartial() throws {
        let tmp = try TempDir()
        let file = try tmp.file("locked/data.bin")
        let locked = tmp.path + "/locked"
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        let r = Cleaner(allowedRoot: tmp.path, log: nil).deletePermanently([item(locked, .safe)])
        #expect(r.failed.count == 1 && r.partlyDeleted.isEmpty)
        #expect(fm.fileExists(atPath: file))
    }

    // MARK: Put Back

    @Test func putBackNeverReplacesAndStaysInsideTheRoot() throws {
        let tmp = try TempDir()
        let cleaner = Cleaner(allowedRoot: tmp.path + "/home", log: nil)
        let taken = try tmp.file("home/taken", bytes: 3)
        try tmp.dir("elsewhere")
        let back = { (path: String) in
            let trashed = try tmp.file("trash/\(UUID().uuidString)")
            let r = cleaner.putBack([TrashedItem(item: item(path, .safe), original: URL(fileURLWithPath: path),
                                                 inTrash: URL(fileURLWithPath: trashed))])
            #expect(fm.fileExists(atPath: trashed) == r.done.isEmpty)
            return r.failed.first?.reason
        }
        #expect(try back(taken) == "something else is in its place now")
        #expect(try Data(contentsOf: URL(fileURLWithPath: taken)).count == 3)
        #expect(try back(tmp.path + "/home/gone/x") == "the folder it was in is gone")
        #expect(try back(tmp.path + "/elsewhere/x") == "it is outside your home folder")
        #expect(!fm.fileExists(atPath: tmp.path + "/elsewhere/x"))
        #expect(try back(tmp.path + "/home/free") == nil)
    }
}
