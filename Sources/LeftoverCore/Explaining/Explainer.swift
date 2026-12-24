import Foundation

/// Turns features into an `Item`: verdict from `Rules`, app name from the known-apps table,
/// and a plain-language explanation built from the facts. No AI involved.
public struct Explainer: Sendable {
    public let knownApps: KnownApps
    /// Shown as `~` in explanations.
    let home: String

    public init(knownApps: KnownApps, home: String = ScanRoots.homePath) {
        self.knownApps = knownApps
        self.home = home
    }

    /// Uses the table shipped with Leftover.
    public static func bundled(home: String = ScanRoots.homePath) throws -> Explainer {
        Explainer(knownApps: try .bundled(), home: home)
    }

    public func item(for f: Features) -> Item {
        let match = knownApps.lookup(f.name, at: f.location)
        let verdict = Rules.verdict(f, known: match)
        let entry = match ?? Self.xcodeEntry(for: f)
        let app = appName(for: f, entry: entry)
        let what = entry?.what ?? f.location.genericDescription
        let age = Format.age(f.daysSinceModified).map { ", " + $0 } ?? ""
        let size = Format.size(f.sizeMB) + (f.capped ? "+" : "")
        let facts = (["\(app): \(what) (\(size)\(age))."] + facts(f, verdict: verdict)).joined(separator: " ")
        return Item(features: f, verdict: verdict, app: app, known: entry != nil, what: what,
                    explanation: facts + " " + reason(verdict, f, entry: entry), facts: facts,
                    data: entry?.data ?? "")
    }

    /// Xcode's folders are named after projects and devices, so where one is says what it holds.
    private static func xcodeEntry(for f: Features) -> KnownApp? {
        guard f.location == .xcode else { return nil }
        let entry = { (app: String, what: String, rebuild: String) in
            KnownApp(pattern: "", app: app, what: what, data: "", rebuild: rebuild)
        }
        if f.origin.hasSuffix("/DerivedData") {
            return entry("Xcode", "build files and indexes Xcode made for a project", "Xcode rebuilds it when needed.")
        }
        if f.origin.hasSuffix("/CoreSimulator/Caches") {
            return entry("iOS Simulator", "simulator cache files", "Xcode rebuilds it when needed.")
        }
        if f.origin.hasSuffix(" DeviceSupport") {
            return entry("Xcode", "system files Xcode copied from a connected device for debugging",
                         "Xcode copies them again when you connect a device with that system version.")
        }
        return entry("iOS Simulator", "simulator files", "")
    }

    func appName(for f: Features, entry: KnownApp?) -> String {
        if let entry { return entry.app }
        if f.isApple || f.systemComponent { return "macOS" }
        if let guess = Names.appName(fromBundleID: f.name) { return guess }
        let plainName = f.name.range(of: #"^[A-Za-z][A-Za-z0-9 _-]{1,40}$"#, options: .regularExpression) != nil
        let matchesSomething = [.caches, .logs].contains(f.location) || f.cliTool || f.installedMatch != 0 || f.vendorPrefixMatch
        return plainName && matchesSomething ? f.name : "Unknown"
    }

    static let leftoverGuess = "No installed app matches it, so it is likely left over from an uninstalled app."

    static let unmatched = "No installed app matches it, so look at it before you decide."

    /// A name such as "com.example.App" says which app it belonged to, so when that app is not installed, and none
    /// from the same maker is either, it is probably gone. Any other name could be anything.
    private func looksUninstalled(_ f: Features) -> Bool {
        let id = Names.stripDecorations(f.name)
        return id.range(of: #"^[a-z]{2,4}(\.[A-Za-z0-9_-]+){2,}$"#, options: .regularExpression) != nil
            && f.vendorInstalled != true
    }

    private func shortened(_ path: String) -> String {
        path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// Sentences about what was measured, most important first.
    func facts(_ f: Features, verdict: Verdict) -> [String] {
        var out: [String] = []
        let loc = f.location
        if loc == .xcode {
            if f.appRunning { out.append("This simulator is running now.") }
        } else if loc == .launchAgents {
            if f.isApple { out.append("It belongs to macOS.") }
            if let program = f.program {
                out.append("It starts \(shortened(program))"
                    + (f.programMissing == true ? ", which no longer exists." : " when you log in."))
            }
        } else if loc == .project {
            out.append(f.gitIgnored
                ? "Git ignores it" + (f.siblingBuildFile ? " and it sits next to a build file." : ".")
                : "Git does not ignore it, so it may be part of the project.")
            if f.hasGit { out.append("It contains a Git repository.") }
            if (f.valuableFiles ?? 0) > 0 { out.append("It contains documents, archives, keys or app packages.") }
        } else if f.hasVersion || f.isActiveVersion {
            if f.isActiveVersion { out.append("This is the version your shell uses now.") }
            let n = f.versionInProjects
            if n > 0 {
                out.append("Your projects reference this version \(Format.plural(n, "time")).")
            } else if !f.isActiveVersion && !f.name.hasPrefix("android-") {
                out.append(f.projectListIncomplete == true
                    ? "Leftover couldn't read all of your projects, so one may still need this version."
                    : "No project references this version.")
            }
            if f.isNewestVersion && !f.isActiveVersion { out.append("It is the newest installed version.") }
        } else if f.isApple || f.systemComponent {
            out.append("It belongs to macOS.")
        } else if f.appRunning {
            out.append("The app that owns it is running now" + ([.caches, .logs].contains(loc) ? ", so quit it first." : "."))
        } else if f.installedMatch > 0 || f.vendorPrefixMatch {
            out.append("The app that owns it is installed.")
        } else if f.cliTool {
            out.append("A matching command-line tool is installed.")
        } else if loc == .homeDot && f.changed(within: Rules.recentDays) {
            out.append("A tool changed it in the last two weeks, so it is in use.")
        } else if ![.caches, .logs, .toolchain].contains(loc) && verdict != .keep {
            out.append(f.appListIncomplete == true
                ? "Leftover couldn't get a full list of installed apps, so this may belong to one."
                : looksUninstalled(f) ? Self.leftoverGuess : Self.unmatched)
        }
        if !f.readable { out.append("macOS blocked reading it; give this app Full Disk Access to see inside.") }
        if f.readable && f.partlyUnreadable == true { out.append("Leftover couldn't read everything inside.") }
        if f.mix("db") >= 0.1 { out.append("It contains database files.") }
        if f.mix("media") >= 0.2 { out.append("It contains photos, audio or video.") }
        return out
    }

    func reason(_ verdict: Verdict, _ f: Features, entry: KnownApp?) -> String {
        let data = entry?.data ?? ""
        let rebuild = entry?.rebuild ?? ""
        switch verdict {
        case .safe:
            return "Safe to remove. " + (rebuild.isEmpty ? recreated(f.location) : rebuild)
        case .review:
            let holds = data.isEmpty ? "" : "It may hold \(data). "
            if f.location == .launchAgents {
                return "Check before removing. " + holds + "macOS stops trying to start it after you log out."
            }
            let after = !rebuild.isEmpty ? rebuild : (data.isEmpty ? "Nothing shows it can be rebuilt automatically." : "")
            return "Check before removing. " + holds + after
        case .keep:
            return "Keep. " + (data.isEmpty ? keepReason(f) : "It holds \(data).")
        }
    }

    /// What removing a safe item means, when the table does not say.
    private func recreated(_ location: Location) -> String {
        switch location {
        case .logs: "It holds old messages; apps write new ones when they run."
        case .savedState: "It only holds how the app's windows were left."
        default: "It is recreated automatically when needed."
        }
    }

    /// Why an item without known user data is kept: the first reason that is true for it.
    private func keepReason(_ f: Features) -> String {
        let loc = f.location
        if !f.readable && f.sizeMB == 0 {
            return "Leftover couldn't look inside, so it can't tell if it is safe to remove."
        }
        if (f.isApple || f.systemComponent) && loc != .xcode { return "Removing it could cause problems." }
        // Elsewhere it is not the reason: nvm's own folder, for example, is a Git repository too.
        if f.hasGit && loc == .project { return "Removing it could lose your work." }
        if f.origin == "Library/Android/sdk" && Rules.androidSDKKeep.contains(f.name) {
            return "Android Studio needs it."
        }
        if f.hasVersion && f.versionInProjects > 0 { return "Your projects use it." }
        if f.isDevToolHome && loc == .homeDot { return "It is the main folder of a developer tool." }
        if f.cliTool { return "A tool you have installed uses it." }
        if loc == .launchAgents {
            if f.programMissing == false { return "The program it starts is still there." }
            return f.program == nil ? "Leftover couldn't tell what it starts."
                : "Leftover couldn't check if that program is still there."
        }
        if Rules.isInUse(f) { return "It is in use or was used recently." }
        return "It is a small settings or marker file."
    }
}
