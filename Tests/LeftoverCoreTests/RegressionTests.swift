import Foundation
import Testing
@testable import LeftoverCore

/// One test for each mistake Leftover once made with somebody's files or in what it told them.
@Suite struct RegressionTests {
    @Test func gradleSettingsWrittenByTheUserAreNotSafe() throws {
        let tmp = try TempDir()
        try tmp.file(".gradle/gradle.properties", bytes: 6000)
        try tmp.file(".gradle/init.d/one.gradle", bytes: 3000)
        try tmp.file(".gradle/init.d/two.gradle", bytes: 3000)
        let explainer = try Explainer.bundled()
        let items = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
            .scan(context: ScanContext()).map(explainer.item(for:)).filter { $0.features.origin == ".gradle" }
        #expect(items.count == 2)
        for it in items { #expect(it.verdict != .safe, "\(it.features.name)") }
    }

    @Test func foldersWithManyFilesAreMeasuredFully() throws {
        let tmp = try TempDir()
        // 401 files, cloned as a whole 49 times: much faster than creating each one.
        for i in 0..<401 { try Data().write(to: URL(fileURLWithPath: try tmp.dir("many/0") + "/\(i)")) }
        for i in 1..<50 { try #require(clonefile(tmp.path + "/many/0", tmp.path + "/many/\(i)", 0) == 0) }
        let s = FolderWalker.walk(tmp.path + "/many")
        #expect(s.files == 20_050)
        #expect(!s.capped)
    }

    @Test func gitFileOfALinkedWorktreeCountsAsARepository() throws {
        let tmp = try TempDir()
        try tmp.file("build/worktree/.git")
        #expect(FolderWalker.walk(tmp.path + "/build").hasGit)
    }

    @Test(arguments: [
        (".nvmrc", "v22.11.0\n", "22.11.0"),
        (".node-version", "22.11.0\n", "22.11.0"),
        (".tool-versions", "java temurin-17.0.2\nnodejs 22.11.0\n", "22.11.0"),
        ("rust-toolchain", "1.75.0\n", "1.75.0"),
    ])
    func bareVersionPinsCountAsMentions(file: String, text: String, version: String) throws {
        let tmp = try TempDir()
        try text.write(toFile: try tmp.file("app/" + file), atomically: true, encoding: .utf8)
        let config = ScanContextLoader.projectConfigText([tmp.path])
        #expect(Versions.mentions(of: version, in: config) == 1)
    }

    @Test func assignedVersionDoesNotMatchALongerOne() {
        #expect(Versions.mentions(of: "2.0", in: "kotlin=2.0.21") == 0)
    }

    @Test func nvmDefaultNodeMeansTheNewestInstalled() throws {
        let tmp = try TempDir()
        try "node".write(toFile: try tmp.file(".nvm/alias/default"), atomically: true, encoding: .utf8)
        try tmp.dir(".nvm/versions/node/v9.11.2")
        try tmp.dir(".nvm/versions/node/v22.11.0")
        #expect(ScanContextLoader.resolveNvmDefault(home: tmp.path) == "v22.11.0")
    }

    @Test func namesContainingUtmAreNotTheVirtualMachineApp() throws {
        let table = try KnownApps.bundled()
        #expect(table.lookup("com.acme.nutmeg")?.app != "UTM")
        #expect(table.lookup("OutMail")?.app != "UTM")
    }

    @Test func keptItemIsNotCalledALeftover() throws {
        let f = features(".sometool", at: .homeDot, origin: "home") { $0.isDevToolHome = true }
        let it = try Explainer.bundled().item(for: f)
        #expect(it.verdict == .keep)
        #expect(!it.explanation.contains("likely left over"))
    }

    @Test func itemTheUserKeepsIsNotCalledSafe() throws {
        let tmp = try TempDir()
        let suite = tmp.path + "/settings" // a path, so the file is not created in ~/Library/Preferences
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let kept = KeptPaths(defaults: defaults)
        let it = try Explainer.bundled().item(for: features("com.example.App", at: .caches))
        try #require(it.explanation.contains("Safe to remove"))
        kept.add(it.id)
        let applied = try #require(kept.apply(to: [it]).first)
        #expect(applied.verdict == .keep)
        #expect(!applied.explanation.contains("Safe to remove"))
    }
}
