import Foundation
import Testing
@testable import LeftoverCore

@Suite struct SavedScanTests {
    private func store(_ tmp: TempDir) -> ScanStore {
        ScanStore(url: URL(fileURLWithPath: tmp.path + "/support/last-scan.json"))
    }

    private func facts(_ path: String) -> Features {
        var f = Features(path: path, origin: "library", location: .caches, name: (path as NSString).lastPathComponent)
        f.sizeMB = 12.34
        f.fileMix = ["db": 0.5]
        f.needsFullDiskAccess = true
        return f
    }

    @Test func roundTripReplacesTheFileAndIsPrivate() throws {
        let tmp = try TempDir()
        let store = store(tmp)
        #expect(store.load() == nil)
        let path = try tmp.file("a")
        let date = Date(timeIntervalSinceNow: -1000)
        try store.save(SavedScan(date: .distantPast, features: []))
        try store.save(SavedScan(date: date, features: [facts(path)]))

        let scan = try #require(store.load())
        #expect(scan.version == 1)
        #expect(abs(scan.date.timeIntervalSince(date)) < 0.001)
        #expect(scan.features == [facts(path)])
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.path + "/support") == ["last-scan.json"])
        store.remove()
        #expect(store.load() == nil)
    }

    @Test func corruptFilesAndOtherVersionsAreIgnored() throws {
        let tmp = try TempDir()
        let store = store(tmp)
        try tmp.file("support/last-scan.json")
        #expect(store.load() == nil)
        var scan = SavedScan(date: Date(), features: [])
        scan.version = 2
        try store.save(scan)
        #expect(store.load() == nil)
    }

    @Test func vanishedPathsAreDroppedButBrokenLinksStay() throws {
        let tmp = try TempDir()
        let link = tmp.path + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: tmp.path + "/nowhere")
        let there = try tmp.file("there")
        try store(tmp).save(SavedScan(date: Date(), features: [tmp.path + "/gone", link, there].map(facts)))
        #expect(store(tmp).load()?.features.map(\.path) == [link, there])
    }

    @Test func measuringAgainReadsTheDiskAndTheContextAfresh() throws {
        let tmp = try TempDir()
        try tmp.file("Library/Application Support/Slack/data.db", bytes: 5000)
        let gone = try tmp.dir("Library/Application Support/Gone")
        let scanner = LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
        let old = scanner.scan(context: ScanContext())
        #expect(old.count == 2)
        try tmp.file("Library/Application Support/Slack/more.db", bytes: 50_000)
        try FileManager.default.removeItem(atPath: gone)
        var context = ScanContext()
        context.installedNames = ["slack"]

        let new = scanner.measure(old, context: context)
        #expect(new.map(\.name) == ["Slack"])
        #expect(new.first?.files == 2)
        #expect(new.first?.installedMatch == 2)
        #expect(new.first?.origin == "library" && new.first?.location == .appSupport)
        #expect(scanner.measure(old, context: context, shouldStop: { true }).isEmpty)
    }

    @Test func momentsAreWordedByCalendarDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let at = { (day: Int, hour: Int, minute: Int) in
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        let moment = { Format.moment($0, now: at(10, 16, 0), calendar: calendar, locale: Locale(identifier: "en_GB")) }
        #expect(moment(at(10, 14, 5)) == "today at 14:05")
        #expect(moment(at(9, 23, 50)) == "yesterday")
        #expect(moment(at(5, 17, 0)) == "5 days ago")
    }
}

@Suite struct FullDiskAccessTests {
    private func cocoa(_ code: Int32) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
    }

    @Test func onlyPrivacyProtectionCounts() {
        #expect(FeatureExtractor.needsFullDiskAccess(after: cocoa(EPERM)) == true)
        #expect(FeatureExtractor.needsFullDiskAccess(after: cocoa(EACCES)) == nil)
        #expect(FeatureExtractor.needsFullDiskAccess(after: CocoaError(.fileReadNoPermission)) == nil)
    }

    /// The error macOS really gives carries the reason.
    @Test func ordinaryPermissionProblemLeavesItEmpty() throws {
        let tmp = try TempDir()
        let locked = try tmp.dir("Library/Caches/locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: locked)
            Issue.record("the folder could be listed")
        } catch {
            let reason = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
            #expect(reason?.domain == NSPOSIXErrorDomain && reason?.code == Int(EACCES))
        }
        let f = try #require(LeftoverScanner(roots: ScanRoots(home: tmp.path, projectRoots: []))
            .scan(context: ScanContext()).first)
        #expect(!f.readable)
        #expect(f.needsFullDiskAccess == nil)
    }

    @Test func factsWithoutItCanStillBeRead() throws {
        var f = features("x", at: .caches)
        let old = try JSONEncoder().encode(f)
        #expect(!String(decoding: old, as: UTF8.self).contains("needsFullDiskAccess"))
        #expect(try JSONDecoder().decode(Features.self, from: old).needsFullDiskAccess == nil)
        f.needsFullDiskAccess = true
        #expect(try JSONDecoder().decode(Features.self, from: JSONEncoder().encode(f)).needsFullDiskAccess == true)
    }
}
