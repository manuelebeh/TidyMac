import Darwin
import XCTest
@testable import TidyCore

/// What the kernel's counters mean, on a Mac that has been on for months.
final class SystemReadingsTests: XCTestCase {
    /// User, system, idle and nice, in the order of `CPU_STATE_USER` and the others.
    private func ticks(_ user: UInt32, _ system: UInt32, _ idle: UInt32, _ nice: UInt32 = 0) -> [UInt32] { [user, system, idle, nice] }

    func testLoadIsWhatHappenedSinceTheLastReading() {
        let load = SystemMonitor.load(ticks(130, 210, 1_060, 10), since: ticks(100, 200, 1_000, 10))
        XCTAssertEqual(load.user, 0.3, accuracy: 0.001)
        XCTAssertEqual(load.system, 0.1, accuracy: 0.001)
        XCTAssertEqual(load.idle, 0.6, accuracy: 0.001)
    }

    /// Each processor counts about 100 ticks a second in 32 bits: past half of them, after some 248 days, they read as
    /// negative numbers.
    func testAProcessorIdleForMonthsIsRead() {
        let before = SystemMonitor.ticks([5, 5, Int32.max, 0])
        let now = SystemMonitor.ticks([5, 5, Int32.min + 99, 0])
        XCTAssertEqual(now[2], 2_147_483_747)
        XCTAssertEqual(SystemMonitor.load(now, since: before).idle, 1, accuracy: 0.001)
    }

    /// After some 497 days a counter starts again from zero, on its own: the other processors go on.
    func testACounterThatStartsAgainDoesNotChangeTheLoad() {
        let before = ticks(100, 100, UInt32.max - 29) + ticks(100, 100, 1_000)
        let now = ticks(130, 110, 30) + ticks(130, 110, 1_060)
        let load = SystemMonitor.load(now, since: before)
        XCTAssertEqual(load.user, 0.3, accuracy: 0.001)
        XCTAssertEqual(load.system, 0.1, accuracy: 0.001)
        XCTAssertEqual(load.idle, 0.6, accuracy: 0.001)
    }

    func testNoTimeBetweenTwoReadingsIsNoLoad() {
        let load = SystemMonitor.load(ticks(1, 2, 3, 4), since: ticks(1, 2, 3, 4))
        XCTAssertEqual([load.user, load.system, load.idle], [0, 0, 0])
    }

    /// `mach/vm_statistics.h`: speculative pages are already in `free_count`.
    func testSpeculativePagesAreCountedOnce() {
        var stats = vm_statistics64()
        stats.free_count = 1_000; stats.speculative_count = 400; stats.inactive_count = 200; stats.purgeable_count = 30
        XCTAssertEqual(SystemMonitor.availablePages(stats), 1_230)
    }

    /// Each call of `mach_host_self` adds a reference to the port, and the menu bar panel reads every 2 seconds.
    func testReadingsDoNotAddReferencesToTheHostPort() {
        func references() -> mach_port_urefs_t {
            var count: mach_port_urefs_t = 0
            let port = mach_host_self()
            mach_port_get_refs(mach_task_self_, port, MACH_PORT_RIGHT_SEND, &count)
            mach_port_deallocate(mach_task_self_, port)
            return count
        }
        _ = (SystemMonitor.memory(), SystemMonitor.cpu())
        let before = references()
        for _ in 0..<200 { _ = (SystemMonitor.memory(), SystemMonitor.cpu()) }
        // Other code of the process may ask for the port meanwhile, but not hundreds of times.
        XCTAssertLessThan(references(), before + 50)
    }
}
