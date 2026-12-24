import AppKit
import LeftoverCore
import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @AppStorage("aiExplanations") private var aiEnabled = false
    @State private var savedChoices: URL?
    @State private var confirmingForget = false

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle(isOn: $aiEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Friendlier explanations")
                        Text("Uses Apple Intelligence on this Mac to reword each explanation in plain language. Nothing leaves your Mac. Suggestions always come from the rules.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Can always be turned off, also when the model has gone away.
                .disabled(!AIRewriter.isAvailable && !aiEnabled)
                if !AIRewriter.isAvailable {
                    Text(AIRewriter.unavailableReason).font(.caption).foregroundStyle(.orange)
                }
            }
            Section {
                Toggle(isOn: $store.remembersLastScan) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember the last scan")
                        Text("Shows your last results right away when you open Leftover. The list stays on this Mac.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // The demo remembers nothing, and must not change the setting of the real app.
                .disabled(store.isDemo)
            }
            Section("Full Disk Access") {
                Text("macOS keeps some folders private. With Full Disk Access, Leftover can measure those too. " + AccessNotice.meaning)
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open System Settings") { store.openFullDiskAccessSettings() }
            }
            Section("Your choices") {
                Text("Each Keep, Move to Trash or Delete choice is saved on this Mac to help improve future suggestions. Items you keep are never suggested again.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Show saved choices in Finder") {
                    if let savedChoices { NSWorkspace.shared.activateFileViewerSelecting([savedChoices]) }
                }
                .disabled(savedChoices == nil)
                Button("Forget items I chose to keep…") { confirmingForget = true }
                    .disabled(store.keptIDs.isEmpty || store.moving)
                    .confirmationDialog("Forget \(Format.plural(store.keptIDs.count, "item")) you chose to keep?",
                                        isPresented: $confirmingForget) {
                        Button("Forget", role: .destructive) { store.forgetKept() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Leftover may suggest removing them again. No files are moved or deleted.")
                    }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding()
        .onAppear { savedChoices = store.savedChoices }
        // Every choice changes the status, and the first one creates the file.
        .onChange(of: store.status) { savedChoices = store.savedChoices }
    }
}
