import AppKit
import LeftoverCore
import SwiftUI

@main
struct LeftoverApp: App {
    @State private var store = Store()

    var body: some Scene {
        WindowGroup("Leftover") {
            ContentView()
                .environment(store)
                .environment(\.locale, store.locale)
                .frame(minWidth: 1150, minHeight: 640)
        }
        .defaultSize(width: 1360, height: 800)
        .windowToolbarStyle(.unified)
        // One window: a second one would share the same scan and selection.
        .commands { LeftoverCommands(store: store) }
        Settings {
            SettingsView()
                .environment(store)
                .environment(\.locale, store.locale)
        }
    }
}

extension Verdict {
    var tint: Color { self == .safe ? .green : self == .review ? .orange : .secondary }
}
