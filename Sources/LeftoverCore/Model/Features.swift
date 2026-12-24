/// Where a candidate was found. Raw values are stable: they are stored in the decision log.
public enum Location: String, Codable, CaseIterable, Sendable {
    case appSupport = "appsupport"
    case caches
    case containers
    case groupContainers = "groupcontainers"
    case logs
    case httpStorages = "httpstorages"
    case savedState = "savedstate"
    case preferences = "prefs"
    case webKit = "webkit"
    /// A hidden folder directly in the home folder, such as `~/.gradle`.
    case homeDot = "home_dot"
    /// A version, cache or emulator inside a developer tool folder, such as `~/.nvm/versions/node/v22.1.0`.
    case toolchain
    /// A build-output folder inside a project, such as `build/` or `node_modules/`.
    case project
    /// Files Xcode and the iOS Simulator keep in `~/Library/Developer`.
    case xcode
    /// A `.plist` in `~/Library/LaunchAgents` that starts a program at login.
    case launchAgents = "launchagents"

    /// Developer-tool locations where recent activity means "in use".
    public var isDeveloperTool: Bool { self == .homeDot || self == .toolchain }

    /// Path shown to the user.
    public var displayPath: String {
        switch self {
        case .appSupport: "~/Library/Application Support"
        case .caches: "~/Library/Caches"
        case .containers: "~/Library/Containers"
        case .groupContainers: "~/Library/Group Containers"
        case .logs: "~/Library/Logs"
        case .httpStorages: "~/Library/HTTPStorages"
        case .savedState: "~/Library/Saved Application State"
        case .preferences: "~/Library/Preferences"
        case .webKit: "~/Library/WebKit"
        case .homeDot: "~"
        case .toolchain: "Developer tools"
        case .project: "Projects"
        case .xcode: "~/Library/Developer"
        case .launchAgents: "~/Library/LaunchAgents"
        }
    }

    /// What a folder in this location usually holds, when nothing more specific is known.
    public var genericDescription: String {
        switch self {
        case .caches: "cache files"
        case .logs: "log files"
        case .preferences: "a preferences file"
        case .containers: "sandboxed app data"
        case .groupContainers: "data shared between an app's parts"
        case .appSupport: "app data"
        case .httpStorages: "web cookies saved by an app"
        case .webKit: "web data saved by an app"
        case .savedState: "saved window positions"
        case .homeDot: "a hidden folder in your home folder"
        case .toolchain: "developer tool files"
        case .project: "project files"
        case .xcode: "Xcode files"
        case .launchAgents: "a background program that starts at login"
        }
    }
}

/// Facts measured about one candidate folder or file. Everything a verdict or explanation is based on.
public struct Features: Codable, Hashable, Sendable {
    public var path: String
    /// Which scan root produced it: "library", "home", "project", or the folder it is in, relative to the
    /// home folder, such as ".gradle".
    public var origin: String
    public var location: Location
    public var name: String

    // How the name relates to the system
    public var isBundleID = false
    public var isApple = false
    /// 1 = exact bundle-ID match with an installed app, 2 = fuzzy name match, 0 = none.
    public var installedMatch = 0
    /// The name is the start of an installed app's name ("Google" → "Google Chrome").
    public var vendorPrefixMatch = false
    public var systemComponent = false
    public var cliTool = false
    public var appRunning = false
    public var nameHasCache = false
    public var isArtifactName = false

    // Project facts
    /// A file next to it belongs to the tool that makes such a folder, such as `Cargo.toml` for `target`.
    public var siblingBuildFile = false
    public var gitIgnored = false
    public var hasGit = false

    // Contents
    public var readable = true
    public var isFile = false
    public var sizeMB = 0.0
    public var files = 0
    public var dirs = 0
    /// Counting stopped early; size and file counts are lower bounds.
    public var capped = false
    /// Days since the newest file inside changed; -1 when unknown.
    public var daysSinceModified = -1.0
    public var cacheDirs = 0
    /// Share of files per type group: build, db, media, doc, code, config, log.
    public var fileMix: [String: Double] = [:]

    // Versioned tools (Node, Rust, Kotlin/Native, Android images)
    public var hasVersion = false
    public var versionInProjects = 0
    public var isActiveVersion = false
    public var isNewestVersion = false
    public var isDevToolHome = false

    // Optional, so saved scans and lines written to the decision log before these existed can still be read.
    /// A readable name when the real one says nothing, such as "iPhone 17 (iOS 26.1)" for a simulator.
    public var label: String?
    /// The program a launch agent starts.
    public var program: String?
    /// Whether that program is gone; nil when it could not be checked.
    public var programMissing: Bool?
    /// The list of installed apps may be incomplete, so "no installed app matches" proves little.
    public var appListIncomplete: Bool?
    /// macOS privacy protection stopped Leftover from listing the folder; Full Disk Access would allow it.
    /// Nil for ordinary permission problems, which it would not solve.
    public var needsFullDiskAccess: Bool?
    /// The file or folder that was measured. Nil in facts saved before it was recorded.
    public var identity: FileIdentity?
    /// Something inside could not be read, so the facts are incomplete.
    public var partlyUnreadable: Bool?
    /// Documents, archives, keys, keystores and signed packages inside. Nil when nobody looked.
    public var valuableFiles: Int?
    /// Another app from the same maker is installed.
    public var vendorInstalled: Bool?
    /// Some projects could not be read, so one may need this version after all.
    public var projectListIncomplete: Bool?

    public init(path: String, origin: String, location: Location, name: String) {
        self.path = path
        self.origin = origin
        self.location = location
        self.name = name
    }

    public func mix(_ group: String) -> Double { fileMix[group] ?? 0 }

    /// Changed within the last `days` days.
    public func changed(within days: Double) -> Bool { daysSinceModified >= 0 && daysSinceModified < days }
}
