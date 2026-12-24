/// Paths that must stay, found quickly from any folder around them.
public struct ProtectedPaths: Sendable {
    /// For every protected path and every folder around one: the protected path.
    private var inside: [String: String] = [:]

    public init(_ paths: [String] = []) {
        for path in paths.sorted() {
            for folder in RealPath.selfAndAncestors(path) where inside[folder] == nil { inside[folder] = path }
        }
    }

    /// What the scan marked Keep, whether by rule or because the user chose it.
    public init(keptIn items: [Item]) {
        self.init(items.filter { $0.verdict == .keep }.map(\.features.path))
    }

    /// A protected path that is `path` itself or somewhere inside it.
    public func first(in path: String) -> String? { inside[path] }
}
