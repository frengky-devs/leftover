import Foundation

/// Everything in a list that belongs to one app.
public struct AppGroup: Identifiable, Hashable, Sendable {
    public let app: String
    /// Largest first.
    public let items: [Item]
    /// The space the group takes. A folder's size includes what is inside it, so nested items count once.
    public let sizeMB: Double

    public init(app: String, items: [Item]) {
        self.app = app
        self.items = items.sorted { $0.sizeMB > $1.sizeMB }
        sizeMB = Item.topLevel(items).reduce(0) { $0 + $1.sizeMB }
    }

    /// Never the same as an item's id, which is a path.
    public static func id(for app: String) -> String { "app:" + app }
    public var id: String { Self.id(for: app) }
    /// "2.1 GB", or "2.1 GB+" when counting stopped early for some of it.
    public var sizeText: String { Format.size(sizeMB) + (items.contains(where: \.features.capped) ? "+" : "") }
    /// Days since the newest change in any item, with unknown sorted last.
    public var days: Double { items.map(\.days).min() ?? .greatestFiniteMagnitude }
    /// The suggestion all items share, or nil when they differ.
    public var sharedVerdict: Verdict? {
        guard let first = items.first?.verdict, items.allSatisfy({ $0.verdict == first }) else { return nil }
        return first
    }

    /// The items that can be selected: all but those marked Keep.
    public var selectable: [Item] { items.filter { $0.verdict != .keep } }

    public enum CheckState: Sendable { case all, some, none }

    /// How many of the selectable items are in `checked`.
    public func checkState(in checked: Set<Item.ID>) -> CheckState {
        let ids = selectable.map(\.id)
        let count = ids.filter(checked.contains).count
        return count == 0 ? .none : count == ids.count ? .all : .some
    }

    /// `checked` after a click on the group's checkbox: selects all, or none when all were selected.
    public func toggling(_ checked: Set<Item.ID>) -> Set<Item.ID> {
        selecting(checkState(in: checked) != .all, in: checked)
    }

    /// `checked` with all of the group's selectable items in it, or none.
    public func selecting(_ all: Bool, in checked: Set<Item.ID>) -> Set<Item.ID> {
        let ids = selectable.map(\.id)
        return all ? checked.union(ids) : checked.subtracting(ids)
    }
}

/// One row of the list: an item, or an app with its items below it.
public enum AppRow: Identifiable, Hashable, Sendable {
    case group(AppGroup)
    case item(Item)

    public var id: String {
        switch self {
        case .group(let group): group.id
        case .item(let item): item.id
        }
    }

    public var group: AppGroup? { if case .group(let group) = self { group } else { nil } }
    public var item: Item? { if case .item(let item) = self { item } else { nil } }

    // What the columns sort by.
    public var title: String { group?.app ?? item?.title ?? "" }
    public var what: String { item?.what ?? "" }
    public var sizeMB: Double { group?.sizeMB ?? item?.sizeMB ?? 0 }
    public var days: Double { group?.days ?? item?.days ?? 0 }
    public var verdict: Verdict? { group?.sharedVerdict ?? item?.verdict }
    public var verdictOrder: String { verdict?.rawValue ?? "" }

    /// Groups items by app, largest first. Items of unknown apps and apps with one item stay as they are.
    public static func byApp(_ items: [Item]) -> [AppRow] {
        let apps = Dictionary(grouping: items.filter { $0.app != "Unknown" }, by: \.app)
        let rows = items.filter { apps[$0.app, default: []].count < 2 }.map(AppRow.item)
            + apps.filter { $0.value.count > 1 }.map { .group(AppGroup(app: $0.key, items: $0.value)) }
        // By title as well, because a dictionary has no order.
        return rows.sorted { ($1.sizeMB, $0.title, $0.id) < ($0.sizeMB, $1.title, $1.id) }
    }
}
