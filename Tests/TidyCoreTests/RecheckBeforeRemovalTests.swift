import XCTest
@testable import TidyCore

/// Moves what would go to the Trash aside, so tests leave the real one alone.
private final class AsideFileManager: FileManager {
    var trashed: [String] = []
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        trashed.append(url.lastPathComponent)
        try removeItem(at: url)
    }
}

extension TidyCoreTests {
    // MARK: What was scanned is what goes

    private func removing(_ items: [ResultItem], _ fm: AsideFileManager = AsideFileManager()) async -> (ActionReport, [String]) {
        let r = await Executor.run(items, fm: fm, home: tmp, processes: { [] }, space: nil)
        return (r, fm.trashed)
    }

    private func item(_ url: URL, category: String? = nil, action: ItemAction? = nil) -> ResultItem {
        var item = ResultItem.file(url, action: action)
        item.category = category
        return item
    }

    /// Writes another file at the same path, the way an app saves a document or its preferences.
    private func replace(_ url: URL) throws {
        try Data("other".utf8).write(to: url, options: .atomic)
    }

    func testAFileReplacedSinceTheScanStays() async throws {
        let found = item(try write("report.pdf", 10))
        try replace(try XCTUnwrap(found.url))
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertEqual(trashed, [])
    }

    func testAFileWrittenToSinceTheScanStays() async throws {
        let file = try write("notes.txt", 10)
        let found = item(file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more".utf8))
        try handle.close()
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertEqual(trashed, [])
    }

    func testAFolderStillGoesAfterSomethingWasWrittenInIt() async throws {
        _ = try write("cache/a", 10)
        let found = item(tmp.appendingPathComponent("cache"))
        _ = try write("cache/b", 10)
        let (r, trashed) = await removing([found])
        XCTAssertTrue(r.failed.isEmpty)
        XCTAssertEqual(trashed, ["cache"])
    }

    func testAnotherFolderUnderTheSameNameStays() async throws {
        _ = try write("build/a", 10)
        let folder = tmp.appendingPathComponent("build")
        let found = item(folder)
        try FileManager.default.moveItem(at: folder, to: tmp.appendingPathComponent("old"))
        _ = try write("build/mine.txt", 10)
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertEqual(trashed, [])
    }

    func testFilesTheirAppRewritesStillGo() async throws {
        let history = try write("History", 10), prefs = try write("com.acme.plist", 10), log = try write("acme.log", 10)
        let cache = try write("com.acme.usercache", 10)
        let found = [item(history, category: "privacy"), item(prefs, category: "leftovers"), item(log, category: "user-logs"),
                     item(cache, category: "user-cache")]
        for url in [history, prefs, log, cache] { try replace(url) }
        let (r, trashed) = await removing(found)
        XCTAssertTrue(r.failed.isEmpty)
        XCTAssertEqual(trashed, ["History", "com.acme.plist", "acme.log", "com.acme.usercache"])
    }

    func testAFolderInPlaceOfARewrittenFileStays() async throws {
        let history = try write("History", 10)
        let found = item(history, category: "privacy")
        try FileManager.default.removeItem(at: history)
        _ = try write("History/mine.txt", 10)
        let (r, _) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
    }

    func testAFolderTurnedIntoALinkIsRefused() async throws {
        let file = try write("project/build/app.o", 10)
        let found = item(file)
        // The same file is still reached by the same path, now through a link.
        let project = tmp.appendingPathComponent("project"), moved = tmp.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: project, to: moved)
        try FileManager.default.createSymbolicLink(at: project, withDestinationURL: moved)
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["A folder on the way is a link"])
        XCTAssertEqual(trashed, [])
    }

    func testGroupedFilesAreEachCompared() async throws {
        let one = try write("one.sfl4", 10), two = try write("two.sfl4", 10)
        let found = item(tmp, action: .trashFiles([one, two]))
        try replace(two)
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertEqual(trashed, ["one.sfl4"], "one refused file does not keep the others")
    }

    func testNothingIsDeletedForGoodUnlessItIsWhatWasScanned() async throws {
        let late = tmp.appendingPathComponent(".Trash/late.zip")
        let found = item(late, action: .delete(late))
        _ = try write(".Trash/late.zip", 10)
        let (r, _) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: late.path))
    }

    func testRenamingAnItemKeepsWhatWasScanned() throws {
        let found = item(try write("a", 10), category: "privacy")
        let renamed = found.with(title: "b")
        XCTAssertEqual(renamed.identities, found.identities)
        XCTAssertEqual(renamed.category, "privacy")
        XCTAssertEqual(found.unticked().identities, found.identities)
    }

    func testAMailCopySavedOverSinceTheScanStays() async throws {
        let born = Date().addingTimeInterval(-60 * 86_400)
        let file = try write("Mail Downloads/A/report.pdf", 10)
        let folder = file.deletingLastPathComponent()
        for url in [file, folder] {
            try FileManager.default.setAttributes([.creationDate: born], ofItemAtPath: url.path)
            try FileManager.default.setAttributes([.modificationDate: born], ofItemAtPath: url.path)
        }
        let found = item(folder, category: "mail")
        // The folder is the same object; only the file in it has changed.
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        let (r, trashed) = await removing([found])
        XCTAssertEqual(r.failed.map(\.1), ["Changed since the scan"])
        XCTAssertEqual(trashed, [])

        var marked = ResultItem.file(folder, badge: "Modified")
        marked.category = "mail"
        let (again, gone) = await removing([marked])
        XCTAssertTrue(again.failed.isEmpty)
        XCTAssertEqual(gone, ["A"])
    }
}
