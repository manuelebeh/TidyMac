import XCTest
@testable import TidyCore

/// A Trash inside the test folder that cancels the run once it has taken its first item.
/// Ctrl-C: the task that runs the removal is cancelled from outside, while the removal is under way on another thread.
private final class CancellingTrash: FileManager {
    var trash: URL!
    private let lock = NSLock()
    private var task: Task<ActionReport, Never>?

    func cancelling(_ task: Task<ActionReport, Never>) { lock.lock(); self.task = task; lock.unlock() }

    private func cancelTask() {
        while true {
            lock.lock(); let task = self.task; lock.unlock()
            if let task { task.cancel(); return }
            usleep(1_000)
        }
    }

    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        try createDirectory(at: trash, withIntermediateDirectories: true)
        let to = trash.appendingPathComponent(url.lastPathComponent)
        try moveItem(at: url, to: to)
        resultingItemURL?.pointee = to as NSURL
        cancelTask()
    }
}

/// What `tidymac clean` leans on: one run at a time, no password prompt, Ctrl-C between two items, and one History.
extension TidyCoreTests {
    // MARK: One run at a time

    func testOnlyOneRunHoldsTheLock() async throws {
        XCTAssertFalse(RunLock.isHeld(home: tmp))
        let acquired = await RunLock.acquire(home: tmp)
        let first = try XCTUnwrap(acquired)
        XCTAssertTrue(RunLock.isHeld(home: tmp))

        let home = tmp!
        let waiting = Task { await RunLock.acquire(home: home) }
        try await Task.sleep(nanoseconds: 400_000_000)
        waiting.cancel()
        let none = await waiting.value
        XCTAssertNil(none, "a run that is stopped while it waits never starts")

        let next = Task { await RunLock.acquire(home: home) }
        try await Task.sleep(nanoseconds: 300_000_000)
        first.release()
        let granted = await next.value
        let second = try XCTUnwrap(granted, "it gets its turn once the first is done")
        XCTAssertTrue(RunLock.isHeld(home: tmp))
        second.release()
        XCTAssertFalse(RunLock.isHeld(home: tmp))
    }

    func testTheLockIsGivenBackWhenItsHolderGoesAway() async throws {
        var holder: RunLock.Hold? = await RunLock.acquire(home: tmp)
        XCTAssertNotNil(holder)
        XCTAssertTrue(RunLock.isHeld(home: tmp))
        holder = nil
        XCTAssertFalse(RunLock.isHeld(home: tmp))
    }

    // MARK: No password

    func testAdministratorRefusedRunsNothingAndSaysWhy() async throws {
        let task = ResultItem(title: "Flush", action: .run(Command("/usr/bin/true"), admin: true))
        let report = await Executor.run([task], home: tmp, processes: { [] }, admin: Executor.refuseAdministrator, space: nil)
        XCTAssertTrue(report.succeeded.isEmpty)
        XCTAssertEqual(report.failed.map(\.1), ["Needs the administrator password. Use the app."])
    }

    // MARK: Ctrl-C

    func testARunCancelledBeforeItStartsTouchesNothing() async throws {
        let file = try write("a.bin", 10)
        let home = tmp!
        let work = Task {
            while !Task.isCancelled { await Task.yield() }
            return await Executor.run([ResultItem.file(file)], home: home, processes: { [] }, space: nil)
        }
        work.cancel()
        let report = await work.value
        XCTAssertEqual(report.notStarted.map(\.title), ["a.bin"])
        XCTAssertTrue(report.succeeded.isEmpty && report.failed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(Receipts.all(home: tmp).isEmpty)
    }

    func testCancellingStopsBetweenTwoItemsAndStillWritesTheReceipt() async throws {
        let first = try write("one.bin", 10), second = try write("two.bin", 10)
        let fm = CancellingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let home = tmp!
        // The run has the removals to itself; the test only hands it the task to cancel, behind a lock.
        let files = Cancellation.Unchecked(fm)
        let work = Task {
            await Executor.run([ResultItem.file(first), ResultItem.file(second)], fm: files.value, home: home, processes: { [] }, space: nil)
        }
        fm.cancelling(work)
        let report = await work.value
        XCTAssertEqual(report.succeeded.map(\.title), ["one.bin"])
        XCTAssertEqual(report.notStarted.map(\.title), ["two.bin"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path), "the second was never touched")
        let receipt = try XCTUnwrap(Receipts.all(home: tmp).first, "what was done can still be put back")
        XCTAssertEqual(receipt.moves.map(\.title), ["one.bin"])
    }

    // MARK: History

    func testARunFromTheCommandLineIsRecordedAsSuchInTheDomainSet() async throws {
        let suite = "TidyMacTests.\(UUID().uuidString)"
        let domain = try XCTUnwrap(UserDefaults(suiteName: suite))
        let before = History.defaults
        History.defaults = domain
        defer { History.defaults = before; domain.removePersistentDomain(forName: suite) }

        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let file = try write("cache.bin", 10)
        _ = await Executor.run([ResultItem.file(file)], fm: fm, home: tmp, processes: { [] }, space: nil, source: "cli")
        _ = await Executor.run([ResultItem.file(try write("other.bin", 10))], fm: fm, home: tmp, processes: { [] }, space: nil)

        let entries = History.entries
        XCTAssertEqual(entries.map(\.source), ["cli", nil], "the app's own runs say nothing")
        XCTAssertNotNil(domain.data(forKey: History.key), "kept where the app reads it")
        let again = try JSONDecoder().decode([History.Entry].self, from: JSONEncoder().encode(entries))
        XCTAssertEqual(again.map(\.source), ["cli", nil])
    }

    /// What was decoded is kept between two readings, and the command line tool writes to the same list from another process.
    func testTheHistoryReadIsAlwaysTheOneSaved() throws {
        let suites = (0..<2).map { _ in "TidyMacTests.\(UUID().uuidString)" }
        let domains = try suites.map { try XCTUnwrap(UserDefaults(suiteName: $0)) }
        let before = History.defaults
        defer { History.defaults = before; for (suite, domain) in zip(suites, domains) { domain.removePersistentDomain(forName: suite) } }

        History.defaults = domains[0]
        History.recordMalwareScan(scanned: 1, threats: 0)
        XCTAssertEqual(History.entries.map(\.scanned), [1])
        XCTAssertEqual(History.entries.map(\.scanned), [1])
        // Written by someone else, past `History`.
        let other = [History.Entry(date: Date(), items: 0, scanned: 7), History.Entry(date: Date(), items: 0, scanned: 8)]
        domains[0].set(try JSONEncoder().encode(other), forKey: History.key)
        XCTAssertEqual(History.entries.map(\.scanned), [7, 8])
        History.defaults = domains[1]
        XCTAssertTrue(History.entries.isEmpty)
        History.defaults = domains[0]
        domains[0].removeObject(forKey: History.key)
        XCTAssertTrue(History.entries.isEmpty)
    }

    func testAnUninstallFromTheCommandLineIsRecordedAsSuchAndNeverAsksForAPassword() async throws {
        let suite = "TidyMacTests.\(UUID().uuidString)"
        let domain = try XCTUnwrap(UserDefaults(suiteName: suite))
        let before = History.defaults
        History.defaults = domain
        defer { History.defaults = before; domain.removePersistentDomain(forName: suite) }

        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let app = try write("Applications/Fixture.app/Contents/x", 10).deletingLastPathComponent().deletingLastPathComponent()
        let data = try write("Library/Caches/com.example.fixture/blob", 10).deletingLastPathComponent()
        let result = await Executor.run([ResultItem.file(data)], after: ResultItem.file(app), fm: fm, home: tmp,
                                        processes: { [] }, admin: Executor.refuseAdministrator, space: nil, source: "cli")
        XCTAssertTrue(result.parentRemoved)
        XCTAssertEqual(History.entries.map(\.source), ["cli"])
        XCTAssertEqual(Receipts.all(home: tmp).first?.moves.count, 2)

        let root = ResultItem(title: "Root", url: URL(fileURLWithPath: "/Applications/Root.app"), action: .adminDelete(URL(fileURLWithPath: "/Applications/Root.app")))
        let refused = await Executor.run([], after: root, home: tmp, processes: { [] }, admin: Executor.refuseAdministrator, space: nil)
        XCTAssertFalse(refused.parentRemoved)
    }

    func testAnEntrySavedBeforeSourcesExistedStillReads() throws {
        let old = Data(#"[{"date":0,"items":2,"trashed":10,"deleted":0,"unsplit":0,"freed":10}]"#.utf8)
        XCTAssertNil(try JSONDecoder().decode([History.Entry].self, from: old).first?.source)
    }
}
