import Testing
@testable import LeftoverCore

@Suite struct RulesTests {
    // MARK: Library folders

    @Test func cachesOfAnyNonSystemAppAreSafe() {
        #expect(Rules.baseVerdict(features("com.example.App", at: .caches)) == .safe)
        #expect(Rules.baseVerdict(features("com.apple.Safari", at: .caches) { $0.isApple = true }) == .keep)
        #expect(Rules.baseVerdict(features("familycircled", at: .logs) { $0.systemComponent = true }) == .keep)
    }

    @Test func appDataOfInstalledAppIsKept() {
        #expect(Rules.baseVerdict(features("Slack", at: .appSupport) { $0.installedMatch = 2 }) == .keep)
        #expect(Rules.baseVerdict(features("Google", at: .appSupport) { $0.vendorPrefixMatch = true }) == .keep)
        #expect(Rules.baseVerdict(features("ollama", at: .appSupport) { $0.cliTool = true }) == .keep)
    }

    @Test func appDataWithoutAnyMatchNeedsCheck() {
        #expect(Rules.baseVerdict(features("Windsurf", at: .appSupport)) == .review)
        #expect(Rules.baseVerdict(features("com.gone.App", at: .containers)) == .review)
    }

    @Test func emptyBlockedContainersAreKept() {
        let f = features("com.example.Locked", at: .containers) { $0.sizeMB = 0; $0.readable = false }
        #expect(Rules.baseVerdict(f) == .keep)
    }

    @Test func lockAndSettingsFilesAreKept() {
        #expect(Rules.baseVerdict(features("something.lock", at: .caches)) == .keep)
        #expect(Rules.baseVerdict(features(".DS_Store", at: .appSupport)) == .keep)
    }

    // MARK: Projects

    @Test func gitIgnoredBuildOutputIsSafe() {
        #expect(Rules.baseVerdict(output()) == .safe)
    }

    private func output(_ configure: (inout Features) -> Void = { _ in }) -> Features {
        features("build", at: .project, origin: "project") {
            $0.gitIgnored = true; $0.siblingBuildFile = true; $0.valuableFiles = 0
            configure(&$0)
        }
    }

    @Test func ignoredFolderWithoutItsBuildFileNeedsCheck() {
        #expect(Rules.baseVerdict(output { $0.siblingBuildFile = false }) == .review)
    }

    @Test func buildOutputWithFilesWorthKeepingNeedsCheck() {
        #expect(Rules.baseVerdict(output { $0.valuableFiles = 1 }) == .review)
        #expect(Rules.baseVerdict(output { $0.valuableFiles = nil }) == .review) // nobody looked
        #expect(Rules.baseVerdict(output { $0.capped = true }) == .review) // not everything was looked at
    }

    @Test func buildFolderGitDoesNotIgnoreNeedsCheck() {
        #expect(Rules.baseVerdict(features("build", at: .project, origin: "project")) == .review)
    }

    @Test func folderWithGitRepositoryIsKept() {
        let f = features("build", at: .project, origin: "project") { $0.gitIgnored = true; $0.hasGit = true }
        #expect(Rules.baseVerdict(f) == .keep)
    }

    // MARK: Unreadable

    @Test(arguments: [("com.example.App", Location.caches, "library"), ("com.example.App", .logs, "library"),
                      ("com.x.App.savedState", .savedState, "library"), ("uv", .toolchain, ".cache"),
                      ("App-abc", .xcode, "Library/Developer/Xcode/DerivedData")])
    func unreadableIsNeverSafe(name: String, location: Location, origin: String) {
        #expect(Rules.verdict(features(name, at: location, origin: origin), known: nil) == .safe)
        #expect(Rules.verdict(features(name, at: location, origin: origin) { $0.readable = false }, known: nil) == .review)
        #expect(Rules.verdict(features(name, at: location, origin: origin) { $0.partlyUnreadable = true }, known: nil) == .review)
    }

    // MARK: Developer tools

    @Test func activeOrProjectPinnedVersionsAreKept() {
        let active = features("v24.21.0", at: .toolchain, origin: ".nvm/versions/node") {
            $0.hasVersion = true; $0.isActiveVersion = true
        }
        let pinned = features("kotlin-native-prebuilt-2.0.21", at: .toolchain, origin: ".konan") {
            $0.hasVersion = true; $0.versionInProjects = 5; $0.isNewestVersion = true
        }
        let old = features("v18.0.0", at: .toolchain, origin: ".nvm/versions/node") { $0.hasVersion = true }
        #expect(Rules.baseVerdict(active) == .keep)
        #expect(Rules.baseVerdict(pinned) == .keep)
        #expect(Rules.baseVerdict(old) == .review)
    }

    @Test func androidSDKCorePartsAreKept() {
        #expect(Rules.baseVerdict(features("platform-tools", at: .toolchain, origin: "Library/Android/sdk")) == .keep)
        #expect(Rules.baseVerdict(features("old-thing", at: .toolchain, origin: "Library/Android/sdk")) == .review)
    }

    @Test func toolCachesAreSafe() {
        #expect(Rules.baseVerdict(features("uv", at: .toolchain, origin: ".cache")) == .safe)
        #expect(Rules.baseVerdict(features("_cacache", at: .toolchain, origin: ".npm")) == .safe)
        #expect(Rules.baseVerdict(features("jdks", at: .toolchain, origin: ".gradle")) == .safe)
        #expect(Rules.baseVerdict(features("empty", at: .toolchain, origin: ".gradle") { $0.sizeMB = 0 }) == .keep)
    }

    @Test(arguments: [".cache", ".npm"])
    func unknownFoldersNextToToolCachesNeedCheck(origin: String) {
        #expect(Rules.baseVerdict(features("my-models", at: .toolchain, origin: origin)) == .review)
    }

    @Test func onlyWhatGradleGeneratesIsSafeInItsFolder() throws {
        let gradle = { (name: String, mb: Double) in
            features(name, at: .toolchain, origin: ".gradle") { $0.sizeMB = mb }
        }
        #expect(Rules.baseVerdict(gradle("compose-jb-jdks", 5)) == .safe)
        #expect(Rules.baseVerdict(gradle("my-scripts", 5)) == .review)
        #expect(Rules.baseVerdict(gradle("my-scripts", 0)) == .keep)
        let table = try KnownApps.bundled()
        #expect(Rules.verdict(gradle("gradle.properties", 0.01), known: table.lookup("gradle.properties")) == .keep)
    }

    @Test func toolHomesAreKept() {
        #expect(Rules.baseVerdict(features(".gradle", at: .homeDot, origin: "home") { $0.isDevToolHome = true }) == .keep)
        #expect(Rules.baseVerdict(features(".windsurf", at: .homeDot, origin: "home")) == .review)
    }

    // MARK: Xcode and launch agents

    @Test func xcodeFolders() {
        let at = { (origin: String, running: Bool) in
            Rules.verdict(features("com.apple.x", at: .xcode, origin: "Library/Developer/" + origin) {
                $0.appRunning = running; $0.isApple = true; $0.systemComponent = true; $0.daysSinceModified = 1
            }, known: nil)
        }
        #expect(at("Xcode/DerivedData", false) == .safe)
        #expect(at("CoreSimulator/Caches", false) == .safe)
        #expect(at("Xcode/iOS DeviceSupport", false) == .review)
        #expect(at("CoreSimulator/Devices", false) == .review)
        #expect(at("CoreSimulator/Devices", true) == .keep)
    }

    @Test func onlyLaunchAgentsWithoutTheirProgramNeedCheck() {
        let agent = { (missing: Bool?, apple: Bool) in
            Rules.baseVerdict(features("x.plist", at: .launchAgents) {
                $0.programMissing = missing; $0.isApple = apple
            })
        }
        #expect(agent(true, false) == .review)
        #expect(agent(true, true) == .keep)
        #expect(agent(false, false) == .keep)
        #expect(agent(nil, false) == .keep)
    }

    @Test(arguments: [Location.httpStorages, .webKit])
    func webDataIsNeverSafe(location: Location) {
        #expect(Rules.baseVerdict(features("com.x.App", at: location)) == .review)
        #expect(Rules.baseVerdict(features("com.x.App", at: location) { $0.installedMatch = 1 }) == .keep)
    }

    @Test func windowStateIsSafeOnlyWhenItsAppIsGone() {
        let name = "com.x.App.savedState"
        #expect(Rules.baseVerdict(features(name, at: .savedState)) == .safe)
        #expect(Rules.baseVerdict(features("something else", at: .savedState)) == .review)
        #expect(Rules.baseVerdict(features(name, at: .savedState) { $0.appListIncomplete = true }) == .review)
        #expect(Rules.baseVerdict(features(name, at: .savedState) {
            $0.appListIncomplete = true; $0.installedMatch = 1
        }) == .keep)
    }

    // MARK: Correction with the known-apps table

    private let chats = KnownApp(pattern: "chat", app: "Chat", what: "chat data", data: "chat history", rebuild: "")
    private let cache = KnownApp(pattern: "x", app: "X", what: "cache", data: "", rebuild: "Downloads again.")

    @Test func tableKeepAlwaysWins() {
        let e = KnownApp(pattern: "", app: "zsh", what: "", data: "", rebuild: "", keep: true)
        #expect(Rules.verdict(features("anything", at: .caches), known: e) == .keep)
    }

    @Test func safeFolderHoldingUserDataBecomesCheckFirst() {
        let f = features("uv", at: .toolchain, origin: ".cache")
        #expect(Rules.baseVerdict(f) == .safe)
        #expect(Rules.verdict(f, known: chats) == .review)
    }

    @Test func safeFolderHoldingUserDataInUseIsKept() {
        let f = features("uv", at: .toolchain, origin: ".cache") { $0.appRunning = true }
        #expect(Rules.verdict(f, known: chats) == .keep)
    }

    @Test(arguments: [Location.caches, .logs])
    func userDataInCachesAndLogsIsNotSafe(location: Location) {
        #expect(Rules.verdict(features("chat", at: location), known: chats) == .review)
        #expect(Rules.verdict(features("chat", at: location) { $0.installedMatch = 1 }, known: chats) == .keep)
        #expect(Rules.verdict(features("chat", at: location), known: cache) == .safe)
    }

    @Test func recentlyChangedToolFolderIsInUse() {
        let f = features(".newtool", at: .homeDot, origin: "home") { $0.daysSinceModified = 3 }
        #expect(Rules.baseVerdict(f) == .review)
        #expect(Rules.verdict(f, known: nil) == .keep)
    }

    @Test func emulatorsStayCheckFirstEvenWhenRecent() {
        let f = features("Pixel.avd", at: .toolchain, origin: ".android/avd") { $0.daysSinceModified = 1 }
        #expect(Rules.verdict(f, known: nil) == .review)
    }

    @Test func plainCacheStaysSafe() {
        #expect(Rules.verdict(features("pip", at: .toolchain, origin: ".cache"), known: cache) == .safe)
    }
}
