import AppKit
import Foundation
import LeftoverCore
import Observation

/// A destructive action waiting for the user to confirm it in a sheet.
struct PendingAction: Identifiable {
    enum Kind { case trash, delete }
    let kind: Kind
    let items: [Item]
    /// Why some of the selected items are left out.
    var note: String?
    /// Items marked Check first that go along because they are inside one of `items`.
    var alongside: [Item] = []
    /// Apps to quit first, as of the last look.
    var runningApps: [String] = []
    var id: String { "\(kind)-\(items.map(\.id).joined())" }
}

/// Thread-safe stop flag shared with the background scan.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// App state. Scanning, deciding and file changes live in LeftoverCore; this class only
/// connects them to the UI and keeps the confirm-first flow.
@MainActor
@Observable
final class Store {
    var items: [Item] = [] { didSet { itemsChanged() } }
    var status = "Press Scan to look for leftovers. Nothing is moved until you confirm."
    private(set) var scanning = false
    /// Files are being moved, deleted or put back.
    private(set) var working = false
    /// The part of `working` where files really move. Keep choices have to wait for it.
    private(set) var moving = false
    /// Why the app can't be used at all. Nothing can be scanned, moved or deleted then.
    let setupProblem: String?
    /// Nothing else may be moved or deleted now. Views disable their buttons.
    var busy: Bool { scanning || working || setupProblem != nil }
    /// A scan, a move, a delete or Put Back may start now.
    var canStart: Bool { !busy && pending == nil }
    var progress = 0.0
    var checked: Set<String> = []
    var lastError: String?
    /// The title over `lastError`. It names the action that went wrong.
    private(set) var errorTitle = ""
    var pending: PendingAction?
    /// What Put Back restores.
    private(set) var lastTrashed: [TrashedItem] = []
    /// Paths the user chose to keep, mirrored from `kept` so views update.
    private(set) var keptIDs: Set<String> = []
    var freeSpace: (free: Int64, total: Int64)?
    /// When the shown results were measured. Nil before the first results.
    private(set) var scanDate: Date?
    /// Places the shown scan could not look into. Not known for remembered results.
    private(set) var unreadableRoots: [UnreadableRoot] = []
    /// How many private folders could get another suggestion if Leftover could read them.
    private(set) var privateFolders = 0
    /// Show the last results again the next time the app opens. Turning it off forgets them at once.
    var remembersLastScan: Bool {
        didSet {
            guard remembersLastScan != oldValue else { return }
            defaults.set(remembersLastScan, forKey: Self.rememberKey)
            if !remembersLastScan { forgetLastScan() }
        }
    }
    /// What the list shows and what is highlighted in it.
    let list = ListState()

    /// A row that went to the Trash, with the time its facts are from.
    private struct TrashedRow {
        let item: Item
        let measured: Date
    }
    /// The rows each item of `lastTrashed` took off the list: its own and those of folders inside it.
    private var trashedRows: [Item.ID: [TrashedRow]] = [:]
    /// When rows were measured that are not from the scan at `scanDate`.
    private var measuredAt: [Item.ID: Date] = [:]
    /// The running check of old results, for tests to wait for.
    private(set) var recheck: Task<Void, Never>?
    /// The latest write to the saved scan. Each one waits for the one before it.
    private(set) var saving: Task<Void, Never>?
    private var triedLastScan = false
    private var stopFlag: StopFlag?
    private let explainer: Result<Explainer, Error>
    /// Where to scan. In demo mode, a made-up home folder (see `DemoHome`).
    let roots: ScanRoots
    /// Demo mode uses a fixed context instead of reading this Mac.
    private let fixedContext: ScanContext?
    let isDemo: Bool
    /// For numbers, percentages and times. The demo looks the same on every Mac.
    let locale: Locale
    let icons: AppIcons
    /// Knows what the shown results mark Keep; see `itemsChanged`.
    private var cleaner: Cleaner
    /// The rows marked Check first. A folder that holds one can't skip the Trash.
    private var checkFirst = ProtectedPaths()
    private let kept: KeptPaths
    private let log: DecisionLog?
    /// Where the last scan is remembered. Nil never remembers it.
    private let scanStore: ScanStore?
    private let defaults: UserDefaults
    private static let rememberKey = "rememberLastScan"
    private let now: () -> Date
    /// Reads the live system for checking old results again.
    private let readContext: @Sendable () -> ScanContext
    /// Reads which apps run now.
    private let readRunning: () -> Set<String>
    /// The latest reading and when it began. Reading takes seconds, so checks share it while it is fresh.
    private var recentContext: (context: ScanContext, date: Date)?
    /// Results older than this are measured again before anything is moved or deleted.
    private let freshFor: TimeInterval

    /// - Parameters:
    ///   - context: What to compare with instead of reading this Mac; nil reads it on each scan.
    ///   - scanStore: Where to remember the last scan; nil doesn't.
    ///   - readContext: How to read the live system for checking old results; nil reads this Mac, or uses `context`.
    ///   - readRunning: How to see which apps run now; nil looks at this Mac, or uses `context`.
    ///   - setupProblem: Why nothing can be scanned or moved; nil when all is well.
    ///   - now: The clock. Tests pass their own.
    init(roots: ScanRoots, context: ScanContext?, cleaner: Cleaner, kept: KeptPaths, log: DecisionLog?, isDemo: Bool,
         scanStore: ScanStore? = nil, defaults: UserDefaults = .standard,
         readContext: (@Sendable () -> ScanContext)? = nil, readRunning: (() -> Set<String>)? = nil,
         setupProblem: String? = nil,
         now: @escaping () -> Date = { Date() }, freshFor: TimeInterval = 600) {
        self.roots = roots
        fixedContext = context
        explainer = Result { try Explainer.bundled(home: roots.home) }
        self.readRunning = readRunning ?? { context?.runningNames ?? RunningApps.names() }
        self.setupProblem = setupProblem
        self.readContext = readContext ?? { context ?? LeftoverScanner(roots: roots).readContext() }
        self.cleaner = cleaner
        self.kept = kept
        self.log = log
        self.isDemo = isDemo
        locale = isDemo ? Locale(identifier: "en_US") : .current
        icons = isDemo ? .placeholders : AppIcons()
        self.scanStore = isDemo ? nil : scanStore
        self.defaults = defaults
        self.now = now
        self.freshFor = freshFor
        remembersLastScan = defaults.object(forKey: Self.rememberKey) as? Bool ?? true
        keptIDs = kept.all
        refreshFreeSpace()
    }

    /// `--demo` on the command line scans a made-up home folder: for screenshots and trying the app safely.
    /// When that can't be created, the app only says so: it never falls back to the real home folder.
    convenience init(demo: Bool = CommandLine.arguments.contains("--demo"), defaults: UserDefaults = .standard,
                     createDemo: () throws -> ScanRoots = { try DemoHome.create() }) {
        guard demo else {
            let kept = KeptPaths()
            self.init(roots: .standard, context: nil, cleaner: Cleaner(kept: kept), kept: kept,
                      log: .standard, isDemo: false, scanStore: .standard)
            return
        }
        let created = try? createDemo()
        // Nothing can exist below this path, so nothing there can be scanned or moved.
        let roots = created ?? ScanRoots(home: "/dev/null/demo", projectRoots: [])
        let kept = KeptPaths(defaults: defaults, key: "demoKeptPaths")
        kept.removeAll()
        self.init(roots: roots, context: DemoHome.context, cleaner: Cleaner(allowedRoot: roots.home, log: nil, kept: kept),
                  kept: kept, log: nil, isDemo: true, defaults: defaults,
                  setupProblem: created == nil ? "Demo could not be set up" : nil)
        status = setupProblem ?? "Demo mode: scanning a made-up home folder. Your own files are not touched."
    }

    /// The path with the home folder shown as `~`.
    func displayPath(_ item: Item) -> String { shortened(item.features.path) }

    private func shortened(_ p: String) -> String {
        p == roots.home || p.hasPrefix(roots.home + "/") ? "~" + p.dropFirst(roots.home.count) : p
    }

    func displayLocation(_ item: Item) -> String { item.displayLocation(projectRoots: roots.projectRoots) }

    /// The line under the item's title.
    func detail(_ item: Item) -> String { item.detail(projectRoots: roots.projectRoots) }

    // MARK: Queries

    func items(for verdict: Verdict?) -> [Item] {
        guard let verdict else { return items }
        return items.filter { $0.verdict == verdict }
    }

    /// The space the list takes. A folder's size includes what is inside it, so nested items count once.
    func totalMB(_ list: [Item]) -> Double { Item.topLevel(list).reduce(0) { $0 + $1.sizeMB } }

    var checkedItems: [Item] { items.filter { checked.contains($0.id) } }

    /// Only items marked Safe to remove can skip the Trash.
    func canDeleteImmediately(_ list: [Item]) -> Bool {
        !list.isEmpty && list.allSatisfy { cleaner.mayDelete($0) && checkFirst.first(in: $0.id) == nil }
    }

    /// The choice that keeps an item: its own path, or a folder around it that the user chose to keep.
    func keptChoice(for item: Item) -> String? {
        keptIDs.isEmpty ? nil : kept.covering(item.id)
    }

    func isKeptByUser(_ item: Item) -> Bool { keptChoice(for: item) != nil }

    /// The user chose this very item, so the choice can be undone here.
    func canStopKeeping(_ item: Item) -> Bool { keptIDs.contains(item.id) }

    /// What the scan missed, for the notice above the list.
    var accessNotice: AccessNotice? {
        AccessNotice(privateFolders: privateFolders, unreadable: unreadableRoots, shorten: shortened)
    }

    /// Everything that is worked out from the rows. The cleaner must always know what is marked Keep now.
    private func itemsChanged() {
        cleaner.protected = ProtectedPaths(keptIn: items)
        checkFirst = ProtectedPaths(items.filter { $0.verdict == .review }.map(\.id))
        privateFolders = items.filter(accessCouldHelp).count
    }

    /// Being able to read the folder could change its suggestion. Many are Keep either way, such as those of macOS.
    private func accessCouldHelp(_ item: Item) -> Bool {
        guard item.features.needsFullDiskAccess == true, kept.covering(item.id) == nil,
              case .success(let explainer) = explainer else { return false }
        var opened = item.features
        opened.readable = true
        opened.partlyUnreadable = nil
        opened.needsFullDiskAccess = nil
        opened.sizeMB = max(opened.sizeMB, 1)
        return explainer.item(for: opened).verdict != item.verdict
    }

    func refreshFreeSpace() {
        if isDemo { freeSpace = DemoHome.disk; return }
        let url = FileManager.default.homeDirectoryForCurrentUser
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity {
            freeSpace = (free, Int64(total))
        }
    }

    // MARK: Scan

    func scan() async {
        guard canStart else { return }
        let explainer: Explainer
        switch self.explainer {
        case .success(let e): explainer = e
        case .failure(let error): status = "Can't scan: \(error)"; return
        }
        scanning = true
        progress = 0
        status = "Scanning…"
        let flag = StopFlag()
        stopFlag = flag
        // The start, because that is how old the first facts are.
        let started = now()
        let roots = self.roots
        let context = fixedContext
        let store = self // @MainActor class, so safe to hand to the background task

        let (found, result) = await Task.detached(priority: .userInitiated) {
            let found = LeftoverScanner(roots: roots).scanAll(
                context: context,
                progress: { p in
                    Task { @MainActor in store.show(p) }
                },
                shouldStop: { flag.isSet })
            return (found, found.features.map(explainer.item(for:)))
        }.value

        let stopped = flag.isSet
        stopFlag = nil
        scanning = false
        progress = 1
        refreshFreeSpace()
        icons.clear()
        if stopped && !items.isEmpty {
            status = "Scan stopped. Still showing the previous results."
            return
        }
        let ticked = Dictionary(checkedItems.map { ($0.id, $0.verdict) }, uniquingKeysWith: { a, _ in a })
        show(result, from: started)
        unreadableRoots = found.unreadableRoots
        if !stopped { remember(SavedScan(date: started, features: found.features)) }
        // The user ticked what the earlier suggestion said, so a stricter one needs a new decision.
        checked = Set(items.filter { row in
            row.verdict != .keep && ticked[row.id].map { !row.verdict.isStricter(than: $0) } == true
        }.map(\.id))
        status = (isDemo ? "Demo: " : "") + (stopped ? "Scan stopped early. " : "")
            + "\(Format.plural(items.count, "item")) scanned."
    }

    /// Fills the list. The user's choices are applied here rather than in the background, so recent ones count too.
    private func show(_ result: [Item], from date: Date) {
        items = kept.apply(to: result).sorted { $0.sizeMB > $1.sizeMB }
        scanDate = date
        measuredAt = [:]
    }

    /// Shows what the last scan found, once, unless there is something newer to show.
    func loadLastScan() async {
        guard !triedLastScan else { return }
        triedLastScan = true
        guard let scanStore, case .success(let explainer) = explainer, mayShowLastScan else { return }
        let last = await Task.detached(priority: .userInitiated) {
            scanStore.load().map { scan in (scan.date, scan.features.map(explainer.item(for:))) }
        }.value
        guard let (date, result) = last, !result.isEmpty, mayShowLastScan else { return }
        show(result, from: date)
        status = "Showing the results of your last scan."
    }

    private var mayShowLastScan: Bool { remembersLastScan && items.isEmpty && scanDate == nil && canStart }

    /// Saves in the background. Failing to is no reason to bother the user.
    private func remember(_ scan: SavedScan) {
        guard remembersLastScan, let scanStore else { return }
        let earlier = saving
        saving = Task.detached(priority: .utility) {
            await earlier?.value
            try? scanStore.save(scan)
        }
    }

    private func forgetLastScan() {
        guard let scanStore else { return }
        scanStore.remove()
        // A save that is still running would bring the file back.
        let earlier = saving
        saving = Task.detached(priority: .utility) {
            await earlier?.value
            scanStore.remove()
        }
    }

    private func show(_ p: LeftoverScanner.Progress) {
        guard scanning else { return }
        switch p {
        case .status(let s): status = s
        case .measured(let done, let total):
            guard done % 25 == 0 || done == total else { return }
            progress = Double(done) / Double(total)
            status = "Scanning \(done) of \(total)…"
        }
    }

    func stopScan() { stopFlag?.set() }

    /// Selects everything that is safe to remove and may be moved, and nothing else.
    func selectSafe() {
        checked = Set(items.filter { $0.verdict == .safe && cleaner.mayTrash($0) }.map(\.id))
    }

    // MARK: Actions. Views call request…; the sheet calls confirm.

    func requestTrash(_ list: [Item]) { request(.trash, list) }

    func requestDelete(_ list: [Item]) { request(.delete, list) }

    /// Opens the confirmation sheet. Results that are not fresh are measured again first, and only what is still
    /// allowed by the new facts gets into the sheet.
    private func request(_ kind: PendingAction.Kind, _ list: [Item]) {
        guard canStart else { return }
        // Asked for with an earlier suggestion than the list shows now. The full check sorts these out.
        let rows = Dictionary(items.map { ($0.id, $0.verdict) }, uniquingKeysWith: { a, _ in a })
        let current = list.filter { seen in rows[seen.id].map { !$0.isStricter(than: seen.verdict) } ?? true }
        let hasOutdated = current.count < list.count
        if kind == .delete, !canDeleteImmediately(current), !(hasOutdated && current.isEmpty) {
            fail(kind.failedTitle, leftOutNote(for: current, kind) ?? "Items marked Keep stay where they are.")
            return
        }
        let wanted = list.filter { $0.verdict != .keep }
        if !hasOutdated, withRowsInside(wanted).allSatisfy(isFresh) {
            present(prepared(kind, wanted))
            return
        }
        working = true
        recheck = Task {
            present(await checkedAgain(PendingAction(kind: kind, items: wanted)))
            working = false
        }
    }

    /// Asks the user to confirm, or says why there is nothing to confirm.
    private func present(_ action: PendingAction) {
        if action.items.isEmpty {
            fail(action.kind.failedTitle, action.note ?? "Items marked Keep stay where they are.")
        } else {
            pending = action
        }
    }

    private func fail(_ title: String, _ message: String) {
        errorTitle = title
        lastError = message
    }

    /// The action with what may be moved or deleted now, and what the user has to know about it.
    private func prepared(_ kind: PendingAction.Kind, _ list: [Item], notes: [String] = []) -> PendingAction {
        var notes = notes
        let replaced = list.filter(isReplaced)
        if !replaced.isEmpty {
            // What is inside such a folder is not what was scanned either.
            let dropped = Set(removeRows(of: replaced).values.joined().map(\.item.id) + replaced.map(\.id))
            notes.append("\(Self.names(replaced)) changed since the scan and \(replaced.count == 1 ? "was" : "were") left out. "
                + "Scan again to see what is there now.")
            return prepared(kind, list.filter { !dropped.contains($0.id) }, notes: notes)
        }
        if let note = leftOutNote(for: list, kind) { notes.append(note) }
        var action = PendingAction(kind: kind, items: Item.topLevel(list.filter { refusal(of: $0, kind) == nil }))
        action.note = notes.isEmpty ? nil : notes.joined(separator: " ")
        return withCurrentFacts(action)
    }

    /// Looks again at what goes along with the action's items and which apps use them. Quick.
    private func withCurrentFacts(_ action: PendingAction) -> PendingAction {
        var action = action
        action.alongside = rowsInside(action.items).filter { $0.verdict == .review }
        let running = readRunning()
        action.runningApps = Set(withRowsInside(action.items).compactMap { RunningApps.owner(of: $0, in: running) }).sorted()
        return action
    }

    /// Updates the running apps in the open sheet, for when the user went to quit one.
    func refreshRunningApps() {
        guard let action = pending, !busy else { return }
        let running = withCurrentFacts(action).runningApps
        if running != action.runningApps { pending?.runningApps = running }
    }

    /// Something else is at the item's path now, or nothing.
    private func isReplaced(_ item: Item) -> Bool {
        item.features.identity.map { FileIdentity(of: item.id) != $0 } ?? false
    }

    /// The rows inside these items. They move together with them.
    private func rowsInside(_ outer: [Item]) -> [Item] {
        let paths = Set(outer.map(\.id))
        guard !paths.isEmpty else { return [] }
        return items.filter { Self.path(around: ($0.id as NSString).deletingLastPathComponent, in: paths) != nil }
    }

    private func withRowsInside(_ list: [Item]) -> [Item] {
        let ids = Set(list.map(\.id))
        return list + rowsInside(list).filter { !ids.contains($0.id) }
    }

    /// The path itself or the nearest folder around it that is in `paths`.
    private static func path(around path: String, in paths: Set<String>) -> String? {
        var path = path
        while path.count > 1 {
            if paths.contains(path) { return path }
            path = (path as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// The facts about the item are recent enough to act on. A time in the future means the clock was changed.
    /// Without knowing which folder was measured they are not: the cleaner could not tell if it is still that one.
    private func isFresh(_ item: Item) -> Bool {
        item.features.identity != nil && (measuredAt[item.id] ?? scanDate).map(isRecent) ?? false
    }

    private func isRecent(_ date: Date) -> Bool {
        let age = now().timeIntervalSince(date)
        return age >= 0 && age <= freshFor
    }

    /// Measures the action's items that are not fresh again, and the rows inside them, and updates their rows. Returns
    /// the action with what may still be moved or deleted. Left out is whatever is gone, was replaced or got a stricter
    /// suggestion than the user saw, and every folder around that, because it would take it along.
    private func checkedAgain(_ action: PendingAction) async -> PendingAction {
        let earlierStatus = status
        let checking = "Checking the selected items again…"
        status = checking
        await measureAgain(withRowsInside(action.items).filter { !isFresh($0) })

        let rows = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var same: [Item] = []
        var stricter: [Item] = []
        for seen in action.items {
            guard let row = rows[seen.id] else { continue }
            if row.verdict.isStricter(than: seen.verdict) { stricter.append(row) } else { same.append(row) }
        }
        checked.subtract(stricter.map(\.id))
        let still = same.filter { row in !stricter.contains { $0.id.hasPrefix(row.id + "/") } }

        let changed = action.items.count - same.count
        var notes: [String] = []
        if changed > 0 {
            notes.append("\(Format.plural(changed, "item")) changed since the last scan and "
                + (changed == 1 ? "was" : "were") + " left out"
                + (still.count < same.count ? ", with the folders around \(changed == 1 ? "it" : "them")." : "."))
        }
        if status == checking { status = earlierStatus }
        return prepared(action.kind, still, notes: notes)
    }

    /// Measures these rows again and updates the list. Rows that are gone, or whose path now leads to something else,
    /// leave it until the next scan.
    private func measureAgain(_ old: [Item]) async {
        guard !old.isEmpty, case .success(let explainer) = explainer else { return }
        // Facts are only as recent as the reading they were compared with.
        let recent = recentContext.flatMap { isRecent($0.date) ? $0 : nil }
        let started = recent?.date ?? now()
        let scanner = LeftoverScanner(roots: roots)
        let readContext = self.readContext
        let (context, measured) = await Task.detached(priority: .userInitiated) {
            let context = recent?.context ?? readContext()
            return (context, scanner.measure(old.map(\.features), context: context).map(explainer.item(for:)))
        }.value
        recentContext = (context, started)

        var fresh = Dictionary(kept.apply(to: measured).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for item in old {
            if let seen = item.features.identity, fresh[item.id]?.features.identity != seen { fresh[item.id] = nil }
        }
        removeRows(of: old.filter { fresh[$0.id] == nil })
        items = items.map { fresh[$0.id] ?? $0 }.sorted { $0.sizeMB > $1.sizeMB }
        for id in fresh.keys { measuredAt[id] = started }
    }

    /// Why the item stays, or nil when the action may take it.
    private func refusal(of item: Item, _ kind: PendingAction.Kind) -> String? {
        let refusal = kind == .trash ? cleaner.trashRefusal(item) : cleaner.deleteRefusal(item)
        if let refusal { return refusal.description }
        guard kind == .delete, let inside = checkFirst.first(in: item.id) else { return nil }
        return "it holds \((inside as NSString).lastPathComponent), which is marked Check first and can't skip the Trash"
    }

    /// Says which of the items stay and why, such as a folder that holds something marked Keep.
    private func leftOutNote(for list: [Item], _ kind: PendingAction.Kind) -> String? {
        let reasons = list.filter { $0.verdict != .keep }.compactMap { item in
            refusal(of: item, kind).map { why in
                why.hasPrefix("it ") ? "\(item.name) \(why.dropFirst(3)), so it stays." : "\(item.name) stays: \(why)."
            }
        }
        guard !reasons.isEmpty else { return nil }
        return reasons.prefix(4).joined(separator: " ") + (reasons.count > 4 ? " \(reasons.count - 4) more stay too." : "")
    }

    private static func names(_ list: [Item]) -> String {
        list.prefix(5).map(\.name).joined(separator: ", ") + (list.count > 5 ? " and \(list.count - 5) more" : "")
    }

    func confirm(_ asked: PendingAction) async {
        guard !busy else { return }
        pending = nil
        working = true
        defer { working = false }
        let action = withRowsInside(asked.items).allSatisfy(isFresh) ? withCurrentFacts(asked) : await checkedAgain(asked)
        // The sheet was open for a while. Anything other than what it showed has to be confirmed again.
        // An app that was quit meanwhile is what the sheet asked for.
        let shown = { (a: PendingAction) in (a.items + a.alongside).map { [$0.id, $0.verdict.rawValue] } }
        guard shown(action) == shown(asked), Set(action.runningApps).isSubset(of: asked.runningApps) else {
            present(action)
            return
        }
        moving = true
        defer { moving = false }
        switch action.kind {
        case .trash:
            status = "Moving to the Trash…"
            let r = await cleaner.moveToTrash(action.items)
            let removed = removeRows(of: r.done.map(\.item))
            // When nothing moved, an earlier batch can still be put back.
            if !r.done.isEmpty {
                lastTrashed = r.done
                trashedRows = removed
            }
            report(r.failed, title: action.kind.failedTitle, verb: "move")
            status = r.done.isEmpty ? "Nothing was moved."
                : "Moved \(Format.plural(r.done.count, "item")) (\(Format.size(totalMB(r.done.map(\.item))))) "
                + "to the Trash. Empty the Trash to free the space."
        case .delete:
            status = "Deleting…"
            let cleaner = self.cleaner
            let r = await Task.detached(priority: .userInitiated) { cleaner.deletePermanently(action.items) }.value
            removeRows(of: r.done)
            let freed = Format.size(totalMB(r.done))
            if r.partlyDeleted.isEmpty {
                report(r.failed, title: action.kind.failedTitle, verb: "delete")
                status = r.done.isEmpty ? "Nothing was deleted."
                    : "Deleted \(Format.plural(r.done.count, "item")) and freed \(freed)."
            } else {
                await measureAgain(withRowsInside(r.partlyDeleted.map(\.item)))
                report(r.partlyDeleted.map { ("the rest of " + $0.item.name, $0.reason) } + r.failed,
                       title: "Some items were only partly deleted", verb: "delete")
                status = "Partly deleted: \(r.partlyDeleted.count) of \(Format.plural(action.items.count, "item")). "
                    + (r.done.isEmpty ? "" : "\(r.done.count) deleted completely (\(freed)). ")
                    + "What is left was measured again."
            }
        }
        // The cleaner refused these. The list must not offer what is no longer there.
        removeRows(of: action.items.filter(isReplaced))
        refreshFreeSpace()
    }

    /// Puts the last batch back from the Trash. What can't be put back stays available for another try.
    func putBack() async {
        guard canStart, !lastTrashed.isEmpty else { return }
        working = true
        moving = true
        defer { working = false; moving = false }
        status = "Putting back…"
        let cleaner = self.cleaner
        let batch = lastTrashed
        let r = await Task.detached(priority: .userInitiated) { cleaner.putBack(batch) }.value

        let restored = Set(r.done.map(\.id))
        // A scan since then may have listed some of these again. Those rows describe something that is gone:
        // an item can only be put back when nothing is in its place.
        let back = r.done.flatMap { trashedRows[$0.id] ?? [TrashedRow(item: $0, measured: .distantPast)] }
        let rows = kept.apply(to: back.map(\.item))
        let rowIDs = Set(rows.map(\.id))
        // They still have the facts from before they were moved.
        for row in back { measuredAt[row.item.id] = row.measured }
        items = (items.filter { !rowIDs.contains($0.id) } + rows).sorted { $0.sizeMB > $1.sizeMB }
        lastTrashed = batch.filter { t in
            // Reads the entry itself, so a link whose target is gone still counts.
            !restored.contains(t.item.id) && (try? FileManager.default.attributesOfItem(atPath: t.inTrash.path)) != nil
        }
        let left = Set(lastTrashed.map(\.item.id))
        trashedRows = trashedRows.filter { left.contains($0.key) }
        report(r.failed, title: "Some items were not put back", verb: "put back")
        refreshFreeSpace()
        status = r.done.isEmpty ? "Nothing was put back." : "Put back \(Format.plural(r.done.count, "item"))."
    }

    /// Marks an item, and with it everything inside, Keep for this and future scans.
    func markKeep(_ item: Item) {
        guard mayChangeKeep() else { return }
        log?.record(item, action: .keep)
        kept.add(item.id)
        keptIDs = kept.all
        items = items.map { Self.path(around: $0.id, in: [item.id]) == nil ? $0 : $0.keptByUser() }
        checked.subtract(items.filter { $0.verdict == .keep }.map(\.id))
        status = "\(item.name) moved to Keep. It won't be suggested again."
    }

    func undoKeep(_ item: Item) {
        guard mayChangeKeep() else { return }
        guard canStopKeeping(item) else {
            if let folder = keptChoice(for: item) {
                fail("Still kept", "\(item.name) is inside \(shortened(folder)), which you chose to keep. Stop keeping that instead.")
            }
            return
        }
        kept.remove(item.id)
        keptIDs = kept.all
        items = items.map { row in
            Self.path(around: row.id, in: [item.id]) == nil ? row : kept.apply(to: [original(row)])[0]
        }
        status = keptChoice(for: item).map { "\(item.name) is still kept, because it is inside \(shortened($0))." }
            ?? "\(item.name) is back to its original suggestion."
    }

    /// Forgets every Keep choice and gives those items their original suggestion back.
    func forgetKept() {
        guard mayChangeKeep() else { return }
        let forgotten = keptIDs
        kept.removeAll()
        keptIDs = []
        items = items.map { Self.path(around: $0.id, in: forgotten) == nil ? $0 : original($0) }
        status = "Your Keep choices were forgotten."
    }

    /// While files move, a choice could come too late for its item, so it is not taken at all.
    private func mayChangeKeep() -> Bool {
        if moving { status = "Wait until this is finished. Your Keep choices were not changed." }
        return !moving
    }

    /// The suggestion and explanation the item had before the user chose to keep it.
    private func original(_ item: Item) -> Item {
        guard case .success(let explainer) = explainer else { return item }
        return explainer.item(for: item.features)
    }

    /// The saved choices, once there are any.
    var savedChoices: URL? {
        guard let url = log?.url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.features.path)])
    }

    /// Shows the Trash in Finder. Only the user empties it.
    func openTrash() {
        NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
    }

    /// Takes moved or deleted items off the list, with every row inside them. Returns the rows removed for each item.
    @discardableResult
    private func removeRows(of done: [Item]) -> [Item.ID: [TrashedRow]] {
        guard !done.isEmpty else { return [:] }
        let ids = Set(done.map(\.id))
        var removed: [Item.ID: [TrashedRow]] = [:]
        items.removeAll { row in
            guard let path = Self.path(around: row.id, in: ids) else { return false }
            removed[path, default: []].append(
                TrashedRow(item: row, measured: measuredAt[row.id] ?? scanDate ?? .distantPast))
            return true
        }
        checked.subtract(removed.values.joined().map(\.item.id))
        return removed
    }

    private func report(_ failed: [(name: String, reason: String)], title: String, verb: String) {
        guard !failed.isEmpty else { return }
        fail(title, failed.prefix(5).map { "Could not \(verb) \($0.name): \($0.reason)" }.joined(separator: "\n")
            + (failed.count > 5 ? "\nand \(failed.count - 5) more." : ""))
    }
}

private extension PendingAction.Kind {
    var failedTitle: String { self == .trash ? "Some items were not moved" : "Some items were not deleted" }
}
