import Foundation

/// A program and its arguments. Run directly, the arguments reach the program as they are. Run as administrator, they
/// go through a shell one quoted word at a time, so a name found on disk can never become part of the command.
public struct Command: Hashable, Sendable {
    public let executable: String
    public let arguments: [String]

    public init(_ executable: String, _ arguments: String...) { self.init(executable, arguments: arguments) }
    init(_ executable: String, arguments: [String]) { self.executable = executable; self.arguments = arguments }

    /// A tool that lives wherever its installer put it (`docker`, `ollama`), found through `Shell.environment`'s PATH.
    public static func tool(_ name: String, _ arguments: String...) -> Command {
        Command("/usr/bin/env", arguments: [name] + arguments)
    }

    /// For the few commands that need a shell's globbing or sequencing. The text has to be known at compile time,
    /// which keeps anything read from disk out of it.
    public static func script(_ text: StaticString) -> Command {
        Command("/bin/sh", arguments: ["-c", text.description])
    }

    /// The command as one line of a shell script.
    var shellText: String { ([executable] + arguments).map(Executor.quote).joined(separator: " ") }
}

/// What happens to an item when the user runs a module. Engines only describe actions;
/// `Executor` is the single place that touches the filesystem or runs an action's command.
public enum ItemAction: Hashable, Sendable {
    /// Move to the user's Trash (recoverable).
    case trash(URL)
    /// Move several files shown as one item to the Trash. Each is checked on its own.
    case trashFiles([URL])
    /// Move a duplicate to the Trash, once `keeping` is confirmed to still hold the content with this SHA-256.
    case trashDuplicate(URL, keeping: URL, digest: String)
    /// Permanently delete. Only used for items that already sit in a Trash bin.
    case delete(URL)
    /// Permanently delete Finder files on an external drive, shown as one item. Each is checked on its own, and so is the
    /// drive, right before (`ExternalDrives`): a drive's Trash stays on the drive.
    case deleteFiles([URL])
    /// Permanently delete what needs root and has no Trash to go to, batched into one admin prompt.
    /// `RemovalGuard` limits it to a fixed list of folders.
    case adminDelete(URL)
    /// Have Homebrew uninstall the cask that put this app there, once the cask is confirmed to still own it. Homebrew
    /// deletes for good.
    case homebrewUninstall(app: URL, cask: HomebrewCask)
    /// Permanently delete one local Time Machine snapshot, checked again by `LocalSnapshotReader` right before.
    case deleteSnapshot(uuid: String, name: String)
    /// Have a tool trim its own cache in `root`, once it is confirmed to be idle and still working there. It deletes for
    /// good.
    case prune(Command, tool: String, root: URL)
    /// Run a command, optionally as administrator (batched into one prompt).
    case run(Command, admin: Bool)
    /// Unload a launchd job, then move its plist to the Trash.
    case removeLaunchItem(URL, admin: Bool)
    /// Remove a login item registered with System Events. Two may share a name, so the path tells them apart.
    case removeLoginItem(name: String, path: String)
    /// Drop the copy of an iCloud file on this Mac and keep it in iCloud (Finder's Remove Download), once it is read
    /// again and confirmed to be uploaded and droppable. Nothing is deleted, and nothing goes to the Trash.
    case evict(URL)
    /// Nothing to execute; the item is informational or opened by the user.
    case open(URL)

    /// The files and folders the action removes.
    public var paths: [URL] {
        switch self {
        case .trash(let u), .trashDuplicate(let u, _, _), .delete(let u), .adminDelete(let u), .removeLaunchItem(let u, _),
             .homebrewUninstall(let u, _), .evict(let u): [u]
        case .trashFiles(let urls), .deleteFiles(let urls): urls
        case .deleteSnapshot, .prune, .run, .removeLoginItem, .open: []
        }
    }
}

/// Where an item's bytes go when it is processed. Only a deletion can give disk space back at once.
public enum Removal: Sendable {
    /// Moved to a Trash: the space stays taken until that Trash is emptied.
    case trash
    /// Gone for good.
    case delete
    /// The copy on this Mac is dropped and the file stays in iCloud: the space comes back at once, and so does the file
    /// when it is opened.
    case evict
    /// Nothing of a known size leaves the disk.
    case none
}

/// How much removing an item costs. One-click cleaning and automations nobody is watching only take `safe`.
public enum SafetyLevel: String, Sendable {
    /// Nothing is deleted for good, and what is needed again comes back by itself.
    case safe
    /// Costs something to get back (a download, a rebuild, a setting), or cannot be undone.
    case review
}

public struct ResultItem: Identifiable, Hashable, Sendable {
    public let id: String
    public internal(set) var title: String
    public let subtitle: String?
    public let size: Int64?
    public let url: URL?
    public let action: ItemAction
    public internal(set) var selectedByDefault: Bool
    public internal(set) var badge: String?
    /// The engine's word that losing this costs nothing: its owner rebuilds it by itself, or nobody needs it. False
    /// unless an engine says so, and not enough on its own: see `level`.
    var costsNothing: Bool
    /// Only says how things are: the screen gives it no box and no safety level.
    public internal(set) var isInformation = false
    /// A setting that could not be read, which is not the same as one that is off.
    public internal(set) var isUnread = false
    /// The file that stays because this one looks like it, to show the two together.
    public internal(set) var kept: URL?
    /// The result group the item was found in (set by `ResultGroup`); History counts by it.
    public var category: String?
    /// Space that only goes when every item named in `users` is removed: a layer two Ollama models have in common.
    /// `size` leaves it out, since removing one of them frees none of it.
    public internal(set) var shares: [Share] = []

    public struct Share: Hashable, Sendable {
        public let key: String
        public let bytes: Int64
        public let users: Set<String>
    }

    /// What removing `items` together gives back: their sizes, and each shared part once when all of its users are among
    /// them.
    /// `among` is everything removed in the same run, when `items` is only part of it.
    public static func jointSize(_ items: [ResultItem], among all: [ResultItem]? = nil) -> Int64 {
        let ids = Set((all ?? items).map(\.id))
        var counted = Set<String>()
        var total: Int64 = 0
        for item in items {
            total += item.size ?? 0
            for share in item.shares where share.users.isSubset(of: ids) && counted.insert(share.key).inserted { total += share.bytes }
        }
        return total
    }
    /// What was at each of the action's paths when the item was made, by path.
    let identities: [String: FileIdentity]

    public var removal: Removal {
        switch action {
        case .trash, .trashFiles, .trashDuplicate: .trash
        case .delete, .deleteFiles, .adminDelete, .deleteSnapshot, .homebrewUninstall, .prune: .delete
        // A root plist is copied aside before it goes, so its bytes stay.
        case .removeLaunchItem(_, let admin): admin ? .none : .trash
        // A command with a size removes what it was measured on: a simulator runtime, a model.
        case .run: (size ?? 0) > 0 ? .delete : .none
        case .evict: .evict
        case .removeLoginItem, .open: .none
        }
    }

    /// Whatever an engine says, what is deleted for good is never safe.
    public var level: SafetyLevel {
        switch action {
        // A root plist is copied aside, but nothing puts it back.
        case .removeLaunchItem(_, admin: true): .review
        // The file comes back by downloading it again.
        case .evict: .review
        // Every other action is named, so that a new one has to be placed here by whoever adds it.
        case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .deleteSnapshot, .prune, .run,
             .removeLaunchItem(_, admin: false), .removeLoginItem, .open:
            costsNothing && removal != .delete ? .safe : .review
        }
    }

    /// A group's box leaves it out: what cannot come back and was offered as an extra has to be ticked on its own.
    var tickedOnItsOwn: Bool {
        if case .prune = action { true } else { false }
    }

    /// The box above `items`: true when all it covers are ticked, nil when only some are.
    public static func boxState(_ items: [ResultItem], selected: Set<String>) -> Bool? {
        if !items.contains(where: { selected.contains($0.id) }) { return false }
        let covered = items.filter { !$0.tickedOnItsOwn }
        return !covered.isEmpty && covered.allSatisfy { selected.contains($0.id) } ? true : nil
    }

    /// What is selected after a click on that box.
    public static func clickingBox(_ items: [ResultItem], selected: Set<String>) -> Set<String> {
        if boxState(items, selected: selected) == true { return selected.subtracting(items.map(\.id)) }
        return selected.union(items.filter { !$0.tickedOnItsOwn }.map(\.id))
    }

    public init(id: String? = nil, title: String, subtitle: String? = nil, size: Int64? = nil, url: URL? = nil,
                action: ItemAction, selectedByDefault: Bool = true, badge: String? = nil, costsNothing: Bool = false) {
        self.id = id ?? url?.path ?? title
        self.title = title; self.subtitle = subtitle; self.size = size; self.url = url
        self.action = action; self.selectedByDefault = selectedByDefault; self.badge = badge
        self.costsNothing = costsNothing
        identities = Dictionary(action.paths.compactMap { u in FileIdentity.read(u).map { (u.path, $0) } },
                                uniquingKeysWith: { first, _ in first })
    }

    public static func file(_ url: URL, size: Int64? = nil, subtitle: String? = nil, selected: Bool = true,
                            badge: String? = nil, action: ItemAction? = nil, costsNothing: Bool = false) -> ResultItem {
        ResultItem(title: url.lastPathComponent, subtitle: subtitle ?? Paths.abbreviate(url.deletingLastPathComponent()),
                   size: size ?? FileSize.allocated(url), url: url, action: action ?? .trash(url),
                   selectedByDefault: selected, badge: badge, costsNothing: costsNothing)
    }
}

extension Collection where Element == ResultItem {
    /// Nothing here removes or changes anything: every item only opens something.
    public var onlyOpens: Bool {
        !isEmpty && allSatisfy { if case .open = $0.action { true } else { false } }
    }
}

public struct ResultGroup: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let description: String
    public let symbol: String
    public var items: [ResultItem]
    /// Optional sub-heading shown on the module's result tile, e.g. "3 tasks to run".
    public var verb: String

    public init(id: String, title: String, description: String, symbol: String, items: [ResultItem], verb: String = String(localized: "to clean")) {
        self.id = id; self.title = title; self.description = description; self.symbol = symbol
        self.items = items.map { var i = $0; if i.category == nil { i.category = id }; return i }
        self.verb = verb
    }

    public var totalSize: Int64 { items.reduce(0) { $0 + ($1.size ?? 0) } }
    public var isEmpty: Bool { items.isEmpty }
}

public struct ActionReport: Sendable {
    public var succeeded: [ResultItem] = []
    public var failed: [(ResultItem, String)] = []
    /// Failed items that macOS blocked and Full Disk Access might let through. They are also in `failed`.
    public var needsAccess: [ResultItem] = []
    /// Left for later because their tool was at work: neither done nor failed.
    public var busy: [(ResultItem, String)] = []
    /// Disk space the volumes were measured to have gained. Nil when nothing was deleted for good, or when other
    /// writing on the disk hides the difference. It is never a sum of file sizes.
    public var reclaimed: Int64?
    /// Left alone because the run was cancelled before it got there: neither done nor failed.
    public var notStarted: [ResultItem] = []
    /// What went to a Trash and can be put back.
    public var moved: [TrashMove] = []
    /// The id of the run's receipt.
    public internal(set) var receipt = UUID()
    private var hasPutBack = false
    public init() {}

    /// Put Back left nothing of what the run had done.
    public var isUndone: Bool { hasPutBack && succeeded.isEmpty }

    /// Bytes now waiting in a Trash.
    public var trashed: Int64 { bytes(.trash) }
    /// Bytes deleted for good.
    public var deleted: Int64 { bytes(.delete) }
    /// Bytes of iCloud files whose copy on this Mac was dropped.
    public var evicted: Int64 { bytes(.evict) }
    /// Bytes no longer where the scan found them.
    public var removed: Int64 { trashed + deleted + evicted }

    private func bytes(_ removal: Removal) -> Int64 {
        // A model with nothing of its own has no removal of its own, but the layer it shares goes with the deleted ones.
        let these = succeeded.filter { $0.removal == removal || ($0.removal == .none && removal == .delete && !$0.shares.isEmpty) }
        return ResultItem.jointSize(these, among: succeeded)
    }

    /// Takes out what was put back: an item counts again as removed while any of its files is still in the Trash.
    public mutating func putBack(_ restored: [TrashMove]) {
        if !restored.isEmpty { hasPutBack = true }
        let ids = Set(restored.map(\.id))
        moved.removeAll { ids.contains($0.id) }
        let waiting = Set(moved.map(\.itemID))
        let back = Set(restored.map(\.itemID)).subtracting(waiting)
        succeeded.removeAll { back.contains($0.id) }
    }

    /// Forgets what was not done, once the person has seen it.
    public mutating func clearFailures() { failed = []; needsAccess = []; busy = []; notStarted = [] }

    /// "2 GB moved to the Trash · 300 MB deleted", or nothing when no size is known.
    public var summary: String {
        var parts: [String] = []
        if trashed > 0 { parts.append(String(localized: "\(FileSize.format(trashed)) moved to the Trash")) }
        if deleted > 0 { parts.append(String(localized: "\(FileSize.format(deleted)) deleted")) }
        if evicted > 0 { parts.append(String(localized: "\(FileSize.format(evicted)) kept only in iCloud")) }
        return parts.joined(separator: " · ")
    }

    /// This report once its blocked items were tried again.
    public func merging(retry: ActionReport) -> ActionReport {
        var merged = self
        let retried = Set(needsAccess.map(\.id))
        merged.succeeded += retry.succeeded
        merged.moved += retry.moved
        merged.busy += retry.busy
        merged.failed = failed.filter { !retried.contains($0.0.id) } + retry.failed
        merged.needsAccess = []
        merged.reclaimed = reclaimed.map { $0 + (retry.reclaimed ?? 0) } ?? retry.reclaimed
        return merged
    }
}

/// What happened to an item and to those that were only to be removed after it.
public struct ParentFirstReport: Sendable {
    public var report: ActionReport
    /// False means the item is still there and the others were left alone.
    public var parentRemoved: Bool

    public init(report: ActionReport, parentRemoved: Bool) { self.report = report; self.parentRemoved = parentRemoved }
}

/// A module's scanner. `progress` receives the location currently being looked at.
public protocol ScanEngine: Sendable {
    func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup]
}

/// Runs blocking work on a background queue and gives up waiting after `seconds`, or when the task is cancelled.
/// File reads can block indefinitely while macOS shows a privacy prompt; a scan must not.
/// Giving up also tells the work to stop: the programs it started are ended and the folder walks it makes return, as far
/// as they look (`Cancellation`). A read stuck in the system cannot be interrupted, and ends by itself, unused.
/// Only running past `seconds` counts as a missed deadline: a cancelled scan was not incomplete, it was stopped.
public func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () -> T) async -> T? {
    let token = CancelToken(stopsReaders: true)
    let race = DeadlineRace<T>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            guard race.install(cont) else { return }
            DispatchQueue.global(qos: .userInitiated).async { race.finish(Cancellation.with(token, work)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if race.giveUp(first: Deadlines.missed) { token.cancel() }
            }
        }
    } onCancel: {
        token.cancel()
        _ = race.giveUp()
    }
}

/// Who answers first: the work, the clock or a cancellation.
private final class DeadlineRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var settled = false

    /// False when it was settled before the continuation arrived, and has been answered with nothing.
    func install(_ cont: CheckedContinuation<T?, Never>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if settled { cont.resume(returning: nil); return false }
        continuation = cont
        return true
    }

    func finish(_ value: T) {
        lock.lock()
        let cont = settled ? nil : continuation
        settled = true
        lock.unlock()
        cont?.resume(returning: value)
    }

    /// True when this is what ended the wait. `first` then runs before the wait ends, so that whoever waited finds it done.
    func giveUp(first before: () -> Void = {}) -> Bool {
        lock.lock()
        let first = !settled
        let cont = first ? continuation : nil
        settled = true
        lock.unlock()
        if first { before() }
        cont?.resume(returning: nil)
        return first
    }
}

/// How often work was given up on since launch: a scan that did so is not complete.
public enum Deadlines {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    public static var missedCount: Int { lock.lock(); defer { lock.unlock() }; return count }
    static func missed() { lock.lock(); count += 1; lock.unlock() }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

public enum Permissions {
    /// Full Disk Access cannot be queried directly; reading a TCC-protected file is the standard probe.
    public static var hasFullDiskAccess: Bool {
        FileManager.default.isReadableFile(atPath: Paths.library.appendingPathComponent("Safari/Bookmarks.plist").path)
            || (try? FileManager.default.contentsOfDirectory(atPath: Paths.library.appendingPathComponent("Safari").path)) != nil
            // For an account that never opened Safari. Opening it is the probe: `access` does not see this protection.
            || (try? FileHandle(forReadingFrom: Paths.library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db"))) != nil
    }
    public static let fullDiskAccessSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    /// macOS may ask for this before one app moves or deletes another.
    public static let appManagementSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!
}

public enum Paths {
    /// The person's home folder. Under a test run it is an empty folder made for that run, so that a test which forgot
    /// to pass its own home still never reads, or removes, anything of the real one.
    public static var home: URL { fixtureHome ?? FileManager.default.homeDirectoryForCurrentUser }

    /// Only set when XCTest is loaded in this process, which no app or tool of TidyMac ever is. Nothing outside the
    /// process can switch it on: there is no setting, no environment variable and no argument that reaches it.
    static let fixtureHome: URL? = {
        guard NSClassFromString("XCTestCase") != nil else { return nil }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("tidymac-test-home-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("Library"), withIntermediateDirectories: true)
        fixtureHomePath = folder.path
        atexit { if let path = Paths.fixtureHomePath { try? FileManager.default.removeItem(atPath: path) } }
        return folder
    }()
    nonisolated(unsafe) private static var fixtureHomePath: String?
    public static func home(_ p: String) -> URL { home.appendingPathComponent(p) }
    public static var library: URL { home("Library") }

    public static func abbreviate(_ url: URL) -> String {
        let p = url.path, h = home.path
        return p == h || p.hasPrefix(h + "/") ? "~" + p.dropFirst(h.count) : p
    }

    public static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    public static func children(_ url: URL, hidden: Bool = false) -> [URL] {
        let opts: FileManager.DirectoryEnumerationOptions = hidden ? [] : [.skipsHiddenFiles]
        return (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: opts)) ?? []
    }
}
