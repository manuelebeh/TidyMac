import XCTest
@testable import TidyCore

/// When the processor is read, for the screens that show its load.
@MainActor
final class ProcessorLoadTests: XCTestCase {
    /// Answers what it is given, in order, and counts how often it was asked.
    private final class Counters {
        var answers: [SystemMonitor.CPU], readings = 0
        init(_ answers: [SystemMonitor.CPU]) { self.answers = answers }
        func read() -> SystemMonitor.CPU { readings += 1; return answers.count > 1 ? answers.removeFirst() : answers[0] }
    }

    private func cpu(_ user: Double, isRecent: Bool = true) -> SystemMonitor.CPU { .init(user: user, system: 0, idle: 1 - user, uptime: 60, isRecent: isRecent) }

    func testTheFirstTimeInAWhileASecondReadingComesByItself() async throws {
        let counters = Counters([cpu(0.1, isRecent: false), cpu(0.9)])
        let load = ProcessorLoad(pause: .milliseconds(20), read: counters.read)
        load.refresh()
        XCTAssertFalse(load.cpu.isRecent)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(load.cpu.user, 0.9)
        XCTAssertTrue(load.cpu.isRecent)
        XCTAssertEqual(counters.readings, 2)
    }

    /// Two screens that open together, on a Mac whose counters cannot be read: one second reading, and none after it.
    func testNothingIsReadWhenNoScreenAsks() async throws {
        let counters = Counters([cpu(0, isRecent: false)])
        let load = ProcessorLoad(pause: .milliseconds(20), read: counters.read)
        load.refresh(); load.refresh()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(counters.readings, 3)
    }

    func testARecentLoadNeedsNoSecondReading() async throws {
        let counters = Counters([cpu(0.4)])
        let load = ProcessorLoad(pause: .milliseconds(20), read: counters.read)
        load.refresh()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(counters.readings, 1)
    }
}
