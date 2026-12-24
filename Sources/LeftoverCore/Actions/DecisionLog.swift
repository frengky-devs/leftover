import Foundation

/// Appends each Keep / Trash / Delete choice, with the item's features, to a local JSON-lines file.
/// Stays on this Mac. Useful later as labelled data for improving the rules.
public struct DecisionLog: Sendable {
    public enum Action: String, Codable, Sendable {
        case keep, trash, delete
        /// Deleting failed after some of the contents were gone.
        case partialDelete = "partial_delete"
    }

    public struct Entry: Codable, Sendable {
        public let date: Date
        public let action: Action
        public let suggested: Verdict
        public let features: Features
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `~/Library/Application Support/LeftoverAI/decisions.jsonl`
    public static var standard: DecisionLog {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LeftoverAI", isDirectory: true)
        return DecisionLog(url: dir.appendingPathComponent("decisions.jsonl"))
    }

    public func record(_ item: Item, action: Action, date: Date = Date()) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = .sortedKeys
        guard var line = try? enc.encode(Entry(date: date, action: action, suggested: item.verdict, features: item.features))
        else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The log says what is on this Mac, so only the user may read it: from its first byte, and also when an
        // earlier version created it.
        let descriptor = open(url.path, O_CREAT | O_APPEND | O_WRONLY, 0o600)
        guard descriptor >= 0 else { return }
        fchmod(descriptor, 0o600)
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try? file.write(contentsOf: line)
        try? file.close()
    }

    public func entries() -> [Entry] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? dec.decode(Entry.self, from: Data($0.utf8)) }
    }
}
