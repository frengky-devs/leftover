import LeftoverCore
import SwiftUI

/// The result of the scan in one sentence, with the next step beside it.
struct SummaryBar: View {
    @Environment(Store.self) private var store
    /// Shows and selects the Safe items. Moves nothing.
    let review: () -> Void
    @AppStorage(ListState.byAppKey) private var byApp = false

    var body: some View {
        let safe = store.items(for: .safe)
        let toCheck = store.items(for: .review)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(safe.isEmpty ? "Nothing safe to remove was found"
                     : "\(Format.size(store.totalMB(safe))) safe to remove")
                    .font(.title2.weight(.semibold))
                TimelineView(.everyMinute) { timeline in
                    Text((toCheck.isEmpty ? "" : "\(Format.size(store.totalMB(toCheck))) to check first · ")
                         + "\(Format.plural(store.items.count, "item")) " + scanned(now: timeline.date))
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer(minLength: 8)
            Picker("Show", selection: $byApp) {
                Text("List").tag(false)
                Text("By App").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if !safe.isEmpty {
                Button("Review", action: review)
                    .buttonStyle(.borderedProminent)
                    .disabled(store.busy)
                    .help("Select everything that is safe to remove")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Says when, once the results are no longer from just now.
    private func scanned(now: Date) -> String {
        guard !store.isDemo, let date = store.scanDate, now.timeIntervalSince(date) > 3600 else { return "scanned" }
        return "scanned " + Format.moment(date, now: now, locale: store.locale)
    }
}

/// Marks the window as a demo, all the time.
struct DemoBar: View {
    var body: some View {
        HStack(spacing: 10) {
            DemoBadge()
            Text("Everything here is made up. Your own files are not scanned.").foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.purple.opacity(0.1))
    }
}

struct DemoBadge: View {
    var body: some View {
        Text("Demo").font(.callout.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 2)
            .background(.purple, in: .capsule)
    }
}

/// Says what macOS did not let Leftover look into and where to change that. Only the user can.
struct FullDiskAccessBanner: View {
    @Environment(Store.self) private var store
    @AppStorage("hideFullDiskAccessBanner") private var isHidden = false
    @State private var openedSettings = false

    var body: some View {
        if let notice = store.accessNotice, !isHidden {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(openedSettings
                     ? "Turn on Leftover in the list, reopen it when macOS asks, then scan again."
                     : notice.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if notice.accessHelps {
                    Button("Open System Settings") {
                        store.openFullDiskAccessSettings()
                        openedSettings = true
                    }
                    .fixedSize()
                }
                Button("Not Now") { isHidden = true }.fixedSize()
            }
            .font(.callout)
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
