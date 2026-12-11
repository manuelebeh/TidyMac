import Darwin
import Foundation

/// One file or folder a run moved to a Trash, with what is needed to put it back.
public struct TrashMove: Codable, Sendable, Identifiable, Hashable {
    public var id = UUID()
    /// The run's receipt.
    var receipt: UUID
    let itemID: String
    public let title: String
    /// Both with the folders leading to them resolved, so that a link added later is noticed.
    public let original: String
    public let trashed: String
    let identity: FileIdentity
    /// The folder it was in, by volume and inode: another folder under the same name does not get it back.
    let folder: String
    public let bytes: Int64
    let category: String?
    public internal(set) var restored = false
    /// Whether History counted its item: one of several files may have gone while the item as a whole failed.
    var counted = false
    /// For a launch item, where its job was loaded, so that Put Back can load it again.
    var loadedIn: [String]?

    static func folderKey(_ path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }
}

/// What one run removed. Kept as JSON, which is also what "Export" hands out.
public struct Receipt: Codable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public internal(set) var moves: [TrashMove]
    /// Deleted for good, so only listed.
    public let deleted: [String]

    /// What can still be put back.
    public var waiting: [TrashMove] { moves.filter { !$0.restored } }
}

public enum Receipts {
    static let kept = 50

    static func folder(home: URL) -> URL { home.appendingPathComponent("Library/Application Support/TidyMac/Receipts") }

    static func file(_ id: UUID, home: URL) -> URL { folder(home: home).appendingPathComponent("\(id.uuidString).json") }

    static func save(_ receipt: Receipt, home: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: folder(home: home), withIntermediateDirectories: true)
            try encoder.encode(receipt).write(to: file(receipt.id, home: home), options: .atomic)
        } catch {
            Log.executor.error("could not save a receipt: \(error.localizedDescription, privacy: .private)")
        }
        for old in all(home: home).dropFirst(kept) { try? FileManager.default.removeItem(at: file(old.id, home: home)) }
    }

    /// Newest first.
    public static func all(home: URL = Paths.home) -> [Receipt] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return Paths.children(folder(home: home))
            .compactMap { try? decoder.decode(Receipt.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    public static func export(_ receipt: Receipt, to destination: URL, home: URL = Paths.home) throws {
        try Data(contentsOf: file(receipt.id, home: home)).write(to: destination, options: .atomic)
    }
}

public struct PutBackReport: Sendable {
    public var restored: [TrashMove] = []
    public var failed: [(TrashMove, String)] = []
    /// Launch items that are back but could not be loaded: they will be at the next login.
    public var notLoaded: [TrashMove] = []
}

/// Moves things from a Trash back to where they were, only when both ends are still what the receipt says.
public enum PutBack {
    /// Waits for a cleaning in progress, in the app or in `tidymac`: both rewrite the receipts and History.
    public static func run(_ moves: [TrashMove], home: URL = Paths.home) -> PutBackReport {
        let turn = RunLock.acquireBlocking(home: home)
        defer { turn.release() }
        return run(moves, home: home, launch: LaunchJobs())
    }

    static func run(_ moves: [TrashMove], home: URL, launch: LaunchJobs) -> PutBackReport {
        var report = PutBackReport()
        // Folders before what was taken out of them earlier.
        for move in moves.sorted(by: { $0.original.count < $1.original.count }) where !move.restored {
            do {
                try restore(move)
                var done = move
                done.restored = true
                report.restored.append(done)
                if let domains = move.loadedIn, !domains.isEmpty,
                   !launch.start(URL(fileURLWithPath: move.original), domains: domains) { report.notLoaded.append(done) }
            } catch { report.failed.append((move, error.localizedDescription)) }
        }
        let ids = Set(report.restored.map(\.id))
        for var receipt in Receipts.all(home: home) where receipt.moves.contains(where: { ids.contains($0.id) }) {
            for i in receipt.moves.indices where ids.contains(receipt.moves[i].id) { receipt.moves[i].restored = true }
            Receipts.save(receipt, home: home)
            History.putBack(report.restored.filter { $0.receipt == receipt.id }, from: receipt)
        }
        // It keeps the lists in memory and would not see one that is back.
        if report.restored.contains(where: { $0.original.contains("/com.apple.sharedfilelist/") }) {
            _ = Shell.run("/usr/bin/killall", ["sharedfilelistd"], timeout: 10)
        }
        return report
    }

    static func restore(_ move: TrashMove) throws {
        var info = stat()
        guard lstat(move.trashed, &info) == 0 else { throw failure(errno, missing: String(localized: "No longer in the Trash")) }
        guard FileIdentity.read(URL(fileURLWithPath: move.trashed)) == move.identity else {
            throw Executor.Failure(String(localized: "Changed since it was moved to the Trash"))
        }
        let original = URL(fileURLWithPath: move.original)
        let folder = open(original.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        let changed = String(localized: "The original folder is missing or has changed")
        guard folder >= 0 else { throw failure(errno, missing: changed) }
        defer { close(folder) }
        var there = stat()
        guard fstat(folder, &there) == 0, "\(there.st_dev):\(there.st_ino)" == move.folder else {
            throw Executor.Failure(changed)
        }
        // Never over something else: RENAME_EXCL fails instead.
        guard renameatx_np(AT_FDCWD, move.trashed, folder, original.lastPathComponent,
                           UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { throw Executor.Failure(String(localized: "Something else is at the original place")) }
            throw failure(errno, missing: String(localized: "No longer in the Trash"))
        }
    }

    private static func failure(_ code: Int32, missing: String) -> Executor.Failure {
        switch code {
        case ENOENT, ENOTDIR, ELOOP: Executor.Failure(missing)
        case EPERM, EACCES: Executor.Failure(String(localized: "macOS blocked it. Grant Full Disk Access, or put it back from the Finder."))
        default: Executor.Failure(String(cString: strerror(code)))
        }
    }
}
