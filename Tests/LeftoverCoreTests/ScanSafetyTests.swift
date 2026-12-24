import Foundation
import Testing
@testable import LeftoverCore

/// Facts the scan must get right before anything can be called Safe.
@Suite struct ScanSafetyTests {
    private let fm = FileManager.default

    private func scan(_ tmp: TempDir, projects: [String] = ["Code"]) -> ScanResult {
        LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: projects.map { tmp.path + "/" + $0 }))
            .scanAll(context: ScanContext())
    }

    // MARK: Projects

    private func project(_ tmp: TempDir, _ folder: String, ignored: String) throws {
        try tmp.dir(folder)
        try git(["init", "-q", tmp.path + "/" + folder])
        try ignored.write(toFile: tmp.path + "/" + folder + "/.gitignore", atomically: true, encoding: .utf8)
    }

    private func verdict(_ tmp: TempDir) throws -> Verdict {
        Rules.baseVerdict(try #require(scan(tmp).features.first { $0.location == .project }))
    }

    @Test func provenBuildOutputIsSafe() throws {
        let tmp = try TempDir()
        try project(tmp, "Code/app", ignored: "target/\n")
        try tmp.file("Code/app/Cargo.toml")
        try tmp.file("Code/app/target/debug/app.o")
        #expect(try verdict(tmp) == .safe)
        try tmp.file("Code/app/target/thesis.pdf")
        #expect(try verdict(tmp) == .review)
    }

    @Test func buildFileOfAnotherToolProvesNothing() throws {
        let tmp = try TempDir()
        try project(tmp, "Code/app", ignored: "target/\n")
        try tmp.file("Code/app/package.json")
        try tmp.file("Code/app/target/x.o")
        #expect(try verdict(tmp) == .review)
    }

    @Test func repositoryInTheHomeFolderIsNotAProject() throws {
        let tmp = try TempDir()
        try project(tmp, "", ignored: "*\n")
        try tmp.file("Code/app/Cargo.toml")
        try tmp.file("Code/app/target/x.o")
        #expect(try verdict(tmp) == .review)
    }

    @Test func filesGitTracksInsideAnIgnoredFolderCount() throws {
        let tmp = try TempDir()
        try project(tmp, "Code/app", ignored: "target/\n")
        try tmp.file("Code/app/Cargo.toml")
        try tmp.file("Code/app/target/x.o")
        try git(["-C", tmp.path + "/Code/app", "add", "-f", "target/x.o"])
        #expect(try verdict(tmp) == .review)
    }

    @Test func withoutDeveloperToolsNothingCountsAsIgnored() throws {
        let tmp = try TempDir()
        try project(tmp, "Code/app", ignored: "target/\n")
        try tmp.file("Code/app/Cargo.toml")
        try tmp.file("Code/app/target/x.o")
        try tmp.file("Code/app/lib/target/y.o")
        final class Count: @unchecked Sendable { var n = 0 } // asked before the parallel part
        let asked = Count()
        var scanner = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: [tmp.path + "/Code"]))
        scanner.findGit = { asked.n += 1; return nil }
        let found = scanner.scan(context: ScanContext())
        #expect(found.count == 2 && found.allSatisfy { !$0.gitIgnored })
        #expect(asked.n == 1)
        scanner.roots.projectRoots = []
        _ = scanner.scan(context: ScanContext())
        #expect(asked.n == 1)
    }

    @Test func gitIsOnlyFoundInsideInstalledTools() throws {
        let tmp = try TempDir()
        #expect(DeveloperTools.git(selected: nil) == nil)
        #expect(DeveloperTools.git(selected: tmp.path + "\n") == nil)
        let git = try tmp.file("usr/bin/git")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: git)
        #expect(DeveloperTools.git(selected: tmp.path + "\n") == git)
    }

    @Test func everyBuildFolderHasItsBuildFiles() {
        #expect(Set(Layout.buildFiles.keys) == Layout.artifactNames)
        #expect(Layout.hasMatchingBuildFile("__pycache__", siblings: ["main.py"]))
        #expect(!Layout.hasMatchingBuildFile("__pycache__", siblings: ["package.json"]))
        #expect(!Layout.hasMatchingBuildFile("build", siblings: ["package.json", "Cargo.toml"]))
    }

    @Test(arguments: [
        ("report.PDF", true), ("backup.tar.gz", true), ("dump.sql.gz", true), ("release.keystore", true), ("id.pem", true),
        ("app-release.apk", true), ("App.ipa", true),
        ("app-debug.apk", false), ("main.js.gz", false), ("cacert.pem", false), ("README.md", false), ("x.class", false),
    ])
    func filesWorthKeeping(name: String, valuable: Bool) {
        #expect(Layout.isValuable(name) == valuable)
    }

    // MARK: Folders that can't be read

    @Test func unreadableAndLinkedRootsAreReported() throws {
        let tmp = try TempDir()
        try tmp.dir("Library/Caches/com.x.App")
        try tmp.dir("other/com.y.App")
        try tmp.file(".nvm/versions/node/v18.0.0/bin/node")
        try fm.createSymbolicLink(atPath: tmp.path + "/Library/Logs", withDestinationPath: tmp.path + "/other")
        let locked = try tmp.dir("Code")
        #expect(scan(tmp).unreadableRoots.map(\.reason) == [.symbolicLink])
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }

        let result = scan(tmp)
        #expect(result.unreadableRoots.map(\.path) == [tmp.path + "/Library/Logs", locked])
        #expect(result.unreadableRoots.map(\.reason) == [.symbolicLink, .noPermission])
        #expect(!result.features.contains { $0.name == "com.y.App" })
        let node = try #require(result.features.first { $0.name == "v18.0.0" })
        #expect(node.projectListIncomplete == true)
        #expect(ScanContextLoader.readProjects([locked], home: tmp.path).incomplete)
    }

    @Test func missingRootsAreNoProblem() throws {
        let tmp = try TempDir()
        #expect(scan(tmp).unreadableRoots.isEmpty)
        #expect(!ScanContextLoader.readProjects([tmp.path + "/Code"], home: tmp.path).incomplete)
    }

    @Test func unreadableFolderInsideAProjectRootIsReported() throws {
        let tmp = try TempDir()
        let locked = try tmp.dir("Code/app/locked")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        let found = scan(tmp).unreadableRoots
        #expect(found.count == 1 && found.first?.path.hasSuffix(locked) == true) // "/private" may come before it
    }

    @Test func cacheWithAnUnreadableFolderInsideIsNotSafe() throws {
        let tmp = try TempDir()
        let locked = try tmp.dir("Library/Caches/com.x.App/locked")
        #expect(scan(tmp).features.map(Rules.baseVerdict) == [.safe])
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        #expect(scan(tmp).features.map(Rules.baseVerdict) == [.review])
    }

    @Test func sameFolderUnderTwoNamesIsScannedOnce() throws {
        let tmp = try TempDir()
        let code = try tmp.dir("Code")
        #expect(ScanRoots.distinct([code, code + "/", tmp.path + "/missing"]) == [code])
    }

    // MARK: Measuring

    @Test func hardLinksAreCountedOnce() throws {
        let tmp = try TempDir()
        let file = try tmp.file("a/one", bytes: 100_000)
        for i in 0..<5 { try fm.linkItem(atPath: file, toPath: tmp.path + "/a/link\(i)") }
        let s = FolderWalker.walk(tmp.path + "/a")
        #expect(s.files == 1)
        #expect(s.bytes >= 100_000 && s.bytes < 200_000)
    }

    @Test func anotherAppOfTheSameMakerIsNoticed() throws {
        let tmp = try TempDir()
        try tmp.dir("Library/Application Support/com.maker.Gone")
        var context = ScanContext()
        let scanner = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
        #expect(scanner.scan(context: context).first?.vendorInstalled == nil)
        context.installedIDs = ["com.maker.other"]
        #expect(scanner.scan(context: context).first?.vendorInstalled == true)
    }

    // MARK: Stop

    @Test func stoppingEndsTheListingToo() throws {
        let tmp = try TempDir()
        for i in 0..<20 { try tmp.dir("Code/app\(i)/build") }
        let roots = ScanRoots(home: tmp.path, projectRoots: [tmp.path + "/Code"])
        var asked = 0
        let found = CandidateFinder.search(roots, shouldStop: { asked += 1; return asked > 25 })
        #expect(found.candidates.count < 20)
        try "\"1.2.3\"".write(toFile: try tmp.file("Code/package.json"), atomically: true, encoding: .utf8)
        #expect(ScanContextLoader.readProjects(roots.projectRoots, home: nil, shouldStop: { true }).text.isEmpty)
        var steps: [String] = []
        let context = ScanContextLoader.load(roots: roots, shouldStop: { true }) { steps.append($0) }
        #expect(context.systemNames.isEmpty && context.projectConfigText.isEmpty && steps.count == 1)
    }
}

@Suite struct ShellTests {
    private func timed(_ script: String, timeout: TimeInterval,
                       shouldStop: () -> Bool = { false }) -> (status: Int32, output: String, seconds: TimeInterval) {
        let start = Date()
        let r = Shell.run("/bin/sh", ["-c", script], timeout: timeout, shouldStop: shouldStop)
        return (r.status, r.output, Date().timeIntervalSince(start))
    }

    @Test func readsAllOutputAndTheStatus() {
        let r = timed("i=0; while [ $i -lt 20000 ]; do echo 0123456789; i=$((i+1)); done; exit 3", timeout: 30)
        #expect(r.status == 3)
        #expect(r.output.utf8.count == 220_000)
        #expect(Shell.run("/missing/tool", []).status == -1)
    }

    @Test func childThatIgnoresTheRequestToQuitIsKilled() {
        let r = timed("trap '' TERM; echo ready; while :; do sleep 0.1; done", timeout: 0.5)
        #expect(r.status == -1)
        #expect(r.output.hasPrefix("ready"))
        #expect(r.seconds >= 1.4 && r.seconds < 6)
    }

    @Test func backgroundChildHoldingTheOutputIsNotWaitedFor() {
        let r = timed("sleep 20 & echo done", timeout: 10)
        #expect(r.status == 0)
        #expect(r.output == "done\n")
        #expect(r.seconds < 8)
    }

    @Test func stopEndsATool() {
        let r = timed("exec sleep 20", timeout: 20, shouldStop: { true })
        #expect(r.status == -1)
        #expect(r.seconds < 8)
    }
}
