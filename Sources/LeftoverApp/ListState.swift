import AppKit
import LeftoverCore
import Observation

enum SidebarFilter: Hashable { case verdict(Verdict), all }

/// What the list shows and what is highlighted in it. Views and menu commands share it.
@MainActor
@Observable
final class ListState {
    /// Whether the list groups items by app. The views remember it under this key.
    static let byAppKey = "listByApp"

    var filter: SidebarFilter? = .verdict(.safe)
    /// The highlighted row: a path, or the id of an app's group.
    var selection: AppRow.ID?
    var search = "" {
        didSet { if search.isEmpty { closedInSearch = [] } }
    }
    /// The search field has the keyboard, so shortcuts that edit text belong to it.
    var searchFocused = false
    /// The main window is open, so there is a list to act on.
    var isShown = false
    var sortOrder = [KeyPathComparator(\AppRow.sizeMB, order: .reverse)]
    /// The file Quick Look shows.
    var preview: URL?

    private var open: Set<AppRow.ID> = []
    private var closedInSearch: Set<AppRow.ID> = []

    /// Groups start closed. While searching they start open, so every match can be seen.
    func isOpen(_ group: AppRow.ID) -> Bool {
        search.isEmpty ? open.contains(group) : !closedInSearch.contains(group)
    }

    func setOpen(_ group: AppRow.ID, _ isOpen: Bool) {
        if search.isEmpty {
            if isOpen { open.insert(group) } else { open.remove(group) }
        } else {
            if isOpen { closedInSearch.remove(group) } else { closedInSearch.insert(group) }
        }
    }
}

extension Store {
    /// The items of the chosen sidebar group that match the search.
    var visibleItems: [Item] {
        let verdict: Verdict? = if case .verdict(let v) = list.filter { v } else { nil }
        let shown = items(for: verdict)
        let search = list.search
        guard !search.isEmpty else { return shown }
        return shown.filter { item in
            [item.name, item.title, item.app, item.what].contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    /// The rows of the list, in the order of its columns.
    func rows(byApp: Bool) -> [AppRow] {
        (byApp ? AppRow.byApp(visibleItems) : visibleItems.map(AppRow.item)).sorted(using: list.sortOrder)
    }

    /// The highlighted row, if the list shows it: not in another sidebar group or a closed app group.
    func highlighted(byApp: Bool) -> AppRow? {
        guard let id = list.selection else { return nil }
        let shown = visibleItems
        guard byApp else { return shown.first { $0.id == id }.map(AppRow.item) }
        // Builds only the rows of one app: menus ask for this often.
        if let item = shown.first(where: { $0.id == id }) {
            let isGrouped = AppRow.byApp(shown.filter { $0.app == item.app }).first?.group != nil
            return !isGrouped || list.isOpen(AppGroup.id(for: item.app)) ? .item(item) : nil
        }
        return AppRow.byApp(shown.filter { AppGroup.id(for: $0.app) == id }).first { $0.id == id }
    }

    /// What Move to Trash and Delete Immediately in the menu bar act on: the checked items, or the highlighted row.
    func commandItems(byApp: Bool) -> [Item] {
        let checked = checkedItems
        if !checked.isEmpty { return checked }
        switch highlighted(byApp: byApp) {
        case .group(let group): return group.selectable
        case .item(let item): return item.verdict == .keep ? [] : [item]
        case nil: return []
        }
    }

    /// Highlights an item, opening its app's group so that it can be seen.
    func highlight(_ item: Item) {
        list.setOpen(AppGroup.id(for: item.app), true)
        list.selection = item.id
    }

    /// After switching between List and By App: a visible item stays highlighted, anything else doesn't.
    func keepHighlight(byApp: Bool) {
        guard let id = list.selection else { return }
        guard let item = visibleItems.first(where: { $0.id == id }) else { list.selection = nil; return }
        if byApp { highlight(item) }
    }

    /// Opens Quick Look for the highlighted item, or closes it.
    func togglePreview(byApp: Bool) {
        list.preview = list.preview == nil ? highlighted(byApp: byApp)?.item.map { URL(fileURLWithPath: $0.id) } : nil
    }

    /// The ticked items that the sidebar group or the search leaves out of the list. A closed app group still shows
    /// that something in it is ticked, so its items don't count.
    var hiddenChecked: [Item] {
        checked.isEmpty ? [] : notShown(checkedItems)
    }

    func notShown(_ items: [Item]) -> [Item] {
        let shown = Set(visibleItems.map(\.id))
        return items.filter { !shown.contains($0.id) }
    }

    /// "3 selected, 2 not shown".
    var selectionSummary: String {
        let hidden = hiddenChecked.count
        return "\(checkedItems.count) selected" + (hidden > 0 ? ", \(hidden) not shown" : "")
    }

    /// Whether the highlighted row is ticked: all of it, for an app's group. Nil when it can't be ticked.
    func isHighlightedChecked(byApp: Bool) -> Bool? {
        switch highlighted(byApp: byApp) {
        case .group(let group): group.selectable.isEmpty ? nil : group.checkState(in: checked) == .all
        case .item(let item): item.verdict == .keep ? nil : checked.contains(item.id)
        case nil: nil
        }
    }

    /// Ticks or unticks the highlighted row, as a click on its checkbox does.
    func toggleHighlighted(byApp: Bool) {
        guard let isChecked = isHighlightedChecked(byApp: byApp) else { return }
        switch highlighted(byApp: byApp) {
        case .group(let group): checked = group.selecting(!isChecked, in: checked)
        case .item(let item): if isChecked { checked.remove(item.id) } else { checked.insert(item.id) }
        case nil: break
        }
    }

    /// Opens the list where only the user can turn on Full Disk Access.
    func openFullDiskAccessSettings() {
        Links.open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }
}
