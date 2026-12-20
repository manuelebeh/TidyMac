import Foundation

/// When something was last written, read from the files themselves: a folder's own date misses a write to a file
/// already inside it.
enum FileAge {
    /// The newest change in `url` or below it. Nil when it cannot be told: a part could not be read, or there are more than
    /// `limit` entries to look through.
    static func newestChange(_ url: URL, limit: Int? = nil) -> Date? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard var newest = (try? url.resourceValues(forKeys: keys))?.contentModificationDate else { return nil }
        var unreadable = false
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in unreadable = true; return true }) else { return nil }
        var count = 0
        for case let entry as URL in e {
            count += 1
            if let limit, count > limit { return nil }
            if count & 255 == 0, Cancellation.isRequested { return nil }
            if let date = (try? entry.resourceValues(forKeys: keys))?.contentModificationDate, date > newest { newest = date }
        }
        return unreadable ? nil : newest
    }

    /// Whether nothing in `url` or below it was written for `interval` seconds. It stops at the first file that was, so a
    /// folder in use costs a few reads however big it is. Nil when it cannot be told.
    static func isQuiet(_ url: URL, for interval: TimeInterval, now: Date = Date()) -> Bool? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let cutoff = now.addingTimeInterval(-interval)
        guard let own = (try? url.resourceValues(forKeys: keys))?.contentModificationDate else { return nil }
        if own > cutoff { return false }
        var unreadable = false
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in unreadable = true; return true }) else { return nil }
        var visited = 0
        for case let entry as URL in e {
            visited += 1
            if visited & 255 == 0, Cancellation.isRequested { return nil }
            guard let date = (try? entry.resourceValues(forKeys: keys))?.contentModificationDate else { unreadable = true; continue }
            if date > cutoff { return false }
        }
        return unreadable ? nil : true
    }
}
