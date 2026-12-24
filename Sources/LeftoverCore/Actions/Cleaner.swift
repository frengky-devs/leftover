import AppKit
import Foundation

/// One item moved to the Trash, remembered so it can be put back.
public struct TrashedItem: Sendable {
    public let item: Item
    public let original: URL
    public let inTrash: URL
}

/// The only code that moves or deletes files. Every method re-checks the safety rules,
/// whatever the caller already checked:
/// - nothing outside `allowedRoot` (the home folder) is touched, also when a link leads out of it;
/// - the big folders, such as Documents and Library/Caches, are never touched themselves;
/// - nothing marked Keep is touched, nor a folder that holds something marked Keep, nor anything inside a folder
///   the user chose to keep;
/// - what is there now must be what was scanned;
/// - only items marked Safe to remove can skip the Trash.
///
/// Every item is checked again just before it is touched, so a Keep made meanwhile counts.
public struct Cleaner: Sendable {
    public var allowedRoot: String
    public var log: DecisionLog?
    /// The user's Keep choices.
    public var kept: KeptPaths?
    /// What the current scan marked Keep. Set it whenever the results change: without it, folders that hold
    /// something kept by rule can't be recognised.
    public var protected: ProtectedPaths
    /// Moves one file or folder to the Trash and returns where it went. Tests pass a fake one.
    public var recycle: @Sendable (URL) async throws -> URL?

    public init(allowedRoot: String = ScanRoots.homePath, log: DecisionLog? = .standard,
                kept: KeptPaths? = nil, protected: ProtectedPaths = ProtectedPaths(),
                recycle: @escaping @Sendable (URL) async throws -> URL? = Cleaner.moveToSystemTrash) {
        self.allowedRoot = allowedRoot
        self.log = log
        self.kept = kept
        self.protected = protected
        self.recycle = recycle
    }

    /// The real Trash. The result has one entry. Its key may differ from `url` by a trailing "/",
    /// so it is not looked up.
    @Sendable public static func moveToSystemTrash(_ url: URL) async throws -> URL? {
        try await NSWorkspace.shared.recycle([url]).values.first
    }

    public struct Result<Done>: Sendable where Done: Sendable {
        public var done: [Done] = []
        /// Nothing happened to these.
        public var failed: [(name: String, reason: String)] = []
        /// Deleting these stopped part way: some of the contents are gone, the rest is still there.
        public var partlyDeleted: [(item: Item, reason: String)] = []
    }

    // MARK: Checks

    /// Why an item may not be moved or deleted. `description` can be shown to the user.
    public enum Refusal: Equatable, Sendable, CustomStringConvertible {
        case markedKeep
        case notSafe
        case gone
        case outsideRoot
        case topLevelFolder
        /// The user chose to keep something inside it, or the item itself.
        case holdsKept(String)
        /// The user chose to keep a folder around it.
        case insideKept(String)
        /// The scan marked something inside it Keep, or the item itself.
        case holdsProtected(String)
        case changed
        /// The scan did not record which folder it saw.
        case neverIdentified

        public var description: String {
            let name = { (path: String) in (path as NSString).lastPathComponent }
            return switch self {
            case .markedKeep: "it is marked Keep"
            case .notSafe: "only Safe to remove items can be deleted"
            case .gone: "it is no longer there"
            case .outsideRoot: "it is outside your home folder"
            case .topLevelFolder: "it is one of the main folders of your home folder"
            case .holdsKept(let path): "it holds \(name(path)), which you chose to keep"
            case .insideKept(let path): "it is inside \(name(path)), which you chose to keep"
            case .holdsProtected(let path): "it holds \(name(path)), which is marked Keep"
            case .changed: "it changed since the scan"
            case .neverIdentified: "scan again before deleting it"
            }
        }
    }

    public func mayTrash(_ item: Item) -> Bool { trashRefusal(item) == nil }

    public func mayDelete(_ item: Item) -> Bool { deleteRefusal(item) == nil }

    /// Why the item can't go to the Trash; nil when it can. Whether it changed since the scan is only checked
    /// when it is moved.
    public func trashRefusal(_ item: Item) -> Refusal? {
        if item.verdict == .keep { return .markedKeep }
        let path = item.features.path
        guard let real = RealPath.ofEntry(path) else { return .gone }
        guard let relative = relativePath(real) else { return .outsideRoot }
        if Self.isTopLevelFolder(relative) { return .topLevelFolder }
        if let inside = keptInside(item) { return .holdsKept(inside) }
        if let folder = kept?.covering(path) ?? kept?.covering(real) { return .insideKept(folder) }
        if let inside = protected.first(in: path) ?? protected.first(in: real) { return .holdsProtected(inside) }
        return nil
    }

    /// Why the item can't be deleted without the Trash; nil when it can.
    public func deleteRefusal(_ item: Item) -> Refusal? {
        item.verdict == .review ? .notSafe : trashRefusal(item)
    }

    /// Something the user chose to keep that would go along with the item: a path inside it, or the item itself.
    public func keptInside(_ item: Item) -> String? {
        guard let all = kept?.all, !all.isEmpty else { return nil }
        let paths = [item.features.path, RealPath.ofEntry(item.features.path)].compactMap { $0 }
        return all.sorted().first { k in paths.contains { k == $0 || k.hasPrefix($0 + "/") } }
    }

    func isInsideRoot(_ path: String) -> Bool { RealPath.ofEntry(path).flatMap(relativePath) != nil }

    /// The path below the root, of a path whose links are resolved. Nil for the root itself and anything outside.
    private func relativePath(_ real: String) -> String? {
        guard let root = RealPath.of(allowedRoot), real.hasPrefix(root + "/") else { return nil }
        return String(real.dropFirst(root.count + 1))
    }

    private static let topLevelFolders: Set<String> = [
        "library", "documents", "desktop", "downloads", "pictures", "movies", "music", "applications", "public",
        ".trash",
    ]

    /// Folders deeper in Library whose contents are listed one by one, and the folders around those.
    private static let listedFolders: Set<String> = Set((Layout.xcodeParents + Layout.toolchainParents)
        .filter { $0.hasPrefix("Library/") }.flatMap { path in
            RealPath.selfAndAncestors("/" + path).map { $0.dropFirst().lowercased() }
        })

    /// The folders macOS and people organise everything in, and all direct children of Library. Only things inside
    /// them are ever suggested, so a request for one of these is a mistake. Case doesn't matter on most disks.
    private static func isTopLevelFolder(_ relative: String) -> Bool {
        let path = relative.lowercased()
        let parts = path.split(separator: "/")
        return topLevelFolders.contains(path) || (parts.count == 2 && parts[0] == "library") || listedFolders.contains(path)
    }

    /// Whether what is there now is what was scanned.
    private func identityRefusal(_ item: Item, at real: String, required: Bool) -> Refusal? {
        guard let now = FileIdentity(of: real) else { return .gone }
        guard let scanned = item.features.identity else { return required ? .neverIdentified : nil }
        return now == scanned ? nil : .changed
    }

    /// The last check, made just before touching the item. Gives the path to act on.
    private func target(_ item: Item, deleting: Bool) -> (path: String?, refusal: Refusal?) {
        if let refusal = deleting ? deleteRefusal(item) : trashRefusal(item) { return (nil, refusal) }
        guard let real = RealPath.ofEntry(item.features.path) else { return (nil, .gone) }
        if let refusal = identityRefusal(item, at: real, required: deleting) { return (nil, refusal) }
        return (real, nil)
    }

    /// What is in the way of an outer folder does not have to be in the way of what is inside it, so when the
    /// folder is refused, the asked-for items inside it are next.
    private static func inside(_ outer: Item, of items: [Item]) -> [Item] {
        Item.topLevel(items.filter { $0.features.path.hasPrefix(outer.features.path + "/") })
    }

    // MARK: Actions

    /// Moves items to the Trash one by one, where the user can still restore them. An item inside another
    /// one goes along with it and is not reported separately.
    @MainActor
    public func moveToTrash(_ items: [Item]) async -> Result<TrashedItem> {
        var r = Result<TrashedItem>()
        var allowed: [Item] = []
        for it in items {
            if let why = trashRefusal(it) { r.failed.append((it.name, why.description)) } else { allowed.append(it) }
        }
        var queue = Item.topLevel(allowed)
        while !queue.isEmpty {
            let it = queue.removeFirst()
            let (path, refusal) = target(it, deleting: false)
            guard let path else {
                r.failed.append((it.name, (refusal ?? .gone).description))
                queue += Self.inside(it, of: allowed)
                continue
            }
            let original = URL(fileURLWithPath: path)
            do {
                guard let inTrash = try await recycle(original) else {
                    r.failed.append((it.name, "macOS did not say where it went"))
                    continue
                }
                r.done.append(TrashedItem(item: it, original: original, inTrash: inTrash))
                log?.record(it, action: .trash)
            } catch {
                r.failed.append((it.name, error.localizedDescription))
            }
        }
        return r
    }

    /// Permanently deletes items marked Safe to remove. Cannot be undone.
    /// An item inside another one goes along with it and is not reported separately.
    public func deletePermanently(_ items: [Item]) -> Result<Item> {
        var r = Result<Item>()
        var allowed: [Item] = []
        for it in items {
            if let why = deleteRefusal(it) { r.failed.append((it.name, why.description)) } else { allowed.append(it) }
        }
        var queue = Item.topLevel(allowed)
        while !queue.isEmpty {
            let it = queue.removeFirst()
            let (path, refusal) = target(it, deleting: true)
            guard let path else {
                r.failed.append((it.name, (refusal ?? .gone).description))
                queue += Self.inside(it, of: allowed)
                continue
            }
            switch Removal().remove(path) {
            case .removed:
                log?.record(it, action: .delete)
                r.done.append(it)
            case .partly(let reason):
                log?.record(it, action: .partialDelete)
                r.partlyDeleted.append((it, reason))
            case .untouched(let reason):
                r.failed.append((it.name, reason))
            }
        }
        return r
    }

    /// Deletes one file or folder and finds out how far it got.
    private final class Removal: NSObject, FileManagerDelegate {
        enum Outcome { case removed, partly(String), untouched(String) }

        /// The first entries it tried. Deleting stops at the first error, so if any were deleted, one of these was.
        private var tried: [String] = []

        func fileManager(_ fileManager: FileManager, shouldRemoveItemAtPath path: String) -> Bool {
            if tried.count < 10_000 { tried.append(path) }
            return true
        }

        func remove(_ path: String) -> Outcome {
            let manager = FileManager() // its own, because the shared one must not have a delegate
            manager.delegate = self
            do {
                try manager.removeItem(atPath: path)
                return .removed
            } catch {
                let reason = error.localizedDescription
                if !ScanStore.exists(path) { return .removed }
                return tried.contains { !ScanStore.exists($0) } ? .partly(reason) : .untouched(reason)
            }
        }
    }

    /// Moves trashed items back where they were. Never replaces anything.
    public func putBack(_ trashed: [TrashedItem]) -> Result<Item> {
        var r = Result<Item>()
        for t in trashed {
            let fail = { (reason: String) in r.failed.append((t.item.name, reason)) }
            guard let destination = RealPath.ofEntry(t.original.path) else {
                fail("the folder it was in is gone")
                continue
            }
            guard let relative = relativePath(destination), !Self.isTopLevelFolder(relative) else {
                fail(Refusal.outsideRoot.description)
                continue
            }
            guard ScanStore.exists(t.inTrash.path) else { fail("it is no longer in the Trash"); continue }
            guard !ScanStore.exists(destination) else { fail("something else is in its place now"); continue }
            do {
                // Fails when something appeared there meanwhile.
                try FileManager.default.moveItem(at: t.inTrash, to: URL(fileURLWithPath: destination))
                r.done.append(t.item)
            } catch {
                fail(error.localizedDescription)
            }
        }
        return r
    }
}
