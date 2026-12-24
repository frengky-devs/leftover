import Foundation

/// What the last finished scan measured. Only facts are stored: suggestions are worked out again when it is read,
/// so new rules and the user's choices count.
public struct SavedScan: Codable, Sendable {
    public static let currentVersion = 1

    public var version = SavedScan.currentVersion
    public var date: Date
    public var features: [Features]

    public init(date: Date, features: [Features]) {
        self.date = date
        self.features = features
    }
}

/// Keeps the last scan in one file that only the user can read. It stays on this Mac.
public struct ScanStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `~/Library/Application Support/LeftoverAI/last-scan.json`
    public static var standard: ScanStore {
        ScanStore(url: DecisionLog.standard.url.deletingLastPathComponent().appendingPathComponent("last-scan.json"))
    }

    /// Replaces the saved scan in one step, so a reader never sees half of it.
    public func save(_ scan: SavedScan) throws {
        let data = try JSONEncoder().encode(scan)
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".last-scan-\(UUID().uuidString)").path
        // Private from the start: writing first and changing the mode later would leave a gap.
        let descriptor = open(temporary, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        do {
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try file.write(contentsOf: data)
            try file.close()
            guard rename(temporary, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } catch {
            unlink(temporary)
            throw error
        }
    }

    /// The saved scan without the items that are gone. Nil when there is none or it can't be used.
    public func load() -> SavedScan? {
        guard let data = try? Data(contentsOf: url), var scan = try? JSONDecoder().decode(SavedScan.self, from: data),
              scan.version == SavedScan.currentVersion else { return nil }
        scan.features.removeAll { !Self.exists($0.path) }
        return scan
    }

    public func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Looks at the entry itself, so a link whose target is gone still exists.
    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
}
