import ObjectiveC
import XCTest
@testable import TidyCore

/// The scans read folders and run programs. Inside a Swift task that holds a thread of the task pool, which has one per
/// processor. Every listing of a folder and every program started is watched here, whatever the number of processors.
/// `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 ./test.sh TaskPoolTests` also runs them with a single thread in the pool.
final class TaskPoolTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        BlockingCalls.start()
    }

    override func tearDown() {
        BlockingCalls.stop()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func assertLeavesThePool(_ name: String, atLeast count: Int = 1, line: UInt = #line, _ scan: () async -> Void) async {
        BlockingCalls.reset()
        await scan()
        let seen = BlockingCalls.seen
        XCTAssertGreaterThanOrEqual(seen.count, count, "\(name): nothing was read, so nothing was checked", line: line)
        XCTAssertEqual(seen.filter(\.inTask).map(\.what), [], "\(name) blocks the task pool", line: line)
    }

    func testTheWatchSeesABlockingCall() async {
        BlockingCalls.reset()
        _ = ClutterEngine.index(tmp)
        XCTAssertEqual(BlockingCalls.seen.map(\.inTask), [true])
        BlockingCalls.reset()
        _ = await readInBackground { [tmp] in ClutterEngine.index(tmp!) }
        XCTAssertEqual(BlockingCalls.seen.map(\.inTask), [false])
    }

    func testTheModulesLeaveThePool() async {
        await assertLeavesThePool("Declutter", atLeast: 4) { _ = await ClutterEngine(root: tmp).scan { _ in } }
        await assertLeavesThePool("Protection", atLeast: 5) { _ = await ProtectionEngine().scan { _ in } }
        await assertLeavesThePool("Performance", atLeast: 3) { _ = await PerformanceEngine().scan { _ in } }
        await assertLeavesThePool("Applications", atLeast: 5) { _ = await ApplicationsEngine(updates: .off).scan { _ in } }
    }

    func testFullScanLeavesThePool() async {
        var settings = ScanSettings()
        // Its categories have a deadline each, and would ask Docker and Homebrew here.
        settings.disabledSmartCare = ["cleanup"]
        await assertLeavesThePool("Full Scan", atLeast: 4) { _ = await SmartCareEngine(settings: settings, updates: .off).scan { _ in } }
    }

    func testTheToolsLeaveThePool() async {
        // Not App Updater, which asks the network, Login Items, which asks System Events, nor External Drives and Developer Junk,
        // which read this Mac's own: `SourceBansTests` reads the code of those. The tools of Cleanup have deadlines.
        for id in ["leftovers", "downloads", "duplicateFinder", "laof", "similarImages", "backgroundItems"] {
            guard let tool = Toolbox.tools.first(where: { $0.id == id }) else { XCTFail("no tool \(id)"); continue }
            await assertLeavesThePool(id) { _ = await ToolEngine(tool, root: tmp).scan { _ in } }
        }
    }

    func testAToolLooksInTheFolderThatWasPicked() async throws {
        // The folder is a task local, which the thread that reads does not see.
        for name in ["one.bin", "two.bin"] { try Data(repeating: 7, count: 200_000).write(to: tmp.appendingPathComponent(name)) }
        let tool = try XCTUnwrap(Toolbox.tools.first { $0.id == "duplicateFinder" })
        let found = await ToolEngine(tool, root: tmp).scan { _ in }
        XCTAssertEqual(found.flatMap(\.items).count, 1)
    }

    // MARK: Same steps, and Stop

    func testTheStepsAreSaidInOrder() async {
        let said = Messages()
        _ = await ClutterEngine(root: tmp).scan { said.add($0) }
        XCTAssertEqual(said.all, [String(localized: "Indexing \(Paths.abbreviate(tmp))"), String(localized: "iCloud downloads"), String(localized: "Large and old files"),
                                  String(localized: "Duplicates"), String(localized: "Similar images"), String(localized: "Downloads"),
                                  String(localized: "Project build folders"), String(localized: "Git worktrees")])
    }

    /// Stops each scan as it says its first step: it goes no further, and has no result that could pass for a complete one.
    func testStopEndsAScanAtTheStepItIsAt() async throws {
        try Data(repeating: 7, count: 200_000).write(to: tmp.appendingPathComponent("one.bin"))
        try Data(repeating: 7, count: 200_000).write(to: tmp.appendingPathComponent("two.bin"))
        let engines: [any ScanEngine] = [ClutterEngine(root: tmp), ProtectionEngine(), PerformanceEngine(), ApplicationsEngine(updates: .off)]
        for engine in engines {
            let said = Messages(), holder = Holder()
            let work = Task {
                await engine.scan { step in
                    said.add(step)
                    holder.cancel()
                }
            }
            holder.hold(work)
            let found = await work.value
            XCTAssertTrue(found.isEmpty, "\(type(of: engine))")
            // Performance says its steps from the thread that reads, and each of them is short.
            if !(engine is PerformanceEngine) { XCTAssertEqual(said.all.count, 1, "\(type(of: engine))") }
        }
    }

    func testAWalkToldToStopGoesNoFurther() throws {
        for i in 0..<20 { try Data(repeating: 7, count: 200_000).write(to: tmp.appendingPathComponent("\(i).bin")) }
        let files = ClutterEngine.index(tmp)
        XCTAssertEqual(files.count, 20)
        let stopped = CancelToken(stopsReaders: true)
        stopped.cancel()
        XCTAssertEqual(Cancellation.with(stopped) { ClutterEngine.index(tmp).count }, 0)
        XCTAssertEqual(Cancellation.with(stopped) { ClutterEngine.duplicates(files).items.count }, 0)
        XCTAssertEqual(ClutterEngine.duplicates(files).items.count, 19)
    }
}

private final class Messages: @unchecked Sendable {
    private let lock = NSLock()
    private var said: [String] = []
    var all: [String] { lock.lock(); defer { lock.unlock() }; return said }
    func add(_ s: String) { lock.lock(); said.append(s); lock.unlock() }
}

/// A task that something it runs cancels. `cancel` waits for `hold`, since the task can get there first.
private final class Holder: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var task: Task<[ResultGroup], Never>?
    func hold(_ t: Task<[ResultGroup], Never>) { task = t; ready.signal() }
    func cancel() { ready.wait(); task?.cancel(); ready.signal() }
}

/// Notes each folder listing and each program started, and whether it was from inside a Swift task. The methods of Foundation
/// are swapped for ones that note and go on.
private enum BlockingCalls {
    struct Call { let what: String; let inTask: Bool }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var calls: [Call] = []
    nonisolated(unsafe) private static var originals: [(Method, IMP)] = []

    static var seen: [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    static func reset() { lock.lock(); calls = []; lock.unlock() }

    private static func note(_ what: String) {
        let inTask = withUnsafeCurrentTask { $0 != nil }
        lock.lock(); calls.append(Call(what: what, inTask: inTask)); lock.unlock()
    }

    static func start() {
        typealias List = @convention(c) (NSObject, Selector, NSURL, NSArray?, UInt, UnsafeMutableRawPointer?) -> NSArray?
        swap(FileManager.self, "contentsOfDirectoryAtURL:includingPropertiesForKeys:options:error:") { selector, original in
            let call = unsafeBitCast(original, to: List.self)
            let block: @convention(block) (NSObject, NSURL, NSArray?, UInt, UnsafeMutableRawPointer?) -> NSArray? = {
                note("list \($1.lastPathComponent ?? "")"); return call($0, selector, $1, $2, $3, $4)
            }
            return block
        }
        typealias Walk = @convention(c) (NSObject, Selector, NSURL, NSArray?, UInt, AnyObject?) -> NSObject?
        swap(FileManager.self, "enumeratorAtURL:includingPropertiesForKeys:options:errorHandler:") { selector, original in
            let call = unsafeBitCast(original, to: Walk.self)
            let block: @convention(block) (NSObject, NSURL, NSArray?, UInt, AnyObject?) -> NSObject? = {
                note("walk \($1.lastPathComponent ?? "")"); return call($0, selector, $1, $2, $3, $4)
            }
            return block
        }
        typealias Launch = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer?) -> Bool
        swap(object_getClass(Process()) ?? Process.self, "launchAndReturnError:") { selector, original in
            let call = unsafeBitCast(original, to: Launch.self)
            let block: @convention(block) (NSObject, UnsafeMutableRawPointer?) -> Bool = {
                note("run \(($0 as? Process)?.executableURL?.lastPathComponent ?? "")"); return call($0, selector, $1)
            }
            return block
        }
    }

    static func stop() {
        for (method, original) in originals { method_setImplementation(method, original) }
        originals = []
    }

    private static func swap(_ type: AnyClass, _ name: String, _ make: (Selector, IMP) -> Any) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, selector) else { XCTFail("Foundation has no \(name)"); return }
        let original = method_getImplementation(method)
        method_setImplementation(method, imp_implementationWithBlock(make(selector, original)))
        originals.append((method, original))
    }
}
