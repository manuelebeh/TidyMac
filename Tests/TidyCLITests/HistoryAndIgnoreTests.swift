import ArgumentParser
import XCTest
@testable import TidyCLI
@testable import TidyCore

final class HistoryAndIgnoreTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "TidyCLITests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testHistoryListsTheNewestRunsAndWhatCanBePutBack() {
        let id = UUID()
        var recent = History.Entry(date: Date(timeIntervalSince1970: 200), items: 2, trashed: 10, deleted: 5)
        recent.receipt = id
        let old = History.Entry(date: Date(timeIntervalSince1970: 100), items: 0, scanned: 7, threats: 1)
        let receipt = Receipt(id: id, date: recent.date, moves: [], deleted: ["/nowhere/gone"])
        let report = HistoryReport.make([old, recent], receipts: [receipt], limit: 1, version: nil)
        XCTAssertEqual(report.total, 2)
        XCTAssertEqual(report.runs.map(\.items), [2])
        XCTAssertEqual(report.runs.first?.deletedForGood, ["/nowhere/gone"])
        XCTAssertTrue(report.text.contains("1 older not listed."))
        XCTAssertTrue(HistoryReport.make([old], receipts: [], limit: 5, version: nil).text.contains("checked 7 items, 1 suspicious"))
    }

    func testIgnoringAFileHidesItFromScans() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try IgnoreCommand.add([file.path, "task:dns"], to: defaults), [file.path, "task:dns"])
        let group = ResultGroup(id: "g", title: "", description: "", symbol: "", items: [ResultItem.file(file)])
        XCTAssertTrue(IgnoreList.apply([group], defaults: defaults)[0].items.isEmpty)

        XCTAssertEqual(IgnoreCommand.remove([file.path], from: defaults), [file.path])
        XCTAssertEqual(IgnoreList.entries(defaults: defaults).map(\.id), ["task:dns"])
    }

    func testAMistypedPathIsNotIgnored() {
        XCTAssertThrowsError(try IgnoreCommand.add(["/nowhere/typo"], to: defaults))
        XCTAssertTrue(IgnoreList.entries(defaults: defaults).isEmpty)
    }

    func testRemovingSomethingUnknownChangesNothing() throws {
        _ = try IgnoreCommand.add(["task:dns"], to: defaults)
        XCTAssertNil(IgnoreCommand.remove(["task:dns", "task:other"], from: defaults))
        XCTAssertEqual(IgnoreList.entries(defaults: defaults).map(\.id), ["task:dns"])
    }

    func testPathsAreMadeWhole() {
        XCTAssertEqual(IgnoreCommand.id("~/x"), Folder.url(NSHomeDirectory() + "/x").path)
        XCTAssertEqual(IgnoreCommand.id("x"), Folder.url("x").path)
        XCTAssertEqual(IgnoreCommand.id("login:Foo"), "login:Foo")
    }

    func testEveryShellGetsACompletionScript() throws {
        for shell in Shells.allCases {
            let command = try XCTUnwrap(TidyMacCommand.parseAsRoot(["completion", shell.rawValue]) as? CompletionCommand)
            XCTAssertEqual(command.shell, shell)
        }
        XCTAssertTrue(TidyMacCommand.completionScript(for: .zsh).hasPrefix("#compdef tidymac"))
    }

    /// An argument that says nothing about what it takes gets no suggestion at all, not even file names.
    func testPathsAreCompleted() {
        let lines = TidyMacCommand.completionScript(for: .fish).split(separator: "\n")
        for command in ["analyze", "large", "duplicates", "scan", "ignore add", "ignore remove"] {
            XCTAssertTrue(lines.contains { line in
                line.contains("\"tidymac \(command)\"") && (line.contains("directories") || line.hasSuffix("F"))
            }, command)
        }
    }
}
