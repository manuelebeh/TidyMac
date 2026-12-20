import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Safari history

    private func historyItem() throws -> ResultItem {
        _ = try write("Library/Safari/History.db", 100)
        _ = try write("Library/Safari/History.db-wal", 100)
        var item = try XCTUnwrap(ProtectionEngine.privacyItems(library: tmp.appendingPathComponent("Library")).items.first)
        item.category = "privacy"
        return item
    }

    private func holding(_ name: String, by process: String) -> FileHolders {
        let path = RemovalGuard.physicalPath(tmp.appendingPathComponent("Library/Safari/" + name).path).lowercased()
        return FileHolders(openFiles: [path: process], process: { _ in nil })
    }

    func testHistoryWaitsForTheServiceThatHoldsIt() async throws {
        let item = try historyItem()
        // Safari itself is closed.
        for name in ["History.db", "History.db-wal"] {
            let report = await Executor.run([item], fm: RemovingTrash(), home: tmp, processes: { [] },
                                            holders: { self.holding(name, by: "com.apple.Safari.History") }, space: nil)
            XCTAssertEqual(report.failed.map(\.1), ["Safari is still saving its history. Try again in a moment."])
            for file in item.action.paths.prefix(2) { XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), name) }
        }
    }

    func testHistoryStaysWhenOpenFilesCannotBeRead() async throws {
        let item = try historyItem()
        let report = await Executor.run([item], fm: RemovingTrash(), home: tmp, processes: { [] },
                                        holders: { FileHolders(openFiles: nil, process: { _ in nil }) }, space: nil)
        XCTAssertEqual(report.failed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url!.path))
    }

    func testHistoryGoesWithItsJournalOnceNothingHoldsIt() async throws {
        let item = try historyItem()
        let report = await Executor.run([item], fm: RemovingTrash(), home: tmp, processes: { [] },
                                        holders: { FileHolders(openFiles: [:], process: { _ in nil }) }, space: nil)
        XCTAssertTrue(report.failed.isEmpty, report.failed.first?.1 ?? "")
        for file in item.action.paths { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)) }
    }
}
