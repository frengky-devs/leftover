import AppKit
import LeftoverCore
import QuickLook
import SwiftUI

struct ContentView: View {
    @Environment(Store.self) private var store
    @AppStorage(ListState.byAppKey) private var byApp = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var store = store
        @Bindable var list = store.list
        let rows = store.rows(byApp: byApp)
        NavigationSplitView {
            Sidebar(filter: $list.filter)
                .navigationSplitViewColumnWidth(min: 230, ideal: 250)
        } content: {
            VStack(spacing: 0) {
                if store.isDemo { DemoBar() }
                if !store.items.isEmpty {
                    SummaryBar {
                        list.filter = .verdict(.safe)
                        list.search = ""
                        store.selectSafe()
                    }
                }
                FullDiskAccessBanner()
                if !store.items.isEmpty { Divider() }
                if store.items.isEmpty {
                    EmptyStateView()
                } else if rows.isEmpty {
                    ContentUnavailableView(list.search.isEmpty ? "Nothing here" : "No matches",
                                           systemImage: "checkmark.seal",
                                           description: Text(list.search.isEmpty ? "No items in this group."
                                                             : "Try another name or app."))
                } else {
                    ItemTable(rows: rows, byApp: byApp)
                }
                Divider()
                FooterBar(visibleItems: store.visibleItems)
            }
            .navigationSplitViewColumnWidth(min: 560, ideal: 700)
            .navigationSubtitle(store.status)
        } detail: {
            Group {
                if let id = list.selection, let item = store.items.first(where: { $0.id == id }) {
                    InspectorView(item: item)
                } else if let group = rows.first(where: { $0.id == list.selection })?.group {
                    GroupInspector(group: group)
                } else {
                    ContentUnavailableView("Select an item", systemImage: "sidebar.right",
                                           description: Text("See what it is and why it got its suggestion."))
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 360)
        }
        .searchable(text: $list.search, prompt: "Search names or apps")
        .searchFocused($searchFocused)
        .onChange(of: searchFocused) { list.searchFocused = searchFocused }
        .onChange(of: byApp) { store.keepHighlight(byApp: byApp) }
        .quickLookPreview($list.preview)
        .onAppear { list.isShown = true }
        .onDisappear {
            list.isShown = false
            list.searchFocused = false
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if store.scanning {
                    Button { store.stopScan() } label: { Label("Stop", systemImage: "stop.circle") }
                } else {
                    Button { Task { await store.scan() } } label: {
                        Label(store.items.isEmpty ? "Scan" : "Scan again", systemImage: "arrow.clockwise")
                    }
                    .disabled(!store.canStart)
                }
            }
        }
        .sheet(item: $store.pending) { action in
            ConfirmSheet(action: action)
        }
        .alert(store.errorTitle, isPresented: Binding(get: { store.lastError != nil },
                                                           set: { if !$0 { store.lastError = nil } })) {
            Button("OK") { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
        .task {
            // Test hook: `--autoscan` scans on launch (read-only) and selects the largest item.
            guard CommandLine.arguments.contains("--autoscan") else { await store.loadLastScan(); return }
            guard store.items.isEmpty else { return }
            await store.scan()
            list.selection = store.rows(byApp: byApp).first?.id
            // Test hook: `--demo-confirm` opens the confirmation sheet for 3 Safe items. Nothing moves unless confirmed.
            if CommandLine.arguments.contains("--demo-confirm") {
                let demo = Array(store.visibleItems.prefix(3))
                store.checked = Set(demo.map(\.id))
                store.requestTrash(demo)
            }
        }
    }
}
