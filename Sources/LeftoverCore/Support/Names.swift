import Foundation

/// Helpers for comparing folder names with app, tool and system names.
public enum Names {
    /// Lowercase ASCII letters and digits only: "Google Chrome" → "googlechrome".
    public static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
    }

    /// Removes a team-ID prefix, a `group.` prefix and a file extension:
    /// "UBF8T346G9.Office" → "Office", "group.net.example.App" → "net.example.App", "com.foo.plist" → "com.foo".
    public static func stripDecorations(_ name: String) -> String {
        var n = name.replacingOccurrences(of: #"^[A-Z0-9]{10}\."#, with: "", options: .regularExpression)
        n = n.replacingOccurrences(of: #"^group\."#, with: "", options: .regularExpression)
        n = n.replacingOccurrences(of: #"\.(plist|binarycookies|savedState)$"#, with: "", options: .regularExpression)
        return n
    }

    /// The distinctive part of a name, used to match daemons and tools:
    /// "com.apple.familycircled" → "familycircle", "askpermissiond.plist" → "askpermission".
    public static func core(_ name: String) -> String {
        let stripped = stripDecorations(name)
        var core = stripped.contains(".")
            ? normalize(String(stripped.split(separator: ".").last ?? ""))
            : normalize(stripped)
        let trimmed = core.replacingOccurrences(of: "(db|d|agent|helper|service)$", with: "", options: .regularExpression)
        if !trimmed.isEmpty { core = trimmed }
        return core
    }

    private static let bundleID = try! NSRegularExpression(
        pattern: #"^(?:[A-Z0-9]{10}\.)?(?:group\.)?[a-z0-9-]+(\.[A-Za-z0-9_-]+){1,}$"#)

    /// Looks like a reverse-DNS bundle identifier.
    public static func isBundleID(_ name: String) -> Bool {
        bundleID.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// A readable app name from a bundle ID: "com.proxyman.NSProxy" → "NSProxy (com.proxyman)".
    public static func appName(fromBundleID name: String) -> String? {
        let parts = stripDecorations(name).split(separator: ".").map(String.init)
        guard parts.count >= 3, let last = parts.last else { return nil }
        return "\(last) (\(parts.dropLast().joined(separator: ".")))"
    }
}
