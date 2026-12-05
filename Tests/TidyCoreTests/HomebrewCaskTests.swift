import XCTest
@testable import TidyCore

/// Casks are read from the Caskroom, and Homebrew only runs for the app its cask still owns.
extension TidyCoreTests {
    /// A Homebrew prefix whose `brew` notes its arguments, then runs `script`.
    private func prefix(brew script: String = "") throws -> URL {
        let prefix = tmp.appendingPathComponent("brew")
        let bin = prefix.appendingPathComponent("bin/brew")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho \"$@\" >> '\(prefix.path)/calls'\n\(script)\n".write(to: bin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        return prefix
    }

    private func link(_ app: URL, cask token: String, in prefix: URL) throws {
        let version = prefix.appendingPathComponent("Caskroom/\(token)/1.0")
        try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: version.appendingPathComponent(app.lastPathComponent), withDestinationURL: app)
    }

    private func calls(_ prefix: URL) -> String {
        (try? String(contentsOf: prefix.appendingPathComponent("calls"), encoding: .utf8)) ?? ""
    }

    func testCaskOwnsTheAppItsLinkPointsAt() throws {
        let p = try prefix(), app = try bundle("home/Applications/Tool.app", id: "com.acme.tool")
        let other = try bundle("home/Applications/Other.app", id: "com.acme.other")
        try link(app, cask: "tool", in: p)
        XCTAssertEqual(HomebrewCask.owner(of: app, prefixes: [p]), HomebrewCask(token: "tool", prefix: p))
        XCTAssertNil(HomebrewCask.owner(of: other, prefixes: [p]))
    }

    func testCaskWithSeveralAppsOrAnOddNameIsNotUsed() throws {
        let p = try prefix(), a = try bundle("home/Applications/A.app", id: "com.acme.a")
        let b = try bundle("home/Applications/B.app", id: "com.acme.b"), c = try bundle("home/Applications/C.app", id: "com.acme.c")
        try link(a, cask: "suite", in: p)
        try link(b, cask: "suite", in: p)
        try link(c, cask: "--force", in: p)
        for app in [a, b, c] { XCTAssertNil(HomebrewCask.owner(of: app, prefixes: [p])) }
    }

    private func uninstallWithBrew(_ app: URL, cask: HomebrewCask) async -> ParentFirstReport {
        var item = ResultItem.file(app, size: 1, action: .homebrewUninstall(app: app, cask: cask))
        item.category = "uninstalled"
        return await Executor.run([], after: item, home: tmp.appendingPathComponent("home"), processes: { [] }, space: nil)
    }

    func testHomebrewUninstallsItsApp() async throws {
        let app = try bundle("home/Applications/Tool.app", id: "com.acme.tool")
        let p = try prefix(brew: "[ \"$1\" = uninstall ] && rm -rf '\(app.path)'; exit 0")
        try link(app, cask: "tool", in: p)
        let result = await uninstallWithBrew(app, cask: HomebrewCask(token: "tool", prefix: p))
        XCTAssertTrue(result.parentRemoved)
        XCTAssertEqual(calls(p), "uninstall --cask tool\ncleanup --scrub tool\n")
    }

    func testAppBrewLeavesIsNotReportedRemoved() async throws {
        let app = try bundle("home/Applications/Tool.app", id: "com.acme.tool")
        let p = try prefix(brew: "echo 'Error: nope'")
        try link(app, cask: "tool", in: p)
        let result = await uninstallWithBrew(app, cask: HomebrewCask(token: "tool", prefix: p))
        XCTAssertFalse(result.parentRemoved)
        XCTAssertTrue(result.report.succeeded.isEmpty)
        XCTAssertEqual(result.report.failed.first?.1, "Error: nope")
    }

    func testBrewDoesNotRunOnceTheCaskNoLongerOwnsTheApp() async throws {
        let app = try bundle("home/Applications/Tool.app", id: "com.acme.tool")
        let p = try prefix()
        let result = await uninstallWithBrew(app, cask: HomebrewCask(token: "tool", prefix: p))
        XCTAssertFalse(result.parentRemoved)
        XCTAssertEqual(calls(p), "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }
}
