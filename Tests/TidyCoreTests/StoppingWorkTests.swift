import XCTest
@testable import TidyCore

/// Work that is given up on, or cancelled, is stopped, and what it got to is not mistaken for an answer.
final class StoppingWorkTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("stopping-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func processIsRunning(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    // These wait with `Task.sleep`: blocking here would hold a thread of the task pool, which the work under test needs. A
    // Mac with few processors, or one whose other threads are busy, would then never start it.

    private func pid(in file: URL) async -> Int32? {
        for _ in 0..<200 {
            if let text = try? String(contentsOf: file, encoding: .utf8), let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    private func waitUntilGone(_ pid: Int32) async {
        for _ in 0..<100 where processIsRunning(pid) { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    // MARK: Waiting without holding a thread

    func testWaitingForProgramsDoesNotHoldTheThreadsOfTheTaskPool() async {
        // With a blocking wait, a pool of N threads runs N programs at a time: 3N three-second programs take 9 s or more.
        let count = ProcessInfo.processInfo.activeProcessorCount * 3
        let start = Date()
        await withTaskGroup(of: Int32.self) { group in
            for _ in 0..<count { group.addTask { await Shell.run("/bin/sleep", ["3"]).status } }
            for await status in group { XCTAssertEqual(status, 0) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
    }

    func testCancellingTheTaskStopsAProgramTheUserAskedFor() async {
        let start = Date()
        let work = Task { await Shell.run("/bin/sleep", ["30"], timeout: nil) }
        try? await Task.sleep(nanoseconds: 400_000_000)
        work.cancel()
        let result = await work.value
        XCTAssertEqual(result.status, Shell.cancelledStatus)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
    }

    // MARK: Giving up

    func testAProgramIsEndedWhenItsDeadlinePasses() async throws {
        let file = tmp.appendingPathComponent("pid")
        let missed = Deadlines.missedCount
        let result = await withDeadline(2) { Shell.run("/bin/sh", ["-c", "echo $$ > '\(file.path)'; exec sleep 30"]) }
        XCTAssertNil(result)
        XCTAssertEqual(Deadlines.missedCount, missed + 1)
        let found = await self.pid(in: file)
        let pid = try XCTUnwrap(found)
        await waitUntilGone(pid)
        XCTAssertFalse(processIsRunning(pid), "the program was still there after its scan gave up")
    }

    func testStoppingAScanEndsItsProgramsAndIsNotAMissedDeadline() async throws {
        let file = tmp.appendingPathComponent("pid")
        let missed = Deadlines.missedCount
        let work = Task { await withDeadline(60) { Shell.run("/bin/sh", ["-c", "echo $$ > '\(file.path)'; exec sleep 30"]) } }
        let found = await self.pid(in: file)
        let pid = try XCTUnwrap(found)
        work.cancel()
        let result = await work.value
        XCTAssertNil(result)
        XCTAssertEqual(Deadlines.missedCount, missed, "stopped, not late")
        await waitUntilGone(pid)
        XCTAssertFalse(processIsRunning(pid))
    }

    func testAWalkOverAFolderEndsWhenItsWorkIsToldToStop() throws {
        let folder = tmp.appendingPathComponent("many")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<1_500 { try Data("x".utf8).write(to: folder.appendingPathComponent("f\(i)")) }
        let whole = FileSize.allocated(folder)
        let stopped = CancelToken(stopsReaders: true)
        stopped.cancel()
        let partial = Cancellation.with(stopped) { FileSize.allocated(folder) }
        XCTAssertGreaterThan(whole, 0)
        XCTAssertLessThan(partial, whole)
        XCTAssertNil(Cancellation.with(stopped) { FileAge.isQuiet(folder, for: 1, now: Date().addingTimeInterval(86_400)) })
        // The walks of one call share the token, whichever thread they run on.
        let sizes = Cancellation.with(stopped) { FileSize.allocated(all: [folder, folder]) }
        XCTAssertTrue(sizes.allSatisfy { $0 < whole })
    }

    func testTheProgramsAProgramStartedAreEndedWithIt() async throws {
        let file = tmp.appendingPathComponent("child")
        // In a closure that is not async, this is the blocking `run`.
        let run = { () -> Shell.Result in Shell.run("/bin/sh", ["-c", "sleep 30 & echo $! > '\(file.path)'; wait"], timeout: 2) }
        let r = run()
        XCTAssertTrue(r.timedOut)
        let found = await pid(in: file)
        let child = try XCTUnwrap(found)
        await waitUntilGone(child)
        XCTAssertFalse(processIsRunning(child), "the child was left running")
    }

    // MARK: Removals

    func testStoppingARemovalDoesNotEndTheProgramsItReads() async {
        // `launchctl print` cut short would read as "not loaded": a removal's readers run to their end.
        let work = Task { await Cancellation.offload(stopsReaders: false) { Shell.run("/bin/sleep", ["1"]) } }
        try? await Task.sleep(nanoseconds: 300_000_000)
        work.cancel()
        let result = await work.value
        XCTAssertEqual(result.status, 0)
        XCTAssertFalse(result.timedOut)
    }

    func testStoppingARemovalEndsWhatTheUserAskedFor() async {
        let work = Task { await Cancellation.offload(stopsReaders: false) { Shell.run("/bin/sleep", ["30"], timeout: nil) } }
        try? await Task.sleep(nanoseconds: 300_000_000)
        work.cancel()
        let result = await work.value
        XCTAssertEqual(result.status, Shell.cancelledStatus)
    }

    // MARK: What is kept

    func testATrashSizeReadingThatWasStoppedIsNotKept() throws {
        let trash = tmp.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: trash.appendingPathComponent("one"))
        let calls = Counter()
        let size = TrashSize(root: trash, measure: { _ in calls.add(); return 3 })
        let stopped = CancelToken(stopsReaders: true)
        stopped.cancel()
        XCTAssertNil(Cancellation.with(stopped) { size.read() })
        XCTAssertNil(size.latest)
        XCTAssertEqual(size.read()?.size, 3)
        size.read()
        XCTAssertEqual(calls.value, 2, "measured again after the stopped one, then kept")
    }

    func testAFolderSizeThatRanOutOfTimeIsNotKept() async throws {
        let suite = "TidyMacTests.stopping.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let attempts = Counter()
        let session = StorageBreakdown.Session(home: URL(fileURLWithPath: "/nonexistent"), defaults: defaults) { _ in
            attempts.add()
            return nil
        }
        for await parts in session.stream([.applications]) { XCTAssertEqual(parts.map(\.bytes), [0]) }
        XCTAssertNil(defaults.data(forKey: StorageBreakdown.cacheKey), "not kept for the next hour")
        for await _ in session.stream([.applications]) {}
        XCTAssertEqual(attempts.value, 2, "asked again at the next look")
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func add() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
