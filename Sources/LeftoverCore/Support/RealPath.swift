import Foundation

/// Which file or folder a path led to. A path can be reused by something else; this can not.
public struct FileIdentity: Codable, Hashable, Sendable {
    public let device: Int32
    public let inode: UInt64

    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    /// Of the entry itself: a link is not followed. Nil when nothing is there.
    public init?(of path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        self.init(device: info.st_dev, inode: info.st_ino)
    }
}

enum RealPath {
    /// The path with every link resolved. Nil when it does not exist.
    static func of(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// The path of an entry with the links in its parent folders resolved, but not the entry itself,
    /// because moving or deleting a link acts on the link. Nil when the parent is gone.
    static func ofEntry(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard path.hasPrefix("/"), !["", "/", ".", ".."].contains(name),
              let parent = of((path as NSString).deletingLastPathComponent) else { return nil }
        return (parent == "/" ? "" : parent) + "/" + name
    }

    /// Every folder around a path, nearest first, starting with the path itself.
    static func selfAndAncestors(_ path: String) -> [String] {
        var out: [String] = []
        var p = path[...]
        while p.count > 1 {
            out.append(String(p))
            guard let slash = p.lastIndex(of: "/") else { break }
            p = p[..<slash]
        }
        return out
    }
}
