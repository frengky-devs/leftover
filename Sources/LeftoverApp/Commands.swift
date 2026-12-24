import AppKit
import LeftoverCore
import SwiftUI

/// Web pages and System Settings, opened outside the app.
enum Links {
    static let help = "https://github.com/frengky-devs/leftover#readme"
    static let wrongSuggestion = "https://github.com/frengky-devs/leftover/issues/new?template=wrong-suggestion.md"

    static func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}

/// The menu bar. Put Back's ⌘Z belongs to the button below the list, so that it is registered once.
struct LeftoverCommands: Commands {
    let store: Store
    @AppStorage(ListState.byAppKey) private var byApp = false

    var body: some Commands {
        // Replaces New Window too: a second window would share the same scan and selection.
        CommandGroup(replacing: .newItem) {
            Button(store.scanning ? "Stop Scan" : "Scan") {
                if store.scanning { store.stopScan() } else { Task { await store.scan() } }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!store.scanning && !store.canStart)
            Button("Open Trash") { store.openTrash() }
        }
        CommandGroup(before: .sidebar) {
            Toggle("as List", isOn: Binding(get: { !byApp }, set: { _ in byApp = false }))
                .keyboardShortcut("1", modifiers: .command)
            Toggle("By App", isOn: Binding(get: { byApp }, set: { _ in byApp = true }))
                .keyboardShortcut("2", modifiers: .command)
            Divider()
        }
        CommandMenu("Item") { ItemMenu(store: store, byApp: byApp) }
        CommandGroup(replacing: .help) {
            Button("Leftover Help") { Links.open(Links.help) }
            Button("Report a Wrong Suggestion") { Links.open(Links.wrongSuggestion) }
        }
    }
}

private struct ItemMenu: View {
    let store: Store
    let byApp: Bool

    var body: some View {
        // Nothing to act on without the window, and none of it while the search field has the keyboard.
        let available = store.list.isShown && !store.list.searchFocused && store.pending == nil
        let item = available ? store.highlighted(byApp: byApp)?.item : nil
        let targets = available ? store.commandItems(byApp: byApp) : []
        let isKept = item.map(store.canStopKeeping) ?? false
        let isChecked = available ? store.isHighlightedChecked(byApp: byApp) : nil

        Button(isChecked == true ? "Deselect" : "Select") { store.toggleHighlighted(byApp: byApp) }
            .keyboardShortcut(available ? KeyboardShortcut(.return, modifiers: .command) : nil)
            .disabled(isChecked == nil)
        Button("Quick Look") { store.togglePreview(byApp: byApp) }
            .keyboardShortcut("y", modifiers: .command)
            .disabled(item == nil && store.list.preview == nil)
        Button("Show in Finder") { if let item { store.reveal(item) } }
            .keyboardShortcut("r", modifiers: [.shift, .command])
            .disabled(item == nil)
        Divider()
        Button(isKept ? "Stop Keeping" : "Keep") {
            if let item { if isKept { store.undoKeep(item) } else { store.markKeep(item) } }
        }
        .keyboardShortcut("k", modifiers: .command)
        .disabled(item == nil || (!isKept && item?.verdict == .keep) || store.moving)
        Divider()
        // These only open the confirmation sheet.
        Button("Move to Trash…") { store.requestTrash(targets) }
            .keyboardShortcut(available ? KeyboardShortcut(.delete, modifiers: .command) : nil)
            .disabled(targets.isEmpty || store.busy)
        Button("Delete Immediately…") { store.requestDelete(targets) }
            .keyboardShortcut(available ? KeyboardShortcut(.delete, modifiers: [.option, .command]) : nil)
            .disabled(!store.canDeleteImmediately(targets) || store.busy)
        Divider()
        Button("Put Back") { Task { await store.putBack() } }
            .disabled(store.lastTrashed.isEmpty || !store.canStart)
    }
}
