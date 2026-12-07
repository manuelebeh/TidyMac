import XCTest
@testable import TidyCore

final class TrashSizeTests: XCTestCase {
    private var root: URL!
    private let measured = Recorder()
    private let clock = Clock()

    /// Names of the items that were walked, in order.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        func add(_ name: String) { lock.lock(); names.append(name); lock.unlock() }
        func take() -> [String] { lock.lock(); defer { names = []; lock.unlock() }; return names.sorted() }
    }

    private final class Clock: @unchecked Sendable { var date = Date(timeIntervalSince1970: 1_000_000) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("trashsize-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try FileManager.default.removeItem(at: root)
    }

    /// Sizes are the byte counts, so the sums do not depend on the file system's block size.
    private func trash() -> TrashSize {
        let measured = measured, clock = clock
        return TrashSize(root: root, maxAge: 900, measure: { url in
            measured.add(url.lastPathComponent)
            return Int64((try? Data(contentsOf: url))?.count ?? 0)
        }, now: { clock.date })
    }

    private func write(_ name: String, bytes: Int) throws {
        try Data(count: bytes).write(to: root.appendingPathComponent(name))
    }

    func testFirstReadingMeasuresEverythingAndCountsApps() throws {
        try write("a.txt", bytes: 10)
        try write(".hidden", bytes: 5)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Old.app"), withIntermediateDirectories: true)
        let t = trash()
        XCTAssertNil(t.latest)
        XCTAssertEqual(t.read(), .init(size: 15, apps: 1))
        XCTAssertEqual(t.latest, .init(size: 15, apps: 1))
        XCTAssertEqual(measured.take(), [".hidden", "Old.app", "a.txt"])
    }

    func testOnlyWhatChangedIsMeasuredAgain() throws {
        try write("a", bytes: 10)
        let t = trash()
        t.read()
        _ = measured.take()

        XCTAssertEqual(t.read()?.size, 10)
        XCTAssertEqual(measured.take(), [])

        try write("b", bytes: 20)
        XCTAssertEqual(t.read()?.size, 30)
        XCTAssertEqual(measured.take(), ["b"])

        try FileManager.default.removeItem(at: root.appendingPathComponent("a"))
        XCTAssertEqual(t.read()?.size, 20)
        XCTAssertEqual(measured.take(), [])
    }

    func testAnItemReplacedUnderTheSameNameIsMeasuredAgain() throws {
        try write("a", bytes: 10)
        let t = trash()
        t.read()
        _ = measured.take()
        // Atomic writes put a new file in place of the old one.
        try Data(count: 40).write(to: root.appendingPathComponent("a"), options: .atomic)
        XCTAssertEqual(t.read()?.size, 40)
        XCTAssertEqual(measured.take(), ["a"])
    }

    func testEverythingIsMeasuredAgainOnceSizesAreOld() throws {
        try write("a", bytes: 10)
        let t = trash()
        t.read()
        _ = measured.take()
        clock.date += 899
        t.read()
        XCTAssertEqual(measured.take(), [])
        clock.date += 1
        t.read()
        XCTAssertEqual(measured.take(), ["a"])
    }

    func testAnUnreadableTrashGivesNoReading() throws {
        try XCTSkipIf(getuid() == 0, "root can list any folder")
        try write("a", bytes: 10)
        let t = trash()
        XCTAssertTrue(t.isReadable)
        t.read()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        XCTAssertFalse(t.isReadable)
        XCTAssertNil(t.read())
        XCTAssertNil(t.latest)
    }

    func testTheLatestReadingStaysAvailableWhileMeasuring() throws {
        try write("a", bytes: 10)
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let t = TrashSize(root: root, measure: { url in
            if url.lastPathComponent == "slow" { started.signal(); resume.wait() }
            return 10
        })
        t.read()
        try write("slow", bytes: 1)
        let done = expectation(description: "read")
        DispatchQueue.global().async { t.read(); done.fulfill() }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(t.latest?.size, 10)
        resume.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(t.latest?.size, 20)
    }

    func testMacHealthSuggestsEmptyingABigTrash() {
        func ids(_ reading: TrashSize.Reading?) -> [String] {
            MacHealth.current(entries: [], hasFullDiskAccess: true, screenCleaningDue: false, uptime: 0,
                              apps: nil, skipped: SkippedRecommendations(), trash: reading).recommendations.map(\.id)
        }
        XCTAssertTrue(ids(.init(size: 2_500_000_000, apps: 0)).contains("trash"))
        XCTAssertFalse(ids(.init(size: 500_000_000, apps: 0)).contains("trash"))
        XCTAssertFalse(ids(nil).contains("trash"))
    }
}
