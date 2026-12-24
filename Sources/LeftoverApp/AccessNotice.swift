import LeftoverCore

/// What the last scan could not look into, and whether Full Disk Access would change that.
struct AccessNotice: Equatable {
    let text: String
    /// Full Disk Access may help, so the way to turn it on is offered.
    let accessHelps: Bool

    static let meaning = "Full Disk Access lets Leftover read every file on this Mac, including mail, messages and backups; "
        + "it still moves nothing until you confirm."

    /// Nil when nothing was missed.
    /// - Parameters:
    ///   - privateFolders: How many listed folders could get another suggestion if Leftover could read them.
    ///   - unreadable: Places whose contents are missing from the list.
    ///   - shorten: Turns a path into what the user sees.
    init?(privateFolders count: Int, unreadable: [UnreadableRoot], shorten: (String) -> String) {
        let denied = unreadable.filter { $0.reason == .noPermission }
        let rest = unreadable.filter { $0.reason != .noPermission }
        var parts: [String] = []
        if count > 0 {
            parts.append("macOS keeps \(Format.plural(count, "folder")) private, so \(count == 1 ? "its" : "their") size "
                + "is unknown.")
        }
        if !denied.isEmpty {
            parts.append("Leftover has no permission to read \(Self.names(denied.map { shorten($0.path) })), "
                + "so what is inside is missing from this list.")
        }
        if !rest.isEmpty {
            parts.append("Not scanned: " + Self.names(rest.map { "\(shorten($0.path)) (\($0.message))" }) + ".")
        }
        guard !parts.isEmpty else { return nil }
        accessHelps = count > 0 || !denied.isEmpty
        if accessHelps { parts.append(Self.meaning) }
        text = parts.joined(separator: " ")
    }

    private static func names(_ all: [String]) -> String {
        let shown = all.prefix(3).joined(separator: ", ")
        return all.count > 3 ? shown + " and \(all.count - 3) more" : shown
    }
}
