import Foundation

/// One running copy of ClearView per user. Two copies would each poll every server and overwrite each other's
/// `hosts.json`, so a privacy change made in one could be undone by the other. The lock is an exclusive `flock`
/// on a file in ClearView's private folder, held for as long as this object lives; the system releases it when
/// the process ends, also after a crash.
public final class SingleInstanceLock: Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }

    public enum Outcome: Sendable {
        case acquired(SingleInstanceLock)
        /// Another running copy holds the lock.
        case heldByAnotherCopy
        /// The lock file could not be opened or locked (for example the folder is not writable).
        case unavailable(String)
    }

    /// Tries to take the lock without waiting.
    public static func acquire(in directory: URL = ClearViewContainer.privateDirectory()) -> Outcome {
        let path = directory.appendingPathComponent("clearview.lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .unavailable(String(cString: strerror(errno))) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let failure = errno
            close(descriptor)
            return failure == EWOULDBLOCK ? .heldByAnotherCopy : .unavailable(String(cString: strerror(failure)))
        }
        return .acquired(SingleInstanceLock(descriptor: descriptor))
    }
}
