import Foundation

/// Where to look. Injectable so tests can scan a temporary folder instead of the real home folder.
public struct ScanRoots: Sendable {
    public var home: String
    /// Folders searched for project build output (`build/`, `node_modules/`, …). Missing ones are skipped.
    public var projectRoots: [String]

    public init(home: String, projectRoots: [String]) {
        self.home = home
        self.projectRoots = projectRoots
    }

    public static var homePath: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// Common places people keep code.
    public static var defaultProjectRootPaths: [String] {
        ["Documents", "Developer", "Projects", "Code", "code", "src", "workspace", "dev"].map { homePath + "/" + $0 }
    }

    /// The real home folder and every default project root that exists.
    public static var standard: ScanRoots {
        ScanRoots(home: homePath, projectRoots: distinct(defaultProjectRootPaths))
    }

    /// The paths that exist, each folder once: on most Macs `Code` and `code` are the same one, and listing it
    /// under two names would let a choice made for one name miss the other.
    static func distinct(_ paths: [String]) -> [String] {
        var seen = Set<FileIdentity>()
        return paths.filter { path in FileIdentity(of: path).map { seen.insert($0).inserted } ?? false }
    }

    var library: String { home + "/Library" }
}

/// Folder layout knowledge shared by the scanner pieces.
enum Layout {
    static let libraryLocations: [(folder: String, location: Location)] = [
        ("Application Support", .appSupport), ("Caches", .caches), ("Containers", .containers),
        ("Group Containers", .groupContainers), ("Logs", .logs), ("HTTPStorages", .httpStorages),
        ("Saved Application State", .savedState), ("Preferences", .preferences), ("WebKit", .webKit),
    ]

    /// Tool folders whose children are listed one by one (versions, caches, emulators).
    static let toolchainParents = [
        ".gradle", ".konan", ".cache", ".nvm/versions/node", ".rustup/toolchains", ".android/avd",
        "Library/Android/sdk/system-images", "Library/Android/sdk", ".npm",
    ]

    /// Xcode's and the iOS Simulator's folders whose subfolders are listed one by one.
    /// `Xcode/Archives` is left out on purpose: archives are needed to read crash reports of shipped apps.
    static let xcodeParents = [
        "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
        "Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport",
        "Library/Developer/Xcode/tvOS DeviceSupport", "Library/Developer/Xcode/visionOS DeviceSupport",
        "Library/Developer/CoreSimulator/Devices", "Library/Developer/XCTestDevices",
    ]

    static let artifactNames: Set<String> = [
        "build", ".gradle", ".kotlin", "node_modules", "target", "dist", ".next", "DerivedData", "Pods",
        ".venv", "venv", "__pycache__", ".dart_tool", ".build",
    ]

    private static let gradleFiles: Set<String> = [
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
    ]

    /// The files next to a build folder that show which tool makes it. A name that starts with "*" is an ending.
    static let buildFiles: [String: Set<String>] = [
        "build": gradleFiles.union(["pubspec.yaml"]), ".gradle": gradleFiles, ".kotlin": gradleFiles,
        "node_modules": ["package.json"], "dist": ["package.json"], ".next": ["package.json"],
        "target": ["Cargo.toml", "pom.xml", "build.sbt"], "Pods": ["Podfile"], ".build": ["Package.swift"],
        ".dart_tool": ["pubspec.yaml"], "DerivedData": ["*.xcodeproj", "*.xcworkspace", "Package.swift"],
        ".venv": ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"],
        "venv": ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"],
        "__pycache__": ["*.py"],
    ]

    /// Whether one of the names next to a build folder belongs to the tool that makes such a folder.
    static func hasMatchingBuildFile(_ folder: String, siblings: [String]) -> Bool {
        let wanted = buildFiles[folder] ?? []
        let endings = wanted.filter { $0.hasPrefix("*") }.map { String($0.dropFirst()) }
        return siblings.contains { name in wanted.contains(name) || endings.contains(where: name.hasSuffix) }
    }

    /// Extensions of documents, archives, keys, keystores and packages. Text files are left out: libraries are full of them.
    static let valuableExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "odt", "ods", "odp", "pages", "numbers",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "iso",
        "key", "pem", "p8", "p12", "pfx", "ppk", "gpg", "asc", "kdbx", "keystore", "jks", "mobileprovision",
        "apk", "aab", "ipa", "pkg",
    ]

    /// Compressed copies that web build tools write next to the originals.
    private static let compressedOutput = [
        ".js.gz", ".mjs.gz", ".css.gz", ".html.gz", ".svg.gz", ".map.gz", ".json.gz", ".pack.gz", ".wasm.gz",
    ]

    /// Whether a file in a build folder may be something a new build does not bring back.
    static func isValuable(_ file: String) -> Bool {
        let name = file.lowercased()
        let ext = (name as NSString).pathExtension
        guard valuableExtensions.contains(ext) else { return false }
        // Python's copy of the public web certificates, in every virtual environment.
        if name == "cacert.pem" { return false }
        if ext == "gz" { return !compressedOutput.contains(where: name.hasSuffix) }
        // Every Android build makes these; only a release is signed with the developer's own key.
        if ext == "apk" { return !name.contains("-debug") && !name.contains("-unsigned") }
        return true
    }

    /// Files that pin tool versions in projects.
    static let versionFiles: Set<String> = [
        "libs.versions.toml", "build.gradle", "build.gradle.kts", "gradle-wrapper.properties", ".nvmrc",
        ".node-version", "package.json", "rust-toolchain", "rust-toolchain.toml", ".tool-versions", ".sdkmanrc",
        "gradle.properties",
    ]

    /// The ones that hold bare versions, such as "v22.11.0" or "nodejs 22.11.0", without quotes or "=".
    static let bareVersionFiles: Set<String> = [".nvmrc", ".node-version", "rust-toolchain", ".tool-versions"]

    static let fileGroups: [(group: String, extensions: Set<String>)] = [
        ("build", [".class", ".o", ".jar", ".dex", ".klib", ".a", ".so", ".dylib", ".bin", ".map", ".knm", ".pcm",
                   ".swiftmodule", ".swiftdoc", ".pyc", ".tab", ".values", ".keys", ".len", ".at", ".i", ".s",
                   ".kotlin_module", ".lock", ".d", ".dia"]),
        ("db", [".sqlite", ".db", ".sqlite3", ".realm", ".ldb", ".sqlite-wal", ".sqlite-shm", ".db-wal", ".db-shm",
                ".storedata", ".leveldb"]),
        ("media", [".jpg", ".jpeg", ".png", ".gif", ".heic", ".mp4", ".mov", ".m4a", ".mp3", ".opus", ".webp", ".wav",
                   ".aac", ".webm"]),
        ("doc", [".md", ".txt", ".pdf", ".docx", ".xlsx", ".pptx", ".rtf", ".pages", ".numbers", ".key", ".csv",
                 ".canvas"]),
        ("code", [".kt", ".kts", ".swift", ".java", ".ts", ".tsx", ".js", ".jsx", ".py", ".go", ".rs", ".c", ".cpp",
                  ".h", ".m", ".dart", ".php", ".rb"]),
        ("config", [".json", ".plist", ".xml", ".yaml", ".yml", ".toml", ".ini", ".conf", ".cfg"]),
        ("log", [".log", ".ips", ".crash", ".diag"]),
    ]

    /// Which group a file extension (with dot, lowercase) belongs to.
    static let groupByExtension: [String: String] = {
        var m: [String: String] = [:]
        for (g, exts) in fileGroups { for e in exts where m[e] == nil { m[e] = g } }
        return m
    }()
}
