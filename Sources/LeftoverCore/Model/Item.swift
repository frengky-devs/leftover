import Foundation

/// A scanned candidate with its suggestion and explanation, ready to show.
public struct Item: Identifiable, Hashable, Sendable {
    public let features: Features
    public var verdict: Verdict
    /// The app or tool it belongs to, or "Unknown".
    public let app: String
    /// The app came from the known-apps table rather than a guess.
    public let known: Bool
    public let what: String
    public let explanation: String
    /// The part of the explanation before the verdict sentence.
    public let facts: String
    /// User data it may hold, from the known-apps table. Empty when none is known.
    public let data: String

    public init(features: Features, verdict: Verdict, app: String, known: Bool, what: String, explanation: String,
                facts: String = "", data: String = "") {
        self.features = features
        self.verdict = verdict
        self.app = app
        self.known = known
        self.what = what
        self.explanation = explanation
        self.facts = facts
        self.data = data
    }

    public var id: String { features.path }
    /// The name to show. Matching uses `features.name`.
    public var name: String { features.label ?? features.name }
    /// The name people know: the app, or the item's own name when the app says little about it.
    public var title: String {
        let ownName = ["Unknown", "Project build"].contains(app) || features.label != nil
            || [.project, .xcode, .launchAgents].contains(features.location)
        return ownName ? name : app
    }
    public var sizeMB: Double { features.sizeMB }
    /// "2.1 GB", or "2.1 GB+" when counting stopped early.
    public var sizeText: String { Format.size(sizeMB) + (features.capped ? "+" : "") }
    /// Days since last change, with unknown sorted last.
    public var days: Double { features.daysSinceModified < 0 ? .greatestFiniteMagnitude : features.daysSinceModified }

    /// Where it is, for display. Project items show their project folder rather than a generic label.
    public func displayLocation(projectRoots: [String] = ScanRoots.defaultProjectRootPaths) -> String {
        guard features.location == .project else { return features.location.displayPath }
        var parent = (features.path as NSString).deletingLastPathComponent
        if let root = projectRoots.first(where: { parent.hasPrefix($0 + "/") }) {
            parent = String(parent.dropFirst(root.count + 1))
        }
        let parts = parent.split(separator: "/")
        return parts.count > 3 ? "…/" + parts.suffix(3).joined(separator: "/") : parent
    }

    /// The line under `title`: where it is, after its own name when the title is the app.
    public func detail(projectRoots: [String] = ScanRoots.defaultProjectRootPaths) -> String {
        let location = displayLocation(projectRoots: projectRoots)
        return title == name ? location : "\(name) · \(location)"
    }

    /// The same item after the user chose to keep it.
    public func keptByUser() -> Item {
        // A guess that it is left over does not belong next to "Keep".
        let facts = [Explainer.leftoverGuess, Explainer.unmatched].reduce(facts) {
            $0.replacingOccurrences(of: " " + $1, with: "")
        }
        let text = (facts.isEmpty ? "" : facts + " ") + (data.isEmpty ? "" : "It may hold \(data). ")
            + "Keep. You chose to keep it."
        return Item(features: features, verdict: .keep, app: app, known: known, what: what,
                    explanation: text, facts: facts, data: data)
    }

    /// Drops items that are inside another item of the list: they move together with it. Keeps the order.
    public static func topLevel(_ items: [Item]) -> [Item] {
        // Slices rather than NSString paths: lists have thousands of items, and views ask for totals often.
        let paths = Set(items.map { $0.features.path[...] })
        return items.filter { item in
            var parent = item.features.path[...]
            while let slash = parent.utf8.lastIndex(of: UInt8(ascii: "/")), slash > parent.startIndex {
                parent = parent[..<slash]
                if paths.contains(parent) { return false }
            }
            return true
        }
    }

    public static func == (a: Item, b: Item) -> Bool {
        a.verdict == b.verdict && a.features == b.features && a.explanation == b.explanation
    }
    public func hash(into h: inout Hasher) { h.combine(id) }
}
