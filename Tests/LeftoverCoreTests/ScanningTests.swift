import Foundation
import Testing
@testable import LeftoverCore

/// Scans a fake home folder with a fixed context, so results do not depend on this Mac.
@Suite struct ScanningTests {
    @Test func walkerAddsUpSizeFilesAndTypes() throws {
        let tmp = try TempDir()
        try tmp.file("a/one.sqlite", bytes: 5000)
        try tmp.file("a/two.png", bytes: 5000)
        try tmp.file("a/Cache/x.bin")
        try tmp.dir("a/.git/objects")
        let s = FolderWalker.walk(tmp.path + "/a")
        #expect(s.files == 3)
        #expect(s.hasGit)
        #expect(s.cacheDirs == 1)
        #expect(s.bytes >= 10_000)
        #expect(abs(s.mix["db"]! - 1.0 / 3) < 0.001)
        #expect(abs(s.mix["media"]! - 1.0 / 3) < 0.001)
    }

    @Test func walkerStopsAtCap() throws {
        let tmp = try TempDir()
        for i in 0..<5 { try tmp.file("many/\(i).txt") }
        let s = FolderWalker.walk(tmp.path + "/many", cap: 3)
        #expect(s.files == 3)
        #expect(s.capped)
    }

    @Test func walkerHandlesSingleFiles() throws {
        let tmp = try TempDir()
        let p = try tmp.file("com.example.plist", bytes: 100)
        let s = FolderWalker.walk(p)
        #expect(s.files == 1)
        #expect(s.newest != nil)
    }

    @Test func finderListsLibraryHomeToolAndProjectFolders() throws {
        let tmp = try TempDir()
        try tmp.dir("Library/Caches/com.example.App")
        try tmp.dir("Library/Application Support/Windsurf")
        try tmp.dir(".gradle/jdks")
        try tmp.dir(".hidden-tool")
        try tmp.file("Code/app/build/out.o")
        try tmp.file("Code/app/build.gradle")
        try tmp.dir("Code/app/.git/build") // inside .git: must be skipped

        let found = CandidateFinder.find(in: ScanRoots(home: tmp.path, projectRoots: [tmp.path + "/Code"]))
        let byName = Dictionary(found.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

        #expect(byName["com.example.App"]?.location == .caches)
        #expect(byName["Windsurf"]?.location == .appSupport)
        #expect(byName["jdks"]?.location == .toolchain)
        #expect(byName["jdks"]?.origin == ".gradle")
        #expect(byName[".hidden-tool"]?.location == .homeDot)
        #expect(byName["build"]?.location == .project)
        #expect(found.filter { $0.name == "build" }.count == 1)
    }

    @Test func overlappingProjectRootsAreListedOnce() throws {
        let tmp = try TempDir()
        try tmp.dir("Docs/Dev/app/node_modules")
        let roots = ScanRoots(home: tmp.path, projectRoots: [tmp.path + "/Docs", tmp.path + "/Docs/Dev"])
        #expect(CandidateFinder.find(in: roots).filter { $0.name == "node_modules" }.count == 1)
    }

    @Test func extractorUsesContextForMatches() throws {
        let tmp = try TempDir()
        try tmp.file("Library/Application Support/Slack/data.db")
        var ctx = ScanContext()
        ctx.installedNames = ["slack"]
        ctx.runningNames = ["slack"]
        let c = Candidate(path: tmp.path + "/Library/Application Support/Slack", location: .appSupport,
                          name: "Slack", origin: "library")
        let f = FeatureExtractor(context: ctx).features(for: c)
        #expect(f.installedMatch == 2)
        #expect(f.appRunning)
        #expect(f.files == 1)
        #expect(f.mix("db") == 1)
        #expect(Rules.baseVerdict(f) == .keep)
    }

    @Test func extractorReadsVersionFacts() throws {
        let tmp = try TempDir()
        try tmp.file(".nvm/versions/node/v18.0.0/bin/node")
        try tmp.file(".nvm/versions/node/v22.1.0/bin/node")
        var ctx = ScanContext()
        ctx.projectConfigText = "\"engines\": \"22.1.0\""
        ctx.activeVersions = ["22.1.0"]
        let ex = FeatureExtractor(context: ctx)
        let old = ex.features(for: Candidate(path: tmp.path + "/.nvm/versions/node/v18.0.0", location: .toolchain,
                                             name: "v18.0.0", origin: ".nvm/versions/node"))
        let new = ex.features(for: Candidate(path: tmp.path + "/.nvm/versions/node/v22.1.0", location: .toolchain,
                                             name: "v22.1.0", origin: ".nvm/versions/node"))
        #expect(old.hasVersion && !old.isActiveVersion && !old.isNewestVersion && old.versionInProjects == 0)
        #expect(new.isActiveVersion && new.isNewestVersion && new.versionInProjects == 1)
    }

    @Test func nvmDefaultAliasIsFollowed() throws {
        let tmp = try TempDir()
        try "lts/*".write(toFile: try tmp.file(".nvm/alias/default"), atomically: true, encoding: .utf8)
        try "lts/krypton".write(toFile: try tmp.file(".nvm/alias/lts/*"), atomically: true, encoding: .utf8)
        try "v24".write(toFile: try tmp.file(".nvm/alias/lts/krypton"), atomically: true, encoding: .utf8)
        try tmp.dir(".nvm/versions/node/v24.2.0")
        try tmp.dir(".nvm/versions/node/v24.10.1")
        try tmp.dir(".nvm/versions/node/v22.0.0")
        #expect(ScanContextLoader.resolveNvmDefault(home: tmp.path) == "v24.10.1")
    }

    @Test func fullScanWithFixedContextIsStoppable() throws {
        let tmp = try TempDir()
        for i in 0..<10 { try tmp.dir("Library/Caches/app\(i)") }
        let scanner = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
        #expect(scanner.scan(context: ScanContext()).count == 10)
        #expect(scanner.scan(context: ScanContext(), shouldStop: { true }).isEmpty)
    }

    @Test func projectLocationIsShownRelativeToItsRoot() {
        let f = Features(path: "/r/team/apps/mobile/ios/Pods", origin: "project", location: .project, name: "Pods")
        let it = Item(features: f, verdict: .safe, app: "", known: false, what: "", explanation: "")
        #expect(it.displayLocation(projectRoots: ["/r"]) == "…/apps/mobile/ios")
        #expect(it.displayLocation(projectRoots: ["/r/team/apps"]) == "mobile/ios")
    }

    @Test func walkerDoesNotFollowLinksAndSkipsUnreadableFolders() throws {
        let tmp = try TempDir()
        try tmp.file("big/data.bin", bytes: 100_000)
        try tmp.file("a/one.txt", bytes: 5000)
        let locked = try tmp.dir("a/locked")
        for link in ["/a/link", "/rootlink"] {
            try FileManager.default.createSymbolicLink(atPath: tmp.path + link, withDestinationPath: tmp.path + "/big")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }

        let s = FolderWalker.walk(tmp.path + "/a")
        #expect(s.files == 2) // the file and the link itself
        #expect(s.dirs == 1)
        #expect(s.unreadable)
        #expect(s.bytes < 50_000)
        #expect(FolderWalker.walk(tmp.path + "/rootlink").files == 0)
    }

    /// Partial pins and aliases mean the newest matching version that is installed.
    @Test(arguments: [
        ("22", "22.14.1"), ("v22.14", "22.14.1"), ("lts/*", "22.14.1"), ("lts/jod", "22.14.1"),
        ("node", "24.2.0"), ("stable", "24.2.0"), ("22 # comment", "22.14.1"),
    ])
    func partialNodePins(pin: String, version: String) throws {
        let tmp = try TempDir()
        for v in ["v22.2.0", "v22.14.0", "v22.14.1", "v24.2.0"] { try tmp.dir(".nvm/versions/node/" + v) }
        try "lts/jod".write(toFile: try tmp.file(".nvm/alias/lts/*"), atomically: true, encoding: .utf8)
        try "v22".write(toFile: try tmp.file(".nvm/alias/lts/jod"), atomically: true, encoding: .utf8)
        try pin.write(toFile: try tmp.file("Code/app/.nvmrc"), atomically: true, encoding: .utf8)
        let text = ScanContextLoader.projectConfigText([tmp.path + "/Code"], home: tmp.path)
        #expect(text == "\"\(version)\"")
    }

    @Test(arguments: ["20", "system", "iojs", "lts/none", "../../../secret", ""])
    func unknownNodePinsAreIgnored(pin: String) throws {
        let tmp = try TempDir()
        try tmp.dir(".nvm/versions/node/v22.2.0")
        try "22.2.0".write(toFile: try tmp.file("secret"), atomically: true, encoding: .utf8)
        try pin.write(toFile: try tmp.file("Code/app/.nvmrc"), atomically: true, encoding: .utf8)
        #expect(ScanContextLoader.projectConfigText([tmp.path + "/Code"], home: tmp.path).isEmpty)
    }

    @Test func versionRepeatedInOnePinFileCountsOnce() throws {
        let tmp = try TempDir()
        let file = try tmp.file("a/.tool-versions")
        try "java temurin-17.0.2-x\nnode 17.0.2".write(toFile: file, atomically: true, encoding: .utf8)
        #expect(Versions.mentions(of: "17.0.2", in: ScanContextLoader.projectConfigText([tmp.path])) == 1)
    }

    @Test func parallelScanKeepsOrderAndCountsUp() throws {
        final class Seen: @unchecked Sendable { var done: [Int] = [] } // written under the scanner's lock
        let tmp = try TempDir()
        for i in 0..<60 { try tmp.file("Library/Caches/app\(i)/x") }
        let roots = ScanRoots(home: tmp.path, projectRoots: [])
        let seen = Seen()
        let result = LeftoverScanner(roots: roots).scan(context: ScanContext(), progress: { p in
            if case .measured(let done, let total) = p { seen.done.append(done); #expect(total == 60) }
        })
        #expect(result.map(\.path) == CandidateFinder.find(in: roots).map(\.path))
        #expect(seen.done == Array(1...60))
    }

    @Test func stoppedScanReturnsWhatWasMeasured() throws {
        final class Flag: @unchecked Sendable {
            private let lock = NSLock(); private var value = false
            var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
            func set() { lock.lock(); value = true; lock.unlock() }
        }
        let tmp = try TempDir()
        for i in 0..<200 { try tmp.dir("Library/Caches/app\(i)") }
        let flag = Flag()
        let result = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
            .scan(context: ScanContext(), progress: { if case .measured = $0 { flag.set() } },
                  shouldStop: { flag.isSet })
        #expect(!result.isEmpty && result.count < 200)
    }

    @Test func xcodeFoldersAreFoundAndSimulatorsNamed() throws {
        let tmp = try TempDir()
        let dev = "Library/Developer/"
        try tmp.file(dev + "Xcode/DerivedData/App-abc/x.o")
        try tmp.file(dev + "Xcode/DerivedData/info.plist")
        try tmp.dir(dev + "Xcode/iOS DeviceSupport/iPhone17,1 26.1")
        try tmp.dir(dev + "Xcode/Archives/2026-01-01")
        let device = { (id: String, state: Int) in
            let info: [String: Any] = ["name": "iPhone 17", "state": state,
                                       "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-26-1"]
            let path = try tmp.file(dev + "CoreSimulator/Devices/\(id)/device.plist")
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                .write(to: URL(fileURLWithPath: path))
        }
        try device("0A1B2C3D-0000-1111-2222-333344445555", 1)
        try device("1A1B2C3D-0000-1111-2222-333344445555", 3)

        let explainer = try Explainer.bundled()
        let items = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
            .scan(context: ScanContext()).map(explainer.item(for:))
        #expect(items.allSatisfy { $0.features.location == .xcode })
        #expect(items.map(\.name) == ["App-abc", "iPhone17,1 26.1", "iPhone 17 (iOS 26.1)", "iPhone 17 (iOS 26.1)"])
        #expect(items.map(\.verdict) == [.safe, .review, .review, .keep])
        #expect(items.first?.features.origin == "Library/Developer/Xcode/DerivedData")
        #expect(FeatureExtractor.runtimeName("com.apple.CoreSimulator.SimRuntime.xrOS-2-0") == "visionOS 2.0")
    }

    @Test func launchAgentsAreReadFromTheirPlist() throws {
        let tmp = try TempDir()
        let agent = { (name: String, info: [String: Any]) in
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: try tmp.file("Library/LaunchAgents/" + name)))
        }
        try agent("a.gone.plist", ["ProgramArguments": [tmp.path + "/gone", "-x"]])
        try agent("b.there.plist", ["Program": try tmp.file("bin/tool"), "ProgramArguments": ["other"]])
        try agent("c.relative.plist", ["ProgramArguments": ["tool"]])
        try agent("d.empty.plist", [:])
        try tmp.file("Library/LaunchAgents/notes.txt")

        let found = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: [])).scan(context: ScanContext())
        #expect(found.map(\.name) == ["a.gone.plist", "b.there.plist", "c.relative.plist", "d.empty.plist"])
        #expect(found.map(\.programMissing) == [true, false, nil, nil])
        #expect(found.map(\.program) == [tmp.path + "/gone", tmp.path + "/bin/tool", "tool", nil])
        #expect(found.map(Rules.baseVerdict) == [.review, .keep, .keep, .keep])
    }

    @Test func appsAreFoundWithoutSpotlight() throws {
        let tmp = try TempDir()
        try tmp.dir("Applications/One.app/Contents/Inner.app")
        try tmp.dir("Applications/Suite/Two.app")
        let folders = [tmp.path + "/Applications", tmp.path + "/missing"]
        let expected: Set = [tmp.path + "/Applications/One.app", tmp.path + "/Applications/Suite/Two.app"]

        let off = ScanContextLoader.findApps(spotlight: (0, ""), folders: folders)
        #expect(off.paths == expected && off.incomplete)
        #expect(ScanContextLoader.findApps(spotlight: (1, "/x/Three.app\n"), folders: folders).incomplete)
        #expect(ScanContextLoader.findApps(spotlight: (0, "a warning\n"), folders: folders).incomplete)
        let on = ScanContextLoader.findApps(spotlight: (0, "/x/Three.app\n"), folders: folders)
        #expect(on.paths == expected.union(["/x/Three.app"]) && !on.incomplete)
    }

    @Test func incompleteAppListReachesTheFeatures() throws {
        let tmp = try TempDir()
        try tmp.dir("Library/WebKit/com.x.App")
        var ctx = ScanContext()
        let scanner = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
        #expect(scanner.scan(context: ctx).first?.appListIncomplete == nil)
        ctx.appListIncomplete = true
        #expect(scanner.scan(context: ctx).first?.appListIncomplete == true)
    }
}
