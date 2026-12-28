import Foundation

/// The disk bar: which part of the disk each block stands for, and where it falls in the window the bar is looking at.
/// The whole disk is shown on the Overview; Cleanup and System Data zoom on one stretch of it.
public enum DiskLayout {
    /// One block of the bar.
    public struct Part: Equatable, Sendable, Identifiable {
        public let id: String
        public let bytes: Int64
        public init(id: String, bytes: Int64) { self.id = id; self.bytes = max(bytes, 0) }
    }

    /// A block placed in the bar. `start` and `width` are fractions of what the bar shows: a block out of view starts
    /// below 0 or at 1 and beyond.
    public struct Placed: Equatable, Sendable, Identifiable {
        public let id: String
        public let bytes: Int64
        public let start: Double
        public let width: Double
        public var end: Double { start + width }
        public var isInView: Bool { start < 1 && end > 0 && width > 0 }
    }

    /// Lays the parts end to end and looks at those from `first` to `last` (the whole row when nil or not found).
    public static func place(_ parts: [Part], from first: String? = nil, to last: String? = nil) -> [Placed] {
        var starts: [Int64] = [], sum: Int64 = 0
        for part in parts { starts.append(sum); sum += part.bytes }
        let from = first.flatMap { id in parts.firstIndex { $0.id == id } }.map { starts[$0] } ?? 0
        let to = last.flatMap { id in parts.lastIndex { $0.id == id } }.map { starts[$0] + parts[$0].bytes } ?? sum
        let span = Double(max(to - from, 1))
        return zip(parts, starts).map { part, start in
            Placed(id: part.id, bytes: part.bytes, start: Double(start - from) / span, width: Double(part.bytes) / span)
        }
    }

    /// What is used on the disk, with what a cleanup could take set apart from the group it lies in, so that no byte is
    /// drawn twice.
    public struct Shares: Equatable, Sendable {
        /// The measured groups without what can be recovered from them, in the order of `StorageBreakdown.Kind`.
        public let groups: [StorageBreakdown.Kind: Int64]
        /// The rest of the used space: System Data, or what could not be measured.
        public let system: Int64
        public let recoverable: Int64
        public let trash: Int64
        public let free: Int64
    }

    /// - Parameters:
    ///   - recoverable: what Cleanup found.
    ///   - trash: what a cleanup just moved to the Trash and still takes up space.
    public static func shares(storage: SystemMonitor.Storage, parts: [StorageBreakdown.Part], recoverable: [ResultItem], trash: Int64 = 0,
                              home: URL = Paths.home) -> Shares {
        let used = max(storage.total - storage.available, 0)
        var groups = Dictionary(parts.map { ($0.kind, $0.bytes) }, uniquingKeysWith: { _, last in last })
        // What macOS is known to use bounds the rest: files can be counted twice (clones) or have gone since.
        var left = used
        for kind in StorageBreakdown.Kind.allCases {
            groups[kind] = groups[kind].map { min($0, left) }
            left -= groups[kind] ?? 0
        }
        // Worked out once: standardizing a path asks the disk, and there can be thousands of items.
        let folders = StorageBreakdown.Kind.allCases.map { kind in (kind, StorageBreakdown.folders(kind, home: home).map { $0.standardizedFileURL.path + "/" }) }
        func holder(of url: URL) -> StorageBreakdown.Kind? {
            let path = url.standardizedFileURL.path
            return folders.first { $0.1.contains { path.hasPrefix($0) } }?.0
        }
        var inSystem: Int64 = 0
        for item in recoverable {
            let size = item.size ?? 0
            if let kind = item.url.flatMap(holder), let group = groups[kind] {
                groups[kind] = max(group - size, 0)
            } else {
                inSystem += size
            }
        }
        let total = min(recoverable.reduce(0) { $0 + ($1.size ?? 0) }, used)
        let waiting = min(max(trash, 0), max(left - min(inSystem, left), 0))
        return Shares(groups: groups, system: max(left - inSystem - waiting, 0), recoverable: total, trash: waiting, free: max(storage.available, 0))
    }

    /// The gauge at the bottom of the sidebar: the disk cut in what is used, to check, in the Trash, chosen (or safe) and
    /// free. The parts add up to the disk.
    public struct Gauge: Equatable, Sendable {
        public let used, review, trash, chosen, free: Int64
        public var total: Int64 { used + review + trash + chosen + free }
    }

    /// `chosen` is what is ticked on the page on screen; `safe` stands in for it when nothing is.
    public static func gauge(total: Int64, free: Int64, found: Int64, safe: Int64, chosen: Int64?, trash: Int64 = 0) -> Gauge {
        let free = min(max(free, 0), total), used = total - free
        let bin = min(max(trash, 0), used)
        let picked = min(max(chosen ?? safe, 0), used - bin)
        // What is found stays to check, unless it is what is ticked or safe.
        let review = min(max(found - (chosen == nil ? safe : 0), 0), used - bin - picked)
        return Gauge(used: used - bin - picked - review, review: review, trash: bin, chosen: picked, free: free)
    }
}
