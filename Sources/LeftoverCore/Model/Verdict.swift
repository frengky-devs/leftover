/// What Leftover suggests doing with an item.
public enum Verdict: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Rebuildable: a cache, log, download or build output that comes back on its own.
    case safe
    /// Probably a leftover, but it may hold the user's own data. The user decides.
    case review
    /// In use, part of macOS, or chosen by the user to keep. Never moved.
    case keep

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .safe: "Safe to remove"
        case .review: "Check before removing"
        case .keep: "Keep"
        }
    }

    public var shortTitle: String {
        switch self {
        case .safe: "Safe to remove"
        case .review: "Check first"
        case .keep: "Keep"
        }
    }

    /// Whether this asks for more care than `other`: Keep, then Check first, then Safe.
    public func isStricter(than other: Verdict) -> Bool {
        let order: [Verdict] = [.safe, .review, .keep]
        return order.firstIndex(of: self)! > order.firstIndex(of: other)!
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .safe: "checkmark.circle"
        case .review: "exclamationmark.triangle"
        case .keep: "lock"
        }
    }
}
