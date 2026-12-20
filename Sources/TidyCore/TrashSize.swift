import Foundation

/// The size of the user's Trash, shared by everything that shows or checks it. Walking a large Trash takes a while,
/// so only the items that arrived or changed since the last reading are measured.
public final class TrashSize: @unchecked Sendable {
    public struct Reading: Sendable, Equatable {
        public let size: Int64
        public let apps: Int
        public init(size: Int64, apps: Int) { self.size = size; self.apps = apps }
    }

    public static let shared = TrashSize()

    /// What tells a top-level item apart from the one measured before, without walking it.
    private struct Stamp: Equatable {
        let inode: UInt64
        let modified, modifiedNanos, changed, changedNanos: Int

        init?(_ path: String) {
            var s = stat()
            guard lstat(path, &s) == 0 else { return nil }
            inode = UInt64(s.st_ino)
            (modified, modifiedNanos) = (s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec)
            (changed, changedNanos) = (s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec)
        }
    }

    private let root: URL
    private let maxAge: TimeInterval
    private let measure: @Sendable (URL) -> Int64
    private let now: @Sendable () -> Date

    /// Held for a whole reading, so two callers never walk the same items; guards `items` and `measuredAll`.
    private let refreshLock = NSLock()
    private var items: [String: (stamp: Stamp, size: Int64)] = [:]
    private var measuredAll = Date.distantPast
    /// Guards `stored` only, so `latest` never waits for a reading in progress.
    private let latestLock = NSLock()
    private var stored: Reading?

    /// - Parameter maxAge: how long sizes are trusted. A file written deep inside a trashed folder leaves the folder's
    ///   own dates alone, so everything is measured again after this.
    init(root: URL = Paths.home(".Trash"), maxAge: TimeInterval = 15 * 60,
         measure: @escaping @Sendable (URL) -> Int64 = { FileSize.allocated($0) },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.root = root; self.maxAge = maxAge; self.measure = measure; self.now = now
    }

    /// The last reading, without touching the disk. The only one to use on the main thread.
    public var latest: Reading? {
        latestLock.lock(); defer { latestLock.unlock() }
        return stored
    }

    /// Whether the Trash can be listed at all; it needs Full Disk Access.
    public var isReadable: Bool { names() != nil }

    /// Brings the reading up to date; call it off the main thread. Nil without Full Disk Access, rather than prompting.
    @discardableResult
    public func read() -> Reading? {
        refreshLock.lock(); defer { refreshLock.unlock() }
        let reading = refresh()
        // A reading that was stopped says nothing: the last good one stays.
        if Cancellation.isRequested { return latest }
        latestLock.lock(); stored = reading; latestLock.unlock()
        return reading
    }

    private func names() -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: root.path) }

    private func refresh() -> Reading? {
        guard let names = names() else {
            items = [:]
            measuredAll = .distantPast
            return nil
        }
        let date = now()
        if date.timeIntervalSince(measuredAll) >= maxAge {
            items = [:]
            measuredAll = date
        }
        var fresh: [String: (stamp: Stamp, size: Int64)] = [:]
        for name in names {
            let url = root.appendingPathComponent(name)
            // Taken before measuring: an item that changes while it is walked is measured again next time.
            guard let stamp = Stamp(url.path) else { continue }
            if let known = items[name], known.stamp == stamp {
                fresh[name] = known
            } else {
                fresh[name] = (stamp, measure(url))
            }
        }
        // Stopped part way: what was measured is not the size of the Trash, and none of it is kept.
        if Cancellation.isRequested {
            items = [:]
            measuredAll = .distantPast
            return nil
        }
        items = fresh
        return Reading(size: fresh.values.reduce(0) { $0 + $1.size },
                       apps: fresh.keys.filter { ($0 as NSString).pathExtension == "app" }.count)
    }
}
