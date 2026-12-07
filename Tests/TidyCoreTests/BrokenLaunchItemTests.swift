import XCTest
@testable import TidyCore

final class BrokenLaunchItemTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("bin"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path("locked"))
        try FileManager.default.removeItem(at: home)
    }

    private func path(_ relative: String) -> String { home.appendingPathComponent(relative).path }

    private func write(_ relative: String) throws {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
    }

    private func link(_ relative: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path(relative), withDestinationPath: target)
    }

    private func agent(_ executable: String, _ arguments: [String] = [], systemWide: Bool = false) -> LaunchItem {
        LaunchItem(plist: home.appendingPathComponent("com.acme.agent.plist"), label: "com.acme.agent", executable: executable,
                   arguments: [executable] + arguments, isSystemWide: systemWide, isDaemon: false)
    }

    private func isGone(_ path: String) -> Bool { LaunchItems.isGone(path, home: home) }

    func testAProgramThatNoLongerExistsIsGone() throws {
        try write("bin/tool")
        XCTAssertTrue(isGone(path("bin/removed")))
        XCTAssertTrue(isGone(path("Removed.app/Contents/MacOS/Removed")))
        XCTAssertFalse(isGone(path("bin/tool")))
        XCTAssertFalse(isGone("bin/removed"))
    }

    func testWhatIsOutOfReachIsNotGone() throws {
        XCTAssertFalse(isGone("/Volumes/Unplugged-\(UUID().uuidString)/tool"))
        for folder in ["Desktop", "Documents", "Downloads", "Library/CloudStorage", "Library/Containers"] {
            XCTAssertFalse(isGone(path(folder + "/removed")), folder)
        }
        XCTAssertFalse(isGone(path("documents/removed")))
        try write("locked/inner/tool")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path("locked"))
        XCTAssertFalse(isGone(path("locked/inner/removed")))
    }

    func testLinksAreFollowedBeforeAnswering() throws {
        try write("bin/tool")
        try link("to-drive", to: "/Volumes/Unplugged-\(UUID().uuidString)")
        try link("to-documents", to: path("Documents"))
        try link("to-tool", to: "bin/tool")
        try link("dangling", to: "bin/removed")
        XCTAssertFalse(isGone(path("to-drive/tool")))
        XCTAssertFalse(isGone(path("to-documents/removed")))
        XCTAssertFalse(isGone(path("to-tool")))
        XCTAssertTrue(isGone(path("dangling")))
    }

    func testAnInterpreterIsJudgedByItsScript() throws {
        try write("bin/script.sh")
        let missing = path("bin/removed.sh")
        XCTAssertEqual(agent("/bin/sh", [missing]).missingProgram(home: home), missing)
        XCTAssertEqual(agent("/usr/bin/python3", ["-u", missing]).missingProgram(home: home), missing)
        XCTAssertNil(agent("/bin/sh", [path("bin/script.sh"), missing]).missingProgram(home: home))
        XCTAssertNil(agent("/bin/sh", ["-c", missing]).missingProgram(home: home))
        XCTAssertNil(agent("/bin/zsh", ["-lc", missing]).missingProgram(home: home))
        XCTAssertNil(agent("/usr/bin/python3", ["-m", "http.server"]).missingProgram(home: home))
        XCTAssertNil(agent("/bin/sh", ["--rcfile", missing]).missingProgram(home: home))
        XCTAssertNil(agent("/usr/bin/open", [missing]).missingProgram(home: home))
    }

    func testABrokenAgentIsNeverPreselectedNorUnattended() throws {
        try Data("agent".utf8).write(to: home.appendingPathComponent("com.acme.agent.plist"))
        let missing = path("bin/removed")
        let items = CleanupEngine.brokenLoginItems([agent(missing), agent(missing, systemWide: true)], home: home).items
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.map(\.selectedByDefault), [false])
        XCTAssertEqual(items.map(\.level), [.review])
        XCTAssertFalse(CleanupEngine.unattended.contains("broken-login"))
    }

    func testASavedRuleLosesBrokenLoginItems() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        Automations.save([.init(name: "rule", trigger: .driveConnected, categories: ["broken-login", "user-logs"], mode: .auto)], defaults)
        XCTAssertEqual(Automations.load(defaults).map(\.categories), [["user-logs"]])
    }
}
