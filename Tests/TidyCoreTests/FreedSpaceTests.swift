import XCTest
@testable import TidyCore

/// What the volume reports, one value per reading; the last one repeats.
private final class FakeVolume: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64?]
    private(set) var reads = 0
    init(_ values: [Int64?]) { self.values = values }

    func next() -> Int64? {
        lock.lock(); defer { lock.unlock() }
        reads += 1
        return values.count > 1 ? values.removeFirst() : values[0]
    }

    var space: VolumeSpace {
        VolumeSpace(read: { _ in self.next().map { VolumeSpace.Reading(volume: "/", total: 1 << 40, free: $0) } }, interval: .zero)
    }
}

private let mb: Int64 = 1024 * 1024

extension TidyCoreTests {
    // MARK: Trashed, deleted and freed

    func testEveryActionSaysWhereItsBytesGo() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let command = Command("/usr/bin/true")
        let expected: [(ItemAction, Int64?, Removal)] = [
            (.trash(url), 10, .trash), (.trashFiles([url]), 10, .trash),
            (.trashDuplicate(url, keeping: url, digest: ""), 10, .trash),
            (.removeLaunchItem(url, admin: false), 10, .trash), (.removeLaunchItem(url, admin: true), 10, .none),
            (.delete(url), 10, .delete), (.adminDelete(url), 10, .delete), (.deleteSnapshot(uuid: "u", name: "n"), nil, .delete),
            (.run(command, admin: false), 10, .delete), (.run(command, admin: false), nil, .none),
            (.run(command, admin: true), 0, .none),
            (.removeLoginItem(name: "x", path: "/x"), 10, .none), (.open(url), 10, .none),
        ]
        for (action, size, removal) in expected {
            XCTAssertEqual(ResultItem(title: "x", size: size, action: action).removal, removal, "\(action)")
        }
    }

    func testWhatGoesToTheTrashIsNotCountedAsDeleted() {
        var report = ActionReport()
        report.succeeded = [
            ResultItem(title: "a", size: 100, action: .trash(URL(fileURLWithPath: "/tmp/a"))),
            ResultItem(title: "b", size: 20, action: .delete(URL(fileURLWithPath: "/tmp/b"))),
            ResultItem(title: "c", size: 5, action: .open(URL(fileURLWithPath: "/tmp/c"))),
        ]
        XCTAssertEqual(report.trashed, 100)
        XCTAssertEqual(report.deleted, 20)
        XCTAssertEqual(report.removed, 120)
        XCTAssertNil(report.reclaimed, "file sizes are never a measurement")
    }

    func testARetryKeepsWhatWasMeasured() {
        var first = ActionReport(), retry = ActionReport()
        XCTAssertNil(first.merging(retry: retry).reclaimed)
        first.reclaimed = 100
        XCTAssertEqual(first.merging(retry: retry).reclaimed, 100)
        retry.reclaimed = 20
        XCTAssertEqual(first.merging(retry: retry).reclaimed, 120)
    }

    func testTheGainIsClaimedOnlyOnceItSettlesAboveTheNoise() async {
        func gain(_ readings: [Int64?]) async -> Int64? {
            await FakeVolume(readings).space.settledGain(tmp, since: 1000 * mb)
        }
        let settled = await gain([1100 * mb, 1500 * mb, 1500 * mb])
        XCTAssertEqual(settled, 500 * mb)
        let small = await gain([1010 * mb])
        XCTAssertNil(small, "under the noise floor")
        let shrunk = await gain([700 * mb])
        XCTAssertNil(shrunk, "the volume filled up meanwhile")
        let moving = await gain((1...20).map { (1000 + Int64($0) * 200) * mb })
        XCTAssertNil(moving, "never settled")
        let unreadable = await gain([nil])
        XCTAssertNil(unreadable)
    }

    func testMovingToTheTrashClaimsNoSpace() async throws {
        let volume = FakeVolume([1000 * mb, 5000 * mb])
        let url = try write("cache.bin", 10)
        let item = ResultItem(title: "cache", size: 500 * mb, url: url, action: .trash(url))
        let report = await Executor.run([item], fm: TrashOnly(), home: tmp, processes: { [] }, space: volume.space)
        XCTAssertEqual(report.trashed, 500 * mb)
        XCTAssertEqual(report.deleted, 0)
        XCTAssertNil(report.reclaimed)
        XCTAssertEqual(volume.reads, 0)
    }

    func testADeletionIsMeasuredOnTheVolume() async throws {
        let volume = FakeVolume([1000 * mb, 1300 * mb])
        let url = try write(".Trash/old.bin", 10)
        let item = ResultItem(title: "old", size: 400 * mb, url: url, action: .delete(url))
        let report = await Executor.run([item], home: tmp, processes: { [] }, space: volume.space)
        XCTAssertEqual(report.deleted, 400 * mb)
        XCTAssertEqual(report.reclaimed, 300 * mb, "the volume's figure, not the file's size")
    }

    func testNothingIsClaimedForADeletionTooSmallToShow() async throws {
        let volume = FakeVolume([1000 * mb, 5000 * mb])
        let url = try write(".Trash/small.bin", 10)
        let report = await Executor.run([ResultItem(title: "s", size: mb, url: url, action: .delete(url))],
                                        home: tmp, processes: { [] }, space: volume.space)
        XCTAssertEqual(report.deleted, mb)
        XCTAssertNil(report.reclaimed, "what else happened on the disk is not ours to claim")
    }

    func testNoCodeCallsASumOfSizesFreed() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardized
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 20)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertNil(text.range(of: #"\.freed|(var|let) freed"#, options: .regularExpression), file.lastPathComponent)
        }
    }

    // MARK: History

    func testAnOldHistoryEntryIsNotGuessedAt() throws {
        let old = Data(#"[{"date":0,"items":2,"freed":1000}]"#.utf8)
        let entry = try XCTUnwrap(JSONDecoder().decode([History.Entry].self, from: old).first)
        XCTAssertEqual(entry.unsplit, 1000)
        XCTAssertEqual(entry.trashed, 0)
        XCTAssertEqual(entry.deleted, 0)
        XCTAssertNil(entry.reclaimed)
        XCTAssertEqual(entry.removed, 1000)
    }

    func testHistoryKeepsTheFiguresApart() throws {
        let entry = History.Entry(date: Date(timeIntervalSince1970: 0), items: 3, trashed: 100, deleted: 20, reclaimed: 15)
        let data = try JSONEncoder().encode([entry, History.Entry(date: entry.date, items: 1, unsplit: 7)])
        let back = try JSONDecoder().decode([History.Entry].self, from: data)
        let summary = ActivitySummary(back, now: entry.date)
        XCTAssertEqual(summary.trashed, 100)
        XCTAssertEqual(summary.deleted, 20)
        XCTAssertEqual(summary.unsplit, 7)
        XCTAssertEqual(summary.reclaimed, 15)
        XCTAssertEqual(summary.removed, 127)

        // An older version reads only the one total.
        struct Older: Decodable { let date: Date; let items: Int; let freed: Int64 }
        XCTAssertEqual(try JSONDecoder().decode([Older].self, from: data).map(\.freed), [120, 7])
    }
}

/// Pretends to move to the Trash, so tests leave the real one alone.
private final class TrashOnly: FileManager {
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {}
}
