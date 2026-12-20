import Foundation

/// What fills the startup disk, in the broad groups System Settings › Storage uses. Measured in the background and
/// reported as each group finishes, so the Overview bar fills in while the folders are still being sized.
public enum StorageBreakdown {
    public enum Kind: String, CaseIterable, Sendable { case applications, documents, photos, media }

    public struct Part: Sendable { public let kind: Kind; public let bytes: Int64 }

    static func folders(_ kind: Kind, home: URL) -> [URL] {
        switch kind {
        case .applications: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        case .documents: ["Documents", "Desktop", "Downloads"].map { home.appendingPathComponent($0) }
        case .photos: [home.appendingPathComponent("Pictures")]
        case .media: ["Movies", "Music"].map { home.appendingPathComponent($0) }
        }
    }

    /// Without Full Disk Access, only what can be read without macOS asking for permission.
    public static func kinds(fullDiskAccess: Bool) -> [Kind] { fullDiskAccess ? Kind.allCases : [.applications] }

    /// What is left of the used space once the measured groups are taken off, and what can be said about it.
    public enum Rest: Sendable {
        /// Some group is still being sized: what is left is not known yet.
        case measuring
        /// Some group was not sized (Documents, Photos and Media need Full Disk Access): what is left holds them too.
        case notMeasured
        /// Every group was sized: what is left is System Data, as in System Settings.
        case systemData
    }

    public struct Split: Sendable {
        /// The measured groups with something in them, largest first.
        public let parts: [Part]
        public let rest: Int64
        public let kind: Rest
    }

    /// The groups to show and the rest of the used space. System Data is used minus measured, and only called that once
    /// every group is measured: before, or without Full Disk Access, the rest would also hold groups that are not
    /// measured and look like system files.
    public static func split(used: Int64, parts: [Part], expected: [Kind]) -> Split {
        let measured = Set(parts.map(\.kind))
        let kind: Rest = !expected.allSatisfy(measured.contains) ? .measuring
            : !Kind.allCases.allSatisfy(measured.contains) ? .notMeasured : .systemData
        let shown = parts.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        return Split(parts: shown, rest: max(used - parts.reduce(0) { $0 + $1.bytes }, 0), kind: kind)
    }

    static let cacheKey = "TidyMac.storageBreakdown"
    static let cacheLife: TimeInterval = 3_600

    private struct Measure: Codable { let date: Date; let bytes: [String: Int64] }

    static func cached(_ kinds: [Kind], now: Date, _ defaults: UserDefaults) -> [Part]? {
        guard let data = defaults.data(forKey: cacheKey), let m = try? JSONDecoder().decode(Measure.self, from: data),
              now.timeIntervalSince(m.date) < cacheLife, kinds.allSatisfy({ m.bytes[$0.rawValue] != nil }) else { return nil }
        return kinds.map { Part(kind: $0, bytes: m.bytes[$0.rawValue] ?? 0) }
    }

    static func keep(_ parts: [Part], now: Date, _ defaults: UserDefaults) {
        let bytes = Dictionary(parts.map { ($0.kind.rawValue, $0.bytes) }, uniquingKeysWith: { _, last in last })
        if let data = try? JSONEncoder().encode(Measure(date: now, bytes: bytes)) { defaults.set(data, forKey: cacheKey) }
    }

    /// The measuring that goes on while the app runs, whoever is looking. Leaving the Overview ends the stream that
    /// watches it, but the folders being sized are walked by blocking calls that cannot be stopped; dropping their
    /// result and starting again on return piled new walks on top of the old ones, and the bar stayed on "Measuring…".
    /// Here a group is sized once, and every stream, old or new, is given what is done.
    final class Session: @unchecked Sendable {
        static let shared = Session(home: Paths.home)

        private struct Watcher { let kinds: [Kind]; let cont: AsyncStream<[Part]>.Continuation }
        private let lock = NSLock()
        private let size: @Sendable (Kind) async -> Int64?
        /// Kinds whose measure was cut short: shown as far as it got, but neither kept nor given to a later look.
        private var cutShort: Set<Kind> = []
        private let defaults: UserDefaults
        private var done: [Kind: (bytes: Int64, date: Date)] = [:]
        private var running: Set<Kind> = []
        private var watchers: [UUID: Watcher] = [:]

        init(home: URL, defaults: UserDefaults = .standard, size: (@Sendable (Kind) async -> Int64?)? = nil) {
            self.defaults = defaults
            self.size = size ?? { kind in
                // Nil when it ran out of time or was stopped: what was measured by then is not the size.
                guard let sizes = await withDeadline(120, { FileSize.allocated(all: StorageBreakdown.folders(kind, home: home)) }) else { return nil }
                return sizes.reduce(0, +)
            }
        }

        func stream(_ kinds: [Kind]) -> AsyncStream<[Part]> {
            AsyncStream { cont in
                if let parts = StorageBreakdown.cached(kinds, now: Date(), defaults) {
                    cont.yield(parts)
                    cont.finish()
                    return
                }
                let id = UUID()
                lock.lock()
                let now = Date()
                done = done.filter { now.timeIntervalSince($0.value.date) < StorageBreakdown.cacheLife && !cutShort.contains($0.key) }
                cutShort = []
                let ready = kinds.compactMap { k in done[k].map { Part(kind: k, bytes: $0.bytes) } }
                let missing = kinds.filter { done[$0] == nil }
                if missing.isEmpty {
                    lock.unlock()
                    cont.yield(ready)
                    cont.finish()
                    StorageBreakdown.keep(ready, now: now, defaults)
                    return
                }
                watchers[id] = Watcher(kinds: kinds, cont: cont)
                let start = missing.filter { running.insert($0).inserted }
                lock.unlock()
                if !ready.isEmpty { cont.yield(ready) }
                cont.onTermination = { [weak self] _ in self?.forget(id) }
                for kind in start { Task { await self.finished(kind, bytes: await self.size(kind)) } }
            }
        }

        private func forget(_ id: UUID) { lock.lock(); watchers[id] = nil; lock.unlock() }

        private func finished(_ kind: Kind, bytes: Int64?) {
            lock.lock()
            let now = Date()
            // Whoever is watching gets 0 rather than waiting for ever, but a later look measures it again.
            done[kind] = (bytes ?? 0, now)
            if bytes == nil { cutShort.insert(kind) }
            running.remove(kind)
            var complete: [(Watcher, [Part])] = []
            var progress: [(Watcher, [Part])] = []
            for (id, w) in watchers where w.kinds.contains(kind) {
                let parts = w.kinds.compactMap { k in done[k].map { Part(kind: k, bytes: $0.bytes) } }
                if parts.count == w.kinds.count { complete.append((w, parts)); watchers[id] = nil } else { progress.append((w, parts)) }
            }
            lock.unlock()
            for (w, parts) in progress { w.cont.yield(parts) }
            lock.lock(); let cut = cutShort; lock.unlock()
            for (w, parts) in complete {
                w.cont.yield(parts)
                w.cont.finish()
                if cut.isDisjoint(with: w.kinds) { StorageBreakdown.keep(parts, now: now, defaults) }
            }
        }
    }

    /// Yields the groups measured so far, each time another one is done. Folders that cannot be read count as empty.
    /// A measure less than an hour old is given again instead of walking the folders, and one still going on from an
    /// earlier look at the Overview is joined, not started again.
    public static func measure(home: URL = Paths.home, kinds: [Kind] = Kind.allCases) -> AsyncStream<[Part]> {
        (home == Paths.home ? Session.shared : Session(home: home)).stream(kinds)
    }
}
