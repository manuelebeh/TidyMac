import Foundation

/// One local Time Machine snapshot of the startup disk.
public struct LocalSnapshot: Equatable, Sendable {
    public let name: String
    /// APFS's own identifier. Deleting by it takes this snapshot on this volume and nothing else.
    public let uuid: String
    /// The APFS transaction it was made in. It only counts up, so it orders snapshots whatever the clock said.
    let xid: Int64
    /// What the name says, for showing only.
    public let date: Date
    /// macOS may delete it on its own to make room.
    let isPurgeable: Bool
    let isMounted: Bool

    /// Kept by Time Machine from a backup to a backup disk, until the next backup to that disk.
    var isFromBackup: Bool { name.hasSuffix(".backup") }
}

/// The local Time Machine snapshots of the startup disk, oldest first.
public struct LocalSnapshots: Equatable, Sendable {
    public let all: [LocalSnapshot]

    init(_ snapshots: [LocalSnapshot]) { all = snapshots.sorted { $0.xid < $1.xid } }

    /// Never offered: the newest, which Time Machine compares the next backup against; one per backup disk (`.backup`);
    /// what macOS itself would not delete; and what something is reading right now.
    var kept: [LocalSnapshot] {
        all.filter { $0.uuid == all.last?.uuid || !LocalSnapshotReader.isDeletable($0) }
    }

    public var removable: [LocalSnapshot] {
        let kept = Set(kept.map(\.uuid))
        return all.filter { !kept.contains($0.uuid) }
    }
}

/// Reads and deletes local Time Machine snapshots with `diskutil`, one at a time on the startup disk's Data volume.
///
/// `tmutil` is not used to delete: by date it removes that date's snapshots on every mounted disk, and by volume it
/// removes all of them. `diskutil` takes exactly one, but would take any snapshot it is given, hence the checks here.
public enum LocalSnapshotReader {
    static let dataVolume = "/System/Volumes/Data"
    private static let prefix = "com.apple.TimeMachine."

    /// nil when the list or the mount table could not be read, which is not the same as no snapshots.
    public static func read() -> LocalSnapshots? {
        let r = Shell.run("/usr/sbin/diskutil", ["apfs", "listSnapshots", "-plist", dataVolume], timeout: 10)
        guard r.status == 0, let mounted = mountSources() else { return nil }
        return parse(plist: Data(r.output.utf8), mountSources: mounted)
    }

    /// Only Time Machine's snapshots are kept: macOS's update snapshots and other tools' are never listed.
    static func parse(plist: Data, mountSources: [String]) -> LocalSnapshots? {
        guard let root = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              let entries = root["Snapshots"] as? [[String: Any]] else { return nil }
        return LocalSnapshots(entries.compactMap { e in
            guard let name = e["SnapshotName"] as? String, let date = date(fromName: name),
                  let uuid = e["SnapshotUUID"] as? String, UUID(uuidString: uuid) != nil,
                  let xid = (e["SnapshotXID"] as? NSNumber)?.int64Value else { return nil }
            // A missing flag counts as not purgeable, so the snapshot stays.
            return LocalSnapshot(name: name, uuid: uuid, xid: xid, date: date,
                                 isPurgeable: e["Purgeable"] as? Bool ?? false,
                                 isMounted: isMounted(name: name, mountSources: mountSources))
        })
    }

    /// The date in `com.apple.TimeMachine.2026-11-06-101500`, alone or followed by `.local` or `.backup`.
    /// nil for any other name.
    static func date(fromName name: String) -> Date? {
        guard name.hasPrefix(prefix) else { return nil }
        let rest = name.dropFirst(prefix.count)
        let stamp = String(rest.prefix { $0 != "." })
        guard ["", ".local", ".backup"].contains(String(rest.dropFirst(stamp.count))),
              stamp.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}$"#, options: .regularExpression) != nil else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        format.isLenient = false
        return format.date(from: stamp)
    }

    /// A mounted snapshot shows in the mount table as `<name>@/dev/disk3s5`.
    static func isMounted(name: String, mountSources: [String]) -> Bool {
        mountSources.contains { $0.hasPrefix(name + "@") }
    }

    /// What each mounted file system is mounted from. nil rather than a list that might be missing one.
    private static func mountSources() -> [String]? {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return nil }
        // Room for what gets mounted between the two calls. Its own buffer: `getmntinfo` shares one across threads.
        let capacity = Int(count) + 8
        let entries = UnsafeMutablePointer<statfs>.allocate(capacity: capacity)
        defer { entries.deallocate() }
        let filled = Int(getfsstat(entries, Int32(MemoryLayout<statfs>.stride * capacity), MNT_NOWAIT))
        guard filled > 0, filled < capacity else { return nil }
        return (0..<filled).map { i in
            withUnsafeBytes(of: entries[i].f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }

    /// `BackupNotRunning` is the one answer that means no backup. No answer is unknown.
    static func backupIsRunning(phase: String) -> Bool? {
        let phase = phase.trimmingCharacters(in: .whitespacesAndNewlines)
        return phase.isEmpty ? nil : phase != "BackupNotRunning"
    }

    private static func backupIsRunning() -> Bool? {
        let r = Shell.run("/usr/bin/tmutil", ["currentphase"], timeout: 10)
        return r.status == 0 ? backupIsRunning(phase: r.output) : nil
    }

    /// Everything that can be told from one snapshot. Whether it is the newest takes the whole list.
    static func isDeletable(_ s: LocalSnapshot) -> Bool {
        date(fromName: s.name) != nil && UUID(uuidString: s.uuid) != nil
            && !s.isFromBackup && s.isPurgeable && !s.isMounted
    }

    /// The one place a snapshot deletion is written.
    private static func deleteCommand(uuid: String) -> Command {
        Command("/usr/sbin/diskutil", "apfs", "deleteSnapshot", dataVolume, "-uuid", uuid, "-wait")
    }

    /// Deletes one snapshot for good, after reading everything again: time passes between a scan and a cleanup.
    /// The parameters are for the tests.
    static func remove(uuid: String, name: String,
                       read: () -> LocalSnapshots? = LocalSnapshotReader.read,
                       isBackingUp: () -> Bool? = LocalSnapshotReader.backupIsRunning,
                       run: (Command) -> Shell.Result = { Shell.run($0.executable, $0.arguments, timeout: nil) }) throws {
        guard let snapshots = read() else {
            throw Executor.Failure(String(localized: "The list of snapshots could not be read"))
        }
        guard let snapshot = snapshots.removable.first(where: { $0.uuid == uuid && $0.name == name }),
              isDeletable(snapshot) else {
            throw Executor.Failure(String(localized: "This snapshot is gone or has to be kept now"))
        }
        // Asked last, so that it is as close to the deletion as it can be.
        switch isBackingUp() {
        case false?: break
        case true?: throw Executor.Failure(String(localized: "Time Machine is backing up"))
        case nil: throw Executor.Failure(String(localized: "Time Machine's state could not be read"))
        }
        let r = run(deleteCommand(uuid: snapshot.uuid))
        if r.status != 0 { throw Executor.Failure(r.output.isEmpty ? String(localized: "Exit \(r.status)") : r.output) }
    }
}
