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

    func testReadingsInProgressLeaveTheTaskPoolToOtherTasks() async {
        // More readings than the pool has threads, each waiting for another task to run. Were they on the pool, that task
        // would have no thread, and they would all give up.
        let count = min(ProcessInfo.processInfo.activeProcessorCount + 4, 48)
        let started = Counter(), anotherTaskRan = DispatchSemaphore(value: 0)
        let readings = Task {
            await withTaskGroup(of: Bool?.self) { group in
                for _ in 0..<count {
                    group.addTask { await readInBackground { started.add(); return anotherTaskRan.wait(timeout: .now() + 20) == .success } }
                }
                return await group.reduce(into: [Bool?]()) { $0.append($1) }
            }
        }
        for _ in 0..<200 where started.value < count { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(started.value, count)
        for _ in 0..<count { anotherTaskRan.signal() }
        let answers = await readings.value
        XCTAssertEqual(answers, Array(repeating: true, count: count))
    }

    // MARK: Leaving a screen

    func testLeavingAScreenEndsTheProgramItsReadingRuns() async throws {
        let file = tmp.appendingPathComponent("pid")
        let work = Task { await readInBackground { Shell.run("/bin/sh", ["-c", "echo $$ > '\(file.path)'; exec sleep 30"]).status } }
        let found = await self.pid(in: file)
        let pid = try XCTUnwrap(found)
        work.cancel()
        let answer = await work.value
        XCTAssertNil(answer, "the status of a program that was stopped is not an answer")
        await waitUntilGone(pid)
        XCTAssertFalse(processIsRunning(pid))
    }

    func testAReadingLeftPartWayGivesNoAnswer() async {
        // As a folder walk does: it returns what it had added up when it was told to stop.
        let started = Counter()
        let work = Task {
            await readInBackground { () -> Int in
                started.add()
                let limit = Date().addingTimeInterval(20)
                while !Cancellation.isRequested, Date() < limit { usleep(10_000) }
                return 7
            }
        }
        for _ in 0..<200 where started.value == 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
        let start = Date()
        work.cancel()
        let answer = await work.value
        XCTAssertNil(answer)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "it was not told to stop")
    }

    func testAReadingIsNotStartedForAScreenAlreadyLeft() async {
        let started = Counter()
        let work = Task { () -> Int? in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            return await readInBackground { started.add(); return 1 }
        }
        work.cancel()
        let answer = await work.value
        XCTAssertNil(answer)
        XCTAssertEqual(started.value, 0)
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

    /// `Process.terminate` reaches the programs of the same group, and only asks. One that does not listen has to be found.
    func testAChildThatIgnoresTheFirstSignalIsEndedToo() async throws {
        let file = tmp.appendingPathComponent("child")
        let run = { () -> Shell.Result in Shell.run("/bin/sh", ["-c", "(trap '' TERM; exec sleep 30) & echo $! > '\(file.path)'; wait"], timeout: 2) }
        XCTAssertTrue(run().timedOut)
        let found = await pid(in: file)
        let child = try XCTUnwrap(found)
        defer { kill(child, SIGKILL) }
        await waitUntilGone(child)
        XCTAssertFalse(processIsRunning(child), "the child was left running")
    }

    /// A child that cleans up when it is asked to stop is given the time to.
    func testAChildHasTheTimeToEndByItself() async throws {
        let file = tmp.appendingPathComponent("child"), done = tmp.appendingPathComponent("done")
        let child = "trap 'sleep 0.2; echo ok > \"\(done.path)\"; exit' TERM; echo $$ > \"\(file.path)\"; while :; do sleep 0.1; done"
        let run = { () -> Shell.Result in Shell.run("/bin/sh", ["-c", "/bin/sh -c '\(child.replacingOccurrences(of: "'", with: "'\\''"))' & wait"], timeout: 5) }
        XCTAssertTrue(run().timedOut)
        let found = await pid(in: file)
        let pid = try XCTUnwrap(found)
        defer { kill(pid, SIGKILL) }
        await waitUntilGone(pid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: done.path), "it was killed before it was done")
    }

    func testEveryProgramStartedByAProgramIsFound() async throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // One child, which has two of its own.
        p.arguments = ["-c", "/bin/sh -c 'sleep 30 & sleep 30 & wait' & wait"]
        try p.run()
        defer { p.terminate() }
        for _ in 0..<100 where Cancellation.descendants(of: p.processIdentifier).count < 3 { try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(Cancellation.descendants(of: p.processIdentifier).count, 3)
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

    func testAStoppedTrashReadingKeepsWhatWasKnownBefore() throws {
        let trash = tmp.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: trash.appendingPathComponent("one"))
        let calls = Counter()
        let size = TrashSize(root: trash, measure: { _ in calls.add(); return 3 })
        XCTAssertEqual(size.read()?.size, 3)
        try Data("def".utf8).write(to: trash.appendingPathComponent("two"))
        let stopped = CancelToken(stopsReaders: true)
        stopped.cancel()
        XCTAssertEqual(Cancellation.with(stopped) { size.read() }?.size, 3, "the last good reading")
        XCTAssertEqual(size.read()?.size, 6)
        XCTAssertEqual(calls.value, 3, "leaving Overview must not have the whole Trash measured again: only the new item is")
    }

    func testAStoppedTrashReadingDoesNotMakeExpiredSizesFreshAgain() throws {
        let trash = tmp.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: trash.appendingPathComponent("one"))
        let calls = Counter(), minutes = Counter(), start = Date()
        let size = TrashSize(root: trash, maxAge: 60, measure: { _ in calls.add(); return 3 },
                             now: { start.addingTimeInterval(Double(minutes.value) * 60) })
        size.read()
        minutes.add()
        let stopped = CancelToken(stopsReaders: true)
        stopped.cancel()
        _ = Cancellation.with(stopped) { size.read() }
        size.read()
        XCTAssertEqual(calls.value, 3, "read, stopped, and measured again: the old size is not trusted for another while")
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
