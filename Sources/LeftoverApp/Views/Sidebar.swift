import AppKit
import LeftoverCore
import SwiftUI

struct Sidebar: View {
    @Environment(Store.self) private var store
    @Binding var filter: SidebarFilter?

    var body: some View {
        List(selection: $filter) {
            Section("Suggestions") {
                ForEach(Verdict.allCases) { v in
                    let list = store.items(for: v)
                    Label {
                        HStack {
                            Text(v.shortTitle)
                            Spacer()
                            if !list.isEmpty {
                                Text(Format.size(store.totalMB(list))).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    } icon: { Image(systemName: v.symbol).foregroundStyle(v.tint) }
                    .tag(SidebarFilter.verdict(v))
                }
            }
            Section("Everything") {
                Label("All items (\(store.items.count))", systemImage: "tray.full").tag(SidebarFilter.all)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let fs = store.freeSpace {
                let used = 1 - Double(fs.free) / Double(max(fs.total, 1))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Disk").font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: used).tint(used > 0.9 ? .red : used > 0.8 ? .orange : .accentColor)
                        .accessibilityLabel("Disk space used")
                        .accessibilityValue(used.formatted(.percent.precision(.fractionLength(0)).locale(store.locale)))
                    Text("\(size(fs.free)) free of \(size(fs.total))")
                        .font(.caption).monospacedDigit()
                }
                .padding(12)
            }
        }
    }

    private func size(_ bytes: Int64) -> String { Format.size(Double(bytes) / 1_048_576) }
}

struct EmptyStateView: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let problem = store.setupProblem {
            ContentUnavailableView(problem, systemImage: "exclamationmark.triangle",
                                   description: Text("The made-up home folder could not be created, so there is nothing to show. "
                                                     + "Your own files were not scanned. Quit Leftover and try again."))
        } else {
            start
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Find app leftovers and rebuildable files").font(.title3.weight(.semibold))
            Text("Leftover looks through your Library, hidden developer folders and project build folders. It only reads; nothing moves until you confirm.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            if store.scanning {
                ProgressView(value: store.progress).frame(width: 260)
                Text(store.status).font(.callout).foregroundStyle(.secondary)
                Button("Stop") { store.stopScan() }
            } else {
                Button("Scan") { Task { await store.scan() } }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(store.working)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
