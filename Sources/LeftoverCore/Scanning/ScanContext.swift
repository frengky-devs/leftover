import AppKit
import Foundation

/// What the system looks like right now: installed apps, macOS components, command-line tools,
/// running processes and active tool versions. Gathered once per scan; a plain value so tests can build one.
public struct ScanContext: Sendable {
    public var installedIDs: Set<String> = []
    public var installedNames: Set<String> = []
    public var systemNames: Set<String> = []
    public var cliNames: Set<String> = []
    public var runningNames: Set<String> = []
    /// Concatenated version-pinning files from the user's projects.
    public var projectConfigText = ""
    /// Versions in use right now, plus "stable" when the Rust default is stable.
    public var activeVersions: Set<String> = []
    /// Spotlight gave no usable answer, so apps outside the usual folders may be missing.
    public var appListIncomplete = false
    /// Some projects could not be read, so "no project mentions this version" proves little.
    public var projectListIncomplete = false

    public init() {}

    /// 1 = exact bundle ID, 2 = name match, 0 = no installed app matches.
    public func installedMatch(_ name: String) -> Int {
        let base = Names.stripDecorations(name).lowercased()
        if installedIDs.contains(base) || installedIDs.contains(where: { $0.hasPrefix(base + ".") || base.hasPrefix($0 + ".") }) {
            return 1
        }
        if installedNames.contains(Names.normalize(name)) { return 2 }
        let parts = base.split(whereSeparator: { ".-_ ".contains($0) }).map(String.init).filter { $0.count > 2 }
        if let last = parts.last, installedNames.contains(Names.normalize(last)) { return 2 }
        return 0
    }
}

/// Reads the live system into a `ScanContext`.
enum ScanContextLoader {
    /// - Parameter shouldStop: Return true to stop early. What was read by then is incomplete and must not be used.
    static func load(roots: ScanRoots, shouldStop: () -> Bool = { false }, progress: (String) -> Void) -> ScanContext {
        var c = ScanContext()
        let fm = FileManager.default
        let list = { (dir: String) in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] }
        let home = roots.home

        progress("Finding installed apps…")
        let spotlight = Shell.run("/usr/bin/mdfind", ["kMDItemContentType == 'com.apple.application-bundle'"],
                                  shouldStop: shouldStop)
        let apps = findApps(spotlight: spotlight,
                            folders: ["/Applications", "/System/Applications", home + "/Applications"])
        c.appListIncomplete = apps.incomplete
        for app in apps.paths {
            if shouldStop() { return c }
            c.installedNames.insert(Names.normalize((app as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")))
            guard let info = Bundle(path: app)?.infoDictionary else { continue }
            if let id = info["CFBundleIdentifier"] as? String { c.installedIDs.insert(id.lowercased()) }
            for k in ["CFBundleName", "CFBundleExecutable", "CFBundleDisplayName"] {
                if let v = info[k] as? String { c.installedNames.insert(Names.normalize(v)) }
            }
        }

        for d in ["/System/Library/PrivateFrameworks", "/System/Library/Frameworks", "/System/Library/CoreServices",
                  "/usr/libexec", "/usr/sbin", "/usr/bin", "/System/Library/LaunchDaemons", "/System/Library/LaunchAgents",
                  "/System/Library/ExtensionKit/Extensions", "/System/Library/PreferencePanes"] {
            if shouldStop() { return c }
            for n in list(d) {
                let base = n.replacingOccurrences(of: #"\.(framework|app|plist|appex|bundle|prefPane)$"#, with: "",
                                                  options: .regularExpression)
                c.systemNames.insert(Names.normalize(base))
                c.systemNames.insert(Names.normalize(base.split(separator: ".").last.map(String.init) ?? base))
            }
        }

        // Apps opened from Finder get a minimal PATH, so add the usual tool locations.
        var pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        pathDirs += ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.cargo/bin", "/usr/local/go/bin"]
        pathDirs += list(home + "/.nvm/versions/node").map { home + "/.nvm/versions/node/\($0)/bin" }
        if shouldStop() { return c }
        for d in pathDirs { for n in list(d) { c.cliNames.insert(Names.normalize(n)) } }

        for app in NSWorkspace.shared.runningApplications {
            if let n = app.localizedName { c.runningNames.insert(Names.normalize(n)) }
            if let e = app.executableURL?.lastPathComponent { c.runningNames.insert(Names.normalize(e)) }
        }
        for l in Shell.run("/bin/ps", ["-axo", "comm="], shouldStop: shouldStop).output.split(separator: "\n") {
            c.runningNames.insert(Names.normalize((String(l) as NSString).lastPathComponent))
        }

        progress("Reading your projects (macOS may ask for access to Documents)…")
        let projects = readProjects(roots.projectRoots, home: home, shouldStop: shouldStop)
        c.projectConfigText = projects.text
        c.projectListIncomplete = projects.incomplete
        c.activeVersions = activeVersions(home: home)

        for key in [\ScanContext.installedNames, \.systemNames, \.cliNames, \.runningNames] { c[keyPath: key].remove("") }
        return c
    }

    /// Every app Spotlight knows, plus those in `folders` and one level below, which also works without Spotlight.
    static func findApps(spotlight: (status: Int32, output: String),
                         folders: [String]) -> (paths: Set<String>, incomplete: Bool) {
        // Only lines with a path: mdfind can also print warnings.
        let found = spotlight.output.split(separator: "\n").filter { $0.hasPrefix("/") }.map(String.init)
        var paths = Set(found)
        let list = { (dir: String) in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { dir + "/" + $0 }
        }
        for entry in folders.flatMap(list) {
            // Not inside an app: what it bundles is not an app of its own.
            let apps = entry.hasSuffix(".app") ? [entry] : list(entry).filter { $0.hasSuffix(".app") }
            paths.formUnion(apps)
        }
        return (paths, spotlight.status != 0 || found.isEmpty)
    }

    /// - Parameter home: Where nvm is installed, to look up pins such as "22" or "lts/*". Nil ignores those.
    static func projectConfigText(_ roots: [String], home: String? = nil) -> String {
        readProjects(roots, home: home).text
    }

    /// `incomplete` when a folder or version file could not be read.
    static func readProjects(_ roots: [String], home: String?,
                             shouldStop: () -> Bool = { false }) -> (text: String, incomplete: Bool) {
        var chunks: [String] = []
        var unreadable: [UnreadableRoot] = []
        var missedFile = false
        for root in roots {
            UnreadableRoot.walkProjects(root, home: home ?? root, shouldStop: shouldStop, unreadable: &unreadable) { url, e in
                let n = url.lastPathComponent
                if Layout.artifactNames.contains(n) || n == ".git" { e.skipDescendants(); return }
                guard Layout.versionFiles.contains(n) else { return }
                guard let s = try? String(contentsOf: url, encoding: .utf8) else { missedFile = true; return }
                let text = String(s.prefix(200_000))
                let isBare = Layout.bareVersionFiles.contains(n)
                chunks.append(isBare ? bareVersions(in: text, file: n, home: home) : text)
            }
        }
        return (chunks.joined(separator: "\n"), missedFile || !unreadable.isEmpty)
    }

    /// The versions a file such as `.nvmrc` pins, each once and in quotes, so that `Versions.mentions` counts them.
    private static func bareVersions(in text: String, file: String, home: String?) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces) } // without comments
            .filter { !$0.isEmpty }
        var versions = Set<String>()
        if file == ".nvmrc" || file == ".node-version" {
            guard let pin = lines.first else { return "" }
            if pin.range(of: #"^v?\d+\.\d+\.\d+$"#, options: .regularExpression) != nil {
                versions.formUnion(Versions.find(in: pin))
            } else if let home, let installed = resolveNode(pin, home: home)?.installed {
                versions.formUnion(Versions.find(in: installed))
            }
        } else {
            versions.formUnion(lines.flatMap(Versions.find(in:)))
        }
        return versions.sorted().map { "\"\($0)\"" }.joined(separator: "\n")
    }

    /// Reads nvm's and rustup's settings files directly: apps opened from Finder have no shell setup.
    static func activeVersions(home: String) -> Set<String> {
        var out = Set<String>()
        if let node = resolveNvmDefault(home: home) { out.formUnion(Versions.find(in: node)) }
        if let toml = try? String(contentsOfFile: home + "/.rustup/settings.toml", encoding: .utf8),
           let line = toml.split(separator: "\n").first(where: { $0.hasPrefix("default_toolchain") }) {
            out.formUnion(Versions.find(in: String(line)))
            if line.contains("stable") { out.insert("stable") }
        }
        return out
    }

    /// Follows `~/.nvm/alias/default` ("lts/*" → "lts/krypton" → "v24.21.0") to an installed version.
    static func resolveNvmDefault(home: String) -> String? {
        resolveNode("default", home: home).map { $0.installed ?? $0.wanted }
    }

    /// Follows an nvm alias or a full or partial version to the newest installed Node that matches.
    /// `installed` is nil when the version it asks for is not installed.
    private static func resolveNode(_ start: String, home: String) -> (wanted: String, installed: String?)? {
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: home + "/.nvm/versions/node")) ?? [])
            .filter { $0.hasPrefix("v") }
        let newest = { (list: [String]) in Versions.newest(list.map { String($0.dropFirst()) }).map { "v" + $0 } }
        var name = start
        for _ in 0..<6 {
            if name.range(of: #"^v?\d"#, options: .regularExpression) != nil {
                let want = name.hasPrefix("v") ? name : "v" + name
                return (want, newest(versions.filter { $0 == want || $0.hasPrefix(want + ".") }))
            }
            // The name can come from a project file, so it must not lead out of the alias folder.
            guard !["", "system", "iojs"].contains(name), !name.contains("..") else { return nil }
            if let target = try? String(contentsOfFile: home + "/.nvm/alias/" + name, encoding: .utf8) {
                name = target.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if name == "node" || name == "stable" {
                // Built into nvm, without an alias file.
                return newest(versions).map { ($0, $0) }
            } else {
                return nil
            }
        }
        return nil
    }
}
