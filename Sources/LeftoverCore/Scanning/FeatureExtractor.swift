import Foundation

/// Turns a candidate into `Features`, using the scan context and what is on disk.
struct FeatureExtractor {
    let context: ScanContext
    /// The scanned home folder. A Git repository there, or above it, is not a project.
    var home = ScanRoots.homePath
    /// The `git` to ask about projects; nil when there is none, and then nothing counts as ignored.
    var git: String?
    var now = Date()
    var walkCap = FolderWalker.defaultCap

    func features(for c: Candidate) -> Features {
        let fm = FileManager.default
        var f = Features(path: c.path, origin: c.origin, location: c.location, name: c.name)
        let name = c.name
        let normalized = Names.normalize(name)
        let stripped = Names.stripDecorations(name)
        let core = Names.core(name)
        let coreNoD = core.hasSuffix("d") ? String(core.dropLast()) : core
        // Before anything else is measured, so a replacement during the scan is noticed.
        f.identity = FileIdentity(of: c.path)
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: c.path, isDirectory: &isDir)

        f.isBundleID = Names.isBundleID(name)
        f.isApple = name.lowercased().contains("com.apple")
        f.nameHasCache = name.range(of: "(?i)cache|tmp|temp", options: .regularExpression) != nil
        f.isArtifactName = Layout.artifactNames.contains(name)
        f.isFile = !(exists && isDir.boolValue)
        if exists && isDir.boolValue {
            do {
                _ = try fm.contentsOfDirectory(atPath: c.path)
            } catch {
                f.readable = false
                f.needsFullDiskAccess = Self.needsFullDiskAccess(after: error)
            }
        }

        switch c.location {
        case .xcode:
            applySimulatorFacts(to: &f)
        case .launchAgents:
            applyLaunchAgentFacts(to: &f)
        case .project:
            let parent = (c.path as NSString).deletingLastPathComponent
            f.siblingBuildFile = Layout.hasMatchingBuildFile(
                name, siblings: (try? fm.contentsOfDirectory(atPath: parent)) ?? [])
            f.gitIgnored = isIgnored(name, in: parent)
        default:
            let ctx = context
            f.installedMatch = ctx.installedMatch(name)
            f.vendorPrefixMatch = normalized.count > 3 && ctx.installedNames.contains { $0.hasPrefix(normalized) && $0 != normalized }
            f.systemComponent = [normalized, core, coreNoD, Names.normalize(stripped)].contains { ctx.systemNames.contains($0) }
            f.cliTool = ctx.cliNames.contains(Names.normalize(name.trimmingCharacters(in: CharacterSet(charactersIn: "."))))
                || ctx.cliNames.contains(core)
            f.appRunning = ctx.runningNames.contains(core)
                || (normalized.count > 3 && ctx.runningNames.contains { $0.hasPrefix(normalized) })
            if ctx.appListIncomplete { f.appListIncomplete = true }
            let id = stripped.lowercased().split(separator: ".")
            if id.count > 2, ctx.installedIDs.contains(where: { $0.hasPrefix(id[0] + "." + id[1] + ".") }) {
                f.vendorInstalled = true
            }
        }

        let s = FolderWalker.walk(c.path, cap: walkCap)
        f.hasGit = s.hasGit
        f.valuableFiles = s.valuable
        if s.unreadable { f.partlyUnreadable = true }
        f.sizeMB = (Double(s.bytes) / 1_048_576 * 100).rounded() / 100
        f.files = s.files
        f.dirs = s.dirs
        f.capped = s.capped
        if let m = s.newest { f.daysSinceModified = (now.timeIntervalSince(m) / 86400 * 10).rounded() / 10 }
        f.cacheDirs = s.cacheDirs
        f.fileMix = s.mix

        if c.location == .toolchain { applyVersionFacts(to: &f) }
        f.isDevToolHome = (c.location == .homeDot && dirExists(c.path + "/bin"))
            || ["caches", "versions", "toolchains", "repository", "wrapper", "candidates"].contains { dirExists(c.path + "/" + $0) }
        return f
    }

    /// Whether Git ignores the folder and tracks nothing inside it.
    private func isIgnored(_ name: String, in parent: String) -> Bool {
        guard let git, RealPath.of(parent) != RealPath.of(home) else { return false }
        let ask = { (args: [String]) in
            // The ceiling keeps Git from using a repository in the home folder or above, such as one for dotfiles.
            // A project's own settings must not start programs, which the file monitor setting could.
            Shell.run(git, ["-c", "core.fsmonitor=false", "-C", parent] + args,
                      environment: ["GIT_CEILING_DIRECTORIES": home, "GIT_OPTIONAL_LOCKS": "0"])
        }
        guard ask(["check-ignore", "-q", "--", name]).status == 0 else { return false }
        // Files added in spite of the ignore rule are part of the project.
        let tracked = ask(["ls-files", "--", name])
        return tracked.status == 0 && tracked.output.isEmpty
    }

    /// macOS privacy protection answers EPERM. File modes answer EACCES, which Full Disk Access doesn't change.
    static func needsFullDiskAccess(after error: Error) -> Bool? {
        var next: NSError? = error as NSError
        while let e = next {
            if e.domain == NSPOSIXErrorDomain { return e.code == Int(EPERM) ? true : nil }
            next = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    private func applyVersionFacts(to f: inout Features) {
        let siblings = (try? FileManager.default.contentsOfDirectory(atPath: (f.path as NSString).deletingLastPathComponent)) ?? []
        if let v = Versions.find(in: f.name).first {
            let siblingVersions = siblings.compactMap { Versions.find(in: $0).first }
            f.hasVersion = true
            if context.projectListIncomplete { f.projectListIncomplete = true }
            f.versionInProjects = Versions.mentions(of: v, in: context.projectConfigText)
            f.isActiveVersion = context.activeVersions.contains(v)
            f.isNewestVersion = siblingVersions.isEmpty || Versions.newest(siblingVersions).map(Versions.key) == Versions.key(v)
        } else {
            f.isActiveVersion = f.name.contains("stable") && context.activeVersions.contains("stable")
        }
    }

    /// Simulator folders are named with random IDs; `device.plist` says which device it is and whether it runs.
    private func applySimulatorFacts(to f: inout Features) {
        guard let device = Self.plist(f.path + "/device.plist") else { return }
        if let name = device["name"] as? String {
            let runtime = (device["runtime"] as? String).flatMap(Self.runtimeName)
            f.label = name + (runtime.map { " (\($0))" } ?? "")
        }
        f.appRunning = device["state"] as? Int == 3 // booted
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-1" → "iOS 26.1".
    static func runtimeName(_ id: String) -> String? {
        let parts = (id.split(separator: ".").last ?? "").split(separator: "-")
        guard parts.count > 1 else { return nil }
        let system = parts[0] == "xrOS" ? "visionOS" : String(parts[0])
        return system + " " + parts.dropFirst().joined(separator: ".")
    }

    private func applyLaunchAgentFacts(to f: inout Features) {
        guard let agent = Self.plist(f.path),
              let program = agent["Program"] as? String ?? (agent["ProgramArguments"] as? [String])?.first,
              !program.isEmpty else { return }
        f.program = program
        guard program.hasPrefix("/") else { return }
        var info = stat()
        if stat(program, &info) == 0 {
            f.programMissing = false
        } else if errno == ENOENT || errno == ENOTDIR {
            // Any other error, such as no permission, does not prove it is gone.
            f.programMissing = true
        }
    }

    private static func plist(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private func dirExists(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }
}
