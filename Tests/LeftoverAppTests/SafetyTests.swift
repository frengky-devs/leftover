import Foundation
import Testing
@testable import LeftoverApp
@testable import LeftoverCore

/// What the app says and what it does with files have to be the same.
@MainActor
@Suite struct SafetyTests {
    private let one = "Library/Caches/com.a.One"
    private let two = "Library/Caches/com.b.Two"
    private let window = "Library/Saved Application State/com.c.Three.savedState"
    /// Check first, and holds rows of its own.
    private let gone = "Library/Application Support/Gone App"

    private func scanned(_ files: [String], context: ScanContext = ScanContext(),
                         readContext: (@Sendable () -> ScanContext)? = nil,
                         readRunning: (() -> Set<String>)? = nil) async throws -> Fixture {
        let fx = try Fixture(context: context, readContext: readContext, readRunning: readRunning)
        for path in files { try fx.file(path + "/x") }
        await fx.store.scan()
        return fx
    }

    private func item(_ path: String, _ verdict: Verdict, at location: Location = .caches) -> Item {
        let name = (path as NSString).lastPathComponent
        var features = Features(path: path, origin: "library", location: location, name: name)
        features.identity = FileIdentity(of: path)
        return Item(features: features,
                    verdict: verdict, app: "Unknown", known: false, what: "", explanation: "")
    }

    // MARK: What may go

    @Test func onlySafeItemsCanBeDeletedImmediately() async throws {
        let fx = try await scanned([one, gone])
        let review = try fx.row(gone)
        try #require(review.verdict == .review)
        #expect(!fx.store.canDeleteImmediately([review]))
        fx.store.requestDelete([try fx.row(one), review])
        #expect(fx.store.pending == nil)
        #expect(fx.store.lastError == "Gone App stays: only Safe to remove items can be deleted.")
        #expect(fx.store.errorTitle == "Some items were not deleted")
    }

    @Test func aSafeFolderThatHoldsACheckFirstItemCannotSkipTheTrash() async throws {
        let fx = try await scanned([one])
        fx.store.items.append(item(fx.home + "/" + one + "/x", .review))
        fx.store.requestDelete([try fx.row(one)])
        #expect(fx.store.pending == nil)
        #expect(fx.store.lastError?.contains("com.a.One holds x, which is marked Check first") == true)
        fx.store.requestTrash([try fx.row(one)])
        #expect(fx.store.pending?.items.count == 1)
    }

    @Test func aFolderAroundSomethingKeptByRuleStaysAndTheNoteSaysWhy() async throws {
        // The active version of a tool, inside a folder that is only Check first.
        var context = ScanContext()
        context.activeVersions = ["1.2.3"]
        let fx = try await scanned([".cache/tool-1.2.3", one], context: context)
        try #require(try fx.row(".cache").verdict == .review)
        fx.store.items = fx.store.items.map {
            $0.name == "tool-1.2.3" ? item($0.id, .keep, at: .toolchain) : $0
        }
        fx.store.requestTrash([try fx.row(".cache"), try fx.row(one)])
        #expect(fx.store.pending?.items.map(\.name) == ["com.a.One"])
        #expect(fx.store.pending?.note == ".cache holds tool-1.2.3, which is marked Keep, so it stays.")
        await fx.store.confirm(PendingAction(kind: .trash, items: [try fx.row(".cache")]))
        #expect(fx.exists(".cache/tool-1.2.3/x"))
        #expect(fx.store.status == "Nothing was moved.")
    }

    @Test func aFolderAroundSomethingTheUserKeepsStaysAndTheNoteSaysWhy() async throws {
        let fx = try await scanned([one, two])
        fx.kept.add(fx.home + "/" + one + "/mine")
        fx.store.requestTrash([try fx.row(one), try fx.row(two)])
        #expect(fx.store.pending?.items.map(\.name) == ["com.b.Two"])
        #expect(fx.store.pending?.note == "com.a.One holds mine, which you chose to keep, so it stays.")
    }

    @Test func checkFirstItemsInsideASelectedFolderAreNamed() async throws {
        let fx = try await scanned([".cache/uv", ".cache/other", one])
        fx.store.requestTrash([try fx.row(".cache"), try fx.row(one)])
        #expect(fx.store.pending?.alongside.map(\.name) == ["other"])
    }

    @Test func rowsInsideAnOldFolderAreMeasuredAgainToo() async throws {
        let fx = try await scanned([".cache/tool-1.2.3"], readContext: {
            var c = ScanContext()
            c.activeVersions = ["1.2.3"]
            return c
        })
        fx.clock.now += 3600
        fx.store.requestTrash([try fx.row(".cache")])
        await fx.store.recheck?.value
        #expect(try fx.row(".cache/tool-1.2.3").verdict == .keep)
        #expect(fx.store.pending == nil)
        #expect(fx.store.lastError == ".cache holds tool-1.2.3, which is marked Keep, so it stays.")
    }

    // MARK: Keep

    @Test func keepDuringAMoveIsRefusedAndNotClaimed() async throws {
        let fx = try await scanned([one, two])
        let store = fx.store
        let rows = [try fx.row(one), try fx.row(two)]
        store.requestTrash(rows)
        let pending = try #require(store.pending)
        let release = fx.recycler.hold()
        let move = Task { await store.confirm(pending) }
        while !store.moving { await Task.yield() }
        for row in rows { store.markKeep(row) }
        #expect(store.keptIDs.isEmpty && fx.kept.all.isEmpty)
        #expect(store.status == "Wait until this is finished. Your Keep choices were not changed.")
        release()
        await move.value
        #expect(!fx.exists(one) && !fx.exists(two))
        #expect(store.status.hasPrefix("Moved 2 items"))
        #expect(store.lastError == nil)
        #expect(!store.moving)
    }

    @Test func keepingAFolderKeepsTheRowsInsideUntilItIsUndone() async throws {
        let fx = try await scanned([".cache/uv"])
        let store = fx.store
        let before = store.items
        store.checked = Set(before.map(\.id))
        store.markKeep(try fx.row(".cache"))
        let inside = try fx.row(".cache/uv")
        #expect(inside.verdict == .keep && store.isKeptByUser(inside) && !store.canStopKeeping(inside))
        #expect(store.checked.isEmpty)

        store.undoKeep(inside)
        #expect(store.lastError == "uv is inside ~/.cache, which you chose to keep. Stop keeping that instead.")
        #expect(store.isKeptByUser(inside))
        store.undoKeep(try fx.row(".cache"))
        #expect(store.items == before)
    }

    // MARK: What happened

    @Test func partialDeleteIsReportedAndMeasuredAgain() async throws {
        let fx = try Fixture()
        for i in 0..<10 { try fx.file(one + "/\(i)/x") }
        await fx.store.scan()
        let row = try fx.row(one)
        // Folders are deleted in the order they are listed, so the last one is still there when it fails.
        let last = row.id + "/" + (try #require(try FileManager.default.contentsOfDirectory(atPath: row.id).last))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: last)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: last) }

        fx.store.requestDelete([row])
        await fx.store.confirm(try #require(fx.store.pending))
        #expect(fx.store.status == "Partly deleted: 1 of 1 item. What is left was measured again.")
        #expect(fx.store.errorTitle == "Some items were only partly deleted")
        #expect(fx.store.lastError?.hasPrefix("Could not delete the rest of com.a.One: ") == true)
        let left = try fx.row(one)
        #expect(left.features.files == 1 && row.features.files == 10)
        #expect(left.sizeMB < row.sizeMB)
    }

    @Test func alertTitlesNameTheAction() async throws {
        let fx = try await scanned([one, two])
        fx.recycler.refuse(["com.a.One"])
        try await fx.trash([try fx.row(one)])
        #expect(fx.store.errorTitle == "Some items were not moved")
        #expect(fx.store.lastError?.hasPrefix("Could not move com.a.One: ") == true)
    }

    @Test func failedPutBackIsReported() async throws {
        let fx = try await scanned([one])
        try await fx.trash([try fx.row(one)])
        try fx.file(one + "/in-the-way")
        await fx.store.putBack()
        #expect(fx.store.status == "Nothing was put back.")
        #expect(fx.store.errorTitle == "Some items were not put back")
        #expect(fx.store.lastError == "Could not put back com.a.One: something else is in its place now")
    }

    @Test func replacedItemsAreReportedAndLeaveTheList() async throws {
        let fx = try await scanned([one, two])
        /// Something else takes the item's place. The old one stays around, so that it can't get the same identity.
        let replace = { (path: String) in
            try FileManager.default.moveItem(atPath: fx.home + "/" + path, toPath: fx.root + "/\(UUID().uuidString)")
            try fx.file(path + "/new")
        }
        let first = try fx.row(one)
        try replace(one)
        fx.store.requestTrash([first, try fx.row(two)])
        #expect(fx.store.pending?.items.map(\.name) == ["com.b.Two"])
        #expect(fx.store.pending?.note
            == "com.a.One changed since the scan and was left out. Scan again to see what is there now.")
        #expect(fx.names == ["com.b.Two"])

        // While the sheet is open.
        try replace(two)
        await fx.store.confirm(try #require(fx.store.pending))
        #expect(fx.store.lastError == "Could not move com.b.Two: it changed since the scan")
        #expect(fx.names.isEmpty)
        #expect(fx.exists(one + "/new") && fx.exists(two + "/new"))
        await fx.store.scan()
        #expect(fx.names == ["com.a.One", "com.b.Two"])
    }

    @Test func aReplacedItemIsNotAcceptedByMeasuringItAgain() async throws {
        let fx = try await scanned([one])
        let row = try fx.row(one)
        try FileManager.default.moveItem(atPath: row.id, toPath: fx.root + "/old")
        try fx.file(one + "/new")
        fx.clock.now += 3600
        fx.store.requestDelete([row])
        await fx.store.recheck?.value
        #expect(fx.store.pending == nil)
        #expect(fx.names.isEmpty && fx.exists(one + "/new"))
    }

    @Test func rememberedItemsWithoutIdentityAreMeasuredBeforeDeleting() async throws {
        let fx = try await scanned([one])
        var features = try fx.row(one).features
        features.identity = nil
        fx.store.items = [Item(features: features, verdict: .safe, app: "", known: false, what: "", explanation: "")]
        fx.store.requestDelete(fx.store.items)
        await fx.store.recheck?.value
        await fx.store.confirm(try #require(fx.store.pending))
        #expect(!fx.exists(one))
        #expect(fx.store.lastError == nil)
    }

    // MARK: Running apps

    private final class Running { var names: Set<String> = [] }

    @Test func runningAppsAreReadAgainForTheSheetAndOnConfirm() async throws {
        let running = Running()
        let fx = try await scanned([one], readRunning: { running.names })
        let store = fx.store
        running.names = ["one"]
        store.requestTrash([try fx.row(one)])
        let sheet = try #require(store.pending)
        #expect(sheet.runningApps.count == 1)
        running.names = []
        store.refreshRunningApps()
        let quiet = try #require(store.pending)
        #expect(quiet.runningApps.isEmpty)

        // Opened while the sheet was: it asks again.
        running.names = ["one"]
        await store.confirm(quiet)
        #expect(fx.exists(one))
        #expect(store.pending?.runningApps.count == 1)
        // Quit, as the sheet asked: it goes on.
        running.names = []
        await store.confirm(try #require(store.pending))
        #expect(!fx.exists(one))
    }

    @Test func findsTheAppThatOwnsAnItem() {
        let xcode = Item(features: Features(path: "/x/Sample-abc", origin: "Library/Developer/Xcode/DerivedData",
                                            location: .xcode, name: "Sample-abc"),
                         verdict: .safe, app: "Xcode", known: true, what: "", explanation: "")
        #expect(RunningApps.owner(of: xcode, in: ["xcode"]) == "Xcode")
        #expect(RunningApps.owner(of: xcode, in: ["finder"]) == nil)
        #expect(RunningApps.owner(of: item("/x/DerivedData", .safe, at: .project), in: ["xcode"]) == "Xcode")
        #expect(RunningApps.owner(of: item("/x/build", .safe, at: .project), in: ["build", "xcode"]) == nil)
        #expect(RunningApps.owner(of: item("/x/com.example.Notes", .safe), in: ["comexamplenotes"]) == "com.example.Notes")
        #expect(RunningApps.names().allSatisfy { $0 == Names.normalize($0) && !$0.isEmpty })
    }

    // MARK: Ticks

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var context = ScanContext()
        var value: ScanContext {
            get { lock.withLock { context } }
            set { lock.withLock { context = newValue } }
        }
    }

    @Test func keepRowsAreNeverTickedAfterAScan() async throws {
        let fx = try await scanned([one, two])
        fx.store.markKeep(try fx.row(one))
        fx.store.checked = Set(fx.store.items.map(\.id))
        await fx.store.scan()
        #expect(fx.store.checkedItems.map(\.name) == ["com.b.Two"])
    }

    @Test func itemsWithAStricterSuggestionAreUntickedAfterAScan() async throws {
        let fx = try await scanned([one, window, gone])
        fx.store.checked = Set(fx.store.items.map(\.id))
        // What the earlier scan said, when the window state was still Safe and the app data was Check first.
        fx.store.items = fx.store.items.map { $0.name == "com.a.One" ? $0 : item($0.id, $0.verdict) }
        try #require(try fx.row(window).verdict == .safe)
        // Not readable for everyone any more, which makes a cache Check first.
        try FileManager.default.createDirectory(atPath: fx.home + "/" + one + "/locked", withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fx.home + "/" + one + "/locked") }
        await fx.store.scan()
        #expect(try fx.row(one).verdict == .review)
        #expect(Set(fx.store.checkedItems.map(\.id)) == [fx.home + "/" + window, fx.home + "/" + gone])
    }

    @Test func tickedItemsThatAreNotShownAreCounted() async throws {
        let fx = try await scanned([one, two, gone])
        let store = fx.store
        store.checked = Set(store.items.map(\.id))
        store.list.filter = .all
        #expect(store.selectionSummary == "3 selected")
        store.list.filter = .verdict(.safe)
        #expect(store.selectionSummary == "3 selected, 1 not shown")
        store.list.search = "a.one"
        #expect(store.selectionSummary == "3 selected, 2 not shown")
        #expect(Set(store.hiddenChecked.map(\.name)) == ["com.b.Two", "Gone App"])
    }

    @Test func theHighlightedRowCanBeTickedFromTheKeyboard() async throws {
        let fx = try await scanned([one])
        let store = fx.store
        #expect(store.isHighlightedChecked(byApp: false) == nil)
        store.list.selection = fx.home + "/" + one
        store.toggleHighlighted(byApp: false)
        #expect(store.checked == [fx.home + "/" + one])
        store.toggleHighlighted(byApp: false)
        #expect(store.checked.isEmpty)
        store.markKeep(try fx.row(one))
        store.list.filter = .all
        store.toggleHighlighted(byApp: false)
        #expect(store.checked.isEmpty)
    }

    // MARK: Access and rewording

    @Test func placesThatCouldNotBeReadAreNamed() async throws {
        let fx = try Fixture()
        try fx.file(one + "/x")
        try fx.file("Library/Logs/x")
        let locked = fx.home + "/Library/Logs"
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        await fx.store.scan()
        let notice = try #require(fx.store.accessNotice)
        #expect(notice.accessHelps)
        #expect(notice.text.contains("no permission to read ~/Library/Logs,"))
        #expect(notice.text.hasSuffix(AccessNotice.meaning))
    }

    @Test func privateFoldersOfMacOSAreNotCounted() async throws {
        let fx = try await scanned([one])
        let blocked = { (name: String, isApple: Bool) in
            var f = Features(path: fx.home + "/Library/Containers/" + name, origin: "library", location: .containers, name: name)
            f.readable = false
            f.needsFullDiskAccess = true
            f.isApple = isApple
            return Item(features: f, verdict: .keep, app: "", known: false, what: "", explanation: "")
        }
        #expect(fx.store.accessNotice == nil)
        fx.store.items = [blocked("com.apple.sample", true)]
        #expect(fx.store.accessNotice == nil)
        fx.store.items.append(blocked("com.example.Gone", false))
        #expect(fx.store.privateFolders == 1)
        #expect(fx.store.accessNotice?.text.hasPrefix("macOS keeps 1 folder private, so its size is unknown.") == true)
    }

    @Test func aRewordingNeedsTheExactVerdictAndItsOwnText() {
        #expect(AIRewriter.keepsVerdict("Old files of an app. Safe to remove.", .safe))
        #expect(!AIRewriter.keepsVerdict("You can remove these.", .safe))
        #expect(!AIRewriter.keepsVerdict("Safe to remove. Check before removing.", .safe))
        #expect(!AIRewriter.keepsVerdict("Safe to remove.", .review))
        #expect(!AIRewriter.keepsVerdict("Keeping it is best.", .keep))
        #expect(AIRewriter.keepsVerdict("Keep. Your projects use it.", .keep))
        let rewording = Rewording(source: "a", state: .done("b"))
        #expect(rewording.state(for: "a") == .done("b"))
        #expect(rewording.state(for: "c") == nil)
    }
}

/// The demo shows made-up things only, whatever Mac it runs on.
@MainActor
@Suite struct DemoTests {
    private func demo(_ fx: Fixture, _ create: @escaping () throws -> ScanRoots) -> Store {
        Store(demo: true, defaults: fx.defaults, createDemo: create)
    }

    @Test func aDemoThatCannotBeCreatedNeverUsesTheRealHome() async throws {
        let fx = try Fixture()
        let store = demo(fx) { throw CocoaError(.fileWriteNoPermission) }
        #expect(store.setupProblem == "Demo could not be set up")
        #expect(store.status == "Demo could not be set up")
        #expect(store.isDemo && !store.canStart && store.busy)
        // Stops here rather than going on to scan a real home folder.
        try #require(store.roots.home != ScanRoots.homePath && store.roots.projectRoots.isEmpty)
        await store.scan()
        await store.loadLastScan()
        #expect(store.items.isEmpty && store.scanDate == nil)

        try fx.file("Library/Caches/com.a.One/x")
        await fx.store.scan()
        let row = try fx.row("Library/Caches/com.a.One")
        store.requestTrash([row])
        store.requestDelete([row])
        #expect(store.pending == nil)
        await store.confirm(PendingAction(kind: .delete, items: [row]))
        #expect(fx.exists("Library/Caches/com.a.One"))
    }

    @Test func demoShowsFixedDiskFiguresAndNumbers() throws {
        let fx = try Fixture()
        let store = demo(fx) { ScanRoots(home: fx.home, projectRoots: []) }
        #expect(store.setupProblem == nil)
        #expect(store.freeSpace?.free == 212_000_000_000)
        #expect(store.freeSpace?.total == 500_000_000_000)
        #expect(store.locale.identifier == "en_US")
    }

    @Test func demoNeverShowsTheIconsOfThisMac() async throws {
        let fx = try Fixture()
        let store = demo(fx) { ScanRoots(home: fx.home, projectRoots: []) }
        // An app that every Mac has.
        let calculator = Item(features: Features(path: "/x/com.apple.calculator", origin: "library", location: .caches,
                                                 name: "com.apple.calculator"),
                              verdict: .safe, app: "Calculator", known: true, what: "", explanation: "")
        #expect(AppIcons().icon(for: calculator) != nil)
        #expect(store.icons.icon(for: calculator) == nil)
    }

    @Test func demoHasABelievableMix() async throws {
        let fx = try Fixture()
        let store = demo(fx) { try DemoHome.create(at: URL(fileURLWithPath: fx.root + "/demo"), scale: 0.001) }
        await store.scan()
        #expect(store.items(for: .safe).count >= 6)
        #expect(store.items(for: .review).count >= 4)
        #expect(store.items(for: .keep).count >= 3)
        for path in ["Projects/weather-app/dist", "Projects/recipe-box/app/build", "Library/Caches/Homebrew"] {
            #expect(store.items(for: .safe).contains { $0.id.hasSuffix(path) }, "\(path)")
        }
    }
}
