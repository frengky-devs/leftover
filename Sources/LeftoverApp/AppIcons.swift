import AppKit
import LeftoverCore
import SwiftUI

/// Finds the icons of the apps that items belong to, and remembers them until the next scan.
@MainActor
final class AppIcons {
    /// Nil inside means no app was found, so it isn't looked for again.
    private var cache: [Item.ID: NSImage?] = [:]
    private let folders: [String]
    private let appWithID: (String) -> URL?

    /// Tests pass their own folders and lookup.
    init(folders: [String] = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                              NSHomeDirectory() + "/Applications"],
         appWithID: @escaping (String) -> URL? = {
             NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
         }) {
        self.folders = folders
        self.appWithID = appWithID
    }

    /// Finds nothing, so every row gets a symbol. The demo must not show which apps this Mac has.
    static var placeholders: AppIcons { AppIcons(folders: [], appWithID: { _ in nil }) }

    /// The icon of the item's app, or nil when there is none to show.
    func icon(for item: Item) -> NSImage? {
        if let cached = cache[item.id] { return cached }
        let icon = appPath(for: item).map(NSWorkspace.shared.icon(forFile:))
        cache.updateValue(icon, forKey: item.id)
        return icon
    }

    /// The icon of the group's app, from the first items that have one.
    func icon(for group: AppGroup) -> NSImage? {
        group.items.prefix(20).lazy.compactMap { self.icon(for: $0) }.first
    }

    func clear() { cache = [:] }

    private func appPath(for item: Item) -> String? {
        // These are named after projects, devices and programs, not apps.
        if [.project, .xcode, .launchAgents].contains(item.features.location) { return nil }
        let id = Names.stripDecorations(item.features.name)
        if id.filter({ $0 == "." }).count >= 2, let url = appWithID(id) { return url.path }
        return folders.map { "\($0)/\(item.app).app" }.first(where: FileManager.default.fileExists(atPath:))
    }

    /// SF Symbol shown when there is no app icon.
    static func symbol(for location: Location) -> String {
        switch location {
        case .project: "hammer"
        case .xcode, .toolchain, .homeDot: "wrench.and.screwdriver"
        case .launchAgents: "power"
        default: "app.dashed"
        }
    }
}

/// The app's icon, or a symbol for the kind of place. Decorative: the text beside it says the same.
struct ItemIcon: View {
    @Environment(Store.self) private var store
    let row: AppRow
    let size: CGFloat

    init(item: Item, size: CGFloat) { self.init(row: .item(item), size: size) }

    init(row: AppRow, size: CGFloat) {
        self.row = row
        self.size = size
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: symbol).font(.system(size: size * 0.65)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var icon: NSImage? {
        switch row {
        case .group(let group): store.icons.icon(for: group)
        case .item(let item): store.icons.icon(for: item)
        }
    }

    private var symbol: String {
        let item = row.item ?? row.group?.items.first
        return item.map { AppIcons.symbol(for: $0.features.location) } ?? "app.dashed"
    }
}
