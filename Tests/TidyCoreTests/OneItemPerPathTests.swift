import XCTest
@testable import TidyCore

/// Records what would go to the Trash, so tests leave the real one alone.
private final class TrashRecorder: FileManager {
    var trashed: [URL] = []
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws { trashed.append(url) }
}

extension TidyCoreTests {
    // MARK: One item per path

    private func group(_ id: String, _ items: [ResultItem]) -> ResultGroup {
        ResultGroup(id: id, title: id, description: "", symbol: "", items: items)
    }

    /// Read-only, on this Mac: the categories that list the same folders.
    func testCleanupNeverListsAPathTwice() async {
        var s = ScanSettings()
        s.disabledCleanup = Set(CleanupEngine.categories.map(\.id)).subtracting(["user-cache", "user-logs", "ai-junk"])
        let ids = await CleanupEngine(settings: s).scan { _ in }.flatMap(\.items).map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testAnAICacheStaysInTheAIGroupOnly() throws {
        _ = try write("Library/Caches/com.openai.codex/blob", 5_000)
        _ = try write("Library/Caches/com.acme.app/blob", 5_000)
        let groups = ResultGroup.claimOnce([
            CleanupEngine.userCache(library: tmp.appendingPathComponent("Library"), running: []),
            CleanupEngine.aiClutter(home: tmp, running: []),
        ])
        XCTAssertEqual(groups.map(\.id), ["user-cache", "ai-junk"])
        XCTAssertEqual(groups[0].items.map(\.title), ["com.acme.app"])
        XCTAssertEqual(groups[1].items.map(\.title), ["com.openai.codex"])
        XCTAssertEqual(groups[1].items.first?.category, "ai-junk")
    }

    func testTheKeptCopyIsUntickedWhenAnotherListLeftItUnticked() throws {
        let file = try write("cache/blob", 10)
        let groups = ResultGroup.claimOnce([
            group("user-cache", [.file(file, selected: false)]),
            group("ai-junk", [.file(file)]),
        ])
        XCTAssertEqual(groups.map(\.id), ["ai-junk"])
        XCTAssertEqual(groups[0].items.map(\.selectedByDefault), [false])
        XCTAssertEqual(groups[0].items.first?.category, "ai-junk")
    }

    func testTheSameFolderThroughALinkIsOneItem() throws {
        let file = try write("real/blob", 10)
        let link = tmp.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tmp.appendingPathComponent("real"))
        XCTAssertEqual(ResultItem.distinct([.file(file), .file(link.appendingPathComponent("blob"))]).count, 1)
        // Removing a link leaves what it points to.
        XCTAssertEqual(ResultItem.distinct([.file(link), .file(tmp.appendingPathComponent("real"))]).count, 2)
    }

    func testALargeDuplicateDownloadIsListedOnceAndStaysPreselected() throws {
        let copy = try write("Downloads/copy.bin", 200_000, byte: 7)
        let kept = try write("Documents/kept.bin", 200_000, byte: 7)
        let digest = try XCTUnwrap(ClutterEngine.hash(kept, limit: nil))
        let duplicate = ResultItem.file(copy, action: .trashDuplicate(copy, keeping: kept, digest: digest))
        let listed = ResultItem.file(copy, selected: false)
        let groups = ResultGroup.claimOnce([
            group("large-old", [listed]), group("duplicates", [duplicate]), group("downloads", [listed]),
        ])
        XCTAssertEqual(groups.map(\.id), ["duplicates"])
        XCTAssertEqual(groups[0].items.map(\.selectedByDefault), [true])
        XCTAssertEqual(groups[0].items.first?.action, duplicate.action)
    }

    func testAFolderTakesItsFilesWithItAndOpeningOneTakesNothing() throws {
        let file = try write("folder/deep/blob", 10)
        let folder = tmp.appendingPathComponent("folder")
        XCTAssertEqual(ResultItem.distinct([.file(file), .file(folder)]).map(\.title), ["folder"])
        XCTAssertEqual(ResultItem.distinct([.file(file), .file(folder, action: .open(folder))]).count, 2)
        // Opening an app and removing it are two things to do.
        XCTAssertEqual(ResultItem.distinct([.file(folder), .file(folder, action: .open(folder))]).count, 2)
    }

    func testExecutorRemovesAFileListedTwiceOnce() async throws {
        let file = try write("Downloads/big.bin", 10)
        let fm = TrashRecorder()
        let report = await Executor.run([.file(file), .file(file)], fm: fm, home: tmp, processes: { [] })
        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertEqual(fm.trashed.count, 1)
    }
}
