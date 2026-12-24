import AppKit
import LeftoverCore

/// Which apps run right now. Quick enough to read again whenever the user is about to move something.
enum RunningApps {
    /// The names and bundle IDs of everything that runs, in the form of `Names.normalize`.
    static func names() -> Set<String> {
        var out: Set<String> = []
        for app in NSWorkspace.shared.runningApplications {
            for name in [app.localizedName, app.bundleIdentifier, app.executableURL?.lastPathComponent] {
                if let name { out.insert(Names.normalize(name)) }
            }
        }
        // Tools without a window or an icon are not in that list.
        var pids = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(Int(max(count, 0))) where proc_pidpath(pid, &path, UInt32(path.count)) > 0 {
            out.insert(Names.normalize((String(cString: path) as NSString).lastPathComponent))
        }
        out.remove("")
        return out
    }

    /// The app to quit before the item is removed, when it is one of the running ones.
    static func owner(of item: Item, in running: Set<String>) -> String? {
        let f = item.features
        switch f.location {
        case .xcode:
            // Named after projects and devices. Xcode uses all of it, the Simulator only its own part.
            if item.app == "Xcode" { return running.contains("xcode") ? "Xcode" : nil }
            return running.contains("simulator") ? "Simulator" : nil
        case .project:
            return f.name == "DerivedData" && running.contains("xcode") ? "Xcode" : nil
        case .launchAgents:
            return nil
        default:
            let name = Names.normalize(f.name)
            let isRunning = running.contains(Names.core(f.name))
                || running.contains(Names.normalize(Names.stripDecorations(f.name)))
                || (item.app != "Unknown" && running.contains(Names.normalize(item.app)))
                || (name.count > 3 && running.contains { $0.hasPrefix(name) })
            return isRunning ? (item.app == "Unknown" ? item.name : item.app) : nil
        }
    }
}
