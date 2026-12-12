import XCTest
@testable import TidyCore

final class HistoryDemoTests: XCTestCase {
    func testTheDemoHistoryHasEveryCardFilledAndNothingOfAnyone() {
        let now = Date()
        let entries = HistoryDemo.entries(now: now)
        let summary = ActivitySummary(entries, now: now)
        XCTAssertGreaterThan(summary.removed, 0)
        XCTAssertGreaterThan(summary.removedThisMonth + summary.removed, 0)
        XCTAssertGreaterThan(summary.minutesSaved, 0)
        XCTAssertGreaterThan(summary.malwareScans, 0)
        XCTAssertEqual(summary.threatsFound, 0)
        XCTAssertTrue(entries.allSatisfy { $0.date <= now }, "nothing is dated in the future")
        XCTAssertEqual(entries.map(\.date), entries.map(\.date).sorted(), "oldest first, as the real list is")
        XCTAssertGreaterThanOrEqual(entries.count, 6)
    }

    func testDemoReceiptsOfferNothingToPutBackAndNameNoRealPath() {
        let receipts = HistoryDemo.receipts()
        XCTAssertFalse(receipts.isEmpty)
        for receipt in receipts {
            XCTAssertTrue(receipt.waiting.isEmpty)
            XCTAssertTrue(receipt.deleted.allSatisfy { $0.hasPrefix("/Users/demo/") || $0.hasPrefix("/Applications/Sample ") })
        }
    }

    func testBuildingTheDemoLeavesTheRealHistoryAlone() {
        let before = History.entries.count
        _ = HistoryDemo.entries()
        _ = HistoryDemo.receipts()
        XCTAssertEqual(History.entries.count, before)
    }
}
