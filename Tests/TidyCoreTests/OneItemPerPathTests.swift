import ImageIO
import UniformTypeIdentifiers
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

    /// A PNG of random noise: Vision can read it, and it is large enough for Duplicates.
    private func writeImage(_ name: String, side: Int = 300) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var pixels = (0..<side * side * 4).map { _ in UInt8.random(in: 0...255) }
        let image = try XCTUnwrap(pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        })
        let out = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }

    /// Two identical images and a larger one that looks the same: Similar Images would keep the larger one and offer
    /// both copies, including the one Duplicates keeps.
    func testIdenticalImagesAreNeverBothRemoved() async throws {
        let fm = FileManager.default
        let new = try writeImage("a/new.png")
        let old = tmp.appendingPathComponent("b/old.png")
        let larger = tmp.appendingPathComponent("c/larger.png")
        for copy in [old, larger] {
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: new, to: copy)
        }
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -1000)], ofItemAtPath: old.path)
        // Bytes after the end of a PNG change its size, not its picture.
        let handle = try FileHandle(forWritingTo: larger)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 100_000))
        try handle.close()

        let files = ClutterEngine.index(tmp)
        let duplicates = ClutterEngine.duplicates(files)
        XCTAssertEqual(duplicates.items.map(\.url?.lastPathComponent), ["old.png"])
        // Next to Duplicates, as in a full scan, and on its own, as in the Toolbox.
        let together = ResultGroup.claimOnce([duplicates, ClutterEngine.similarImages(files, duplicates: duplicates)])
        let alone = [ClutterEngine.similarImages(files)]

        // Ticking every row covers every smaller choice. The recorder moves nothing, so no later check hides a row.
        for groups in [together, alone] {
            let trash = TrashRecorder()
            _ = await Executor.run(groups.flatMap(\.items), fm: trash, home: tmp, processes: { [] })
            let removed = Set(trash.trashed.map(\.lastPathComponent))
            XCTAssertFalse(removed.contains("new.png"), "the copy Duplicates keeps was offered: \(removed)")
        }
    }

    /// The copy Duplicates keeps or removes need not be named like an image.
    func testAnImageIdenticalToAnotherKindOfFileIsLeftToDuplicates() throws {
        let image = try writeImage("a/photo.png")
        let larger = tmp.appendingPathComponent("b/larger.png")
        let fm = FileManager.default
        try fm.createDirectory(at: larger.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: image, to: larger)
        let handle = try FileHandle(forWritingTo: larger)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 100_000))
        try handle.close()
        XCTAssertEqual(ClutterEngine.similarImages(ClutterEngine.index(tmp)).items.count, 1)

        try fm.copyItem(at: image, to: tmp.appendingPathComponent("a/photo.bak"))
        XCTAssertTrue(ClutterEngine.similarImages(ClutterEngine.index(tmp)).items.isEmpty)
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

    /// The folder of each item is resolved once for the whole list: that must not mix up two folders.
    func testItemsOfManyFoldersKeepTheirOrderAndTheirOwnFolder() throws {
        let link = tmp.appendingPathComponent("link")
        var items: [ResultItem] = []
        for folder in ["a", "b", "real"] { for name in ["1", "2", "3"] { items.append(.file(try write("\(folder)/\(name)", 10))) } }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tmp.appendingPathComponent("real"))
        let again = ["1", "2", "3"].map { ResultItem.file(link.appendingPathComponent($0)) }
        XCTAssertEqual(ResultItem.distinct(items + again).map(\.id), items.map(\.id))
        XCTAssertEqual(ResultItem.distinct(again + items).map(\.id), (again + items.prefix(6)).map(\.id))
        let whole = ResultItem.file(tmp.appendingPathComponent("a"))
        XCTAssertEqual(ResultItem.distinct(items + [whole]).map(\.id), (items.dropFirst(3) + [whole]).map(\.id))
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
