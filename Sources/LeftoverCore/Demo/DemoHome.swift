import Foundation

/// A made-up home folder for screenshots and trying the app safely.
/// Nothing in it comes from the Mac it runs on: folders, apps and versions are all fixed.
public enum DemoHome {
    /// Where the demo home is created: a temporary folder, recreated on every launch.
    public static var defaultLocation: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LeftoverDemo", isDirectory: true)
    }

    struct Entry {
        let path: String
        let megabytes: Int
        let daysAgo: Double
        var fileName = "data.bin"
    }

    static let entries: [Entry] = [
        // Apps that are still installed
        Entry(path: "Library/Caches/com.tinyspeck.slackmacgap", megabytes: 18, daysAgo: 0.2, fileName: "Cache.db"),
        Entry(path: "Library/Application Support/Slack", megabytes: 9, daysAgo: 0.2, fileName: "storage.sqlite"),
        Entry(path: "Library/Caches/com.google.Chrome", megabytes: 24, daysAgo: 1),
        // An editor that was uninstalled
        Entry(path: "Library/Application Support/Windsurf", megabytes: 36, daysAgo: 210, fileName: "state.sqlite"),
        Entry(path: ".windsurf", megabytes: 7, daysAgo: 210, fileName: "argv.json"),
        Entry(path: "Library/Caches/com.exafunction.windsurf", megabytes: 14, daysAgo: 210),
        Entry(path: "Library/Saved Application State/com.exafunction.windsurf.savedState", megabytes: 1, daysAgo: 210),
        // A photo app that was uninstalled
        Entry(path: "Library/Containers/com.example.PhotoStudio", megabytes: 12, daysAgo: 400, fileName: "library.heic"),
        Entry(path: "Library/Caches/com.example.PhotoStudio", megabytes: 21, daysAgo: 400, fileName: "thumbnails.cache"),
        Entry(path: "Library/Saved Application State/com.example.PhotoStudio.savedState", megabytes: 1, daysAgo: 400),
        Entry(path: "Library/Logs/JetBrains", megabytes: 4, daysAgo: 95, fileName: "idea.log"),
        // Developer tools
        Entry(path: "Library/Caches/Homebrew", megabytes: 26, daysAgo: 12, fileName: "downloads/package.bottle"),
        Entry(path: ".gradle/caches", megabytes: 30, daysAgo: 20),
        Entry(path: ".gradle/jdks", megabytes: 20, daysAgo: 120),
        Entry(path: ".npm/_cacache", megabytes: 15, daysAgo: 8),
        Entry(path: ".nvm/versions/node/v18.20.4", megabytes: 16, daysAgo: 300, fileName: "bin/node"),
        Entry(path: ".nvm/versions/node/v22.11.0", megabytes: 17, daysAgo: 30, fileName: "bin/node"),
        Entry(path: ".android/avd/Pixel_8_API_35.avd", megabytes: 35, daysAgo: 60, fileName: "userdata.img"),
        // Projects with build output
        Entry(path: "Projects/weather-app/node_modules", megabytes: 22, daysAgo: 5, fileName: "react/index.js"),
        Entry(path: "Projects/weather-app/dist", megabytes: 10, daysAgo: 5, fileName: "main.js"),
        Entry(path: "Projects/recipe-box/app/build", megabytes: 28, daysAgo: 45, fileName: "outputs/classes.dex"),
    ]

    /// The build file of each project and where it is.
    private static let buildFiles = [
        (project: "weather-app", path: "package.json", text: "{ \"name\": \"weather-app\" }\n"),
        (project: "recipe-box", path: "app/build.gradle.kts", text: "plugins { id(\"com.android.application\") }\n"),
    ]

    /// The free space and size the demo shows, in bytes. The disk of this Mac is not read.
    public static let disk: (free: Int64, total: Int64) = (212_000_000_000, 500_000_000_000)

    /// What the demo pretends is installed, running and in use.
    public static var context: ScanContext {
        var c = ScanContext()
        c.installedIDs = ["com.tinyspeck.slackmacgap", "com.google.chrome"]
        c.installedNames = ["slack", "googlechrome", "chrome"]
        c.runningNames = ["slack"]
        c.cliNames = ["node", "npm", "gradle"]
        c.projectConfigText = "\"node\": \"22.11.0\""
        c.activeVersions = ["22.11.0"]
        return c
    }

    /// Creates the demo home (replacing an old one) and returns where to scan.
    /// - Parameter scale: multiplies every size; tests pass a small value to stay fast.
    public static func create(at root: URL = defaultLocation, scale: Double = 1) throws -> ScanRoots {
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        let home = root.appendingPathComponent("home")
        for e in entries {
            let file = home.appendingPathComponent(e.path).appendingPathComponent(e.fileName)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Random bytes, so APFS stores the full size and the scan reports it.
            var bytes = Data(count: max(1, Int(Double(e.megabytes * 1_048_576) * scale)))
            bytes.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            try bytes.write(to: file)
            let date = Date().addingTimeInterval(-e.daysAgo * 86400)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        // Make the projects Git repositories that ignore their build output.
        let git = DeveloperTools.git()
        for file in buildFiles {
            let project = home.appendingPathComponent("Projects/" + file.project)
            try file.text.write(to: project.appendingPathComponent(file.path), atomically: true, encoding: .utf8)
            try "node_modules/\ndist/\nbuild/\n".write(to: project.appendingPathComponent(".gitignore"),
                                                     atomically: true, encoding: .utf8)
            if let git { _ = Shell.run(git, ["init", "-q", project.path]) }
        }
        // The real path (/private/var/…, not /var/…), so it matches the paths folder enumeration returns.
        let path = realpath(home.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? home.path
        return ScanRoots(home: path, projectRoots: [path + "/Projects"])
    }
}
