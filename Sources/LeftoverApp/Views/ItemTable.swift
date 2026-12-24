import AppKit
import LeftoverCore
import SwiftUI

struct ItemTable: View {
    @Environment(Store.self) private var store
    let rows: [AppRow]
    let byApp: Bool

    var body: some View {
        @Bindable var list = store.list
        Table(of: AppRow.self, selection: $list.selection, sortOrder: $list.sortOrder) {
            // Rows that appear when a group opens don't get the table's environment, so each cell is given the store.
            TableColumn("") { row in RowCheckbox(row: row).environment(store) }
                // By app, the disclosure triangle and the indent of the rows below it are in this column too.
                .width(byApp ? 36 : 24)
            TableColumn("Name", value: \.title) { row in RowName(row: row).environment(store) }
                .width(min: 160, ideal: 250)
            TableColumn("What it is", value: \.what) { row in
                if let item = row.item { ItemDescription(item: item) }
            }
            .width(min: 84, ideal: 140)
            TableColumn("Size", value: \.sizeMB) { row in
                Text(row.group?.sizeText ?? row.item?.sizeText ?? "").monospacedDigit()
            }
            .width(min: 64, ideal: 74)
            TableColumn("Last changed", value: \.days) { row in
                Text(Format.shortAge(row.days)).monospacedDigit()
                    .foregroundStyle(row.days < 14 ? .primary : .secondary)
                    .help(Format.age(row.days) ?? "Unknown")
            }
            .width(min: 80, ideal: 96)
            TableColumn("", value: \.verdictOrder) { row in
                if let verdict = row.verdict {
                    Image(systemName: verdict.symbol).foregroundStyle(verdict.tint).help(verdict.title)
                        .accessibilityLabel(verdict.title)
                }
            }
            .width(24)
        } rows: {
            ForEach(rows) { row in
                if let group = row.group {
                    DisclosureTableRow(row, isExpanded: Binding(get: { list.isOpen(group.id) },
                                                                set: { list.setOpen(group.id, $0) })) {
                        ForEach(group.items.map(AppRow.item).sorted(using: list.sortOrder)) { TableRow($0) }
                    }
                } else {
                    TableRow(row)
                }
            }
        }
        // The columns of the two ways to list differ, so they don't share a table.
        .id(byApp)
        .contextMenu(forSelectionType: AppRow.ID.self) { ids in
            if let id = ids.first {
                if let item = store.items.first(where: { $0.id == id }) {
                    ItemActions(item: item)
                } else if let group = rows.first(where: { $0.id == id })?.group {
                    GroupActions(group: group)
                }
            }
        }
        // Handled here, so that the table doesn't scroll.
        .onKeyPress(.space) {
            store.togglePreview(byApp: byApp)
            return .handled
        }
        // Quick Look follows the highlighted row while it is open.
        .onChange(of: list.selection) {
            guard list.preview != nil else { return }
            list.preview = store.highlighted(byApp: byApp)?.item.map { URL(fileURLWithPath: $0.id) }
        }
    }
}

/// Selects an item, or every item of a group that may be selected.
private struct RowCheckbox: View {
    @Environment(Store.self) private var store
    let row: AppRow

    var body: some View {
        switch row {
        case .group(let group):
            // Two sources that differ show the "some" state. A click may set either or both, with the same result.
            let state = group.checkState(in: store.checked)
            let click = { (_: Bool) in store.checked = group.selecting(state != .all, in: store.checked) }
            Toggle("Select all of \(group.app)", sources: [
                Binding(get: { state != .none }, set: click),
                Binding(get: { state == .all }, set: click),
            ], isOn: \.self)
            .labelsHidden()
            .disabled(group.selectable.isEmpty)
            .help(group.selectable.isEmpty ? "Items marked Keep can't be selected" : "Select all of \(group.app)")
        case .item(let item):
            Toggle("Select \(item.title), \(store.detail(item))", isOn: Binding(
                get: { store.checked.contains(item.id) },
                set: { on in if on { store.checked.insert(item.id) } else { store.checked.remove(item.id) } }))
            .labelsHidden()
            .disabled(item.verdict == .keep)
            .help(item.verdict == .keep ? "Items marked Keep can't be selected" : "Select")
        }
    }
}

private struct RowName: View {
    @Environment(Store.self) private var store
    let row: AppRow

    var body: some View {
        HStack(spacing: 8) {
            ItemIcon(row: row, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .help(row.item.map(store.displayPath) ?? row.title)
    }

    private var detail: String {
        switch row {
        case .group(let group): Format.plural(group.items.count, "item")
        case .item(let item): store.detail(item)
        }
    }
}

private struct ItemDescription: View {
    let item: Item

    var body: some View {
        // Tools such as npm keep their own spelling.
        let what = item.what.hasPrefix(item.app) ? item.what : item.what.prefix(1).uppercased() + item.what.dropFirst()
        let generic = item.what.isEmpty || item.what == item.features.location.genericDescription
        Text(what).foregroundStyle(generic ? .secondary : .primary).lineLimit(1).help(what)
    }
}

/// The right-click menu of an app's group.
private struct GroupActions: View {
    @Environment(Store.self) private var store
    let group: AppGroup

    var body: some View {
        GroupSelectButton(group: group)
        Button("Move to Trash…") { store.requestTrash(group.selectable) }
            .disabled(group.selectable.isEmpty || store.busy)
    }
}

/// Shared menu for a row's right-click menu.
struct ItemActions: View {
    @Environment(Store.self) private var store
    let item: Item
    var body: some View {
        Button("Show in Finder") { store.reveal(item) }
        Divider()
        if store.canStopKeeping(item) {
            Button("Stop keeping") { store.undoKeep(item) }.disabled(store.moving)
        } else if item.verdict != .keep {
            Button("Keep") { store.markKeep(item) }.disabled(store.moving)
        }
        if item.verdict != .keep {
            Button("Move to Trash…") { store.requestTrash([item]) }.disabled(store.busy)
        }
        if item.verdict == .safe {
            Button("Delete Immediately…") { store.requestDelete([item]) }.disabled(store.busy)
        }
    }
}

struct FooterBar: View {
    @Environment(Store.self) private var store
    let visibleItems: [Item]

    var body: some View {
        // Shorter forms for a narrow window, where the full one would be cut off.
        ViewThatFits(in: .horizontal) {
            row().labelStyle(.titleOnly)
            row().labelStyle(.iconOnly)
            row(showsCount: false).labelStyle(.iconOnly)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func row(showsCount: Bool = true) -> some View {
        let list = store.checkedItems
        let hidden = store.hiddenChecked.count
        let selectable = visibleItems.filter { $0.verdict != .keep }
        return HStack(spacing: 10) {
            if store.scanning {
                ProgressView(value: store.progress).frame(width: 140)
                Text("\(Int(store.progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
            }
            if store.working { ProgressView().controlSize(.small) }
            if !store.lastTrashed.isEmpty {
                Button { Task { await store.putBack() } } label: {
                    Label("Put Back", systemImage: "arrow.uturn.backward")
                }
                .disabled(store.busy)
                // While searching, ⌘Z undoes typing.
                .keyboardShortcut(store.list.searchFocused ? nil : KeyboardShortcut("z", modifiers: .command))
                .help("Move the last batch back from the Trash")
                Button { store.openTrash() } label: { Label("Open Trash", systemImage: "trash") }
                    .help("Empty the Trash in Finder to free the space")
            }
            Spacer(minLength: 8)
            if list.isEmpty {
                if !selectable.isEmpty && !store.scanning {
                    Button("Select all \(selectable.count)") {
                        store.checked.formUnion(selectable.map(\.id))
                    }
                    .fixedSize()
                }
            } else {
                Text((showsCount ? store.selectionSummary + " · " : hidden > 0 ? "\(hidden) not shown · " : "") + Format.size(store.totalMB(list)))
                    .monospacedDigit().lineLimit(1).fixedSize()
                    .help(hidden > 0 ? "Some selected items are not in this group or don't match the search" : "Selected items")
                Button("Clear") { store.checked = [] }.fixedSize()
            }
            Button("Delete Immediately…") { store.requestDelete(list) }
                .disabled(!store.canDeleteImmediately(list) || store.busy)
                .help(list.isEmpty ? "Select items first"
                      : store.canDeleteImmediately(list) ? "Delete without using the Trash"
                      : "Only items marked Safe to remove can skip the Trash")
                .fixedSize()
            // Prominent only when it can be used, so it doesn't compete with Review.
            if list.isEmpty {
                Button("Move to Trash…") {}.disabled(true).fixedSize()
            } else {
                Button("Move to Trash…") { store.requestTrash(list) }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy)
                    .fixedSize()
            }
        }
    }
}
