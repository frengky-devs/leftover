import Foundation

/// One entry of `known_apps.json`: what a folder belongs to and what removing it means.
public struct KnownApp: Codable, Hashable, Sendable {
    /// Case-insensitive regular expression matched against the folder name.
    public let pattern: String
    public let app: String
    public let what: String
    /// User data it may hold, such as "chat history". Empty when it holds none.
    public let data: String
    /// What happens after removal, such as "Gradle downloads them again on the next build."
    public let rebuild: String
    /// Always keep, whatever the rules say.
    public var keep: Bool?
    /// Only match in these locations. Nil matches folders of apps and tools anywhere.
    public var locations: [Location]?

    public init(pattern: String, app: String, what: String, data: String, rebuild: String, keep: Bool? = nil,
                locations: [Location]? = nil) {
        self.pattern = pattern
        self.app = app
        self.what = what
        self.data = data
        self.rebuild = rebuild
        self.keep = keep
        self.locations = locations
    }
}

/// The known-apps table. The first matching pattern wins.
public struct KnownApps: @unchecked Sendable {
    // NSRegularExpression is immutable and thread-safe.
    private let table: [(regex: NSRegularExpression, entry: KnownApp)]

    public var entries: [KnownApp] { table.map(\.entry) }

    public enum LoadError: Error, CustomStringConvertible {
        case invalidPattern(String)
        case missingTable
        case malformed(String)

        public var description: String {
            switch self {
            case .invalidPattern(let p): "known_apps.json has an invalid pattern: \(p)"
            case .missingTable: "known_apps.json was not found"
            case .malformed(let why): "known_apps.json can't be read: \(why)"
            }
        }
    }

    public init(entries: [KnownApp]) throws {
        table = try entries.map { e in
            guard let r = try? NSRegularExpression(pattern: e.pattern, options: .caseInsensitive) else {
                throw LoadError.invalidPattern(e.pattern)
            }
            return (r, e)
        }
    }

    public init(contentsOf url: URL) throws {
        struct File: Decodable { let entries: [KnownApp] }
        let entries: [KnownApp]
        do {
            entries = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).entries
        } catch {
            throw LoadError.malformed("\(error)")
        }
        try self.init(entries: entries)
    }

    /// The table shipped with Leftover. Inside the `.app` it is read from `Contents/Resources`;
    /// with `swift run` and in tests it comes from the package's resource bundle.
    public static func bundled() throws -> KnownApps {
        if let url = Bundle.main.url(forResource: "known_apps", withExtension: "json") {
            return try KnownApps(contentsOf: url)
        }
        guard let url = Bundle.module.url(forResource: "known_apps", withExtension: "json") else { throw LoadError.missingTable }
        return try KnownApps(contentsOf: url)
    }

    /// - Parameter location: Where the folder is. Entries limited to locations match only when one of theirs is passed.
    ///   Xcode folders are named after projects and launch agents after what they start, so for those only
    ///   limited entries count: others would describe the wrong thing.
    public func lookup(_ name: String, at location: Location? = nil) -> KnownApp? {
        let needsLocation = location == .xcode || location == .launchAgents
        return table.first { row in
            if let allowed = row.entry.locations {
                guard let location, allowed.contains(location) else { return false }
            } else if needsLocation {
                return false
            }
            return row.regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        }?.entry
    }
}
