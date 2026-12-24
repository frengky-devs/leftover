import AppKit
import Foundation
import Testing
@testable import LeftoverApp
@testable import LeftoverCore

@MainActor
@Suite struct AppIconsTests {
    private func item(_ name: String, app: String, at location: Location) -> Item {
        Item(features: Features(path: "/Users/test/\(name)", origin: "library", location: location, name: name),
             verdict: .safe, app: app, known: true, what: "", explanation: "")
    }

    @Test func everySymbolExists() {
        for location in Location.allCases {
            let name = AppIcons.symbol(for: location)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    @Test func looksUpTheBundleIDOnceUntilCleared() {
        var asked: [String] = []
        let icons = AppIcons(folders: [], appWithID: { asked.append($0); return nil })
        let cache = item("group.com.example.App", app: "Example", at: .groupContainers)
        #expect(icons.icon(for: cache) == nil)
        #expect(icons.icon(for: cache) == nil)
        #expect(asked == ["com.example.App"])
        icons.clear()
        _ = icons.icon(for: cache)
        #expect(asked.count == 2)
    }

    @Test func findsAnAppByName() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("leftover-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Example.app"),
                                                withIntermediateDirectories: true)
        let icons = AppIcons(folders: [folder.path], appWithID: { _ in nil })
        #expect(icons.icon(for: item("Example", app: "Example", at: .caches)) != nil)
        #expect(icons.icon(for: item("Other", app: "Other", at: .caches)) == nil)
    }

    @Test func neverLooksUpProjectsXcodeFilesOrLaunchAgents() {
        var asked = 0
        let icons = AppIcons(folders: ["/System/Applications"], appWithID: { _ in asked += 1; return nil })
        for location in [Location.project, .xcode, .launchAgents] {
            #expect(icons.icon(for: item("com.example.App.\(location)", app: "Calculator", at: location)) == nil)
        }
        #expect(asked == 0)
    }
}
