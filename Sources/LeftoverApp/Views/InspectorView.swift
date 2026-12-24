import AppKit
import LeftoverCore
import SwiftUI

struct InspectorView: View {
    @Environment(Store.self) private var store
    @AppStorage("aiExplanations") private var aiEnabled = false
    let item: Item
    @State private var rewording: Rewording?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.verdict.title + (store.isKeptByUser(item) ? " (your choice)" : ""), systemImage: item.verdict.symbol)
                        .font(.headline).foregroundStyle(item.verdict.tint)
                    HStack(spacing: 10) {
                        ItemIcon(item: item, size: 32)
                        Text(item.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                    }
                    if item.name != item.title { Text(item.name).textSelection(.enabled) }
                    Text(store.displayPath(item)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.explanation).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if aiEnabled {
                            Divider()
                            switch rewording?.state(for: item.explanation) {
                            case .done(let r):
                                Label { Text(r).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "sparkles") }
                                Text("Reworded by Apple Intelligence on this Mac. The suggestion above is from the rules.")
                                    .font(.caption).foregroundStyle(.secondary)
                            case .working:
                                ProgressView("Rewording…").controlSize(.small)
                            case .failed(let e):
                                Text(e).font(.caption).foregroundStyle(.secondary)
                            case nil:
                                EmptyView()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Why") }

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    row("Belongs to", item.app + (item.known ? "" : " (guessed)"))
                    row("Size", item.sizeText + (item.features.capped ? " (stopped counting)" : ""))
                    row("Last changed", Format.relativeAge(item.features.daysSinceModified) ?? "unknown")
                    row("Files", "\(item.features.files)")
                    row("Location", store.displayLocation(item))
                }
                .font(.callout)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Show in Finder") { store.reveal(item) }
                        if store.canStopKeeping(item) {
                            Button("Stop keeping") { store.undoKeep(item) }.disabled(store.moving)
                        } else {
                            Button("Keep") { store.markKeep(item) }
                                .disabled(item.verdict == .keep || store.moving)
                                .help("Move to Keep and never suggest it again")
                        }
                    }
                    if let choice = store.keptChoice(for: item), choice != item.id {
                        Text("You chose to keep the folder around it, \((choice as NSString).lastPathComponent).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if item.verdict != .keep {
                        HStack {
                            Button("Move to Trash…") { store.requestTrash([item]) }
                                .buttonStyle(.borderedProminent)
                            if item.verdict == .safe {
                                Button("Delete Immediately…") { store.requestDelete([item]) }
                            }
                        }
                        .disabled(store.busy)
                    }
                }
            }
            .padding(20)
        }
        .task(id: "\(aiEnabled) \(item.explanation)") { await reword() }
    }

    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }

    private func reword() async {
        let source = item.explanation
        guard aiEnabled else { rewording = nil; return }
        guard AIRewriter.isAvailable else {
            rewording = Rewording(source: source, state: .failed(AIRewriter.unavailableReason))
            return
        }
        rewording = Rewording(source: source, state: .working)
        let state: Rewording.State
        do {
            let text = try await AIRewriter.rewrite(source)
            state = AIRewriter.keepsVerdict(text, item.verdict) ? .done(text)
                : .failed("Couldn't reword this one without changing its suggestion.")
        } catch {
            state = .failed("Couldn't reword this one: \(error.localizedDescription)")
        }
        // Another row, or another explanation, has its own rewording by now.
        guard !Task.isCancelled else { return }
        rewording = Rewording(source: source, state: state)
    }
}

/// Select All for an app's group: does the same as its checkbox.
struct GroupSelectButton: View {
    @Environment(Store.self) private var store
    let group: AppGroup

    var body: some View {
        Button(group.checkState(in: store.checked) == .all ? "Deselect All" : "Select All") {
            store.checked = group.toggling(store.checked)
        }
        .disabled(group.selectable.isEmpty)
    }
}

/// What an app left in different places, with the actions for all of it.
struct GroupInspector: View {
    @Environment(Store.self) private var store
    let group: AppGroup
    /// The rest is in the list.
    private static let shownItems = 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    ItemIcon(row: .group(group), size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.app).font(.title2.weight(.semibold)).textSelection(.enabled)
                        Text("\(Format.plural(group.items.count, "item")) · \(group.sizeText)")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(Verdict.allCases) { verdict in
                        let list = group.items.filter { $0.verdict == verdict }
                        if !list.isEmpty {
                            GridRow {
                                Label { Text(verdict.shortTitle) } icon: {
                                    Image(systemName: verdict.symbol).foregroundStyle(verdict.tint)
                                }
                                Text(Format.plural(list.count, "item")).foregroundStyle(.secondary)
                                Text(Format.size(store.totalMB(list))).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .font(.callout).monospacedDigit()

                let toCheck = group.items.filter { $0.verdict == .review }.count
                if toCheck > 0 {
                    Text(toCheck == 1 ? "1 item may hold your data. Look at it before you move it."
                         : "\(toCheck) items may hold your data. Look at them before you move them.")
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    GroupSelectButton(group: group)
                    Button("Move to Trash…") { store.requestTrash(group.selectable) }
                        .buttonStyle(.borderedProminent)
                        .disabled(group.selectable.isEmpty || store.busy)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.items.prefix(Self.shownItems)) { item in
                            Button { store.highlight(item) } label: { folder(item) }
                                .buttonStyle(.plain)
                                .help(store.displayPath(item))
                        }
                        if group.items.count > Self.shownItems {
                            Text("\(group.items.count - Self.shownItems) more in the list")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Where it is") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private func folder(_ item: Item) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.verdict.symbol).foregroundStyle(item.verdict.tint)
                .accessibilityLabel(item.verdict.title)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(store.displayLocation(item)).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(item.sizeText).monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }
}
