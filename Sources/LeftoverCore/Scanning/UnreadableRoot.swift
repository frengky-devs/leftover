import Foundation

/// A folder Leftover should have looked in but could not, so what is inside is missing from the results.
public struct UnreadableRoot: Codable, Hashable, Sendable {
    public enum Reason: String, Codable, Sendable {
        /// macOS privacy protection or file permissions.
        case noPermission
        /// It is a link, or inside one: its contents are somewhere else and are not scanned.
        case symbolicLink
        case other
    }

    public let path: String
    public let reason: Reason
    /// It is, or is inside, a folder searched for projects.
    public let isProject: Bool

    public var message: String {
        switch reason {
        case .noPermission: "no permission to read it"
        case .symbolicLink: "it is a link to another place"
        case .other: "it could not be read"
        }
    }

    /// Why the folder can't be listed. Nil when it can, or when it does not exist.
    static func check(_ path: String, home: String, isProject: Bool = false) -> UnreadableRoot? {
        let result = { UnreadableRoot(path: path, reason: $0, isProject: isProject) }
        // Links above the home folder are part of how the Mac is set up; only those below it matter.
        let own = path.hasPrefix(home + "/")
            ? RealPath.selfAndAncestors(path).filter { $0.hasPrefix(home + "/") } : path == home ? [] : [path]
        if own.contains(where: isLink) { return result(.symbolicLink) }
        if let folder = opendir(path) {
            closedir(folder)
            return nil
        }
        switch errno {
        case ENOENT, ENOTDIR: return nil
        case EPERM, EACCES: return result(.noPermission)
        default: return result(.other)
        }
    }

    private static func isLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    /// Walks a project folder. `visit` gets each entry and the enumerator; folders that can't be listed go to `unreadable`.
    static func walkProjects(_ root: String, home: String, shouldStop: () -> Bool,
                             unreadable: inout [UnreadableRoot],
                             visit: (URL, FileManager.DirectoryEnumerator) -> Void) {
        if let problem = check(root, home: home, isProject: true) {
            unreadable.append(problem)
            return
        }
        final class Failed { var paths: [String] = [] }
        let failed = Failed()
        guard let e = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey],
            errorHandler: { url, _ in failed.paths.append(url.path); return true }) else { return }
        for case let url as URL in e {
            if shouldStop() { return }
            visit(url, e)
        }
        // Something that vanished meanwhile gives no problem here.
        unreadable += failed.paths.compactMap { check($0, home: home, isProject: true) }
    }
}
