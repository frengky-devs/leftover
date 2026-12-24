import Foundation
import Testing
@testable import LeftoverApp
@testable import LeftoverCore

/// The last scan is shown again, but its old facts never decide what is moved or deleted.
@MainActor
@Suite struct RememberedScanTests {
    private let one = "Library/Caches/com.a.One"
    private let two = "Library/Caches/com.b.Two"
    private let window = "Library/Saved Application State/com.c.Three.savedState"

    /// A store that has just shown a scan from `age` seconds ago, made when no app was installed or running.
    private func loaded(age: TimeInterval = 86400, keepsChoices: Bool = true, now context: ScanContext = ScanContext(),
                        files: [String]? = nil,
                        readContext: (@Sendable () -> ScanContext)? = nil) async throws -> Fixture {
        let fx = try Fixture(keepsChoices: keepsChoices, remembers: true, context: context, readContext: readContext)
        for path in files ?? [one, two, window] { try fx.file(path + "/x") }
        let features = LeftoverScanner(roots: fx.store.roots).scan(context: ScanContext())
        try fx.scans.save(SavedScan(date: fx.clock.now.addingTimeInterval(-age), features: features))
        await fx.store.loadLastScan()
        try #require(fx.store.items.count == features.count)
        return fx
    }

    /// The saved window state is Safe, unless its app is installed or the list of apps is incomplete.
    private func context(installed: Bool = false, incomplete: Bool = false) -> ScanContext {
        var c = ScanContext()
        if installed { c.installedIDs = ["com.c.three"] }
        c.appListIncomplete = incomplete
        return c
    }

    // MARK: Saving and showing

    @Test func finishedScanIsSavedAndShownNextTime() async throws {
        let fx = try Fixture(remembers: true)
        try fx.file(one + "/x")
        await fx.store.scan()
        await fx.store.saving?.value
        let saved = try #require(fx.scans.load())
        #expect(saved.features == fx.store.items.map(\.features))
        #expect(saved.date == fx.store.scanDate)
        #expect(saved.date == fx.clock.now)
    }

    @Test func loadingAppliesKeptChoicesAndHappensOnce() async throws {
        let fx = try Fixture(remembers: true)
        for path in [one, two] { try fx.file(path + "/x") }
        let features = LeftoverScanner(roots: fx.store.roots).scan(context: ScanContext())
        let date = fx.clock.now.addingTimeInterval(-9000)
        try fx.scans.save(SavedScan(date: date, features: features))
        fx.kept.add(fx.home + "/" + one)
        await fx.store.loadLastScan()
        #expect(try fx.row(one).verdict == .keep)
        #expect(try fx.row(two).verdict == .safe)
        #expect(fx.store.scanDate == date)

        fx.store.items = []
        await fx.store.loadLastScan()
        #expect(fx.store.items.isEmpty)
    }

    @Test func loadingNeverReplacesAScan() async throws {
        let fx = try Fixture(remembers: true)
        try fx.file(one + "/x")
        try fx.scans.save(SavedScan(date: fx.clock.now.addingTimeInterval(-9000),
                                    features: LeftoverScanner(roots: fx.store.roots).scan(context: ScanContext())))
        let scan = await fx.startScan()
        await fx.store.loadLastScan()
        #expect(fx.store.items.isEmpty)
        await scan.value
        #expect(fx.store.scanDate == fx.clock.now)
    }

    @Test func stoppedAndDemoScansAreNotSaved() async throws {
        let stopped = try Fixture(remembers: true)
        try stopped.file(one + "/x")
        let scan = await stopped.startScan()
        stopped.store.stopScan()
        await scan.value
        await stopped.store.saving?.value
        #expect(stopped.scans.load() == nil)

        let demo = try Fixture(remembers: true, isDemo: true)
        try demo.file(one + "/x")
        await demo.store.scan()
        await demo.store.saving?.value
        #expect(demo.store.items.count == 1)
        #expect(!FileManager.default.fileExists(atPath: demo.scans.url.path))
    }

    @Test func turningItOffRemovesTheFileAndStopsSaving() async throws {
        let fx = try Fixture(remembers: true)
        try fx.file(one + "/x")
        await fx.store.scan()
        // Turned off while the scan may still be being saved.
        fx.store.remembersLastScan = false
        await fx.store.saving?.value
        #expect(!FileManager.default.fileExists(atPath: fx.scans.url.path))
        #expect(fx.defaults.object(forKey: "rememberLastScan") as? Bool == false)

        await fx.store.scan()
        await fx.store.saving?.value
        #expect(!FileManager.default.fileExists(atPath: fx.scans.url.path))
        fx.store.remembersLastScan = true
        await fx.store.scan()
        await fx.store.saving?.value
        #expect(fx.scans.load() != nil)
        fx.store.remembersLastScan = false
        #expect(!FileManager.default.fileExists(atPath: fx.scans.url.path)) // at once
    }

    @Test func nothingIsLoadedWhileOff() async throws {
        let fx = try Fixture(remembers: true)
        try fx.file(one + "/x")
        fx.store.remembersLastScan = false
        await fx.store.saving?.value
        try fx.scans.save(SavedScan(date: fx.clock.now,
                                    features: LeftoverScanner(roots: fx.store.roots).scan(context: ScanContext())))
        await fx.store.loadLastScan()
        #expect(fx.store.items.isEmpty)
    }

    // MARK: Old facts

    @Test(arguments: [(true, Verdict.keep), (false, .review)])
    func stricterItemIsLeftOutOfTheTrash(installed: Bool, verdict: Verdict) async throws {
        let fx = try await loaded(now: context(installed: installed, incomplete: !installed))
        let store = fx.store
        try #require(try fx.row(window).verdict == .safe)
        let otherRow = try fx.row(two)
        store.checked = Set([one, window].map { fx.home + "/" + $0 })
        store.requestTrash(store.checkedItems)
        #expect(store.pending == nil)
        await store.recheck?.value

        let pending = try #require(store.pending)
        #expect(pending.items.map(\.name) == ["com.a.One"])
        #expect(pending.note == "1 item changed since the last scan and was left out.")
        #expect(try fx.row(window).verdict == verdict)
        #expect(store.checkedItems.map(\.name) == ["com.a.One"])
        #expect(try fx.row(two) == otherRow)
        #expect(!store.working)
        await store.confirm(pending)
        #expect(!fx.exists(one))
        #expect(fx.exists(window + "/x"))
    }

    /// The user chose it as Safe; seeing that it is now Check first, they can still choose it.
    @Test func itemThatIsNowCheckFirstCanBeSelectedAgain() async throws {
        let fx = try await loaded(now: context(incomplete: true))
        fx.store.requestTrash([try fx.row(window)])
        await fx.store.recheck?.value
        #expect(fx.store.pending == nil)
        #expect(fx.store.lastError == "1 item changed since the last scan and was left out.")
        fx.store.requestTrash([try fx.row(window)])
        #expect(fx.store.pending?.items.map(\.verdict) == [.review])
    }

    @Test func vanishedItemsAreLeftOutAndTakenOffTheList() async throws {
        let fx = try await loaded()
        let rows = [try fx.row(one), try fx.row(two), try fx.row(window)]
        for path in [one, window] { try FileManager.default.removeItem(atPath: fx.home + "/" + path) }
        fx.store.requestTrash(rows)
        await fx.store.recheck?.value
        #expect(fx.store.pending?.items.map(\.name) == ["com.b.Two"])
        #expect(fx.store.pending?.note == "2 items changed since the last scan and were left out.")
        #expect(fx.names == ["com.b.Two"])
    }

    @Test(arguments: [true, false])
    func deleteNeedsAnItemThatIsStillSafe(installed: Bool) async throws {
        let fx = try await loaded(now: context(installed: installed, incomplete: !installed))
        let store = fx.store
        let old = try fx.row(window)
        store.requestDelete([old])
        await store.recheck?.value
        #expect(store.pending == nil)
        #expect(store.lastError == "1 item changed since the last scan and was left out.")

        store.requestDelete([try fx.row(one), old])
        await store.recheck?.value
        // The old value still says Safe, but the store knows better by now.
        #expect(store.pending?.items.map(\.name) == ["com.a.One"])
        await store.confirm(try #require(store.pending))
        #expect(!fx.exists(one))
        #expect(fx.exists(window + "/x"))
    }

    @Test func aFolderAroundAnItemThatIsNowKeepStaysToo() async throws {
        // Both the folder and what is in it are rows.
        let fx = try await loaded(files: [".cache/uv", one])
        let rows = [try fx.row(".cache"), try fx.row(".cache/uv"), try fx.row(one)]
        try #require(rows[1].verdict == .safe)
        // Kept by the user while the check runs.
        fx.store.requestTrash(rows)
        fx.store.markKeep(rows[1])
        await fx.store.recheck?.value
        #expect(fx.store.pending?.items.map(\.name) == ["com.a.One"])
        #expect(fx.store.pending?.note
            == "1 item changed since the last scan and was left out, with the folders around it.")
    }

    @Test func changedAndKeptNotesAreShownTogether() async throws {
        let fx = try await loaded(now: context(installed: true))
        fx.kept.add(fx.home + "/" + one + "/mine")
        fx.store.requestTrash([try fx.row(one), try fx.row(two), try fx.row(window)])
        await fx.store.recheck?.value
        #expect(fx.store.pending?.items.map(\.name) == ["com.b.Two"])
        #expect(fx.store.pending?.note == "1 item changed since the last scan and was left out. "
            + "com.a.One holds mine, which you chose to keep, so it stays.")
    }

    @Test func freshFactsAreNotMeasuredAgain() async throws {
        let fx = try await loaded(age: 599)
        fx.store.requestTrash([try fx.row(one)])
        #expect(fx.store.pending != nil) // at once
        #expect(fx.store.recheck == nil)
    }

    @Test func checkedItemsStayFreshForTenMinutes() async throws {
        let fx = try await loaded()
        let store = fx.store
        store.requestTrash([try fx.row(one)])
        await store.recheck?.value
        #expect(store.pending?.note == nil)
        store.pending = nil

        fx.clock.now += 500
        store.requestTrash([try fx.row(one)])
        #expect(store.pending != nil)
        store.pending = nil
        // Another item is still old, and so is the first one later.
        store.requestTrash([try fx.row(two)])
        #expect(store.pending == nil && store.working)
        await store.recheck?.value
        store.pending = nil
        fx.clock.now += 200
        store.requestTrash([try fx.row(one)])
        #expect(store.pending == nil && store.working)
        await store.recheck?.value
    }

    @Test func checksShareOneReadingOfTheSystemForTenMinutes() async throws {
        let count = Counter()
        let fx = try Fixture(remembers: true, readContext: { count.add(); return ScanContext() })
        for path in [one, two] { try fx.file(path + "/x") }
        await fx.store.scan()
        fx.clock.now += 3600
        fx.store.requestTrash([try fx.row(one)])
        await fx.store.recheck?.value
        #expect(count.value == 1)
        fx.store.pending = nil

        fx.clock.now += 500
        fx.store.requestTrash([try fx.row(two)])
        await fx.store.recheck?.value
        #expect(count.value == 1)
        #expect(fx.store.pending?.items.count == 1)
        fx.store.pending = nil

        // The second item was compared with the first reading, so it is no longer fresh either.
        fx.clock.now += 200
        fx.store.requestTrash([try fx.row(two)])
        await fx.store.recheck?.value
        #expect(count.value == 2)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.withLock { n } }
        func add() { lock.withLock { n += 1 } }
    }

    @Test func aTimeInTheFutureIsNotFresh() async throws {
        let fx = try await loaded(age: -86400)
        fx.store.requestTrash([try fx.row(one)])
        #expect(fx.store.pending == nil && fx.store.working)
        await fx.store.recheck?.value
        #expect(fx.store.pending != nil)
    }

    /// Holds a reading of the system until it is opened, so a test can look at the store while it checks.
    private final class Gate: @unchecked Sendable {
        private let condition = NSCondition()
        private var closed = false
        private var waiting = false
        var reached: Bool { condition.withLock { waiting } }
        func close() { condition.withLock { closed = true } }
        func open() { condition.withLock { closed = false; condition.broadcast() } }
        func pass() {
            condition.lock()
            while closed { waiting = true; condition.wait() }
            condition.unlock()
        }
    }

    @Test func nothingElseStartsWhileChecking() async throws {
        let gate = Gate()
        let fx = try await loaded(readContext: { gate.pass(); return ScanContext() })
        let store = fx.store
        try await {
            store.requestTrash([try fx.row(two)])
            await store.recheck?.value
            await store.confirm(try #require(store.pending))
        }()
        try #require(store.lastTrashed.count == 1)

        // Long enough after the first check that the system is read again, and that reading waits at the gate.
        fx.clock.now += 3600
        gate.close()
        let row = try fx.row(one), other = try fx.row(window), date = store.scanDate
        store.requestTrash([row])
        let running = store.recheck
        #expect(store.working)
        while !gate.reached { await Task.yield() }
        #expect(store.status == "Checking the selected items again…")
        store.requestDelete([other])
        store.requestTrash([other])
        #expect(store.recheck == running)
        await store.scan()
        await store.putBack()
        await store.confirm(PendingAction(kind: .delete, items: [other]))
        #expect(store.working)
        #expect(store.scanDate == date)
        #expect(store.lastTrashed.count == 1)
        gate.open()
        await running?.value
        #expect(store.pending?.items == [try fx.row(one)])
        #expect(fx.exists(window))
        #expect(store.status != "Checking the selected items again…")
    }

    @Test func sheetLeftOpenIsCheckedAgainBeforeAnythingMoves() async throws {
        let fx = try await loaded(age: 0, now: context(installed: true))
        let store = fx.store
        store.requestDelete([try fx.row(one), try fx.row(window)])
        let pending = try #require(store.pending)
        #expect(pending.items.count == 2)
        fx.clock.now += 3600
        await store.confirm(pending)
        // Not what the sheet showed any more, so it asks again.
        #expect(fx.exists(one) && fx.exists(window))
        #expect(store.pending?.items.map(\.name) == ["com.a.One"])
        #expect(store.pending?.note == "1 item changed since the last scan and was left out.")
        fx.clock.now += 3600
        await store.confirm(try #require(store.pending))
        #expect(!fx.exists(one) && fx.exists(window))
        #expect(store.pending == nil)
    }

    @Test func itemsPutBackKeepTheAgeOfTheirFacts() async throws {
        let fx = try await loaded(age: 0)
        try await fx.trash([try fx.row(one)])
        fx.clock.now += 3600
        await fx.store.scan()
        await fx.store.putBack()
        fx.store.requestTrash([try fx.row(two)])
        #expect(fx.store.pending != nil)
        fx.store.pending = nil
        fx.store.requestTrash([try fx.row(one)])
        #expect(fx.store.pending == nil && fx.store.working)
        await fx.store.recheck?.value
    }
}
