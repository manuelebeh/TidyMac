import ArgumentParser
import XCTest
import TidyCore
@testable import TidyCLI

/// What `clean` takes, and why it leaves the rest: the rules that keep a script from removing too much.
final class CleanPlanTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func item(_ id: String, _ action: ItemAction, selected: Bool = true, safe: Bool = true, size: Int64 = 1000) -> ResultItem {
        ResultItem(id: id, title: id, size: size, url: action.paths.first, action: action, selectedByDefault: selected, costsNothing: safe)
    }

    private func group(_ items: ResultItem...) -> [ResultGroup] {
        [ResultGroup(id: "user-cache", title: "Cache", description: "", symbol: "trash", items: items)]
    }

    private func plan(_ groups: [ResultGroup], review: Bool = false, permanent: Bool = false, only: Set<String>? = nil,
                      open: [AppTerminator.App] = []) throws -> [String: CleanPlan.Reason?] {
        let made = try CleanPlan.make(groups, includeReview: review, permanent: permanent, only: only, open: open)
        return Dictionary(uniqueKeysWithValues: made.entries.map { ($0.item.id, $0.skipped) })
    }

    private var somewhere: URL { folder.appendingPathComponent("cache") }

    func testASafeTickedItemIsTaken() throws {
        let result = try plan(group(item("a", .trash(somewhere))))
        XCTAssertEqual(result.count, 1)
        XCTAssertNil(try XCTUnwrap(result["a"]))
    }

    func testCheckFirstNeedsIncludeReview() throws {
        let groups = group(item("a", .trash(somewhere), safe: false))
        XCTAssertEqual(try plan(groups)["a"], .needsReview)
        XCTAssertNil(try XCTUnwrap(try plan(groups, review: true)["a"]))
    }

    func testAnItemTheAppDoesNotTickStaysUnlessNamed() throws {
        let groups = group(item("a", .trash(somewhere), selected: false), item("b", .trash(somewhere)))
        XCTAssertEqual(try plan(groups)["a"], .notPreselected)
        // Naming one leaves the others out of the plan altogether.
        let named = try plan(groups, only: ["a"])
        XCTAssertEqual(named.count, 1)
        XCTAssertNil(try XCTUnwrap(named["a"]))
    }

    func testNamingDoesNotWaiveTheOtherRules() throws {
        let groups = group(item("a", .trash(somewhere), selected: false, safe: false))
        XCTAssertEqual(try plan(groups, only: ["a"])["a"], .needsReview)
    }

    func testWhatIsDeletedForGoodNeedsPermanent() throws {
        let file = folder.appendingPathComponent("gone")
        try Data([1]).write(to: file)
        let groups = group(item("a", .delete(file), safe: false))
        XCTAssertEqual(try plan(groups, review: true)["a"], .needsPermanent)
        XCTAssertEqual(try plan(groups, permanent: true)["a"], .needsReview)
        XCTAssertNil(try XCTUnwrap(try plan(groups, review: true, permanent: true)["a"]))
    }

    func testAToolThatTrimsItsCacheTakesNamingItAndEveryOption() throws {
        let prune = item("prune", .prune(Command("/usr/bin/true"), tool: "pnpm", root: folder), selected: false, safe: false)
        let groups = group(prune)
        XCTAssertEqual(try plan(groups, review: true, permanent: true)["prune"], .notPreselected)
        XCTAssertEqual(try plan(groups, permanent: true, only: ["prune"])["prune"], .needsReview)
        XCTAssertEqual(try plan(groups, review: true, only: ["prune"])["prune"], .needsPermanent)
        XCTAssertNil(try XCTUnwrap(try plan(groups, review: true, permanent: true, only: ["prune"])["prune"]))
    }

    func testNothingThatNeedsThePasswordIsEverTaken() throws {
        let groups = group(
            item("root", .adminDelete(somewhere), safe: false),
            item("task", .run(Command("/usr/bin/true"), admin: true), selected: true, safe: false),
            item("agent", .removeLaunchItem(somewhere, admin: true), safe: false),
            // Root alone can delete this one from a Trash.
            item("rootTrash", .delete(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")), safe: false))
        let result = try plan(groups, review: true, permanent: true, only: ["root", "task", "agent", "rootTrash"])
        for id in ["root", "task", "agent", "rootTrash"] { XCTAssertEqual(result[id], .administrator, id) }
    }

    func testWhatOnlyTheAppDoesStays() throws {
        let groups = group(item("snapshot", .deleteSnapshot(uuid: "x", name: "y"), safe: false))
        XCTAssertEqual(try plan(groups, review: true, permanent: true, only: ["snapshot"])["snapshot"], .appOnly)
    }

    func testItemsThatOnlyOpenSomethingAreNotCleaning() throws {
        let groups = group(item("open", .open(somewhere)), item("a", .trash(somewhere)))
        XCTAssertEqual(Set(try plan(groups).keys), ["a"])
    }

    func testAnIdNoItemHasIsAnErrorNotAnEmptyClean() {
        XCTAssertThrowsError(try plan(group(item("a", .trash(somewhere))), only: ["typo"])) {
            XCTAssertTrue($0 is ValidationError)
        }
    }

    func testAnOpenAppKeepsItsFiles() throws {
        let cache = URL(fileURLWithPath: "/Users/someone/Library/Caches/com.example.chat")
        let chat = AppTerminator.App(pid: 1, name: "Chat", bundleID: "com.example.chat",
                                     bundleURL: URL(fileURLWithPath: "/Applications/Chat.app"))
        let groups = group(item("a", .trash(cache)))
        XCTAssertEqual(try plan(groups, open: [chat])["a"], .appOpen)
        XCTAssertNil(try XCTUnwrap(try plan(groups)["a"]))
    }

    func testTotalsCountWhatIsTaken() throws {
        let made = try CleanPlan.make(group(item("a", .trash(somewhere), size: 300), item("b", .trash(somewhere), safe: false, size: 50)),
                                      includeReview: false, permanent: false)
        XCTAssertEqual(made.takenBytes, 300)
        XCTAssertEqual(made.taken.map(\.id), ["a"])
        XCTAssertEqual(made.left.map(\.item.id), ["b"])
    }

    // MARK: Exit codes and JSON

    private func failing(_ id: String) -> ResultItem { item(id, .trash(somewhere)) }

    func testExitCodes() {
        var report = ActionReport()
        report.succeeded = [failing("a")]
        XCTAssertEqual(CleanReport.exitCode(report, fullDiskAccess: true), 0)
        XCTAssertEqual(CleanReport.exitCode(ActionReport(), fullDiskAccess: true), 0, "nothing selected")

        report.failed = [(failing("b"), "Changed since the scan")]
        XCTAssertEqual(CleanReport.exitCode(report, fullDiskAccess: true), 1)

        // Everything that failed was blocked by macOS, and the terminal lacks access: that is a permission to give.
        var blocked = ActionReport()
        blocked.failed = [(failing("b"), "macOS")]
        blocked.needsAccess = [failing("b")]
        XCTAssertEqual(CleanReport.exitCode(blocked, fullDiskAccess: false), 3)
        XCTAssertEqual(CleanReport.exitCode(blocked, fullDiskAccess: true), 1)

        // Nothing done because of a failure is never 0, and a tool that was busy did not do its part.
        var busy = ActionReport()
        busy.busy = [(failing("c"), "pnpm is running")]
        XCTAssertEqual(CleanReport.exitCode(busy, fullDiskAccess: true), 1)

        var stopped = report
        stopped.notStarted = [failing("d")]
        XCTAssertEqual(CleanReport.exitCode(stopped, fullDiskAccess: true), 130)
    }

    func testJSONKeepsTheFiguresApartAndNullsWhatIsUnknown() throws {
        let made = try CleanPlan.make(group(item("a", .trash(somewhere)), item("b", .trash(somewhere), safe: false)),
                                      includeReview: false, permanent: false)
        var done = ActionReport()
        done.succeeded = [made.taken[0]]
        let report = CleanReport(plan: made, categories: ["user-cache"], dryRun: false, outcome: CleanReport.outcome(done),
                                 fullDiskAccess: true, duration: 1, version: nil)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try Output.json(report).utf8)) as? [String: Any])
        XCTAssertEqual(object["schema_version"] as? Int, 1)
        XCTAssertEqual(object["command"] as? String, "clean")
        let result = try XCTUnwrap(object["result"] as? [String: Any])
        XCTAssertTrue(result["reclaimed_bytes"] is NSNull, "not measured: unknown, not zero")
        XCTAssertEqual(result["moved_to_trash_bytes"] as? Int, 1000)
        XCTAssertEqual(result["removed_bytes"] as? Int, 0, "nothing was deleted for good")
        XCTAssertEqual((result["done"] as? [[String: Any]])?.count, 1)
        let items = try XCTUnwrap(object["items"] as? [[String: Any]])
        XCTAssertEqual(items.map { $0["skipped"] as? String }, [nil, "needs_include_review"].map { $0 })
        XCTAssertEqual(items.map { $0["selected"] as? Bool }, [true, false])

        let dry = CleanReport(plan: made, categories: [], dryRun: true, outcome: nil, fullDiskAccess: true, duration: 1, version: nil)
        let dryObject = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try Output.json(dry).utf8)) as? [String: Any])
        XCTAssertTrue(dryObject["result"] is NSNull)
        XCTAssertEqual(dryObject["dry_run"] as? Bool, true)
    }
}
