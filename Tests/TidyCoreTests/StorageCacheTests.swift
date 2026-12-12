import XCTest
@testable import TidyCore

final class StorageCacheTests: XCTestCase {
    func testWithoutFullDiskAccessOnlyApplicationsAreMeasured() {
        XCTAssertEqual(StorageBreakdown.kinds(fullDiskAccess: false), [.applications])
        XCTAssertEqual(StorageBreakdown.kinds(fullDiskAccess: true), StorageBreakdown.Kind.allCases)
    }

    func testARecentMeasureIsReused() throws {
        let name = "TidyMacTests.storage.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        StorageBreakdown.keep([.init(kind: .applications, bytes: 7)], now: now, defaults)
        XCTAssertEqual(StorageBreakdown.cached([.applications], now: now.addingTimeInterval(60), defaults)?.map(\.bytes), [7])
        XCTAssertNil(StorageBreakdown.cached([.applications], now: now.addingTimeInterval(7_200), defaults))
        XCTAssertNil(StorageBreakdown.cached([.applications, .photos], now: now, defaults), "photos was never measured")
    }
}

final class StorageSessionTests: XCTestCase {
    private func defaults() throws -> (UserDefaults, () -> Void) {
        let name = "TidyMacTests.session.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        return (d, { d.removePersistentDomain(forName: name) })
    }

    /// Leaving the Overview and coming back must not size the groups again, nor lose the ones already done.
    func testAGroupStillBeingSizedIsJoinedNotStartedAgain() async throws {
        let (d, clean) = try defaults()
        defer { clean() }
        let started = Counter()
        let gate = Gate()
        let session = StorageBreakdown.Session(home: URL(fileURLWithPath: "/nonexistent"), defaults: d) { kind in
            started.add(kind)
            if kind == .documents { await gate.wait() }
            return 10
        }
        let kinds: [StorageBreakdown.Kind] = [.applications, .documents]

        // First look: applications finishes, then the user leaves while documents is still being sized.
        var first = session.stream(kinds).makeAsyncIterator()
        let early = await first.next()
        XCTAssertEqual(early?.map(\.kind), [.applications])
        first = session.stream([]).makeAsyncIterator() // drops the first stream

        // Second look: applications is given at once, documents is not started a second time.
        var second = session.stream(kinds).makeAsyncIterator()
        let again = await second.next()
        XCTAssertEqual(again?.map(\.kind), [.applications])
        await gate.open()
        let last = await second.next()
        XCTAssertEqual(Set(last?.map(\.kind) ?? []), [.applications, .documents])
        XCTAssertEqual(started.count(.applications), 1)
        XCTAssertEqual(started.count(.documents), 1)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var kinds: [StorageBreakdown.Kind] = []
    func add(_ k: StorageBreakdown.Kind) { lock.lock(); kinds.append(k); lock.unlock() }
    func count(_ k: StorageBreakdown.Kind) -> Int { lock.lock(); defer { lock.unlock() }; return kinds.filter { $0 == k }.count }
}

private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { if isOpen { return }; await withCheckedContinuation { waiters.append($0) } }
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters = [] }
}
