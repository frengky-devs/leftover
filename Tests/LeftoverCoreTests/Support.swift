import Foundation
import Testing
@testable import LeftoverCore

/// Builds features for a rule test without touching the disk.
func features(_ name: String, at location: Location, origin: String = "library",
              _ configure: (inout Features) -> Void = { _ in }) -> Features {
    var f = Features(path: "/Users/test/\(name)", origin: origin, location: location, name: name)
    f.sizeMB = 100
    f.daysSinceModified = 200
    configure(&f)
    return f
}

/// A temporary folder removed when the value is released.
final class TempDir {
    let path: String

    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("leftover-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Resolve /var → /private/var so prefix checks match what FileManager reports.
        path = url.resolvingSymlinksInPath().path
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    @discardableResult
    func file(_ relative: String, bytes: Int = 10, modified: Date? = nil) throws -> String {
        let p = path + "/" + relative
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: p))
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: p) }
        return p
    }

    @discardableResult
    func dir(_ relative: String) throws -> String {
        let p = path + "/" + relative
        try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        return p
    }
}

/// Real Git, so rules about what it ignores are tested against it.
func git(_ args: [String]) throws {
    let git = try #require(DeveloperTools.git())
    try #require(Shell.run(git, args).status == 0)
}

func item(_ path: String, _ verdict: Verdict) -> Item {
    var f = Features(path: path, origin: "library", location: .caches, name: (path as NSString).lastPathComponent)
    f.identity = FileIdentity(of: path) // as a scan records it, when something is there
    return Item(features: f, verdict: verdict, app: "Test", known: false, what: "test", explanation: "")
}
