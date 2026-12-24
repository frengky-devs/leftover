import Foundation

/// Totals for one folder: size, file counts, newest change, file-type mix.
struct FolderStats {
    var files = 0
    var dirs = 0
    var bytes: Int64 = 0
    var newest: Date?
    var capped = false
    var hasGit = false
    /// Something inside could not be read, so the other facts are incomplete.
    var unreadable = false
    /// Files a build would not bring back: documents, archives, keys, keystores and signed packages.
    var valuable = 0
    var cacheDirs = 0
    var groups: [String: Int] = [:]

    /// Share of files per type group, among files with a known type.
    var mix: [String: Double] {
        let typed = max(groups.values.reduce(0, +), 1)
        var m: [String: Double] = [:]
        for (g, _) in Layout.fileGroups { m[g] = Double(groups[g] ?? 0) / Double(typed) }
        return m
    }
}

/// Walks a folder and adds up what is inside. `cap` is a safety limit on the number of files.
enum FolderWalker {
    static let defaultCap = 5_000_000
    private static let cacheHint = try! NSRegularExpression(
        pattern: "(?i)(cache|gpucache|code cache|shadercache|tmp|temp|crashpad|blob_storage)")
    private static let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .contentModificationDateKey]

    static func walk(_ path: String, cap: Int = defaultCap) -> FolderStats {
        var s = FolderStats()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return s }
        if !isDir.boolValue {
            if let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys) {
                s.files = 1
                s.bytes = Int64(v.totalFileAllocatedSize ?? 0)
                s.newest = v.contentModificationDate
            }
            return s
        }

        guard let cPath = strdup(path) else { return s }
        defer { free(cPath) }
        var roots: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        // PHYSICAL: symbolic links are not followed, also not when `path` itself is one.
        // NOCHDIR: folders are walked in parallel, and the current directory belongs to the whole process.
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return s }
        defer { fts_close(tree) }

        // Files with several names (hard links) take their space once.
        var linked = Set<FileIdentity>()
        while let entry = fts_read(tree) {
            let e = entry.pointee
            let kind = Int32(e.fts_info)
            if [FTS_DNR, FTS_ERR, FTS_NS].contains(kind) { s.unreadable = true }
            guard e.fts_level > 0, ![FTS_DP, FTS_DNR, FTS_ERR, FTS_NS, FTS_DC].contains(kind) else { continue }
            let name = String(cString: e.fts_path + Int(e.fts_pathlen) - Int(e.fts_namelen))
            // A folder in a repository, a file in a linked worktree or submodule.
            if name == ".git" { s.hasGit = true }
            if kind == FTS_D {
                s.dirs += 1
                if name == ".git" { fts_set(tree, entry, FTS_SKIP); continue }
                if cacheHint.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil {
                    s.cacheDirs += 1
                }
                continue
            }
            if let info = e.fts_statp?.pointee, info.st_nlink > 1,
               !linked.insert(FileIdentity(device: info.st_dev, inode: info.st_ino)).inserted { continue }
            s.files += 1
            if Layout.isValuable(name) { s.valuable += 1 }
            if let info = e.fts_statp?.pointee {
                s.bytes += Int64(info.st_blocks) * 512
                let changed = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                    + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
                if changed > (s.newest ?? .distantPast) { s.newest = changed }
            }
            if let g = Layout.groupByExtension["." + (name as NSString).pathExtension.lowercased()] {
                s.groups[g, default: 0] += 1
            }
            if s.files >= cap { s.capped = true; break }
        }
        return s
    }
}
