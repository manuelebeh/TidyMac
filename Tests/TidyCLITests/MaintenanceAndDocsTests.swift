import XCTest
import TidyCore
@testable import TidyCLI

final class MaintenanceAndDocsTests: XCTestCase {
    func testTheListSaysWhenATaskLastRanAndWhichNeedThePassword() throws {
        let task = try XCTUnwrap(PerformanceEngine.tasks.first { $0.id == "reindexSpotlight" })
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let listing = MaintenanceCommand.Listing.make([task], lastRun: [task.id: when], version: nil)
        XCTAssertEqual(listing.tasks.first?.lastRun, "2023-11-14T22:13:20Z")
        XCTAssertTrue(listing.text.contains("administrator password"))
        XCTAssertTrue(listing.text.contains("Nothing was run."))
        XCTAssertNil(MaintenanceCommand.Listing.make([task], lastRun: [:], version: nil).tasks.first?.lastRun)
        XCTAssertTrue(MaintenanceCommand.Listing.make([], lastRun: [:], version: nil).text.contains("No maintenance task"))
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// The text agents are given must name only commands and options that exist, and keep the rules that matter.
    func testAgentDocsNameOnlyWhatTheToolHas() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized
        let docs = try ["llms.txt", "docs/agents/SKILL.md"].map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
        let commands = Set(TidyMacCommand.configuration.subcommands.map { $0.configuration.commandName ?? "" })
        for text in docs {
            let named = Self.captures(#"(?:`|^)tidymac ([a-z-]+)"#, in: text)
            for name in named { XCTAssertTrue(commands.contains(name), "tidymac \(name) is not a command") }
            XCTAssertTrue(text.contains("--dry-run"), "preview first")
            XCTAssertTrue(text.contains("--yes"))
            XCTAssertTrue(text.contains("sudo"))
        }
        let options = Set(Self.captures(#"(--[a-z-]+)"#, in: CleanCommand.configuration.discussion ?? ""))
        for flag in ["--include-review", "--permanent", "--item", "--dry-run", "--yes"] { XCTAssertTrue(options.contains(flag), flag) }
        XCTAssertFalse(docs.contains { $0.localizedCaseInsensitiveContains("claude") }, "docs name no assistant")
    }

    func testWhatRunSaysAndReturns() throws {
        let task = try XCTUnwrap(PerformanceEngine.tasks.first { $0.id == "flushDNSCache" })
        let done = ResultItem(title: "x", action: .open(URL(fileURLWithPath: "/")))
        var report = ActionReport()
        report.succeeded = [done]
        XCTAssertEqual(MaintenanceCommand.outcome(report, task: task).code, 0)
        XCTAssertTrue(MaintenanceCommand.outcome(report, task: task).text.hasSuffix("done."))
        var cancelled = ActionReport()
        cancelled.failed = [(done, Executor.authorizationCancelled)]
        XCTAssertEqual(MaintenanceCommand.outcome(cancelled, task: task).code, 130, "closing the password window is a stop, not a failure")
        var failed = ActionReport()
        failed.failed = [(done, "Exit 1")]
        XCTAssertEqual(MaintenanceCommand.outcome(failed, task: task).code, 1)
        var interrupted = ActionReport()
        interrupted.notStarted = [done]
        XCTAssertEqual(MaintenanceCommand.outcome(interrupted, task: task).code, 130)
    }

    func testATaskIsOnlyOfferedWhereTheMacHasItsTool() {
        for task in PerformanceEngine.availableTasks() {
            XCTAssertEqual(PerformanceEngine.item(forTask: task.id)?.id, "task:\(task.id)")
            XCTAssertTrue(PerformanceEngine.item(forTask: task.id).map { Executor.needsRoot($0.action) } ?? false, "every task needs root")
        }
        XCTAssertNil(PerformanceEngine.item(forTask: "noSuchTask"))
    }
}
