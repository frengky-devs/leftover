import Foundation

/// Finding and comparing version numbers in folder names and config files.
public enum Versions {
    private static let regex = try! NSRegularExpression(pattern: #"(\d+\.\d+(?:\.\d+)?)"#)

    /// All versions in a string: "kotlin-native-2.0.21 and v24.1" → ["2.0.21", "24.1"].
    public static func find(in s: String) -> [String] {
        regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { String(s[$0]) }
        }
    }

    /// Numeric key for comparing: "2.10.1" → [2, 10, 1].
    public static func key(_ v: String) -> [Int] { v.split(separator: ".").compactMap { Int($0) } }

    /// The newest of several versions, compared numerically.
    public static func newest(_ versions: [String]) -> String? {
        versions.max { key($0).lexicographicallyPrecedes(key($1)) }
    }

    /// How often a project config text mentions a version, as a quoted value, an assignment or a path part.
    public static func mentions(of v: String, in text: String) -> Int {
        let count = { (needle: String) in text.components(separatedBy: needle).count - 1 }
        // "=2.0" must not count inside "=2.0.21".
        let assigned = text.components(separatedBy: "=" + v).dropFirst().filter { rest in
            rest.range(of: #"^\.?[0-9]"#, options: .regularExpression) == nil
        }.count
        return min(count("\"" + v + "\"") + assigned + count("-" + v + "-"), 50)
    }
}
