/// Decides a verdict from measured facts. Pure functions: no file access, easy to test.
///
/// "Safe" needs a reason: a cache, a proven build folder, or the window state of an app that is gone.
/// In doubt the answer is "check first".
///
/// Two steps:
/// 1. `baseVerdict` looks only at the features (where it is, what it matches).
/// 2. `verdict` corrects it with the known-apps table: a "safe" folder that may hold user data
///    becomes "check first", or "keep" when it is in use.
public enum Rules {
    /// Android SDK parts that Android Studio needs to build.
    static let androidSDKKeep: Set<String> = [
        "build-tools", "cmake", "cmdline-tools", "emulator", "platform-tools", "platforms", "ndk", "licenses", "skins",
        "fonts", "sources", "extras", "environments", "icons", "system-images",
    ]

    /// What Gradle downloads or generates in its own folder. Anything else there may be the user's own settings.
    static let gradleGenerated: Set<String> = [
        "caches", "daemon", "jdks", "wrapper", "native", "nodejs", "yarn", "binaryen", "build-scan-data",
        "kotlin-profile", "workers", "notifications", "android", "compose-jb-jdks",
    ]

    /// Xcode folders whose contents Xcode rebuilds by itself, relative to the home folder.
    static let xcodeRebuilt: Set<String> = [
        "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
    ]

    /// Folders in `~/.cache` and `~/.npm` that are known to hold only what a tool downloads or generates.
    /// Other tools keep sign-ins, models or whole environments there.
    static let toolCaches: Set<String> = [
        "_cacache", "_npx", "_logs", "_prebuilds", // npm
        "bazelisk", "black", "buf", "ccache", "clangd", "composer", "deno", "electron", "electron-builder", "firebase",
        "fontconfig", "gh", "go-build", "golangci-lint", "mesa_shader_cache", "mypy", "node", "node-gyp", "phpactor",
        "pip", "pip-tools", "pnpm", "pre-commit", "prisma", "puppeteer", "ruff", "sccache", "selenium", "solargraph",
        "typescript", "uv", "yarn",
    ]

    /// Folders a developer tool changed this recently count as in use.
    static let recentDays = 14.0

    public static func baseVerdict(_ f: Features) -> Verdict {
        let v = verdictByLocation(f)
        // What could not be read could be anything.
        return v == .safe && (!f.readable || f.partlyUnreadable == true) ? .review : v
    }

    private static func verdictByLocation(_ f: Features) -> Verdict {
        let known = f.installedMatch > 0 || f.vendorPrefixMatch || f.cliTool || f.appRunning
        let system = f.isApple || f.systemComponent
        let name = f.name
        if name.hasSuffix(".lock") || name == ".DS_Store" || name.hasSuffix(".ini") { return .keep }

        switch f.location {
        case .project:
            if f.hasGit { return .keep }
            // Being ignored only says it is not in Git, so the tool that makes it must be there too. When nobody
            // looked for files worth keeping, or not at all of them, there may be some.
            let rebuilt = f.gitIgnored && f.siblingBuildFile && f.valuableFiles == 0 && !f.capped
            return rebuilt ? .safe : .review

        case .toolchain:
            if [".cache", ".npm"].contains(f.origin) { return toolCaches.contains(name) ? .safe : .review }
            if f.origin == "Library/Android/sdk" { return androidSDKKeep.contains(name) ? .keep : .review }
            if f.hasVersion || f.isActiveVersion {
                let neededByProjects = f.versionInProjects >= 3 && f.isNewestVersion
                return f.isActiveVersion || neededByProjects ? .keep : .review
            }
            if f.origin == ".gradle" {
                if f.sizeMB == 0 { return .keep }
                return gradleGenerated.contains(name) ? .safe : .review
            }
            return .review

        case .caches, .logs:
            return system ? .keep : .safe

        case .savedState:
            if known || system { return .keep }
            return f.appListIncomplete == true || !name.hasSuffix(".savedState") ? .review : .safe

        case .httpStorages, .webKit:
            // Sign-ins and what web pages stored, which may exist nowhere else.
            return known || system ? .keep : .review

        case .appSupport, .containers, .groupContainers, .preferences:
            if system || known { return .keep }
            if f.sizeMB == 0 && !f.readable { return .keep }
            return .review

        case .homeDot:
            return known || system || f.isDevToolHome ? .keep : .review

        case .xcode:
            if xcodeRebuilt.contains(f.origin) { return .safe }
            return f.appRunning ? .keep : .review

        case .launchAgents:
            return f.programMissing == true && !f.isApple ? .review : .keep
        }
    }

    /// Something is using it now: its app runs or is installed, it is the active version,
    /// or a developer tool changed it recently.
    public static func isInUse(_ f: Features) -> Bool {
        f.appRunning || f.installedMatch > 0 || f.vendorPrefixMatch || f.isActiveVersion
            || (f.location.isDeveloperTool && f.changed(within: recentDays) && !f.hasVersion)
    }

    public static func verdict(_ f: Features, known entry: KnownApp?) -> Verdict {
        if entry?.keep == true { return .keep }
        var v = baseVerdict(f)
        let inUse = isInUse(f)
        if v == .safe, let entry, !entry.data.isEmpty {
            v = inUse ? .keep : .review
        }
        // Emulators (.avd) are kept as "check first": they are large and often recreated.
        if v == .review && inUse && f.location.isDeveloperTool && !f.name.hasSuffix(".avd") { v = .keep }
        return v
    }
}
