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

    /// Yields the groups measured so far, each time another one is done. Folders that cannot be read count as empty.
    /// A measure less than an hour old is given again instead of walking the folders.
    public static func measure(home: URL = Paths.home, kinds: [Kind] = Kind.allCases) -> AsyncStream<[Part]> {
        AsyncStream { cont in
            if let parts = cached(kinds, now: Date(), .standard) {
                cont.yield(parts)
                cont.finish()
                return
            }
            let task = Task {
                await withTaskGroup(of: Part.self) { group in
                    for kind in kinds {
                        group.addTask {
                            let sizes = await withDeadline(120) { FileSize.allocated(all: folders(kind, home: home)) } ?? []
                            return Part(kind: kind, bytes: sizes.reduce(0, +))
                        }
                    }
                    var done: [Part] = []
                    for await part in group {
                        done.append(part)
                        cont.yield(done)
                    }
                    if !Task.isCancelled { keep(done, now: Date(), .standard) }
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
