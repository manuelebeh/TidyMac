import XCTest
@testable import TidyCore

/// A Trash inside the test folder, so tests leave the real one alone.
final class MovingTrash: FileManager {
    var trash: URL!
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        try createDirectory(at: trash, withIntermediateDirectories: true)
        let to = trash.appendingPathComponent(url.lastPathComponent)
        try moveItem(at: url, to: to)
        resultingItemURL?.pointee = to as NSURL
    }
}

extension TidyCoreTests {
    // MARK: Put Back

    private func trashing(_ urls: [URL]) async -> ActionReport {
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        return await Executor.run(urls.map { ResultItem.file($0) }, fm: fm, home: tmp, processes: { [] }, space: nil)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testWhatARunTrashedCanBePutBackFromItsReceipt() async throws {
        let file = try write("docs/report.pdf", 10)
        _ = try write("build/app.o", 10)
        let folder = tmp.appendingPathComponent("build")
        var report = await trashing([file, folder])
        XCTAssertFalse(exists(file))

        let receipt = try XCTUnwrap(Receipts.all(home: tmp).first)
        XCTAssertEqual(Set(receipt.waiting.map(\.title)), ["report.pdf", "build"])

        let result = PutBack.run(receipt.waiting, home: tmp)
        XCTAssertTrue(result.failed.isEmpty, "\(result.failed.map(\.1))")
        XCTAssertTrue(exists(file) && exists(folder.appendingPathComponent("app.o")))
        XCTAssertTrue(try XCTUnwrap(Receipts.all(home: tmp).first).waiting.isEmpty)
        XCTAssertFalse(report.isUndone)
        report.putBack([])
        XCTAssertFalse(report.isUndone)
        report.putBack(result.restored)
        XCTAssertTrue(report.succeeded.isEmpty && report.moved.isEmpty)
        XCTAssertTrue(report.isUndone)
        XCTAssertEqual(report.trashed, 0)
    }

    func testPutBackNeverWritesOverSomethingElse() async throws {
        let file = try write("a.txt", 10)
        let report = await trashing([file])
        _ = try write("a.txt", 3)
        let result = PutBack.run(report.moved, home: tmp)
        XCTAssertEqual(result.failed.map(\.1), ["Something else is at the original place"])
        XCTAssertEqual(try Data(contentsOf: file).count, 3)
    }

    func testPutBackNeedsTheSameFolderAndTheSameItem() async throws {
        let moved = try write("docs/a.txt", 10), changed = try write("b.txt", 10), emptied = try write("c.txt", 10)
        let report = await trashing([moved, changed, emptied])
        try FileManager.default.moveItem(at: tmp.appendingPathComponent("docs"), to: tmp.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("docs"), withIntermediateDirectories: true)
        _ = try write(".Trash/b.txt", 99)
        try FileManager.default.removeItem(at: tmp.appendingPathComponent(".Trash/c.txt"))
        let reasons = Dictionary(uniqueKeysWithValues: PutBack.run(report.moved, home: tmp).failed.map { ($0.0.title, $0.1) })
        XCTAssertEqual(reasons["a.txt"], "The original folder is missing or has changed")
        XCTAssertEqual(reasons["b.txt"], "Changed since it was moved to the Trash")
        XCTAssertEqual(reasons["c.txt"], "No longer in the Trash")
    }

    func testPutBackRefusesAFolderThatBecameALink() async throws {
        let file = try write("docs/a.txt", 10)
        let report = await trashing([file])
        let docs = tmp.appendingPathComponent("docs"), real = tmp.appendingPathComponent("real")
        try FileManager.default.moveItem(at: docs, to: real)
        try FileManager.default.createSymbolicLink(at: docs, withDestinationURL: real)
        let result = PutBack.run(report.moved, home: tmp)
        XCTAssertEqual(result.failed.map(\.1), ["The original folder is missing or has changed"])
        XCTAssertFalse(exists(real.appendingPathComponent("a.txt")))
    }

    func testHistoryForgetsWhatWasPutBack() async throws {
        let one = try write("one.log", 10), two = try write("two.log", 20)
        let report = await trashing([one, two])
        var receipt = try XCTUnwrap(Receipts.all(home: tmp).first)
        receipt.moves[0].restored = true
        let entry = History.Entry(date: Date(), items: 2, trashed: report.trashed,
                                  categories: ["systemJunk": .init(items: 2, bytes: report.trashed)])
        let moveOne = try XCTUnwrap(receipt.moves.first)
        let after = try XCTUnwrap(History.without([moveOne], from: entry, receipt: receipt))
        XCTAssertEqual(after.items, 1)
        XCTAssertEqual(after.trashed, report.trashed - moveOne.bytes)
        receipt.moves[1].restored = true
        XCTAssertNil(History.without(receipt.moves, from: entry, receipt: receipt))
    }

    func testADeletionIsListedButCannotComeBack() async throws {
        let file = try write(".Trash/old.zip", 10)
        _ = await Executor.run([ResultItem.file(file, action: .delete(file))], home: tmp, processes: { [] }, space: nil)
        let receipt = try XCTUnwrap(Receipts.all(home: tmp).first)
        XCTAssertTrue(receipt.waiting.isEmpty)
        XCTAssertEqual(receipt.deleted, [file.path])
    }
}
