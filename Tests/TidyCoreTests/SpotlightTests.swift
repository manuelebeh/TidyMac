import XCTest
@testable import TidyCore

final class SpotlightTests: XCTestCase {
    func testOnlyAMissingOrUnknownIndexIsBroken() {
        func broken(_ output: String, _ status: Int32 = 0) -> Bool { PerformanceEngine.spotlightIsBroken(status, output) }
        XCTAssertTrue(broken("/:\n\tNo index."))
        XCTAssertTrue(broken("/:\n\tError: unknown indexing state."))
        XCTAssertTrue(broken("/:\n\tError: unexpected indexing state (3)"))
        XCTAssertFalse(broken("/:\n\tIndexing enabled. "))
        XCTAssertFalse(broken("/:\n\tIndexing disabled."))
        XCTAssertFalse(broken("/:\n\tIndexing and searching disabled."))
        XCTAssertFalse(broken("/:\n\tIndex is read-only."))
        XCTAssertFalse(broken("/:\n\tError: Index is already changing state.  Please try again in a moment."))
        XCTAssertFalse(broken("No index.", 1), "a command that failed says nothing")
        XCTAssertFalse(broken(""))
    }

    func testTheReindexTaskIsOfferedOnlyWhenTheIndexIsBroken() {
        let items = PerformanceEngine.taskItems(lastRun: [:])
        guard items.contains(where: { $0.id == "task:reindexSpotlight" }) else { return }
        XCTAssertFalse(PerformanceEngine.offered(items, spotlightIsBroken: { false }).contains { $0.id == "task:reindexSpotlight" })
        XCTAssertEqual(PerformanceEngine.offered(items, spotlightIsBroken: { true }).map(\.id), items.map(\.id))
        // Nothing is asked of mdutil when the task is not there to offer.
        let without = items.filter { $0.id != "task:reindexSpotlight" }
        XCTAssertEqual(PerformanceEngine.offered(without, spotlightIsBroken: { XCTFail("asked"); return true }).count, without.count)
        // The command line still has the task, for whoever asks for it.
        XCTAssertNotNil(PerformanceEngine.item(forTask: "reindexSpotlight"))
    }
}
