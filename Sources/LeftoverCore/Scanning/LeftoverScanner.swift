import Foundation

/// What one scan found.
public struct ScanResult: Sendable {
    public var features: [Features]
    /// Places that could not be looked into. Not empty means the result is incomplete.
    public var unreadableRoots: [UnreadableRoot]
}

/// Scans the Mac and returns one `Features` per candidate. Read-only: it never moves or deletes anything.
public struct LeftoverScanner: Sendable {
    public var roots: ScanRoots

    /// Finds `git`, asked once per scan and only when there are projects.
    var findGit: @Sendable () -> String? = { DeveloperTools.git() }

    public init(roots: ScanRoots = .standard) {
        self.roots = roots
    }

    /// Progress reported while scanning.
    public enum Progress: Sendable {
        case status(String)
        case measured(done: Int, total: Int)
    }

    /// Only the measured items. `scanAll` also says what could not be looked into.
    public func scan(context: ScanContext? = nil,
                     progress: @escaping @Sendable (Progress) -> Void = { _ in },
                     shouldStop: @escaping @Sendable () -> Bool = { false }) -> [Features] {
        scanAll(context: context, progress: progress, shouldStop: shouldStop).features
    }

    /// - Parameters:
    ///   - context: Pass one to skip reading the live system (tests); nil reads it.
    ///   - progress: May be called from several threads, but never from two at once.
    ///   - shouldStop: Checked while listing and before each item, from several threads; return true to stop early with what was
    ///     measured so far.
    public func scanAll(context: ScanContext? = nil,
                        progress: @escaping @Sendable (Progress) -> Void = { _ in },
                        shouldStop: @escaping @Sendable () -> Bool = { false }) -> ScanResult {
        var ctx = context ?? ScanContextLoader.load(roots: roots, shouldStop: shouldStop) { progress(.status($0)) }
        // Judging by half a list of apps would make installed ones look like leftovers.
        if shouldStop() { return ScanResult(features: [], unreadableRoots: []) }
        progress(.status("Listing folders…"))
        let found = CandidateFinder.search(roots, shouldStop: shouldStop)
        if found.unreadable.contains(where: \.isProject) { ctx.projectListIncomplete = true }
        return ScanResult(features: measure(found.candidates, context: ctx, progress: progress, shouldStop: shouldStop),
                          unreadableRoots: found.unreadable)
    }

    /// Reads the live system: installed and running apps, tools, and versions that projects use. Takes seconds.
    /// - Parameter shouldStop: Return true to stop early. The context is then incomplete and must not be used.
    public func readContext(shouldStop: @escaping @Sendable () -> Bool = { false }) -> ScanContext {
        ScanContextLoader.load(roots: roots, shouldStop: shouldStop) { _ in }
    }

    /// Measures exactly these items again. Without a context it reads the live system afresh too, so nothing in the
    /// result is old except where each item is. Items that no longer exist are left out.
    /// - Parameters:
    ///   - context: Pass one to skip reading the live system (tests, the demo); nil reads it.
    ///   - shouldStop: Return true to stop early. Items not measured by then are left out too.
    public func measure(_ items: [Features], context: ScanContext? = nil,
                        shouldStop: @escaping @Sendable () -> Bool = { false }) -> [Features] {
        let ctx = context ?? readContext(shouldStop: shouldStop)
        let candidates = items.filter { ScanStore.exists($0.path) }.map {
            Candidate(path: $0.path, location: $0.location, name: $0.name, origin: $0.origin)
        }
        // Checked again afterwards: something may have gone while it was measured.
        return measure(candidates, context: ctx, shouldStop: shouldStop).filter { ScanStore.exists($0.path) }
    }

    private func measure(_ candidates: [Candidate], context: ScanContext,
                         progress: @escaping @Sendable (Progress) -> Void = { _ in },
                         shouldStop: @escaping @Sendable () -> Bool) -> [Features] {
        let hasProjects = candidates.contains { $0.location == .project }
        let extractor = FeatureExtractor(context: context, home: roots.home, git: hasProjects ? findGit() : nil)
        let results = Results(count: candidates.count)
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            if shouldStop() { return }
            results.set(i, extractor.features(for: candidates[i])) { done in
                progress(.measured(done: done, total: candidates.count))
            }
        }
        return results.measured
    }

    /// Collects results from several threads, in candidate order.
    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var slots: [Features?]
        private var done = 0

        init(count: Int) { slots = Array(repeating: nil, count: count) }

        /// `report` runs inside the lock, so the count it gets only goes up.
        func set(_ i: Int, _ f: Features, report: (Int) -> Void) {
            lock.lock()
            defer { lock.unlock() }
            slots[i] = f
            done += 1
            report(done)
        }

        var measured: [Features] {
            lock.lock()
            defer { lock.unlock() }
            return slots.compactMap { $0 }
        }
    }
}
