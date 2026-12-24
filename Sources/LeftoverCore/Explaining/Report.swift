import Foundation

/// Exports scan results.
public enum Report {
    public static func csv(_ items: [Item]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var out = "path,verdict,app,size_mb,days_since_modified,explanation\n"
        for it in items {
            out += [q(it.features.path), it.verdict.rawValue, q(it.app), String(it.sizeMB),
                    String(it.features.daysSinceModified), q(it.explanation)].joined(separator: ",") + "\n"
        }
        return out
    }

    public struct Row: Codable {
        public let verdict: Verdict
        public let app: String
        public let what: String
        public let explanation: String
        public let features: Features
    }

    public static func json(_ items: [Item]) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(items.map {
            Row(verdict: $0.verdict, app: $0.app, what: $0.what, explanation: $0.explanation, features: $0.features)
        })
    }
}
