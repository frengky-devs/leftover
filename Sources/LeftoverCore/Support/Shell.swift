import Foundation

/// Runs command-line tools with a hard timeout. Never blocks forever, even when a tool waits for input,
/// ignores the request to quit, or leaves a background process holding its output.
enum Shell {
    /// Time a tool gets to quit by itself after the timeout, before it is killed.
    static let grace: TimeInterval = 1

    /// Returns the exit status (-1 if it could not start, was killed or was stopped) and combined output.
    /// - Parameters:
    ///   - environment: Added to this process's environment, which is passed on without its `GIT_` variables.
    ///   - shouldStop: Checked several times a second; return true to end the tool early.
    static func run(_ launchPath: String, _ args: [String], environment: [String: String] = [:],
                    timeout: TimeInterval = 15,
                    shouldStop: () -> Bool = { false }) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        // Without Git's own variables: they would point it at another repository than the one asked about.
        p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            .merging(environment) { _, new in new }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return (-1, "") }

        // Only this thread reads, and never blocks in a read, so the deadlines below always hold.
        let fd = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var data = Data()
        var atEnd = false
        var buffer = [UInt8](repeating: 0, count: 65_536)
        func readAvailable(until limit: DispatchTime) {
            while !atEnd, DispatchTime.now() < limit {
                let n = read(fd, &buffer, buffer.count)
                if n > 0 { data.append(contentsOf: buffer[0..<n]); continue }
                if n < 0 && errno == EINTR { continue }
                atEnd = n == 0 || errno != EAGAIN
                return
            }
        }

        let deadline = DispatchTime.now() + timeout
        var killAt: DispatchTime?
        var killed = false
        var finished = false
        while !finished {
            if atEnd {
                finished = exited.wait(timeout: .now() + 0.05) == .success
            } else {
                var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                _ = poll(&waiting, 1, 50)
                // Asked before reading: once the tool has exited, all it wrote is already in the pipe. The end of
                // the pipe is not waited for, because a background child may hold it open.
                finished = exited.wait(timeout: .now()) == .success
                readAvailable(until: killAt ?? deadline)
            }
            if finished { break }
            let now = DispatchTime.now()
            if let limit = killAt {
                guard now >= limit else { continue }
                if killed { break }
                kill(p.processIdentifier, SIGKILL)
                killed = true
                killAt = now + 0.5
            } else if now >= deadline || shouldStop() {
                p.terminate()
                killAt = now + Self.grace
            }
        }
        let succeeded = finished && killAt == nil && p.terminationReason == .exit
        return (succeeded ? p.terminationStatus : -1, String(decoding: data, as: UTF8.self))
    }
}
