import Foundation

/// Paths the user chose to keep. They are never suggested again.
public struct KeptPaths: @unchecked Sendable {
    // UserDefaults is thread-safe.
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "keptPaths") {
        self.defaults = defaults
        self.key = key
    }

    /// The choices made in the Leftover app, for the command-line tool.
    public static var ofApp: KeptPaths {
        KeptPaths(defaults: UserDefaults(suiteName: "dev.frengky.leftover") ?? .standard)
    }

    public var all: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }

    public func contains(_ path: String) -> Bool { all.contains(path) }

    /// The choice that protects a path: the path itself, or a folder around it that the user chose to keep.
    public func covering(_ path: String) -> String? { Self.covering(path, in: all) }

    private static func covering(_ path: String, in kept: Set<String>) -> String? {
        kept.isEmpty ? nil : RealPath.selfAndAncestors(path).first(where: kept.contains)
    }

    public func add(_ path: String) { save(all.union([path])) }
    public func remove(_ path: String) { save(all.subtracting([path])) }
    public func removeAll() { defaults.removeObject(forKey: key) }

    /// Applies the user's choices to fresh scan results. Keeping a folder keeps everything inside it.
    public func apply(to items: [Item]) -> [Item] {
        let kept = all
        return items.map { Self.covering($0.id, in: kept) != nil ? $0.keptByUser() : $0 }
    }

    private func save(_ s: Set<String>) { defaults.set(s.sorted(), forKey: key) }
}
