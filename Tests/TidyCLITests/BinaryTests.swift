import XCTest

/// Runs the built tool, with an empty home folder of its own.
final class BinaryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func run(_ arguments: String...) throws -> (code: Int32, output: Data) { try run(arguments: arguments) }

    private func run(arguments: [String]) throws -> (code: Int32, output: Data) {
        // SwiftPM puts the tool next to the test bundle.
        let tool = Bundle(for: BinaryTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("tidymac-cli")
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        // Moves what macOS calls the home folder, so the scan below never looks at real files.
        process.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        // Never a terminal, even when the tests are run from one.
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Every file and folder under the home folder, with when it last changed.
    private func snapshot() throws -> [String: Date] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: home.path)
        return try Dictionary(uniqueKeysWithValues: paths.map { path in
            let attributes = try FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(path).path)
            return (path, try XCTUnwrap(attributes[.modificationDate] as? Date))
        })
    }

    func testExitCodes() throws {
        XCTAssertEqual(try run("--version").code, 0)
        XCTAssertEqual(try run("scan", "--help").code, 0)
        XCTAssertEqual(try run("clean").code, 2, "without a terminal or --yes, nothing is removed")
    }

    /// A cache the app would clean, with a name no other app has.
    private func makeCache() throws -> URL {
        let cache = home.appendingPathComponent("Library/Caches/com.zzfixture.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 300_000).write(to: cache.appendingPathComponent("blob"))
        return cache
    }

    /// These are the only checks that never reach the real Trash or the app's History, which the tool writes to.
    func testCleanRemovesNothingWithoutYes() throws {
        let cache = try makeCache()
        let before = try snapshot()
        for arguments in [["clean", "user-cache"], ["clean", "user-cache", "--json"], ["clean"], ["clean", "trash", "--permanent"]] {
            XCTAssertEqual(try run(arguments: arguments).code, 2, "\(arguments)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try snapshot(), before, "not even a lock file or a receipt")
    }

    func testCleanDryRunListsAndWritesNothing() throws {
        let cache = try makeCache()
        let before = try snapshot()
        let result = try run("clean", "user-cache", "--dry-run", "--json")
        XCTAssertEqual(result.code, 0)
        let report = try object(result.output)
        XCTAssertEqual(report["command"] as? String, "clean")
        XCTAssertEqual(report["dry_run"] as? Bool, true)
        XCTAssertTrue(report["result"] is NSNull)
        let items = try XCTUnwrap(report["items"] as? [[String: Any]])
        let item = try XCTUnwrap(items.first { ($0["path"] as? String)?.hasSuffix(cache.lastPathComponent) == true })
        XCTAssertEqual(item["selected"] as? Bool, true)
        XCTAssertEqual(item["level"] as? String, "safe")
        XCTAssertEqual(item["removal"] as? String, "trash")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try snapshot(), before)
    }

    func testCleanRefusesWhatIsWrongBeforeLookingAtTheDisk() throws {
        XCTAssertEqual(try run("clean", "no-such-category", "--dry-run").code, 2)
        XCTAssertEqual(try run("clean", "user-cache", "--dry-run", "--item", "no-such-item").code, 2)
        XCTAssertEqual(try run("clean", "--dry-run", "--yes").code, 2)
    }

    func testRemovingAnAppOrPuttingBackNeedsYes() throws {
        XCTAssertEqual(try run("uninstall", "Fixture").code, 2)
        XCTAssertEqual(try run("uninstall", "Fixture", "--json").code, 2)
        XCTAssertEqual(try run("receipt", "put-back", "12345678").code, 2)
        let before = try snapshot()
        XCTAssertEqual(try run("uninstall", "Fixture", "--dry-run").code, 1, "no such app")
        XCTAssertEqual(try snapshot(), before)
    }

    func testReceiptsAreEmptyInAFreshHome() throws {
        let listed = try run("receipt", "list", "--json")
        XCTAssertEqual(listed.code, 0)
        XCTAssertEqual((try object(listed.output)["receipts"] as? [Any])?.count, 0)
        XCTAssertEqual(try run("receipt", "show", "12345678").code, 2, "no such receipt")
        XCTAssertEqual(try run("receipt", "show", "123").code, 2, "too short to name one")
    }

    func testMaintenanceListsAndWritesNothing() throws {
        let before = try snapshot()
        let result = try run("maintenance", "list", "--json")
        XCTAssertEqual(result.code, 0)
        let tasks = try XCTUnwrap(try object(result.output)["tasks"] as? [[String: Any]])
        XCTAssertFalse(tasks.isEmpty)
        XCTAssertTrue(tasks.allSatisfy { $0["admin"] as? Bool == true })
        // Running one needs a terminal to ask first: here there is none, and a task that does not exist is refused too.
        let id = try XCTUnwrap(tasks.first?["id"] as? String)
        XCTAssertEqual(try run("maintenance", "run", id).code, 2, "no terminal, nothing runs")
        XCTAssertEqual(try run("maintenance", "run", "noSuchTask").code, 2)
        XCTAssertEqual(try run("maintenance", "run").code, 2)
        XCTAssertEqual(try run("maintenance", "run", id, "--yes").code, 2, "there is no --yes")
        XCTAssertEqual(try snapshot(), before)
    }

    func testStatusPrintsJSON() throws {
        let result = try run("status", "--json")
        XCTAssertEqual(result.code, 0)
        let report = try object(result.output)
        XCTAssertEqual(report["schema_version"] as? Int, 1)
        XCTAssertNotNil(report["disk"] as? [String: Any])
    }

    func testExploringCommandsWriteNothing() throws {
        let folder = home.appendingPathComponent("Documents")
        let gone = home.appendingPathComponent("Library/Application Support/com.zzfixture.gone")
        for directory in [folder, gone] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let content = Data(repeating: 7, count: 200_000)
        for name in ["a.bin", "b.bin"] { try content.write(to: folder.appendingPathComponent(name)) }
        try content.write(to: gone.appendingPathComponent("data"))
        // A leftover is only one once nothing has written to it for a month.
        for url in [gone.appendingPathComponent("data"), gone] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86_400)], ofItemAtPath: url.path)
        }
        let before = try snapshot()

        func items(_ data: Data) throws -> [[String: Any]] {
            let groups = try XCTUnwrap(try object(data)["groups"] as? [[String: Any]])
            return groups.flatMap { $0["items"] as? [[String: Any]] ?? [] }
        }
        let large = try run("large", folder.path, "--min-size", "100K", "--json")
        XCTAssertEqual(large.code, 0)
        XCTAssertEqual(try items(large.output).count, 2)
        // Both were just written.
        XCTAssertEqual(try items(try run("large", folder.path, "--min-size", "100K", "--unused", "1d", "--json").output).count, 0)

        let duplicates = try items(try run("duplicates", folder.path, "--json").output)
        XCTAssertEqual(duplicates.count, 1)
        XCTAssertNotNil(duplicates.first?["keeping"] as? String)

        let leftovers = try items(try run("leftovers", "--json").output)
        XCTAssertEqual(leftovers.map { $0["title"] as? String }, ["com.zzfixture.gone"])

        let analyzed = try run("analyze", folder.path, "--json")
        XCTAssertEqual(analyzed.code, 0)
        XCTAssertEqual((try object(analyzed.output)["entries"] as? [Any])?.count, 2)

        XCTAssertEqual(try snapshot(), before)
    }

    func testAFolderThatCannotBeReadExitsWithThree() throws {
        let locked = home.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        for command in ["analyze", "large", "duplicates"] {
            XCTAssertEqual(try run(command, locked.path).code, 3, command)
        }
    }

    func testClutterScanFindsDuplicatesAndWritesNothing() throws {
        let folder = home.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let content = Data(repeating: 7, count: 200_000)
        try content.write(to: folder.appendingPathComponent("a.bin"))
        try content.write(to: folder.appendingPathComponent("b.bin"))
        let before = try snapshot()

        let result = try run("scan", "clutter", "--path", folder.path, "--json")
        XCTAssertEqual(result.code, 0)
        let groups = try XCTUnwrap(try object(result.output)["groups"] as? [[String: Any]])
        let duplicates = try XCTUnwrap(groups.first { $0["id"] as? String == "duplicates" }?["items"] as? [[String: Any]])
        XCTAssertEqual(duplicates.count, 1)
        XCTAssertEqual(try snapshot(), before)
    }
}
