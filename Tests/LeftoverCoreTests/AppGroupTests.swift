import Foundation
import Testing
@testable import LeftoverCore

@Suite struct AppGroupTests {
    private func item(_ path: String, app: String, _ mb: Double, _ verdict: Verdict = .safe, days: Double = 5) -> Item {
        var f = Features(path: path, origin: "library", location: .caches, name: (path as NSString).lastPathComponent)
        f.sizeMB = mb
        f.daysSinceModified = days
        return Item(features: f, verdict: verdict, app: app, known: true, what: "", explanation: "")
    }

    @Test func unknownAndSingleItemsAreNotGrouped() {
        let rows = AppRow.byApp([
            item("/a", app: "Unknown", 9), item("/b", app: "Unknown", 1), item("/c", app: "Solo", 5),
            item("/d", app: "Pair", 2), item("/e", app: "Pair", 4),
        ])
        #expect(rows.map(\.id) == ["/a", "app:Pair", "/c", "/b"])
        #expect(rows[1].group?.items.map(\.id) == ["/e", "/d"])
        #expect(rows[1].title == "Pair" && rows[1].what.isEmpty)
    }

    @Test func totalsCountNestedItemsOnceAndTheNewestChangeCounts() {
        let group = AppGroup(app: "X", items: [item("/a/in", app: "X", 3, days: 2), item("/a", app: "X", 10, days: -1),
                                               item("/b", app: "X", 4, days: 40)])
        #expect(group.sizeMB == 14)
        #expect(group.days == 2)
        #expect(AppGroup(app: "X", items: [item("/a", app: "X", 1, days: -1)]).days == .greatestFiniteMagnitude)
    }

    @Test func groupsAndItemsSortTogether() {
        let rows = AppRow.byApp([item("/a", app: "Zed", 1, days: 1), item("/b", app: "Zed", 1, days: 90),
                                 item("/c", app: "Abc", 5, days: 30)])
        #expect(rows.sorted(using: KeyPathComparator(\AppRow.title)).map(\.title) == ["Abc", "Zed"])
        #expect(rows.sorted(using: KeyPathComparator(\AppRow.days)).map(\.title) == ["Zed", "Abc"])
        #expect(rows.sorted(using: KeyPathComparator(\AppRow.sizeMB)).map(\.title) == ["Zed", "Abc"])
    }

    @Test func suggestionIsShownOnlyWhenShared() {
        let a = item("/a", app: "X", 1), b = item("/b", app: "X", 1), c = item("/c", app: "X", 1, .review)
        #expect(AppGroup(app: "X", items: [a, b]).sharedVerdict == .safe)
        #expect(AppGroup(app: "X", items: [a, c]).sharedVerdict == nil)
    }

    @Test func checkboxLeavesOutKeepItems() {
        let group = AppGroup(app: "X", items: [item("/a", app: "X", 1), item("/b", app: "X", 1, .review),
                                               item("/k", app: "X", 1, .keep)])
        #expect(group.checkState(in: ["/other"]) == .none)
        #expect(group.checkState(in: ["/a"]) == .some)
        #expect(group.checkState(in: ["/a", "/b"]) == .all)
        #expect(group.toggling(["/other"]) == ["/other", "/a", "/b"])
        #expect(group.toggling(["/a"]) == ["/a", "/b"])
        #expect(group.toggling(["/a", "/b", "/other"]) == ["/other"])

        let kept = AppGroup(app: "X", items: [item("/k", app: "X", 1, .keep), item("/l", app: "X", 1, .keep)])
        #expect(kept.selectable.isEmpty)
        #expect(kept.checkState(in: ["/k"]) == .none)
        #expect(kept.toggling([]).isEmpty)
    }

    @Test func strictness() {
        #expect(Verdict.keep.isStricter(than: .review) && Verdict.review.isStricter(than: .safe))
        #expect(!Verdict.safe.isStricter(than: .safe) && !Verdict.review.isStricter(than: .keep))
    }
}
