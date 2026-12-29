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

    /// The menu bar panel and the Overview read on timers of their own: one can come a tick after the other.
    func testAReadingRightAfterAnotherIsNotMadeOfAHandfulOfTicks() {
        var meter = SystemMonitor.LoadMeter()
        _ = meter.read(ticks(1_000, 1_000, 8_000) + ticks(1_000, 1_000, 8_000))
        let panel = meter.read(ticks(1_060, 1_020, 8_120) + ticks(1_060, 1_020, 8_120))
        XCTAssertEqual(panel.user, 0.3, accuracy: 0.001)
        // One tick later, and it was the system's.
        let overview = meter.read(ticks(1_060, 1_021, 8_120) + ticks(1_060, 1_020, 8_120))
        XCTAssertEqual([overview.user, overview.system, overview.idle], [panel.user, panel.system, panel.idle])
    }

    /// The ticks of a reading that came too soon belong to the next one, however many readers there are: the load of a
    /// reader that keeps asking still follows the Mac.
    func testTicksOfAReadingTooSoonAreCountedInTheNextOne() {
        var meter = SystemMonitor.LoadMeter()
        _ = meter.read(ticks(0, 0, 1_000))
        for tick in 1..<50 as Range<UInt32> { XCTAssertEqual(meter.read(ticks(tick, 0, 1_000)).idle, 1) }
        let load = meter.read(ticks(50, 0, 1_050))
        XCTAssertEqual(load.user, 0.5, accuracy: 0.001)
        XCTAssertEqual(load.idle, 0.5, accuracy: 0.001)
    }

    /// The kernel refused once: the load is not zero for that, and the next one is not the average since the Mac started.
    func testAFailedReadingKeepsTheLastLoad() {
        var meter = SystemMonitor.LoadMeter()
        _ = meter.read(ticks(0, 0, 1_000))
        _ = meter.read(ticks(100, 0, 1_100))
        XCTAssertEqual(meter.read([]).user, 0.5, accuracy: 0.001)
        XCTAssertEqual(meter.read(ticks(300, 0, 1_100)).user, 1, accuracy: 0.001)
    }

    /// A Mac on for ten days, idle nearly all along: that is not how it is now.
    func testTheFirstReadingIsNotTheAverageSinceTheMacStarted() {
        var meter = SystemMonitor.LoadMeter()
        XCTAssertEqual(meter.read(ticks(9_000_000, 1_000_000, 76_000_000)).user, 0)
        XCTAssertFalse(meter.isRecent)
        XCTAssertEqual(meter.read(ticks(9_000_045, 1_000_005, 76_000_000)).user, 0.9, accuracy: 0.001)
        XCTAssertTrue(meter.isRecent)
    }

    /// The panel opened again after an hour: the last load stays until there is a new one, not the average of the hour.
    func testAReadingLongAfterTheLastOneStartsAgain() {
        var meter = SystemMonitor.LoadMeter()
        _ = meter.read(ticks(0, 0, 1_000))
        XCTAssertEqual(meter.read(ticks(100, 0, 1_100)).user, 0.5, accuracy: 0.001)
        XCTAssertEqual(meter.read(ticks(100, 0, 361_100)).user, 0.5, accuracy: 0.001)
        XCTAssertFalse(meter.isRecent)
        XCTAssertEqual(meter.read(ticks(190, 0, 361_110)).user, 0.9, accuracy: 0.001)
        XCTAssertTrue(meter.isRecent)
    }

    /// The real counters: without them there would never be a load.
    func testThisMacHasALoadWithinSeconds() {
        let end = Date().addingTimeInterval(5)
        var cpu = SystemMonitor.cpu()
        while !cpu.isRecent, Date() < end { usleep(100_000); cpu = SystemMonitor.cpu() }
        XCTAssertTrue(cpu.isRecent)
        XCTAssertEqual(cpu.user + cpu.system + cpu.idle, 1, accuracy: 0.01)
    }

    /// The real counters, read by two readers in turn. A pair can still fall on both sides of the half second, but not two
    /// pairs in a row of so few.
    func testTwoReadersOfThisMacGetTheSameLoad() {
        let same = (0..<5).filter { _ in
            usleep(20_000)
            let panel = SystemMonitor.cpu(), overview = SystemMonitor.cpu()
            return panel.user == overview.user && panel.system == overview.system
        }
        XCTAssertGreaterThanOrEqual(same.count, 4)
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
