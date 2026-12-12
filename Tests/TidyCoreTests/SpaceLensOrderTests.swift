import XCTest
@testable import TidyCore

/// The children are sized on several threads. A list made later must never leave before one made earlier: the last
/// list out has to be the whole one. (`testAnalyzeFollowsWhatHoldsMostOfTheFolder` failed on CI when an older list,
/// without folder "a", was yielded after the final one.)
final class SpaceLensOrderTests: XCTestCase {
    func testListsLeaveInTheOrderTheyAreMadeAndTheLastOneHasEveryChild() {
        let count = 16
        for round in 0..<200 {
            let board = SpaceLens.Board(pending: count)
            // `emit` is called under the board's lock: appending needs no lock of its own.
            nonisolated(unsafe) var out: [[SpaceNode]] = []
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let url = URL(fileURLWithPath: "/tmp/order/\(i)")
                let node = SpaceNode(url: url, size: Int64(i + 1) * 10, isDirectory: false, isHidden: false, state: .measured)
                board.set(node, linked: [:], settles: true) { out.append($0) }
            }
            XCTAssertEqual(out.count, count, "round \(round)")
            XCTAssertEqual(out.last?.count, count, "round \(round): the last list is the whole one")
            XCTAssertEqual(out.map(\.count), out.map(\.count).sorted(), "round \(round): no older list after a newer one")
        }
    }
}
