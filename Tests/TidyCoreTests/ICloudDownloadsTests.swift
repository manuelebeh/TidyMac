import XCTest
@testable import TidyCore

/// Records what it is asked to evict, and does nothing else: iCloud is not here.
private final class EvictingFiles: FileManager {
    nonisolated(unsafe) var evicted: [URL] = []
    override func evictUbiquitousItem(at url: URL) throws { evicted.append(url) }
}

extension TidyCoreTests {
    // MARK: Keep Only in iCloud

    private func droppable(_ bytes: Int64 = 80_000_000, modified: Date = Date(timeIntervalSinceNow: -3_600)) -> ICloudFileState {
        ICloudFileState(isRegularFile: true, isUbiquitous: true, isUploaded: true, hasConflicts: false, isDownloadedAndCurrent: true,
                        allocatedBytes: bytes, isPurgeable: true, modified: modified)
    }

    func testEveryCheckKeepsADownloadThatCouldNotComeBack() {
        let now = Date()
        func decision(_ change: (inout ICloudFileState) -> Void) -> ICloudDownloads.Decision {
            var state = droppable()
            change(&state)
            return ICloudDownloads.decision(for: state, now: now)
        }
        XCTAssertEqual(decision { _ in }, .removable)
        XCTAssertEqual(ICloudDownloads.decision(for: nil, now: now), .notAFile)
        XCTAssertEqual(decision { $0.isRegularFile = false }, .notAFile)
        XCTAssertEqual(decision { $0.hasOtherLinks = true }, .hasOtherLinks)
        XCTAssertEqual(decision { $0.isUbiquitous = false }, .notInICloud)
        XCTAssertEqual(decision { $0.hasConflicts = true }, .hasConflicts)
        XCTAssertEqual(decision { $0.isUploaded = false }, .notUploaded)
        XCTAssertEqual(decision { $0.isDownloadedAndCurrent = false }, .notDownloaded)
        XCTAssertEqual(decision { $0.allocatedBytes = 0 }, .notDownloaded)
        XCTAssertEqual(decision { $0.isPurgeable = false }, .keptOnThisMac, "Keep Downloaded")
        XCTAssertEqual(decision { $0.modified = now.addingTimeInterval(-60) }, .changedRecently)
        XCTAssertEqual(decision { $0.modified = now.addingTimeInterval(3_600) }, .changedRecently, "a date in the future")
        XCTAssertEqual(decision { $0.modified = nil }, .changedRecently)
        for d: ICloudDownloads.Decision in [.notAFile, .hasOtherLinks, .notInICloud, .hasConflicts, .notUploaded, .notDownloaded, .keptOnThisMac, .changedRecently] {
            XCTAssertNotNil(d.reason)
        }
        XCTAssertNil(ICloudDownloads.Decision.removable.reason)
    }

    func testAFileOnThisDiskIsReadAsNotInICloud() throws {
        let file = try write("Documents/local.bin", 20_000)
        let state = try XCTUnwrap(ICloudFileState.read(file))
        XCTAssertTrue(state.isRegularFile)
        XCTAssertFalse(state.isUbiquitous)
        XCTAssertFalse(state.isPurgeable)
        XCTAssertFalse(state.hasOtherLinks)
        XCTAssertEqual(ICloudDownloads.decision(for: state, now: Date()), .notInICloud)
        try FileManager.default.linkItem(at: file, to: tmp.appendingPathComponent("Documents/second.bin"))
        XCTAssertEqual(ICloudFileState.read(file)?.hasOtherLinks, true)
        XCTAssertNil(ICloudFileState.read(tmp.appendingPathComponent("Documents/missing")))
        XCTAssertFalse(ICloudFileState.read(tmp.appendingPathComponent("Documents"))?.isRegularFile ?? true)
        XCTAssertTrue(ICloudDownloads.driveFiles(home: tmp.appendingPathComponent("nowhere")).isEmpty)
    }

    func testTheGroupListsOnlyWhatMayBeDroppedAndNeverTicksIt() throws {
        let big = ClutterEngine.FileInfo(url: tmp.appendingPathComponent("Documents/video.mov"), size: 80_000_000, modified: .now, accessed: .now)
        let small = ClutterEngine.FileInfo(url: tmp.appendingPathComponent("Documents/note.txt"), size: 1_000, modified: .now, accessed: .now)
        let local = ClutterEngine.FileInfo(url: tmp.appendingPathComponent("Documents/local.zip"), size: 90_000_000, modified: .now, accessed: .now)
        let drive = tmp.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/archive.zip")
        let states = [big.url.path: droppable(80_000_000), local.url.path: { var s = droppable(); s.isUbiquitous = false; return s }(),
                      drive.path: droppable(120_000_000)]
        let group = ClutterEngine.icloudDownloads(files: [big, small, local], home: tmp, read: { states[$0.path] }, drive: [drive, big.url])
        XCTAssertEqual(group.id, "icloud-downloads")
        XCTAssertEqual(group.items.map(\.title), ["archive.zip", "video.mov"], "largest first, and a file found twice once")
        XCTAssertTrue(group.items.allSatisfy { !$0.selectedByDefault && $0.level == .review && $0.removal == .evict })
        XCTAssertEqual(group.items[0].action, .evict(drive))
        XCTAssertEqual(group.items[0].size, 120_000_000)
        XCTAssertFalse(Automations.runsUnattended(group.items[0].action))
        XCTAssertFalse(CleanupEngine.unattended.contains("icloud-downloads"))
        XCTAssertEqual(ActivityCategory(group: "icloud-downloads"), .largeFiles)
    }

    func testTheSameFileInTwoListsIsOnlyOfferedToBeDroppedNotTrashed() {
        let url = tmp.appendingPathComponent("Documents/video.mov")
        let info = ClutterEngine.FileInfo(url: url, size: 80_000_000, modified: .now, accessed: .now)
        let cloud = ClutterEngine.icloudDownloads(files: [info], home: tmp, read: { _ in self.droppable() }, drive: [])
        let large = ClutterEngine.largeAndOld([info])
        let once = ResultGroup.claimOnce([large, cloud])
        XCTAssertEqual(once.map(\.id), ["icloud-downloads"], "the Trash would delete it from every device")
    }

    func testDroppingADownloadKeepsTheFileAndSaysSo() async throws {
        let file = try write("Documents/video.mov", 20_000)
        var item = ResultItem(title: "video.mov", size: 80_000_000, url: file, action: .evict(file), selectedByDefault: false)
        item.category = "icloud-downloads"
        let fm = EvictingFiles()
        let nobody = FileHolders(openFiles: [:], process: { _ in nil })
        func run(_ cloud: CloudFiles, holders: FileHolders? = nil) async -> ActionReport {
            await Executor.run([item], fm: fm, home: tmp, processes: { [] }, holders: { holders ?? nobody }, cloud: cloud, space: nil)
        }
        let live = CloudFiles(state: { [state = droppable()] _ in state })
        // Each check is read again right before: a copy that stopped being droppable since the scan stays.
        for (change, reason) in [({ (s: inout ICloudFileState) in s.isUploaded = false }, "Not fully uploaded to iCloud yet"),
                                 ({ $0.hasConflicts = true }, "Has a sync conflict"), ({ $0.isPurgeable = false }, "macOS keeps it on this Mac"),
                                 ({ $0.modified = Date() }, "Changed in the last few minutes")] {
            var state = droppable()
            change(&state)
            let r = await run(CloudFiles(state: { [state] _ in state }))
            XCTAssertEqual(r.failed.map(\.1), [reason])
        }
        XCTAssertTrue(fm.evicted.isEmpty)
        // A file something has open is not touched either.
        let busy = FileHolders(openFiles: [RemovalGuard.physicalPath(file.path).lowercased(): "Preview"], process: { _ in nil })
        let open = await run(live, holders: busy)
        XCTAssertEqual(open.failed.map(\.1), ["Preview is using it"])
        XCTAssertTrue(fm.evicted.isEmpty)
        // Written to since the scan.
        try Data(repeating: 1, count: 30_000).write(to: file)
        let changed = await run(live)
        XCTAssertEqual(changed.failed.map(\.1), ["Changed since the scan"])
        XCTAssertTrue(fm.evicted.isEmpty)

        var fresh = ResultItem(title: "video.mov", size: 80_000_000, url: file, action: .evict(file), selectedByDefault: false)
        fresh.category = "icloud-downloads"
        let report = await Executor.run([fresh], fm: fm, home: tmp, processes: { [] }, holders: { nobody }, cloud: live, space: nil)
        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertEqual(fm.evicted.map(\.lastPathComponent), ["video.mov"])
        XCTAssertTrue(Paths.exists(file), "the file stays where it is")
        XCTAssertTrue(report.moved.isEmpty, "nothing went to the Trash, so there is nothing to put back")
        XCTAssertEqual(report.evicted, 80_000_000)
        XCTAssertEqual(report.trashed + report.deleted, 0)
        XCTAssertEqual(report.removed, 80_000_000)
        XCTAssertEqual(report.summary, "\(FileSize.format(80_000_000)) kept only in iCloud")
    }

    func testAnEvictionIsNeverLetThroughALink() async throws {
        let real = try write("elsewhere/video.mov", 20_000)
        try FileManager.default.createSymbolicLink(at: tmp.appendingPathComponent("Documents"), withDestinationURL: tmp.appendingPathComponent("elsewhere"))
        let through = tmp.appendingPathComponent("Documents/video.mov")
        var item = ResultItem(title: "video.mov", size: 1, url: through, action: .evict(through), selectedByDefault: false)
        item.category = "icloud-downloads"
        let fm = EvictingFiles()
        let report = await Executor.run([item], fm: fm, home: tmp, processes: { [] }, holders: { FileHolders(openFiles: [:], process: { _ in nil }) },
                                        cloud: CloudFiles(state: { [state = droppable()] _ in state }), space: nil)
        XCTAssertEqual(report.failed.map(\.1), ["A folder on the way is a link"])
        XCTAssertTrue(fm.evicted.isEmpty)
        XCTAssertTrue(Paths.exists(real))
    }

    func testHistoryCountsWhatWasDroppedAndStillReadsOldEntries() throws {
        let old = #"{"date": 0, "items": 2, "trashed": 100, "deleted": 50, "unsplit": 0}"#
        let entry = try JSONDecoder().decode(History.Entry.self, from: Data(old.utf8))
        XCTAssertEqual(entry.evicted, 0)
        XCTAssertEqual(entry.removed, 150)
        var withEviction = entry
        withEviction.evicted = 1_000
        let again = try JSONDecoder().decode(History.Entry.self, from: JSONEncoder().encode(withEviction))
        XCTAssertEqual(again.evicted, 1_000)
        XCTAssertEqual(again.removed, 1_150)
        XCTAssertEqual(ActivitySummary([withEviction, entry], now: Date(timeIntervalSince1970: 100)).evicted, 1_000)
        XCTAssertEqual(ActivitySummary([withEviction, entry], now: Date(timeIntervalSince1970: 100)).removed, 1_300)
    }
}
