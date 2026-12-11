import Darwin
import Foundation

/// One cleaning at a time, across the app and the command line tool. Both take it before they remove anything: two
/// runs at once would race on the same files, on the receipts and on History. The system gives it back by itself
/// when the process that holds it dies, so a crash never leaves it taken.
public enum RunLock {
    public final class Hold: @unchecked Sendable {
        private let lock = NSLock()
        private var descriptor: Int32

        init(_ descriptor: Int32) { self.descriptor = descriptor }

        public func release() {
            lock.lock(); defer { lock.unlock() }
            if descriptor >= 0 { close(descriptor) }
            descriptor = -1
        }

        deinit { release() }
    }

    static func file(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/TidyMac/run.lock")
    }

    /// The lock file, made if needed. Nil when it cannot be: nothing then keeps two runs apart, and cleaning goes
    /// on rather than stopping for a folder TidyMac could not write to anyway.
    private static func open(home: URL) -> Int32? {
        let url = file(home: home)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = Darwin.open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        return descriptor >= 0 ? descriptor : nil
    }

    /// Whether another run holds the lock right now.
    public static func isHeld(home: URL = Paths.home) -> Bool {
        guard let descriptor = open(home: home) else { return false }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    /// Waits for its turn without holding a thread. Nil when the task is cancelled first.
    public static func acquire(home: URL = Paths.home) async -> Hold? {
        guard let descriptor = open(home: home) else { return Hold(-1) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { close(descriptor); return Hold(-1) }
            if Task.isCancelled { close(descriptor); return nil }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return Hold(descriptor)
    }

    /// For code that cannot wait asynchronously. It blocks until the other run is done.
    static func acquireBlocking(home: URL = Paths.home) -> Hold {
        guard let descriptor = open(home: home) else { return Hold(-1) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { close(descriptor); return Hold(-1) }
        }
        return Hold(descriptor)
    }
}
