import Testing
@testable import LeftoverCore

@Suite struct NamesTests {
    @Test(arguments: [
        ("Google Chrome", "googlechrome"),
        ("com.foo-bar_App", "comfoobarapp"),
        ("Café 2", "caf2"),
    ])
    func normalize(input: String, expected: String) {
        #expect(Names.normalize(input) == expected)
    }

    @Test(arguments: [
        ("UBF8T346G9.Office", "Office"),
        ("group.net.example.App", "net.example.App"),
        ("com.example.app.plist", "com.example.app"),
        ("com.example.app.savedState", "com.example.app"),
        ("Plain", "Plain"),
    ])
    func stripDecorations(input: String, expected: String) {
        #expect(Names.stripDecorations(input) == expected)
    }

    /// Regression: `.plist` names used to keep the extension, so system daemons looked like leftovers.
    @Test(arguments: [
        ("com.apple.familycircled", "familycircle"),
        ("askpermissiond.plist", "askpermission"),
        ("com.example.SyncHelper", "sync"),
        ("d", "d"),
    ])
    func core(input: String, expected: String) {
        #expect(Names.core(input) == expected)
    }

    @Test func bundleIDs() {
        #expect(Names.isBundleID("com.proxyman.NSProxy"))
        #expect(Names.isBundleID("UBF8T346G9.com.microsoft.teams"))
        #expect(!Names.isBundleID("Google"))
        #expect(!Names.isBundleID(".gradle"))
    }

    @Test func appNameFromBundleID() {
        #expect(Names.appName(fromBundleID: "com.proxyman.NSProxy") == "NSProxy (com.proxyman)")
        #expect(Names.appName(fromBundleID: "com.example") == nil)
    }
}

@Suite struct VersionsTests {
    @Test func findsVersions() {
        #expect(Versions.find(in: "kotlin-native-prebuilt-macos-aarch64-2.0.21") == ["2.0.21"])
        #expect(Versions.find(in: "v24.21.0") == ["24.21.0"])
        #expect(Versions.find(in: "stable-aarch64-apple-darwin").isEmpty)
    }

    @Test func comparesNumerically() {
        #expect(Versions.newest(["1.9.0", "1.10.0", "1.2.5"]) == "1.10.0")
        #expect(Versions.newest([]) == nil)
    }

    @Test func countsMentionsInProjectFiles() {
        let text = """
        kotlin = "2.0.21"
        distributionUrl=https://services.gradle.org/distributions/gradle-8.9-bin.zip
        node=22.1.0
        """
        #expect(Versions.mentions(of: "2.0.21", in: text) == 1)
        #expect(Versions.mentions(of: "8.9", in: text) == 1)
        #expect(Versions.mentions(of: "22.1.0", in: text) == 1)
        #expect(Versions.mentions(of: "1.0", in: text) == 0)
        #expect(Versions.mentions(of: "18.20.4", in: "node >=18.20.4 <19, =18.20.41, =18.20.4") == 2)
    }
}

@Suite struct FormatTests {
    @Test func sizes() {
        #expect(Format.size(2150) == "2.3 GB")
        #expect(Format.size(860) == "902 MB")
        #expect(Format.size(0.3) == "under 1 MB")
    }

    @Test func sizesMatchFinderAtTheBoundaries() {
        let bytes = { (n: Double) in Format.size(n / 1_048_576) }
        #expect(Format.size(0.95) == "under 1 MB") // 996,147 bytes
        #expect(bytes(1_000_001) == "1 MB")
        #expect(bytes(999_400_000) == "999 MB")
        #expect(bytes(999_600_000) == "1.0 GB")
        #expect(bytes(1_000_400_000) == "1.0 GB")
        #expect(Format.size(41.4 * 1024) == "44.5 GB")
    }

    @Test func ages() {
        #expect(Format.age(-1) == nil)
        #expect(Format.age(0.5) == "changed today")
        #expect(Format.age(6) == "last changed 6 days ago")
        #expect(Format.age(90) == "last changed 3 months ago")
        #expect(Format.shortAge(.greatestFiniteMagnitude) == "—")
        #expect(Format.shortAge(800) == "2.2 yr")
    }

    @Test func relativeAges() {
        #expect(Format.relativeAge(-1) == nil)
        #expect(Format.relativeAge(.greatestFiniteMagnitude) == nil)
        #expect(Format.relativeAge(0.5) == "today")
        #expect(Format.relativeAge(1.5) == "yesterday")
        #expect(Format.relativeAge(20) == "20 days ago")
        #expect(Format.relativeAge(90) == "3 months ago")
        #expect(Format.relativeAge(800) == "2.2 years ago")
        #expect(Format.age(1.5) == "last changed yesterday")
        #expect(Format.age(800) == "last changed 2.2 years ago")
    }
}
