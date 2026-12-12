import Foundation

/// What a volume has empty right now, read before and after a deletion. Purgeable space is left out: macOS gives it
/// back when it likes, and a local snapshot may still hold what was just deleted.
struct VolumeSpace: Sendable {
    /// Below this, what other processes write while we measure cannot be told apart from what was removed.
    static let noiseFloor: Int64 = 64 * 1024 * 1024

    struct Reading: Sendable {
        let volume: String
        let total: Int64
        let free: Int64
    }

    /// The volume holding a file, read afresh. Nil when it cannot be read.
    var read: @Sendable (URL) -> Reading?
    var interval: Duration = .seconds(1)
    var attempts = 10

    static let live = VolumeSpace(read: { url in
        // A URL keeps the values it has already read, so each reading starts from a new one.
        let fresh = URL(fileURLWithPath: url.path)
        guard let v = try? fresh.resourceValues(forKeys: [.volumeURLKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let volume = v.volume, let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacity else { return nil }
        return Reading(volume: volume.path, total: Int64(total), free: Int64(free))
    })

    /// One reading per volume that `items` are about to delete from. An item without a file is on the home folder's.
    func before(_ items: [ResultItem], home: URL) -> [(url: URL, reading: Reading)] {
        var volumes: [String: (url: URL, reading: Reading)] = [:]
        for item in items where item.removal == .delete || item.removal == .evict {
            // The home folder stays after the deletion; the item does not, and its volume's root does.
            guard let found = read(item.url ?? home), volumes[found.volume] == nil else { continue }
            volumes[found.volume] = (item.url == nil ? home : URL(fileURLWithPath: found.volume), found)
        }
        return Array(volumes.values)
    }

    /// What was gained since `before`, once what was removed is large enough to show. Volumes of one size may share
    /// their free space, so only the largest of their gains counts.
    func reclaimed(since before: [(url: URL, reading: Reading)], removed: [ResultItem],
                   onMeasure: @Sendable () -> Void = {}) async -> Int64? {
        let gone = removed.filter { $0.removal == .delete || $0.removal == .evict }
        // A snapshot or a pruned cache has no size of its own: only the volume can tell.
        let unsized = gone.contains {
            switch $0.action {
            case .deleteSnapshot, .prune: true
            case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .run, .removeLaunchItem,
                 .removeLoginItem, .evict, .open: false
            }
        }
        guard !gone.isEmpty, unsized || gone.reduce(0, { $0 + ($1.size ?? 0) }) >= Self.noiseFloor else { return nil }
        onMeasure()
        var gains: [Int64: Int64] = [:]
        for volume in before {
            guard let gain = await settledGain(volume.url, since: volume.reading.free) else { continue }
            gains[volume.reading.total] = max(gains[volume.reading.total] ?? 0, gain)
        }
        return gains.isEmpty ? nil : gains.values.reduce(0, +)
    }

    /// APFS gives space back over a few seconds, so the volume is read until two readings agree.
    func settledGain(_ url: URL, since before: Int64) async -> Int64? {
        var previous: Int64?
        for attempt in 0..<attempts {
            if attempt > 0 { try? await Task.sleep(for: interval) }
            guard let free = read(url)?.free else { return nil }
            let gain = free - before
            if let previous, abs(gain - previous) < Self.noiseFloor { return gain >= Self.noiseFloor ? gain : nil }
            previous = gain
        }
        return nil
    }
}
