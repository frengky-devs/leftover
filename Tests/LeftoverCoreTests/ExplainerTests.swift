import Foundation
import Testing
@testable import LeftoverCore

@Suite struct KnownAppsTests {
    @Test func bundledTableLoadsAndEveryPatternCompiles() throws {
        let table = try KnownApps.bundled()
        #expect(table.entries.count > 40)
        for e in table.entries {
            #expect((try? NSRegularExpression(pattern: e.pattern)) != nil, "\(e.pattern)")
        }
    }

    /// Read as plain JSON, so a field that is missing or misspelled is noticed whatever the decoder accepts.
    @Test func everyEntryHasTheRequiredFieldsAndNoOthers() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/LeftoverCore/Resources/known_apps.json")
        let file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for e in try #require(file["entries"] as? [[String: Any]]) {
            for field in ["pattern", "app", "what", "data", "rebuild"] {
                #expect(e[field] is String, "\(e["pattern"] ?? "?") has no \(field)")
            }
            #expect(Set(e.keys).isSubset(of: ["pattern", "app", "what", "data", "rebuild", "keep", "locations"]))
        }
    }

    @Test func malformedTableStopsWithAClearError() throws {
        let tmp = try TempDir()
        let url = URL(fileURLWithPath: try tmp.file("known_apps.json"))
        for text in ["{", #"{"entries": [{"pattern": "x", "app": "X"}]}"#,
                     #"{"entries": [{"pattern": "(", "app": "X", "what": "", "data": "", "rebuild": ""}]}"#] {
            try text.write(to: url, atomically: true, encoding: .utf8)
            let error = #expect(throws: KnownApps.LoadError.self) { try KnownApps(contentsOf: url) }
            #expect(error?.description.hasPrefix("known_apps.json ") == true)
        }
    }

    @Test(arguments: [
        (".ssh", Location.homeDot), (".gnupg", .homeDot), (".password-store", .homeDot), (".kube", .homeDot),
        (".aws", .homeDot), (".docker", .homeDot), (".config", .homeDot), (".electrum", .homeDot),
        ("Exodus", .appSupport), ("Ledger Live", .appSupport), ("Bitcoin", .appSupport), ("Ethereum", .appSupport),
        ("MobileSync", .appSupport), ("ByHost", .preferences), ("UBF8T346G9.Office", .groupContainers),
        ("LeftoverAI", .appSupport), ("dev.frengky.leftover.plist", .preferences),
    ])
    func irreplaceableThingsAreKept(name: String, location: Location) throws {
        #expect(try Explainer.bundled().item(for: features(name, at: location, origin: "home")).verdict == .keep)
    }

    @Test(arguments: [
        ("huggingface", Location.toolchain, ".cache"), ("rclone", .toolchain, ".cache"), ("pypoetry", .caches, "library"),
        ("JetBrains", .caches, "library"), ("Google", .caches, "library"), ("com.spotify.client", .caches, "library"),
        ("BlueStacks", .caches, "library"), ("com.utmapp.UTM", .caches, "library"), ("qemu", .caches, "library"),
        ("Docker Desktop", .logs, "library"), ("org.mozilla.firefox", .caches, "library"),
    ])
    func cachesThatHoldUserDataAreNotSafe(name: String, location: Location, origin: String) throws {
        let it = try Explainer.bundled().item(for: features(name, at: location, origin: origin))
        #expect(it.verdict == .review)
        #expect(it.explanation.contains("It may hold "))
    }

    @Test func noDuplicatePatterns() throws {
        let patterns = try KnownApps.bundled().entries.map(\.pattern)
        #expect(Set(patterns).count == patterns.count)
    }

    @Test func everyEntryHasNameAndDescription() throws {
        for e in try KnownApps.bundled().entries {
            #expect(!e.app.isEmpty, "\(e.pattern) has no app name")
            #expect(!e.what.isEmpty, "\(e.pattern) has no description")
        }
    }

    @Test(arguments: [
        ("Windsurf", "Windsurf"),
        ("Pixel_8.avd", "Android emulator"),
        (".zsh_sessions", "zsh (Terminal)"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        ("Google Chrome", "Google Chrome"),
        ("UTM", "UTM"),
        ("com.utmapp.UTM", "UTM"),
        (".nvm", "nvm"),
        (".rustup", "Rust (rustup)"),
        ("gradle.properties", "Gradle"),
        ("zoom.us", "Zoom"),
        ("com.hnc.Discord", "Discord"),
        ("6N38VWS5BX.ru.keepcoder.Telegram", "Telegram"),
        ("UBF8T346G9.com.microsoft.teams", "Microsoft Teams"),
        ("com.microsoft.edgemac", "Microsoft Edge"),
        ("UBF8T346G9.ms", "Microsoft Office"),
        ("EQHXZ8M8AV.group.com.google.drivefs", "Google Drive"),
        ("company.thebrowser.Browser", "Arc"),
        ("com.todesktop.230313mzl4w4u92", "Cursor"),
        ("Alfred 5", "Alfred"),
        ("Sublime Text 3", "Sublime Text"),
        ("init.gradle.kts", "Gradle"),
    ])
    func lookups(name: String, app: String) throws {
        #expect(try KnownApps.bundled().lookup(name)?.app == app)
    }

    @Test func unknownNameHasNoEntry() throws {
        #expect(try KnownApps.bundled().lookup("zz-nothing-matches-this-zz") == nil)
    }

    @Test func invalidPatternIsReported() {
        #expect(throws: KnownApps.LoadError.self) {
            try KnownApps(entries: [KnownApp(pattern: "(", app: "", what: "", data: "", rebuild: "")])
        }
    }

    @Test func entriesCanBeLimitedToLocations() throws {
        let table = try KnownApps.bundled()
        #expect(table.lookup(".gradle", at: .homeDot)?.app == "Gradle")
        #expect(table.lookup(".gradle", at: .project)?.app == "Project build")
        #expect(table.lookup("node_modules", at: .project)?.app == "Project build")
        #expect(table.lookup("jdks", at: .toolchain)?.app == "Gradle")
        #expect(table.lookup("v24.21.0", at: .toolchain)?.app == "Node.js (nvm)")
        // Such plain names mean something else in other places.
        for name in ["build", "native", "yarn", "dependencies"] { #expect(table.lookup(name, at: .appSupport) == nil) }
        let id = "0A1B2C3D-0000-1111-2222-333344445555"
        #expect(table.lookup(id, at: .xcode)?.app == "iOS Simulator")
        #expect(table.lookup(id, at: .containers)?.app == "Unknown sandboxed app")
        // A project's build folder is not that app's data.
        #expect(table.lookup("Obsidian-abcdef", at: .xcode) == nil)
    }
}

@Suite struct ExplainerTests {
    let explainer = Explainer(knownApps: try! KnownApps(entries: [
        KnownApp(pattern: "^jdks$", app: "Gradle", what: "Java versions Gradle downloaded", data: "",
                 rebuild: "Gradle downloads them again on the next build."),
        KnownApp(pattern: "^Windsurf$", app: "Windsurf", what: "editor data", data: "settings and chat history",
                 rebuild: ""),
        KnownApp(pattern: "^com\\.data\\.", app: "Helper", what: "a helper", data: "its settings", rebuild: "",
                 locations: [.launchAgents]),
    ]), home: "/Users/test")

    @Test func safeItemSaysWhatRebuildsIt() {
        let it = explainer.item(for: features("jdks", at: .toolchain, origin: ".gradle") { $0.sizeMB = 1200 })
        #expect(it.verdict == .safe)
        #expect(it.app == "Gradle")
        #expect(it.known)
        #expect(it.explanation.hasPrefix("Gradle: Java versions Gradle downloaded (1.3 GB, last changed 7 months ago)."))
        #expect(it.explanation.hasSuffix("Safe to remove. Gradle downloads them again on the next build."))
    }

    @Test func leftoverAppDataNamesTheDataAtRisk() {
        let it = explainer.item(for: features("Windsurf", at: .appSupport))
        #expect(it.verdict == .review)
        #expect(it.explanation.contains("No installed app matches it"))
        #expect(it.explanation.contains("It may hold settings and chat history."))
    }

    @Test func runningAppIsMentioned() {
        let it = explainer.item(for: features("SomeApp", at: .caches) { $0.appRunning = true })
        #expect(it.explanation.contains("running now, so quit it first."))
    }

    @Test func unknownAppNames() {
        #expect(explainer.item(for: features("com.proxyman.NSProxy", at: .appSupport)).app == "NSProxy (com.proxyman)")
        #expect(explainer.item(for: features("Zoom", at: .caches)).app == "Zoom")
        #expect(explainer.item(for: features("random data", at: .appSupport)).app == "Unknown")
        #expect(explainer.item(for: features("com.apple.x", at: .caches) { $0.isApple = true }).app == "macOS")
    }

    @Test func versionFacts() {
        let f = features("v18.0.0", at: .toolchain, origin: ".nvm/versions/node") { $0.hasVersion = true }
        #expect(explainer.item(for: f).explanation.contains("No project references this version."))
        var unsure = f
        unsure.projectListIncomplete = true
        #expect(!explainer.item(for: unsure).explanation.contains("No project references"))
        #expect(explainer.item(for: unsure).explanation.contains("couldn't read all of your projects"))
    }

    @Test func recreatedIsOnlySaidWhereItIsTrue() {
        let says = { (f: Features) in self.explainer.item(for: f).explanation.contains("recreated automatically") }
        #expect(says(features("com.x.App", at: .caches)))
        #expect(!says(features("com.x.App", at: .logs)))
        #expect(!says(features("com.x.App.savedState", at: .savedState)))
        #expect(!says(features("com.x.App", at: .webKit)))
        #expect(!says(features("com.x.App", at: .caches) { $0.readable = false }))
    }

    @Test func onlyAnAppsOwnNameWithoutItsMakerIsCalledLeftOver() {
        let text = { (name: String, vendor: Bool?) in
            self.explainer.item(for: features(name, at: .appSupport) { $0.vendorInstalled = vendor }).explanation
        }
        #expect(text("com.gone.App", nil).contains(Explainer.leftoverGuess))
        #expect(text("com.gone.App.plist", nil).contains(Explainer.leftoverGuess))
        for other in [text("com.gone.App", true), text("My Research", nil), text("notes.v1.2", nil)] {
            #expect(other.contains(Explainer.unmatched))
            #expect(!other.contains("left over"))
        }
    }

    @Test func homeFolderIsShownShort() {
        let text = { (program: String) in
            self.explainer.item(for: features("x.plist", at: .launchAgents) {
                $0.program = program; $0.programMissing = true
            }).explanation
        }
        #expect(text("/Users/test/bin/tool").contains("It starts ~/bin/tool, which"))
        #expect(text("/Users/tester/bin/tool").contains("It starts /Users/tester/bin/tool, which"))
    }

    @Test func dataFromTheTableIsAlwaysSaid() {
        let agent = explainer.item(for: features("com.data.Helper.plist", at: .launchAgents) { $0.programMissing = true })
        #expect(agent.explanation.contains("It may hold its settings."))
        let editor = explainer.item(for: features("Windsurf", at: .appSupport))
        #expect(editor.keptByUser().explanation
            .hasSuffix("It may hold settings and chat history. Keep. You chose to keep it."))
    }

    @Test func reportsAreWellFormed() throws {
        let it = explainer.item(for: features("Windsurf", at: .appSupport))
        let csv = Report.csv([it])
        #expect(csv.split(separator: "\n").count == 2)
        #expect(csv.contains("\"/Users/test/Windsurf\",review,\"Windsurf\""))
        let json = try JSONSerialization.jsonObject(with: Report.json([it])) as? [[String: Any]]
        #expect(json?.first?["verdict"] as? String == "review")
    }

    // MARK: Reasons to keep

    private func keepText(_ f: Features) -> String {
        let it = explainer.item(for: f)
        #expect(it.verdict == .keep, "\(f.name)")
        return String(it.explanation.dropFirst(it.facts.count))
    }

    @Test func keepReasonsMatchTheFacts() {
        #expect(keepText(features("Windsurf", at: .appSupport) { $0.installedMatch = 2 })
            == " Keep. It holds settings and chat history.")
        #expect(keepText(features("com.x.Locked", at: .containers) { $0.readable = false; $0.sizeMB = 0 })
            == " Keep. Leftover couldn't look inside, so it can't tell if it is safe to remove.")
        #expect(keepText(features("com.apple.x", at: .caches) { $0.isApple = true })
            == " Keep. Removing it could cause problems.")
        #expect(keepText(features("build", at: .project, origin: "project") { $0.hasGit = true })
            == " Keep. Removing it could lose your work.")
        #expect(keepText(features("platforms", at: .toolchain, origin: "Library/Android/sdk"))
            == " Keep. Android Studio needs it.")
        #expect(keepText(features("x-2.0.21", at: .toolchain, origin: ".konan") {
            $0.hasVersion = true; $0.versionInProjects = 5; $0.isNewestVersion = true
        }) == " Keep. Your projects use it.")
        #expect(keepText(features(".tool", at: .homeDot, origin: "home") { $0.isDevToolHome = true })
            == " Keep. It is the main folder of a developer tool.")
        #expect(keepText(features("ollama", at: .appSupport) { $0.cliTool = true })
            == " Keep. A tool you have installed uses it.")
        #expect(keepText(features("Zoom", at: .appSupport) { $0.appRunning = true })
            == " Keep. It is in use or was used recently.")
        #expect(keepText(features("x.lock", at: .caches)) == " Keep. It is a small settings or marker file.")
    }

    @Test func keptByUserKeepsTheFactsAndDropsTheGuess() {
        let it = explainer.item(for: features("com.other.App", at: .appSupport) { $0.sizeMB = 2048; $0.capped = true })
        #expect(it.sizeText == "2.1 GB+")
        #expect(it.explanation.contains("(2.1 GB+, "))
        #expect(it.explanation.contains("likely left over"))
        let kept = it.keptByUser()
        #expect(kept.verdict == .keep)
        #expect(kept.facts == "App (com.other): app data (2.1 GB+, last changed 7 months ago).")
        #expect(kept.explanation == kept.facts + " Keep. You chose to keep it.")
        #expect(!explainer.item(for: features("Other", at: .appSupport)).keptByUser().explanation.contains("matches"))
    }

    @Test func incompleteAppListIsSaid() {
        let it = explainer.item(for: features("com.x.App", at: .webKit) { $0.appListIncomplete = true })
        #expect(it.verdict == .review)
        #expect(it.explanation.contains(
            "Leftover couldn't get a full list of installed apps, so this may belong to one."))
        #expect(!it.explanation.contains("likely left over"))
    }

    // MARK: Titles

    @Test func titleIsTheAppWhenItSaysMore() {
        let known = explainer.item(for: features("jdks", at: .toolchain, origin: ".gradle"))
        #expect(known.title == "Gradle")
        #expect(known.detail(projectRoots: []) == "jdks · Developer tools")

        let unknown = explainer.item(for: features("random data", at: .appSupport))
        #expect(unknown.title == "random data")
        #expect(unknown.detail(projectRoots: []) == "~/Library/Application Support")

        // The app has the same name, so it isn't repeated.
        let same = explainer.item(for: features("Windsurf", at: .appSupport))
        #expect(same.title == "Windsurf")
        #expect(same.detail(projectRoots: []) == "~/Library/Application Support")
    }

    @Test func titleIsTheItemsOwnNameWhenTheAppSaysLittle() throws {
        let bundled = try Explainer.bundled()
        var f = features("node_modules", at: .project, origin: "project")
        f.path = "/Users/test/Projects/weather/node_modules"
        let project = bundled.item(for: f)
        #expect(project.app == "Project build")
        #expect(project.title == "node_modules")
        #expect(project.detail(projectRoots: ["/Users/test/Projects"]) == "weather")

        let simulator = bundled.item(for: features("0A1B2C3D-0000-1111-2222-333344445555", at: .xcode,
                                                   origin: "Library/Developer/CoreSimulator/Devices") {
            $0.label = "iPhone 17 (iOS 26.1)"
        })
        #expect(simulator.title == "iPhone 17 (iOS 26.1)")
        #expect(simulator.detail(projectRoots: []) == "~/Library/Developer")

        let agent = bundled.item(for: features("com.gone.Helper.plist", at: .launchAgents))
        #expect(agent.title == "com.gone.Helper.plist")
        #expect(agent.detail(projectRoots: []) == "~/Library/LaunchAgents")
    }

    // MARK: Xcode and launch agents

    @Test func xcodeFoldersAreDescribedByWhereTheyAre() throws {
        let bundled = try Explainer.bundled()
        let derived = bundled.item(for: features("WhatsApp-abc", at: .xcode,
                                                 origin: "Library/Developer/Xcode/DerivedData") { $0.isApple = true })
        #expect(derived.verdict == .safe)
        #expect(derived.app == "Xcode")
        #expect(derived.explanation.hasSuffix("Safe to remove. Xcode rebuilds it when needed."))
        #expect(!derived.explanation.contains("macOS"))

        let simulator = features("0A1B2C3D-0000-1111-2222-333344445555", at: .xcode,
                                 origin: "Library/Developer/CoreSimulator/Devices") {
            $0.label = "iPhone 17 (iOS 26.1)"
        }
        let it = bundled.item(for: simulator)
        #expect(it.name == "iPhone 17 (iOS 26.1)")
        #expect(it.app == "iOS Simulator")
        #expect(it.explanation.hasSuffix("It may hold apps installed in the simulator and their data. "
            + "Xcode can create it again, but it starts empty."))
    }

    @Test func launchAgentsSayWhatTheyStart() {
        let agent = { (missing: Bool?, program: String?) in
            self.explainer.item(for: features("com.gone.Helper.plist", at: .launchAgents) {
                $0.program = program; $0.programMissing = missing
            })
        }
        let gone = agent(true, "/Applications/Gone.app/x")
        #expect(gone.verdict == .review)
        #expect(gone.explanation.contains("It starts /Applications/Gone.app/x, which no longer exists. Check before"))
        #expect(gone.explanation.hasSuffix("macOS stops trying to start it after you log out."))
        #expect(!gone.explanation.contains("installed"))
        let there = agent(false, "/bin/ls").explanation
        #expect(there.hasSuffix("It starts /bin/ls when you log in. Keep. The program it starts is still there."))
        #expect(agent(nil, nil).explanation.hasSuffix("Keep. Leftover couldn't tell what it starts."))
        #expect(agent(nil, "tool").verdict == .keep)
    }
}
