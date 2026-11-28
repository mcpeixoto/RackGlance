import Darwin
import Foundation

/// An exclusive advisory lock on a file, held for as long as this object lives. Two RackGlance
/// processes (an installed copy and a dev build) share one GitHub quota, so only the one holding
/// the lock polls. The kernel drops the lock when the process exits, crashes included.
public final class ProcessLock: @unchecked Sendable {
    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    /// nil when another open file description already holds the lock (another process, or
    /// another `ProcessLock` on the same path in this one).
    public static func acquire(path: String) -> ProcessLock? {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        return ProcessLock(fd: fd)
    }

    public func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit { release() }
}
