import XCTest
@testable import TidyCore

final class LocalSnapshotsTests: XCTestCase {
    private func uuid(_ n: Int) -> String { String(format: "00000000-0000-0000-0000-%012d", n) }

    private func snapshot(_ n: Int, _ name: String? = nil, purgeable: Bool = true, mounted: Bool = false) -> LocalSnapshot {
        LocalSnapshot(name: name ?? "com.apple.TimeMachine.2026-11-0\(n)-101500.local", uuid: uuid(n), xid: Int64(n),
                      date: Date(), isPurgeable: purgeable, isMounted: mounted)
    }

    private func plist(_ entries: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["Snapshots": entries], format: .xml, options: 0)
    }

    private func entry(_ n: Int, _ name: String, uuid id: String? = nil, purgeable: Bool? = true) -> [String: Any] {
        var e: [String: Any] = ["SnapshotName": name, "SnapshotUUID": id ?? uuid(n), "SnapshotXID": n]
        if let purgeable { e["Purgeable"] = purgeable }
        return e
    }

    func testOnlyTimeMachineSnapshotsAreRead() throws {
        let good = ["com.apple.TimeMachine.2026-11-06-101500.local",
                    "com.apple.TimeMachine.2026-11-06-111500.backup",
                    "com.apple.TimeMachine.2026-11-06-121500"]
        let others = ["com.apple.os.update-0123ABCD",
                      "x.com.apple.TimeMachine.2026-11-06-101500.local",
                      "com.apple.TimeMachine.2026-11-06-101500.local.extra",
                      "com.apple.TimeMachine.2026-13-06-101500.local",
                      "com.apple.TimeMachine.not-a-date.local",
                      "com.apple.TimeMachine.$(touch x).local"]
        var entries = (good + others).enumerated().map { entry($0.offset + 1, $0.element) }
        entries.append(entry(20, "com.apple.TimeMachine.2026-11-06-131500.local", uuid: "not-a-uuid"))
        let read = try XCTUnwrap(LocalSnapshotReader.parse(plist: plist(entries), mountSources: []))
        XCTAssertEqual(read.all.map(\.name), good)
    }

    func testAnUnreadableListIsNotAnEmptyOne() throws {
        XCTAssertNil(LocalSnapshotReader.parse(plist: Data("error".utf8), mountSources: []))
        XCTAssertEqual(try LocalSnapshotReader.parse(plist: plist([]), mountSources: [])?.all, [])
    }

    func testASnapshotWithoutThePurgeableFlagOrMountedIsKept() throws {
        let mounted = "com.apple.TimeMachine.2026-11-06-111500.local"
        let entries = [entry(1, "com.apple.TimeMachine.2026-11-06-101500.local", purgeable: nil), entry(2, mounted),
                       entry(3, "com.apple.TimeMachine.2026-11-06-121500.local")]
        let read = try XCTUnwrap(LocalSnapshotReader.parse(plist: plist(entries), mountSources: ["\(mounted)@/dev/disk3s5"]))
        XCTAssertEqual(read.removable, [])
    }

    func testTheNewestIsTheLastTakenWhateverItsName() {
        // The clock went back between the two: the later snapshot carries the earlier date.
        let list = LocalSnapshots([snapshot(2, "com.apple.TimeMachine.2026-11-01-101500.local"),
                                   snapshot(1, "com.apple.TimeMachine.2026-11-09-101500.local")])
        XCTAssertEqual(list.removable.map(\.uuid), [uuid(1)])
    }

    func testEverySnapshotKeptFromABackupStays() {
        let list = LocalSnapshots([snapshot(1, "com.apple.TimeMachine.2026-11-01-101500.backup"),
                                   snapshot(2, "com.apple.TimeMachine.2026-11-02-101500.backup"),
                                   snapshot(3), snapshot(4, purgeable: false), snapshot(5, mounted: true), snapshot(6)])
        XCTAssertEqual(list.removable.map(\.uuid), [uuid(3)])
    }

    func testOnlyBackupNotRunningMeansNoBackup() {
        XCTAssertEqual(LocalSnapshotReader.backupIsRunning(phase: "BackupNotRunning\n"), false)
        XCTAssertEqual(LocalSnapshotReader.backupIsRunning(phase: "Copying"), true)
        XCTAssertNil(LocalSnapshotReader.backupIsRunning(phase: ""))
    }

    /// Runs `remove` for snapshot 1 and returns the commands it would have run.
    private func removing(name: String? = nil, from list: [LocalSnapshot]?, backingUp: Bool? = false,
                          status: Int32 = 0) -> (commands: [Command], failed: Bool) {
        var commands: [Command] = []
        var failed = false
        do {
            try LocalSnapshotReader.remove(uuid: uuid(1), name: name ?? snapshot(1).name,
                                           read: { list.map(LocalSnapshots.init) }, isBackingUp: { backingUp },
                                           run: { commands.append($0); return Shell.Result(status: status, output: "") })
        } catch { failed = true }
        return (commands, failed)
    }

    func testRemoveDeletesExactlyOneSnapshotByUUIDOnTheDataVolume() {
        let r = removing(from: [snapshot(1), snapshot(2)])
        XCTAssertFalse(r.failed)
        XCTAssertEqual(r.commands, [Command("/usr/sbin/diskutil", "apfs", "deleteSnapshot", "/System/Volumes/Data",
                                            "-uuid", uuid(1), "-wait")])
    }

    func testRemoveReportsAFailedCommand() {
        XCTAssertTrue(removing(from: [snapshot(1), snapshot(2)], status: 1).failed)
    }

    func testRemoveRunsNothingForWhatMustStay() {
        let cases = [
            removing(from: [snapshot(1)]),                                       // became the newest
            removing(from: [snapshot(2)]),                                       // already gone
            removing(from: nil),                                                 // unreadable
            removing(from: [snapshot(1, mounted: true), snapshot(2)]),
            removing(name: snapshot(3).name, from: [snapshot(1), snapshot(2)]),  // not what was shown
            removing(from: [snapshot(1), snapshot(2)], backingUp: true),
            removing(from: [snapshot(1), snapshot(2)], backingUp: nil),
        ]
        for r in cases {
            XCTAssertTrue(r.failed)
            XCTAssertEqual(r.commands, [])
        }
    }

    /// `tmutil` and the system call reach further than one snapshot, so they must not come back.
    func testNoOtherCodeDeletesSnapshots() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardized
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20)
        var verbs: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for banned in ["deletelocalsnapshots", "thinlocalsnapshots", "fs_snapshot_delete"] {
                XCTAssertFalse(text.lowercased().contains(banned), "\(file.lastPathComponent) uses \(banned)")
            }
            // `diskutil`'s verb, as an argument.
            verbs += Array(repeating: file.lastPathComponent, count: text.components(separatedBy: "\"deleteSnapshot\"").count - 1)
        }
        XCTAssertEqual(verbs, ["LocalSnapshots.swift"])
    }
}
