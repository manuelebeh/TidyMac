import XCTest
@testable import TidyCore

/// A scan asks how many deadlines were missed right after it ends, to say whether it is complete.
final class DeadlineCountTests: XCTestCase {
    private final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var on = true
        var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func turnOff() { lock.lock(); on = false; lock.unlock() }
    }

    /// The answer and the count come from another thread, which a busy Mac can set aside between the two: every processor
    /// is kept busy, and it is tried many times.
    func testAMissedDeadlineIsCountedBeforeTheWaitEnds() async {
        let work = Switch()
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount * 2 { Thread.detachNewThread { while work.isOn { for _ in 0..<2_000 { _ = sin(1.0) } } } }
        defer { work.turnOff() }
        var early = 0
        for _ in 0..<1_500 {
            let before = Deadlines.missedCount
            let answer = await withDeadline(0.0005) { usleep(3_000) }
            if answer == nil, Deadlines.missedCount != before + 1 { early += 1 }
        }
        XCTAssertEqual(early, 0, "the wait ended before the deadline was counted")
    }
}
