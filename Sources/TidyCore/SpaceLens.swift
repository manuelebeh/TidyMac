import Foundation

public struct SpaceNode: Identifiable, Sendable {
    /// How far the measure of an item could go.
    public enum State: Sendable {
        case measured
        /// Something inside could not be read: the size is what could.
        case partial
        /// macOS does not let this app read it: there is no size.
        case unreadable
        /// The read has stopped moving, as it does while macOS asks the user for permission: there is no size yet.
        case waitingForPermission
    }

    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let isDirectory: Bool
    public let isHidden: Bool
    /// What this item holds that is counted for another item instead: a file with other names, or a copy that shares
    /// its data with a clone (APFS). Such an item is listed, even when nothing is left to count for it.
    public var sharedBytes: Int64 = 0
    public var state: State = .measured
    public var name: String { url.lastPathComponent }
    /// Whether the size is missing, not zero.
    public var isUnmeasured: Bool { state == .unreadable || state == .waitingForPermission }
}

public enum SpaceLens {
    /// Sizes of the direct children of `url`, hidden ones included, largest first. Volumes mounted there are left out,
    /// except in /Volumes. A file with names in several children, or data shared with its APFS clones, counts for the
    /// first of them by name. Folders macOS does not let us read, or has not yet, are listed without a size.
    /// Does not wait for a folder held back by a privacy prompt: it is listed as waiting.
    public static func children(of url: URL, fm: FileManager = .default) async -> [SpaceNode] {
        var last: [SpaceNode] = []
        for await partial in childrenProgressively(of: url, fm: fm, waitingGrace: 0) { last = partial }
        return last
    }

    /// The Finder's name of each item in `folder`, by path. What was read so far when the task is cancelled: a folder can
    /// hold thousands of files.
    public static func names(in folder: URL) -> [String: String] {
        var read: [String: String] = [:]
        for child in Paths.children(folder, hidden: true) {
            if Cancellation.isRequested { break }
            read[child.path] = FileManager.default.displayName(atPath: child.path)
        }
        return read
    }

    /// How long a read can stand still before it is taken for one waiting for the user's answer to a privacy prompt.
    public static let stallTime: Double = 5

    /// Same as `children(of:)`, but yields the sorted list each time another child has been sized,
    /// so big folders such as Home fill in as they are measured instead of all at once. A child waiting for a privacy
    /// prompt is listed at once; the stream stays open for `waitingGrace` seconds after the others are done, and yields
    /// again when the answer comes and the size is known.
    public static func childrenProgressively(of url: URL, fm: FileManager = .default,
                                             waitingGrace: Double = 600) -> AsyncStream<[SpaceNode]> {
        listing(of: url, fm: fm, waitingGrace: waitingGrace, stall: stallTime) { FileSize.measure($0, progress: $1) }
    }

    /// `childrenProgressively`, with the measure given, so that a test can make one stand still.
    static func listing(of url: URL, fm: FileManager = .default, waitingGrace: Double, stall: Double,
                        measure: @escaping @Sendable (URL, FileSize.Progress) -> Measured) -> AsyncStream<[SpaceNode]> {
        // `FileManager` is thread-safe but the SDK does not say so, and the listing only reads a folder with it.
        let files = Cancellation.Unchecked(fm)
        return AsyncStream { cont in
            let task = Task {
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey, .isVolumeKey]
                let drives = url.standardizedFileURL.path == "/Volumes"
                // Opening the folder can wait for the answer to a privacy prompt.
                let kids = await Cancellation.offload(stopsReaders: true) { (try? files.value.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))) ?? [] }
                let board = Board(pending: kids.count)
                await withTaskGroup(of: Void.self) { group in
                    for k in kids {
                        group.addTask {
                            let v = try? k.resourceValues(forKeys: keys)
                            if v?.isVolume == true, !drives { board.settle(k) { cont.yield($0) }; return }
                            let isDir = (v?.isDirectory ?? false) && !(v?.isSymbolicLink ?? false) && !(v?.isPackage ?? false)
                            let hidden = v?.isHidden ?? k.lastPathComponent.hasPrefix(".")
                            @Sendable func node(_ size: Int64, _ state: SpaceNode.State) -> SpaceNode {
                                SpaceNode(url: k, size: size, isDirectory: isDir, isHidden: hidden, state: state)
                            }
                            let outcome = await watch(k, stall: stall, grace: waitingGrace, measure: measure) {
                                // Stood still: listed now, sized when the answer comes.
                                board.set(node(0, .waitingForPermission), linked: [:], settles: true) { cont.yield($0) }
                            }
                            switch outcome {
                            case .finished(let m):
                                let state: SpaceNode.State = m.denied == .wholly ? .unreadable : m.denied == .partly ? .partial : .measured
                                if state == .measured, m.total == 0 { board.settle(k) { cont.yield($0) }; return }
                                board.set(node(state == .unreadable ? 0 : m.total, state), linked: m.linked, settles: true) { cont.yield($0) }
                            case .abandoned:
                                board.settle(k) { cont.yield($0) }
                            case .cancelled:
                                break
                            }
                        }
                    }
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    typealias Measured = (total: Int64, linked: [FileSize.SharedKey: Int64], denied: FileSize.Denied)

    enum Outcome { case finished(Measured), abandoned, cancelled }

    /// Measures `url` in the background, and tells `standing` once if the measure stops moving for `stall` seconds.
    /// After that it keeps waiting up to `grace` seconds more (none: it gives up at once).
    static func watch(_ url: URL, stall: Double, grace: Double,
                      measure: @escaping @Sendable (URL, FileSize.Progress) -> Measured,
                      standing: @Sendable () -> Void) async -> Outcome {
        let progress = FileSize.Progress()
        let slot = Slot()
        DispatchQueue.global(qos: .userInitiated).async { progress.begin(); slot.put(measure(url, progress)) }
        var last = -1, since = Date(), stood: Date?
        while !Task.isCancelled {
            if let m = slot.value { return .finished(m) }
            let now = Date()
            if let stood {
                if now.timeIntervalSince(stood) > grace { progress.cancel(); return .abandoned }
            } else if !progress.hasStarted || progress.count != last {
                last = progress.count; since = now
            } else if now.timeIntervalSince(since) >= stall {
                if grace <= 0 { standing(); progress.cancel(); return .abandoned }
                // Not `Deadlines.missed()`: that flag says a whole scan gave up, and this one is still waiting.
                standing(); stood = now
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        progress.cancel()
        return .cancelled
    }

    private final class Slot: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Measured?
        var value: Measured? { lock.lock(); defer { lock.unlock() }; return result }
        func put(_ m: Measured) { lock.lock(); result = m; lock.unlock() }
    }

    /// The children measured so far, shared by the tasks that measure them.
    final class Board: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [URL: (node: SpaceNode, linked: [FileSize.SharedKey: Int64])] = [:]
        private var pending: Int
        private var settled = Set<URL>()

        init(pending: Int) { self.pending = pending }

        /// `url` is done, or can be no more than listed as waiting: another child less to wait for.
        /// Every change hands its list to `emit` while the lock is still held: the lists then leave in the order they were
        /// made, and the last one out is the whole one. Yielding after the lock let an older list overtake a newer.
        func settle(_ url: URL, emit: ([SpaceNode]) -> Void) {
            lock.lock(); defer { lock.unlock() }
            noteSettled(url)
            emit(listLocked())
        }

        func set(_ node: SpaceNode, linked: [FileSize.SharedKey: Int64], settles: Bool, emit: ([SpaceNode]) -> Void) {
            lock.lock(); defer { lock.unlock() }
            found[node.url] = (node, linked)
            if settles { noteSettled(node.url) }
            emit(listLocked())
        }

        private func noteSettled(_ url: URL) { if settled.insert(url).inserted { pending -= 1 } }

        /// Only once all are measured can a file shared between children be given to one of them.
        private func listLocked() -> [SpaceNode] {
            pending > 0 ? found.values.map(\.node).sorted { $0.size > $1.size } : SpaceLens.countingOnce(Array(found.values))
        }
    }

    fileprivate static func countingOnce(_ children: [(node: SpaceNode, linked: [FileSize.SharedKey: Int64])]) -> [SpaceNode] {
        var counted = Set<FileSize.SharedKey>()
        return children.sorted { $0.node.name < $1.node.name }.compactMap { child in
            let again = child.linked.reduce(Int64(0)) { $0 + (counted.contains($1.key) ? $1.value : 0) }
            counted.formUnion(child.linked.keys)
            let node = child.node
            if node.isUnmeasured { return node }
            if again > 0, node.size <= again, !node.isDirectory {
                return SpaceNode(url: node.url, size: 0, isDirectory: false, isHidden: node.isHidden, sharedBytes: node.size, state: node.state)
            }
            return node.size > again ? SpaceNode(url: node.url, size: node.size - again, isDirectory: node.isDirectory,
                                                 isHidden: node.isHidden, sharedBytes: again, state: node.state) : nil
        }.sorted { $0.size > $1.size }
    }

    public struct Bubble: Sendable { public let x, y, r: Double }

    /// Packs circles with area proportional to `sizes` (largest first) around the origin:
    /// each circle takes the free spot on an outward spiral closest to the centre.
    public static func pack(_ sizes: [Int64], radius: Double) -> [Bubble] {
        guard let maxSize = sizes.first, maxSize > 0 else { return [] }
        let total = Double(sizes.reduce(0, +))
        // Scale so packed circles cover roughly 55% of the target disc.
        let k = sqrt(0.55 * radius * radius / total)
        var placed: [Bubble] = []
        for s in sizes {
            let r = max(k * sqrt(Double(s)), 6)
            if placed.isEmpty { placed.append(Bubble(x: 0, y: 0, r: r)); continue }
            var angle = 0.0, dist = 0.0
            while true {
                let x = dist * cos(angle), y = dist * sin(angle)
                if !placed.contains(where: { hypot($0.x - x, $0.y - y) < $0.r + r + 2 }) {
                    placed.append(Bubble(x: x, y: y, r: r)); break
                }
                angle += 0.35; dist += 0.6
            }
        }
        // Fit the result into `radius`.
        let extent = placed.map { hypot($0.x, $0.y) + $0.r }.max() ?? radius
        let f = min(1, radius / extent)
        return placed.map { Bubble(x: $0.x * f, y: $0.y * f, r: $0.r * f) }
    }
}

extension SpaceLens {
    /// How much an item is protected from removal.
    public enum Protection: Sendable { case none, systemFolder, essential }

    /// Essential items cannot be selected: the system's own folders, the home folder's standard folders and the parts of
    /// ~/Library that hold keychains, settings and app data. Other folders directly in ~/Library are system folders:
    /// they can be removed, with a warning.
    public static func protection(of url: URL, home: URL = Paths.home) -> Protection {
        let path = url.standardizedFileURL.path, h = home.standardizedFileURL.path
        let system = ["/System", "/Library", "/usr", "/bin", "/sbin", "/private", "/etc", "/var", "/cores", "/opt", "/Applications", "/Users", "/Volumes"]
        if path == "/" || system.contains(path) || path.hasPrefix("/System/") || path.hasPrefix("/usr/") && !path.hasPrefix("/usr/local/") {
            return .essential
        }
        guard path.hasPrefix(h + "/") else { return .none }
        let rel = String(path.dropFirst(h.count + 1))
        let homeFolders: Set = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", ".Trash"]
        let libraryEssentials: Set = ["Keychains", "Preferences", "Containers", "Group Containers", "Mobile Documents", "Accounts",
                                      "Application Support", "CloudStorage", "Mail", "Messages", "Photos", "Calendars", "Sharing"]
        if homeFolders.contains(rel) { return .essential }
        if rel.hasPrefix("Library/") {
            let rest = rel.dropFirst("Library/".count)
            if !rest.contains("/") { return libraryEssentials.contains(String(rest)) ? .essential : .systemFolder }
        }
        return .none
    }

    /// Space macOS can free on its own when storage runs low (caches, local snapshots, iCloud content it can download again).
    public static func purgeableSpace(volume: URL = URL(fileURLWithPath: "/")) -> Int64? {
        guard let v = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let free = v.volumeAvailableCapacity, let important = v.volumeAvailableCapacityForImportantUsage else { return nil }
        return max(0, important - Int64(free))
    }

    /// Items kept in iCloud Drive: trashing them also removes them from the cloud and other devices.
    public static func isInCloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
            || url.path.contains("/Library/Mobile Documents/")
    }
}

/// Storage Map's "Removal Log": what was removed or failed, newest first.
public enum RemovalLog {
    static let key = "TidyMac.removalLog"
    static let limit = 500

    public struct Entry: Codable, Sendable, Identifiable {
        public var id: String { "\(date.timeIntervalSince1970):\(path)" }
        public let date: Date
        public let path: String
        public let size: Int64
        /// nil when the item was removed.
        public let error: String?
    }

    public static func entries(defaults: UserDefaults = .standard) -> [Entry] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    public static func record(_ report: ActionReport, date: Date = Date(), defaults: UserDefaults = .standard) {
        let new = report.succeeded.map { Entry(date: date, path: $0.url?.path ?? $0.title, size: $0.size ?? 0, error: nil) }
            + report.failed.map { Entry(date: date, path: $0.0.url?.path ?? $0.0.title, size: $0.0.size ?? 0, error: $0.1) }
        let all = Array((new + entries(defaults: defaults)).prefix(limit))
        if let d = try? JSONEncoder().encode(all) { defaults.set(d, forKey: key) }
    }

    public static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}
