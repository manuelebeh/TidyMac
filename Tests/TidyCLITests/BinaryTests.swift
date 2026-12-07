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

    private func run(_ arguments: String...) throws -> (code: Int32, output: Data) {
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
        XCTAssertEqual(try run("clean").code, 2)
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
