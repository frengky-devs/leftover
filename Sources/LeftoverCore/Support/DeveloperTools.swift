import Foundation

/// Finds Apple's developer tools without triggering the dialog that offers to install them.
enum DeveloperTools {
    /// The real `git`, or nil when the developer tools are not installed. `/usr/bin/git` always exists, but
    /// without the tools it only opens the install dialog.
    static func git() -> String? {
        let found = Shell.run("/usr/bin/xcode-select", ["-p"])
        return git(selected: found.status == 0 ? found.output : nil)
    }

    /// - Parameter selected: What `xcode-select -p` printed; nil when it failed.
    static func git(selected: String?) -> String? {
        guard let folder = selected?.trimmingCharacters(in: .whitespacesAndNewlines), folder.hasPrefix("/") else { return nil }
        let git = folder + "/usr/bin/git"
        return FileManager.default.isExecutableFile(atPath: git) ? git : nil
    }
}
