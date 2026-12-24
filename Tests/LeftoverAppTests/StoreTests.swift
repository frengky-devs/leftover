import Foundation
import Testing
@testable import LeftoverApp
@testable import LeftoverCore

/// A store that scans a made-up home folder and "trashes" into a folder next to it.
/// Nothing here touches the real Trash, home folder or settings.
@MainActor
final class Fixture {
    nonisolated let root: String
    let home: String
    let store: Store
    let recycler: Recycler
    let kept: KeptPaths
    let defaults: UserDefaults
    let clock = Clock()
    /// Used by the store only when the fixture remembers scans.
    let scans: ScanStore
    /// A path, so the settings file is not created in ~/Library/Preferences.
    private nonisolated var suite: String { root + "/settings" }

    /// Time that only passes when a test says so.
    final class Clock { var now = Date() }

    /// Really moves files, but only inside the temporary folder.
    final class Recycler: @unchecked Sendable {
        private let lock = NSLock()
        private let folder: String
        private var refused: Set<String> = []
        private var gate: AsyncStream<Void>?

        init(folder: String) { self.folder = folder }

        /// Items with these names can't be moved.
        func refuse(_ names: Set<String>) { lock.lock(); refused = names; lock.unlock() }

        /// Moves wait until the returned closure is called.
        func hold() -> () -> Void {
            let (stream, release) = AsyncStream<Void>.makeStream()
            lock.lock(); gate = stream; lock.unlock()
            return { release.finish() }
        }

        private func state() -> (refused: Set<String>, gate: AsyncStream<Void>?) {
            lock.lock(); defer { lock.unlock() }
            return (refused, gate)
        }

        func move(_ url: URL) async throws -> URL? {
            let (refused, gate) = state()
            if let gate { for await _ in gate {} }
            if refused.contains(url.lastPathComponent) { throw CocoaError(.fileWriteNoPermission) }
            let dest = URL(fileURLWithPath: folder + "/\(UUID().uuidString)", isDirectory: false)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
    }

    /// - Parameters:
    ///   - keepsChoices: The cleaner knows the user's Keep choices, as in the app.
    ///   - remembers: The store saves its scans in `scans`.
    init(keepsChoices: Bool = true, remembers: Bool = false, isDemo: Bool = false,
         context: ScanContext = ScanContext(), readContext: (@Sendable () -> ScanContext)? = nil,
         readRunning: (() -> Set<String>)? = nil) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("leftover-tests-\(UUID().uuidString)")
            .resolvingSymlinksInPath().path
        home = root + "/home"
        for dir in [home, root + "/trash"] {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let recycler = Recycler(folder: root + "/trash")
        self.recycler = recycler
        let defaults = try #require(UserDefaults(suiteName: root + "/settings"))
        self.defaults = defaults
        let kept = KeptPaths(defaults: defaults)
        self.kept = kept
        scans = ScanStore(url: URL(fileURLWithPath: root + "/support/last-scan.json"))
        store = Store(roots: ScanRoots(home: home, projectRoots: []), context: context,
                      cleaner: Cleaner(allowedRoot: home, log: nil, kept: keepsChoices ? kept : nil,
                                       recycle: { try await recycler.move($0) }),
                      kept: kept, log: nil, isDemo: isDemo, scanStore: remembers ? scans : nil,
                      defaults: defaults, readContext: readContext, readRunning: readRunning, now: { [clock] in clock.now })
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(atPath: root)
    }

    func file(_ relative: String) throws {
        let url = URL(fileURLWithPath: home + "/" + relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 5000).write(to: url)
        // Old enough not to count as in use.
        let old = Date().addingTimeInterval(-100 * 86400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
    }

    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: home + "/" + relative) }
    func row(_ relative: String) throws -> Item { try #require(store.items.first { $0.id == home + "/" + relative }) }
    var names: [String] { store.items.map(\.name).sorted() }

    func trash(_ rows: [Item]) async throws {
        store.requestTrash(rows)
        await store.confirm(try #require(store.pending))
    }

    /// Starts a scan and returns once it is running.
    func startScan() async -> Task<Void, Never> {
        let task = Task { await store.scan() }
        while !store.scanning { await Task.yield() }
        return task
    }
}

@MainActor
@Suite struct StoreTests {
    let fx: Fixture
    var store: Store { fx.store }

    init() throws { fx = try Fixture() }

    /// `~/.cache` with `uv` listed inside it, and two caches.
    private func scanned(alsoListed more: [String] = []) async throws {
        try fx.file(".cache/uv/wheel.bin")
        try fx.file("Library/Caches/com.a.One/x")
        try fx.file("Library/Caches/com.b.Two/x")
        await store.scan()
        try #require(fx.names == ([".cache", "com.a.One", "com.b.Two", "uv"] + more).sorted())
    }

    @Test func trashingAFolderTakesItsRowsAndPutBackRestoresThem() async throws {
        try await scanned()
        store.checked = Set(store.items.map(\.id))
        store.requestTrash([try fx.row(".cache"), try fx.row(".cache/uv")])
        let pending = try #require(store.pending)
        #expect(pending.items.map(\.name) == [".cache"])

        await store.confirm(pending)
        #expect(fx.names == ["com.a.One", "com.b.Two"])
        #expect(store.checked.count == 2)
        #expect(!fx.exists(".cache"))
        #expect(store.status.hasPrefix("Moved 1 item ("))

        await store.putBack()
        #expect(fx.names == [".cache", "com.a.One", "com.b.Two", "uv"])
        #expect(fx.exists(".cache/uv/wheel.bin"))
        #expect(store.lastTrashed.isEmpty)
        #expect(!store.working)
    }

    @Test func putBackAfterARescanAddsNoDuplicates() async throws {
        try await scanned()
        try await fx.trash([try fx.row(".cache")])
        await store.scan()
        #expect(store.lastTrashed.count == 1)
        // Listed again: a tool recreated only the outer folder, which then went away.
        try fx.file(".cache/.new")
        await store.scan()
        try FileManager.default.removeItem(atPath: fx.home + "/.cache")
        await store.putBack()
        #expect(fx.names == [".cache", "com.a.One", "com.b.Two", "uv"])
    }

    @Test func partialFailureMovesTheRest() async throws {
        try await scanned()
        fx.recycler.refuse(["com.a.One"])
        try await fx.trash([try fx.row("Library/Caches/com.a.One"), try fx.row("Library/Caches/com.b.Two")])
        #expect(fx.names == [".cache", "com.a.One", "uv"])
        #expect(store.lastTrashed.map(\.item.name) == ["com.b.Two"])
        #expect(store.lastError?.contains("com.a.One") == true)
    }

    @Test func failedBatchAndDeleteKeepTheEarlierPutBack() async throws {
        try await scanned()
        try await fx.trash([try fx.row(".cache")])
        fx.recycler.refuse(["com.a.One"])
        try await fx.trash([try fx.row("Library/Caches/com.a.One")])
        #expect(store.status == "Nothing was moved.")
        #expect(store.lastTrashed.map(\.item.name) == [".cache"])

        store.requestDelete([try fx.row("Library/Caches/com.b.Two")])
        await store.confirm(try #require(store.pending))
        #expect(!fx.exists("Library/Caches/com.b.Two"))
        #expect(store.status.hasPrefix("Deleted 1 item"))

        await store.putBack()
        #expect(fx.names == [".cache", "com.a.One", "uv"])
    }

    @Test func failedPutBackCanBeTriedAgain() async throws {
        try await scanned()
        try await fx.trash([try fx.row(".cache"), try fx.row("Library/Caches/com.a.One")])
        try fx.file(".cache/in-the-way")
        await store.putBack()
        #expect(store.lastTrashed.map(\.item.name) == [".cache"])
        #expect(fx.names == ["com.a.One", "com.b.Two"])

        try FileManager.default.removeItem(atPath: fx.home + "/.cache")
        await store.putBack()
        #expect(fx.names == [".cache", "com.a.One", "com.b.Two", "uv"])
        #expect(store.lastTrashed.isEmpty)
    }

    @Test func deleteThatFailsSaysSo() async throws {
        try await scanned()
        let row = try fx.row("Library/Caches/com.a.One")
        store.requestDelete([row])
        let pending = try #require(store.pending)
        try FileManager.default.removeItem(atPath: row.id)
        await store.confirm(pending)
        #expect(store.status == "Nothing was deleted.")
        #expect(store.lastError != nil)
    }

    @Test func stoppedScanKeepsThePreviousResults() async throws {
        try await scanned()
        store.checked = [try fx.row("Library/Caches/com.a.One").id]
        try fx.file("Library/Caches/com.c.Three/x")
        let scan = await fx.startScan()
        #expect(store.items.count == 4)
        store.stopScan()
        await scan.value
        #expect(fx.names == [".cache", "com.a.One", "com.b.Two", "uv"])
        #expect(store.checked.count == 1)
        #expect(store.status == "Scan stopped. Still showing the previous results.")
    }

    @Test func finishedScanDropsChecksOfItemsThatAreGone() async throws {
        try await scanned()
        store.checked = [try fx.row("Library/Caches/com.a.One").id, try fx.row("Library/Caches/com.b.Two").id]
        try FileManager.default.removeItem(atPath: fx.home + "/Library/Caches/com.a.One")
        await store.scan()
        #expect(store.checkedItems.map(\.name) == ["com.b.Two"])
        #expect(store.checked.count == 1)
    }

    @Test func nothingMovesWhileScanning() async throws {
        try await scanned()
        let cache = try fx.row(".cache"), one = try fx.row("Library/Caches/com.a.One")
        try await fx.trash([cache])
        let scan = await fx.startScan()
        store.requestTrash([one])
        store.requestDelete([one])
        #expect(store.pending == nil)
        await store.confirm(PendingAction(kind: .delete, items: [one]))
        await store.putBack()
        #expect(fx.exists("Library/Caches/com.a.One"))
        #expect(store.lastTrashed.count == 1)
        #expect(store.scanning)
        await scan.value
    }

    @Test func nothingElseStartsWhileMoving() async throws {
        try await scanned()
        let one = try fx.row("Library/Caches/com.a.One")
        store.requestTrash([try fx.row("Library/Caches/com.b.Two")])
        let pending = try #require(store.pending)
        await store.scan()
        #expect(store.status.contains("4 items scanned")) // no scan while the confirmation is open

        let release = fx.recycler.hold()
        let move = Task { await store.confirm(pending) }
        while !store.working { await Task.yield() }
        store.requestTrash([one])
        store.requestDelete([one])
        #expect(store.pending == nil)
        await store.scan()
        await store.putBack()
        #expect(store.working)
        release()
        await move.value
        #expect(!store.working)
        #expect(fx.names == [".cache", "com.a.One", "uv"])
    }

    @Test func forgettingChoicesGivesTheSuggestionsBack() async throws {
        try await scanned()
        let one = try fx.row("Library/Caches/com.a.One"), uv = try fx.row(".cache/uv")
        store.markKeep(one)
        store.markKeep(uv)
        #expect(try fx.row("Library/Caches/com.a.One").explanation.hasSuffix("Keep. You chose to keep it."))
        #expect(store.keptIDs.count == 2)
        // Something else is in the Trash when the choices are forgotten.
        try await fx.trash([try fx.row("Library/Caches/com.b.Two")])

        store.forgetKept()
        #expect(store.keptIDs.isEmpty)
        #expect(try fx.row("Library/Caches/com.a.One") == one)
        await store.putBack()
        #expect(try fx.row("Library/Caches/com.b.Two").verdict == .safe)
        #expect(try fx.row(".cache/uv") == uv)
        await store.scan()
        #expect(store.items(for: .keep).isEmpty)
    }

    @Test func totalsCountNestedItemsOnce() async throws {
        try await scanned()
        let outer = try fx.row(".cache")
        let inner = try fx.row(".cache/uv")
        #expect(inner.sizeMB > 0)
        #expect(store.totalMB([outer, inner]) == outer.sizeMB)
        #expect(store.totalMB([inner]) == inner.sizeMB)
    }

    @Test func statusAfterAScanCountsTheItems() async throws {
        try await scanned()
        #expect(store.status == "4 items scanned.")
    }

    @Test func selectSafeSelectsOnlySafeItems() async throws {
        try fx.file("Library/Application Support/Gone App/x")
        try await scanned(alsoListed: ["Gone App"])
        let review = try fx.row("Library/Application Support/Gone App")
        try #require(review.verdict == .review)
        let safe = store.items(for: .safe)
        try #require(!safe.isEmpty)

        store.checked = [review.id]
        store.selectSafe()
        #expect(store.checked == Set(safe.map(\.id)))
        #expect(store.pending == nil)
        #expect(store.items.count == 5)
    }

    @Test func selectSafeLeavesOutWhatHoldsAKeptItem() async throws {
        let fx = try Fixture()
        let store = fx.store
        try fx.file("Library/Caches/com.a.One/x")
        try fx.file("Library/Caches/com.b.Two/mine/x")
        await store.scan()
        let two = try fx.row("Library/Caches/com.b.Two")
        try #require(two.verdict == .safe)
        // A choice made for a path inside a folder that is still suggested as Safe.
        var inside = two.features
        inside.path += "/mine"
        store.markKeep(Item(features: inside, verdict: .safe, app: "Two", known: false, what: "", explanation: ""))
        store.selectSafe()
        #expect(store.checkedItems.map(\.name) == ["com.a.One"])
    }

    @Test func undoKeepRestoresTheWholeItem() async throws {
        try await scanned()
        let one = try fx.row("Library/Caches/com.a.One")
        store.markKeep(one)
        store.undoKeep(try fx.row("Library/Caches/com.a.One"))
        #expect(try fx.row("Library/Caches/com.a.One") == one)
        #expect(!store.isKeptByUser(one))
    }
}
