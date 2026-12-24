import Foundation
import Testing
@testable import LeftoverApp
@testable import LeftoverCore

/// What the list shows in both modes, and what the menu commands act on.
@MainActor
@Suite struct ListTests {
    let fx: Fixture
    var store: Store { fx.store }

    init() throws { fx = try Fixture() }

    private func item(_ name: String, app: String, _ verdict: Verdict = .safe) -> Item {
        Item(features: Features(path: fx.home + "/" + name, origin: "library", location: .caches, name: name),
             verdict: verdict, app: app, known: true, what: "", explanation: "")
    }

    private func fill() {
        store.items = [item("a1", app: "Alpha"), item("a2", app: "Alpha", .keep), item("a3", app: "Alpha", .review),
                       item("b", app: "Beta")]
        store.list.filter = .all
    }

    @Test func groupsFollowTheFilterAndTheSearch() {
        fill()
        #expect(Set(store.rows(byApp: true).map(\.id)) == ["app:Alpha", fx.home + "/b"])
        #expect(store.rows(byApp: false).count == 4)
        store.list.filter = .verdict(.safe) // one item of each app
        #expect(store.rows(byApp: true).allSatisfy { $0.group == nil })
        store.list.filter = .all
        store.list.search = "alp"
        #expect(store.rows(byApp: true).map(\.id) == ["app:Alpha"])
    }

    @Test func groupsStartClosedAndOpenWhileSearching() {
        let list = store.list
        #expect(!list.isOpen("app:Alpha"))
        list.search = "a"
        #expect(list.isOpen("app:Alpha"))
        list.setOpen("app:Alpha", false)
        #expect(!list.isOpen("app:Alpha"))
        list.search = ""
        #expect(!list.isOpen("app:Alpha"))
        list.search = "b"
        #expect(list.isOpen("app:Alpha"))
    }

    @Test func highlightSurvivesSwitchingModes() {
        fill()
        store.list.selection = fx.home + "/a1"
        store.keepHighlight(byApp: true)
        #expect(store.highlighted(byApp: true)?.item?.name == "a1")
        store.list.selection = "app:Alpha"
        store.keepHighlight(byApp: false)
        #expect(store.list.selection == nil)
    }

    @Test func commandsActOnCheckedItemsOrElseTheHighlightedRow() {
        fill()
        #expect(store.commandItems(byApp: true).isEmpty)
        store.list.selection = "app:Alpha"
        #expect(Set(store.commandItems(byApp: true).map(\.name)) == ["a1", "a3"])
        store.list.selection = fx.home + "/a2"
        #expect(store.commandItems(byApp: false).isEmpty) // Keep
        store.list.selection = fx.home + "/a1"
        #expect(store.commandItems(byApp: false).map(\.name) == ["a1"])
        #expect(store.commandItems(byApp: true).isEmpty) // inside a closed group
        store.list.filter = .verdict(.review)
        #expect(store.commandItems(byApp: false).isEmpty) // not in this list
        store.checked = [fx.home + "/b"]
        #expect(store.commandItems(byApp: false).map(\.name) == ["b"])
    }

    @Test func countsPrivateFolders() {
        fill()
        #expect(store.privateFolders == 0)
        var features = store.items[0].features
        features.needsFullDiskAccess = true
        store.items.append(Item(features: features, verdict: .keep, app: "", known: false, what: "", explanation: ""))
        #expect(store.privateFolders == 1)
    }
}
