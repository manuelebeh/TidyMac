import XCTest
@testable import TidyCLI
@testable import TidyCore

/// What happens when someone is at the terminal: the question before a removal, and Ctrl-C.
///
/// No test here lets a removal go through: what goes to the Trash would go to the real one, whatever the home folder.
/// After a yes, the run stops at the lock, which the test holds.
final class TerminalTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    /// Runs the built tool on a terminal of its own, and types `answer` once it asks. Nil closes the terminal's input.
    private func run(_ arguments: [String], answer: String?) throws -> (code: Int32, screen: String) {
        let main = posix_openpt(O_RDWR | O_NOCTTY)
        XCTAssertGreaterThanOrEqual(main, 0)
        XCTAssertEqual(grantpt(main), 0)
        XCTAssertEqual(unlockpt(main), 0)
        let side = open(String(cString: try XCTUnwrap(ptsname(main))), O_RDWR | O_NOCTTY)
        XCTAssertGreaterThanOrEqual(side, 0)
        let terminal = FileHandle(fileDescriptor: side, closeOnDealloc: true)

        let process = Process()
        process.executableURL = Bundle(for: TerminalTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("tidymac-cli")
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path, "TERM": "dumb"]) { $1 }
        process.standardInput = terminal; process.standardOutput = terminal; process.standardError = terminal
        try process.run()
        try terminal.close()

        // Reading ends when the tool, the last to hold the other side, is gone.
        var screen = Data(), buffer = [UInt8](repeating: 0, count: 4_096), answered = false
        while true {
            let count = read(main, &buffer, buffer.count)
            if count <= 0 { break }
            screen.append(contentsOf: buffer[0..<count])
            if !answered, String(decoding: screen, as: UTF8.self).contains("[y/N]") {
                answered = true
                let typed = answer.map { $0 + "\n" } ?? "\u{4}"
                XCTAssertEqual(write(main, typed, typed.utf8.count), typed.utf8.count)
            }
        }
        process.waitUntilExit()
        close(main)
        XCTAssertTrue(answered, "it never asked: \(String(decoding: screen, as: UTF8.self))")
        return (process.terminationStatus, String(decoding: screen, as: UTF8.self))
    }

    private func makeCache() throws -> URL {
        let cache = home.appendingPathComponent("Library/Caches/com.zzfixture.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 300_000).write(to: cache.appendingPathComponent("blob"))
        return cache
    }

    private func makeApp() throws -> URL {
        let app = home.appendingPathComponent("Applications/Zz Fixture.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: app.appendingPathComponent("Contents/MacOS/Fixture"))
        let info: NSDictionary = ["CFBundleIdentifier": "com.zzfixture.app", "CFBundleName": "Zz Fixture", "CFBundleExecutable": "Fixture",
                                  "CFBundlePackageType": "APPL"]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    // MARK: The question

    func testOnlyAYesCleans() throws {
        let cache = try makeCache()
        for answer in ["n", "", "yep", nil] {
            let result = try run(["clean", "user-cache"], answer: answer)
            XCTAssertEqual(result.code, 2, "\(answer ?? "end of input"): \(result.screen)")
            XCTAssertTrue(result.screen.contains("Clean 1 items"), result.screen)
            XCTAssertTrue(result.screen.contains("Nothing was removed."), result.screen)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testAYesGoesOnToClean() async throws {
        let cache = try makeCache()
        let acquired = await RunLock.acquire(home: home)
        let held = try XCTUnwrap(acquired)
        defer { held.release() }
        for answer in ["y", " YES "] {
            let result = try run(["clean", "user-cache"], answer: answer)
            XCTAssertEqual(result.code, 1, result.screen)
            XCTAssertTrue(result.screen.contains("TidyMac is cleaning right now"), result.screen)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testOnlyAYesUninstalls() async throws {
        let app = try makeApp()
        for answer in ["n", ""] {
            let result = try run(["uninstall", app.path], answer: answer)
            XCTAssertEqual(result.code, 2, result.screen)
            XCTAssertTrue(result.screen.contains("Remove Zz Fixture"), result.screen)
            XCTAssertTrue(result.screen.contains("Nothing was removed."), result.screen)
        }
        let acquired = await RunLock.acquire(home: home)
        let held = try XCTUnwrap(acquired)
        defer { held.release() }
        let result = try run(["uninstall", app.path], answer: "y")
        XCTAssertEqual(result.code, 1, result.screen)
        XCTAssertTrue(result.screen.contains("TidyMac is cleaning right now"), result.screen)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    /// A receipt with one file waiting in the test home's Trash.
    private func makeReceipt() throws -> (id: String, trashed: URL, original: URL) {
        let trashed = home.appendingPathComponent(".Trash/notes.txt"), original = home.appendingPathComponent("Documents/notes.txt")
        for folder in [trashed, original].map({ $0.deletingLastPathComponent() }) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("notes".utf8).write(to: trashed)
        let id = UUID()
        let move = TrashMove(receipt: id, itemID: "a", title: "notes.txt", original: original.path, trashed: trashed.path,
                             identity: try XCTUnwrap(FileIdentity.read(trashed)),
                             folder: try XCTUnwrap(TrashMove.folderKey(original.deletingLastPathComponent().path)), bytes: 5, category: nil)
        Receipts.save(Receipt(id: id, date: Date(), moves: [move], deleted: []), home: home)
        return (id.uuidString, trashed, original)
    }

    func testOnlyAYesPutsBack() async throws {
        let receipt = try makeReceipt()
        for answer in ["n", "", "yep", nil] {
            let result = try run(["receipt", "put-back", receipt.id], answer: answer)
            XCTAssertEqual(result.code, 2, "\(answer ?? "end of input"): \(result.screen)")
            XCTAssertTrue(result.screen.contains("Put back 1 items?"), result.screen)
            XCTAssertTrue(result.screen.contains("Nothing was put back."), result.screen)
        }
        let acquired = await RunLock.acquire(home: home)
        let held = try XCTUnwrap(acquired)
        defer { held.release() }
        let result = try run(["receipt", "put-back", receipt.id], answer: "y")
        XCTAssertEqual(result.code, 1, result.screen)
        XCTAssertTrue(result.screen.contains("TidyMac is cleaning right now"), result.screen)
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.trashed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: receipt.original.path))
    }

    /// The lock is held from the start: even a wrong reading of an answer stops before macOS asks for the password.
    func testOnlyAYesRunsAMaintenanceTask() async throws {
        let task = try XCTUnwrap(PerformanceEngine.availableTasks().first).id
        let acquired = await RunLock.acquire(home: home)
        let held = try XCTUnwrap(acquired)
        defer { held.release() }
        for answer in ["n", "", "yep", nil] {
            let result = try run(["maintenance", "run", task], answer: answer)
            XCTAssertEqual(result.code, 2, "\(answer ?? "end of input"): \(result.screen)")
            XCTAssertTrue(result.screen.contains("Run it as administrator?"), result.screen)
            XCTAssertTrue(result.screen.contains("Nothing was run."), result.screen)
        }
        let result = try run(["maintenance", "run", task], answer: "y")
        XCTAssertEqual(result.code, 1, result.screen)
        XCTAssertTrue(result.screen.contains("TidyMac is cleaning right now"), result.screen)
    }

    // MARK: Ctrl-C

    func testTheFirstCtrlCStopsTheWorkAndTheSecondQuits() async throws {
        let quit = expectation(description: "the second Ctrl-C quits")
        let stopped = expectation(description: "the first one cancels the work")
        // The work goes on after it was told to stop, as a removal does until the item at work is done.
        let work = Task<Void, Never> {
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 20_000_000) }
            stopped.fulfill()
        }
        let watch = Interrupt.watch(work) { quit.fulfill() }
        defer { watch.cancel(); signal(SIGINT, SIG_DFL) }
        XCTAssertFalse(work.isCancelled)

        kill(getpid(), SIGINT)
        await fulfillment(of: [stopped], timeout: 30)
        kill(getpid(), SIGINT)
        await fulfillment(of: [quit], timeout: 30)
    }
}
