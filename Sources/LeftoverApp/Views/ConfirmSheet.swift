import AppKit
import LeftoverCore
import SwiftUI

struct ConfirmSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let action: PendingAction

    private var isDelete: Bool { action.kind == .delete }
    private var reviewItems: [Item] { action.items.filter { $0.verdict == .review } }
    private var hidden: [Item] { store.notShown(action.items) }

    var body: some View {
        let count = action.items.count
        let size = Format.size(store.totalMB(action.items))
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isDelete ? "trash.slash" : "trash")
                    .font(.system(size: 28)).foregroundStyle(isDelete ? .red : .accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isDelete ? "Delete \(count) item\(count == 1 ? "" : "s") (\(size)) permanently?"
                                  : "Move \(count) item\(count == 1 ? "" : "s") (\(size)) to the Trash?")
                        .font(.headline)
                    Text(isDelete ? "They skip the Trash. This can't be undone."
                                  : "You can put them back with Put Back (⌘Z) or from the Trash until you empty it.")
                        .foregroundStyle(.secondary)
                }
            }

            if store.isDemo { DemoBadge() }
            if hasWarnings {
                // Scrolls when there is a lot to say, so that the buttons stay on the screen.
                ViewThatFits(in: .vertical) {
                    warnings
                    ScrollView { warnings }
                }
                .frame(maxHeight: 280)
            }

            List(action.items) { it in
                HStack {
                    Image(systemName: it.verdict.symbol).foregroundStyle(it.verdict.tint)
                        .accessibilityLabel(it.verdict.title)
                    VStack(alignment: .leading) {
                        Text(it.title).lineLimit(1).truncationMode(.middle)
                        Text(store.displayPath(it)).lineLimit(1).truncationMode(.middle).help(store.displayPath(it))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(it.sizeText).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 120, maxHeight: 240)
            .listStyle(.bordered)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { store.pending = nil; dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isDelete ? "Delete Permanently" : "Move to Trash", role: .destructive) {
                    Task { await store.confirm(action) }
                }
                .tint(isDelete ? .red : .accentColor)
            }
        }
        .padding(20)
        .frame(width: 520)
        // Back from quitting an app, perhaps.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshRunningApps()
        }
    }

    private var hasWarnings: Bool {
        action.note != nil || !hidden.isEmpty || !reviewItems.isEmpty || !action.alongside.isEmpty
            || !action.runningApps.isEmpty
    }

    private var warnings: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = action.note { warning(note) }
            if !hidden.isEmpty {
                warning("\(hidden.count) of \(Format.plural(action.items.count, "selected item")) \(hidden.count == 1 ? "is" : "are") "
                        + "not shown in the list right now: " + hidden.prefix(4).map(\.title).joined(separator: ", ")
                        + (hidden.count > 4 ? " and \(hidden.count - 4) more." : "."))
            }
            if !reviewItems.isEmpty {
                warning("\(reviewItems.count) item\(reviewItems.count == 1 ? " is" : "s are") marked Check first and may hold your data: " +
                        reviewItems.prefix(4).map { "\($0.title) (\(store.detail($0)))" }.joined(separator: ", ") +
                        (reviewItems.count > 4 ? "…" : "."))
            }
            if !action.alongside.isEmpty {
                let one = action.alongside.count == 1
                warning("\(Format.plural(action.alongside.count, "item")) marked Check first \(one ? "is" : "are") inside "
                        + "and \(one ? "goes" : "go") along: \(names(action.alongside)).")
            }
            if !action.runningApps.isEmpty {
                warning("Quit \(action.runningApps.joined(separator: ", ")) first, or it may recreate these files or misbehave.")
            }
        }
    }

    private func names(_ items: [Item]) -> String {
        items.prefix(8).map { "\($0.title) (\(store.detail($0)))" }.joined(separator: ", ")
            + (items.count > 8 ? " and \(items.count - 8) more" : "")
    }

    private func warning(_ text: String) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 8))
    }
}
