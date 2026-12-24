import Foundation

/// A folder or file the scanner will measure.
public struct Candidate: Hashable, Sendable {
    public let path: String
    public let location: Location
    public let name: String
    public let origin: String
}

/// Lists everything worth measuring. Reads directory listings only.
enum CandidateFinder {
    struct Found {
        var candidates: [Candidate] = []
        /// Places that exist but could not be listed.
        var unreadable: [UnreadableRoot] = []
    }

    static func find(in roots: ScanRoots) -> [Candidate] { search(roots).candidates }

    /// - Parameter shouldStop: Checked between entries; return true to stop with what was found so far.
    static func search(_ roots: ScanRoots, shouldStop: () -> Bool = { false }) -> Found {
        let fm = FileManager.default
        let isDir = { (p: String) -> Bool in var d: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
        var found = Found()
        func list(_ dir: String) -> [String] {
            if shouldStop() { return [] }
            if let problem = UnreadableRoot.check(dir, home: roots.home) {
                found.unreadable.append(problem)
                return []
            }
            return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        }
        var out: [Candidate] = []

        for (folder, location) in Layout.libraryLocations {
            let base = roots.library + "/" + folder
            for n in list(base) where !n.hasPrefix(".") {
                out.append(Candidate(path: base + "/" + n, location: location, name: n, origin: "library"))
            }
        }

        let skip: Set<String> = [".Trash", ".DS_Store", ".CFUserTextEncoding"]
        for n in list(roots.home) where n.hasPrefix(".") && !skip.contains(n) && isDir(roots.home + "/" + n) {
            out.append(Candidate(path: roots.home + "/" + n, location: .homeDot, name: n, origin: "home"))
        }

        for parent in Layout.toolchainParents {
            let base = roots.home + "/" + parent
            for n in list(base) where !n.hasPrefix(".") || parent == ".android/avd" {
                out.append(Candidate(path: base + "/" + n, location: .toolchain, name: n, origin: parent))
            }
        }

        for parent in Layout.xcodeParents {
            let base = roots.home + "/" + parent
            for n in list(base) where !n.hasPrefix(".") && isDir(base + "/" + n) {
                out.append(Candidate(path: base + "/" + n, location: .xcode, name: n, origin: parent))
            }
        }

        let agents = roots.library + "/LaunchAgents"
        for n in list(agents) where !n.hasPrefix(".") && n.hasSuffix(".plist") {
            out.append(Candidate(path: agents + "/" + n, location: .launchAgents, name: n, origin: "library"))
        }

        for root in roots.projectRoots {
            UnreadableRoot.walkProjects(root, home: roots.home, shouldStop: shouldStop,
                                        unreadable: &found.unreadable) { url, e in
                let n = url.lastPathComponent
                if n == ".git" { e.skipDescendants(); return }
                if Layout.artifactNames.contains(n), isDir(url.path) {
                    out.append(Candidate(path: url.path, location: .project, name: n, origin: "project"))
                    e.skipDescendants()
                }
            }
        }
        // A project root inside another (e.g. ~/Documents/Developer) must not be listed twice.
        var seen = Set<String>()
        found.candidates = out.filter { seen.insert($0.path).inserted }
        var reported = Set<String>()
        found.unreadable.removeAll { !reported.insert($0.path).inserted }
        return found
    }
}
