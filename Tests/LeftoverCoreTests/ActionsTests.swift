import Foundation
import Testing
@testable import LeftoverCore

/// File actions run only inside a temporary folder. Nothing here uses the real Trash.
@Suite struct CleanerTests {
    @Test func deletesOnlySafeItemsInsideTheRoot() throws {
        let tmp = try TempDir()
        let safe = try tmp.file("safe.bin")
        let review = try tmp.file("review.bin")
        let keep = try tmp.file("keep.bin")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil)

        let r = cleaner.deletePermanently([item(safe, .safe), item(review, .review), item(keep, .keep)])

        #expect(r.done.map(\.features.path) == [safe])
        #expect(r.failed.count == 2)
        #expect(!FileManager.default.fileExists(atPath: safe))
        #expect(FileManager.default.fileExists(atPath: review))
        #expect(FileManager.default.fileExists(atPath: keep))
    }

    @Test func refusesPathsOutsideTheRoot() throws {
        let root = try TempDir()
        let other = try TempDir()
        let outside = try other.file("outside.bin")
        let cleaner = Cleaner(allowedRoot: root.path, log: nil)

        #expect(!cleaner.mayDelete(item(outside, .safe)))
        #expect(!cleaner.mayTrash(item(outside, .safe)))
        #expect(!cleaner.mayTrash(item(root.path + "/../escape", .safe)))
        #expect(cleaner.deletePermanently([item(outside, .safe)]).done.isEmpty)
        #expect(FileManager.default.fileExists(atPath: outside))
    }

    /// Regression: "/private/var/…" items were refused when the root was given the same way.
    @Test func privatePrefixedPathsMatchTheirRoot() throws {
        let tmp = try TempDir() // "/var/folders/…", which is "/private/var/folders/…" on disk
        let file = try tmp.file("home/Library/Caches/a")
        let cleaner = Cleaner(allowedRoot: "/private" + tmp.path + "/home", log: nil)
        #expect(cleaner.mayTrash(item("/private" + file, .safe)))
        #expect(cleaner.mayTrash(item(file, .safe)))
        #expect(!cleaner.mayTrash(item("/private" + tmp.path + "/other", .safe)))
    }

    @Test func keepItemsCannotBeTrashed() throws {
        let tmp = try TempDir()
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil)
        #expect(!cleaner.mayTrash(item(tmp.path + "/x", .keep)))
        #expect(cleaner.mayTrash(item(tmp.path + "/x", .review)))
    }

    @Test func putBackRestoresTheOriginalPath() throws {
        let tmp = try TempDir()
        let original = tmp.path + "/restored.bin"
        let trashed = try tmp.file("fake-trash/restored.bin")
        let t = TrashedItem(item: item(original, .safe), original: URL(fileURLWithPath: original),
                            inTrash: URL(fileURLWithPath: trashed))

        let r = Cleaner(allowedRoot: tmp.path, log: nil).putBack([t])

        #expect(r.done.count == 1)
        #expect(FileManager.default.fileExists(atPath: original))
        #expect(!FileManager.default.fileExists(atPath: trashed))
    }

    @Test func foldersHoldingAKeptItemAreNotTouched() throws {
        let tmp = try TempDir()
        let defaults = try #require(UserDefaults(suiteName: tmp.path + "/settings"))
        let kept = KeptPaths(defaults: defaults)
        let inside = try tmp.file("cache/mine/a.bin")
        let other = try tmp.file("cache-2/b.bin")
        kept.add(tmp.path + "/cache/mine")
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, kept: kept)

        #expect(!cleaner.mayTrash(item(tmp.path + "/cache", .safe)))
        #expect(cleaner.deletePermanently([item(tmp.path + "/cache", .safe)]).done.isEmpty)
        #expect(FileManager.default.fileExists(atPath: inside))
        #expect(cleaner.mayTrash(item((other as NSString).deletingLastPathComponent, .safe)))
        kept.removeAll()
        #expect(cleaner.mayTrash(item(tmp.path + "/cache", .safe)))
    }

    @Test func deletionIsLogged() throws {
        let tmp = try TempDir()
        let p = try tmp.file("logged.bin")
        let log = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/log/decisions.jsonl"))
        _ = Cleaner(allowedRoot: tmp.path, log: log).deletePermanently([item(p, .safe)])
        #expect(log.entries().map(\.action) == [.delete])
    }

    // MARK: Trash

    /// Moves into `tmp/trash` and answers for folders the way macOS does, without a trailing "/".
    private func fakeTrash(_ tmp: TempDir) throws -> @Sendable (URL) async throws -> URL? {
        let trash = try tmp.dir("trash")
        return { url in
            switch url.lastPathComponent {
            case "stuck": throw CocoaError(.fileWriteNoPermission)
            case "vanished": return nil
            default:
                let dest = URL(fileURLWithPath: trash + "/" + url.lastPathComponent, isDirectory: false)
                try FileManager.default.moveItem(at: url, to: dest)
                return dest
            }
        }
    }

    @Test @MainActor func trashedFolderIsRememberedAndPutBack() async throws {
        let tmp = try TempDir()
        try tmp.file("folder/a.bin")
        let log = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/log.jsonl"))
        let cleaner = Cleaner(allowedRoot: tmp.path, log: log, recycle: try fakeTrash(tmp))

        let r = await cleaner.moveToTrash([item(tmp.path + "/folder", .safe)])

        #expect(r.done.count == 1)
        #expect(r.failed.isEmpty)
        #expect(log.entries().map(\.action) == [.trash])
        #expect(!FileManager.default.fileExists(atPath: tmp.path + "/folder"))
        #expect(cleaner.putBack(r.done).done.count == 1)
        #expect(FileManager.default.fileExists(atPath: tmp.path + "/folder/a.bin"))
    }

    @Test @MainActor func oneFailedItemDoesNotLoseTheOthers() async throws {
        let tmp = try TempDir()
        for n in ["first", "stuck", "vanished", "kept", "last"] { try tmp.file(n) }
        let cleaner = Cleaner(allowedRoot: tmp.path, log: nil, recycle: try fakeTrash(tmp))

        let safe = ["first", "stuck", "vanished", "last"].map { item(tmp.path + "/" + $0, .safe) }
        let r = await cleaner.moveToTrash(safe + [item(tmp.path + "/kept", .keep)])

        #expect(r.done.map(\.item.name) == ["first", "last"])
        #expect(Set(r.failed.map(\.name)) == ["stuck", "vanished", "kept"])
        #expect(r.failed.first { $0.name == "vanished" }?.reason == "macOS did not say where it went")
    }

    @Test func itemsInsideAnotherItemGoWithIt() throws {
        let list = ["/a/b/c/d", "/a/bc", "/a/b", "/x"].map { item($0, .safe) }
        #expect(Item.topLevel(list).map(\.id) == ["/a/bc", "/a/b", "/x"])

        let tmp = try TempDir()
        let inner = try tmp.file("outer/inner")
        let r = Cleaner(allowedRoot: tmp.path, log: nil)
            .deletePermanently([item(inner, .safe), item(tmp.path + "/outer", .safe)])
        #expect(r.done.map(\.name) == ["outer"])
        #expect(r.failed.isEmpty)
    }

    /// Something inside a folder that may not be removed itself is still removed on its own.
    @Test func itemInsideADisallowedOneIsStillRemoved() throws {
        let tmp = try TempDir()
        let inner = try tmp.file("outer/inner")
        let r = Cleaner(allowedRoot: tmp.path, log: nil)
            .deletePermanently([item(inner, .safe), item(tmp.path + "/outer", .review)])
        #expect(r.done.map(\.name) == ["inner"])
        #expect(r.failed.map(\.name) == ["outer"])
    }
}

@Suite struct DecisionLogTests {
    @Test func appendsAndReadsBack() throws {
        let tmp = try TempDir()
        let log = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/d.jsonl"))
        log.record(item("/a", .safe), action: .trash)
        log.record(item("/b", .review), action: .keep)
        let entries = log.entries()
        #expect(entries.map(\.action) == [.trash, .keep])
        #expect(entries.map(\.suggested) == [.safe, .review])
        #expect(entries.last?.features.path == "/b")
    }

    @Test func onlyTheUserCanReadIt() throws {
        let tmp = try TempDir()
        let mode = { (log: DecisionLog) in
            try FileManager.default.attributesOfItem(atPath: log.url.path)[.posixPermissions] as? Int
        }
        let new = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/new.jsonl"))
        new.record(item("/a", .safe), action: .trash)
        #expect(try mode(new) == 0o600)
        let old = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/old.jsonl"))
        try Data().write(to: old.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.url.path)
        old.record(item("/a", .safe), action: .trash)
        #expect(try mode(old) == 0o600)
        #expect(old.entries().count == 1)
    }

    /// Lines written before the optional features existed.
    @Test func linesWithoutNewerFeaturesAreStillRead() throws {
        let tmp = try TempDir()
        let log = DecisionLog(url: URL(fileURLWithPath: tmp.path + "/d.jsonl"))
        log.record(item("/a", .safe), action: .trash)
        let line = try String(contentsOf: log.url, encoding: .utf8)
        for key in ["label", "program", "programMissing", "appListIncomplete"] { #expect(!line.contains("\"\(key)\"")) }
        #expect(log.entries().map(\.features.path) == ["/a"])
        #expect(log.entries().first?.features.programMissing == nil)
    }
}

@Suite struct KeptPathsTests {
    @Test func remembersAndAppliesChoices() throws {
        let tmp = try TempDir()
        let suite = tmp.path + "/settings" // a path, so the file is not created in ~/Library/Preferences
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = KeptPaths(defaults: defaults)

        kept.add("/a")
        kept.add("/b")
        kept.remove("/b")
        #expect(kept.all == ["/a"])

        let applied = kept.apply(to: [item("/a", .safe), item("/c", .safe)])
        #expect(applied.map(\.verdict) == [.keep, .safe])

        kept.removeAll()
        #expect(kept.all.isEmpty)
    }

    @Test func keepingAFolderKeepsWhatIsInside() throws {
        let tmp = try TempDir()
        let kept = KeptPaths(defaults: try #require(UserDefaults(suiteName: tmp.path + "/settings")))
        kept.add("/a/b")
        let applied = kept.apply(to: ["/a", "/a/b", "/a/b/c/d", "/a/bc"].map { item($0, .safe) })
        #expect(applied.map(\.verdict) == [.safe, .keep, .keep, .safe])
        #expect(kept.covering("/a/b/c/d") == "/a/b")
    }
}
