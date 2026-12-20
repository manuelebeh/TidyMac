import XCTest
@testable import TidyCore

/// Moves what is trashed aside instead, so tests leave the real Trash alone. `refused` names are not moved, and
/// `ignored` ones are reported as moved while they stay.
private final class FakeTrash: FileManager {
    var refused: Set<String> = []
    var ignored: Set<String> = []
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        if refused.contains(url.lastPathComponent) { throw CocoaError(.fileWriteNoPermission) }
        if ignored.contains(url.lastPathComponent) { return }
        try removeItem(at: url)
    }
}

extension TidyCoreTests {
    private func trashItem(_ url: URL) -> ResultItem { ResultItem(title: url.lastPathComponent, url: url, action: .trash(url)) }

    private func uninstall(_ children: [ResultItem], after app: ResultItem, fm: FileManager = FakeTrash(),
                           admin: @escaping (String) -> Shell.Result = { _ in XCTFail("no password expected"); return Shell.Result(status: 1, output: "") }) async -> ParentFirstReport {
        await Executor.run(children, after: app, fm: fm, home: tmp, processes: { [] }, admin: admin)
    }

    /// A path the guard lets through for a root removal, with nothing there. Only the fake root script sees it.
    private var rootApp: URL { URL(fileURLWithPath: "/Applications/Missing-\(UUID().uuidString).app") }

    func testLeftoversWaitForTheApp() async throws {
        let app = try write("Acme.app/Contents/Info.plist", 10).deletingLastPathComponent().deletingLastPathComponent()
        let data = try write("Library/Application Support/Acme/db", 10)
        let fm = FakeTrash()
        fm.refused = ["Acme.app"]
        let result = await uninstall([trashItem(data)], after: trashItem(app), fm: fm)
        XCTAssertFalse(result.parentRemoved)
        XCTAssertTrue(fm.fileExists(atPath: data.path))
        XCTAssertEqual(result.report.failed.map(\.0.title), ["Acme.app"], "what was not attempted is not a failure")
        XCTAssertTrue(result.report.succeeded.isEmpty)
    }

    func testAppThatStaysKeepsItsFiles() async throws {
        let app = try write("Acme.app/Contents/Info.plist", 10).deletingLastPathComponent().deletingLastPathComponent()
        let data = try write("Library/Application Support/Acme/db", 10)
        let fm = FakeTrash()
        fm.ignored = ["Acme.app"]
        let result = await uninstall([trashItem(data)], after: trashItem(app), fm: fm)
        XCTAssertFalse(result.parentRemoved)
        XCTAssertTrue(fm.fileExists(atPath: data.path))
    }

    func testAppGoneThenLeftovers() async throws {
        let app = try write("Acme.app/Contents/Info.plist", 10).deletingLastPathComponent().deletingLastPathComponent()
        let data = try write("Library/Application Support/Acme/db", 10)
        let result = await uninstall([trashItem(data)], after: trashItem(app))
        XCTAssertTrue(result.parentRemoved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.path))
        XCTAssertEqual(result.report.succeeded.map(\.title), ["Acme.app", "db"])
    }

    func testCancelledPasswordKeepsEverything() async throws {
        let app = rootApp
        let data = try write("Library/Application Support/Acme/db", 10)
        let helper = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.acme.missing")
        var scripts: [String] = []
        let result = await uninstall([trashItem(data), ResultItem(title: "helper", url: helper, action: .adminDelete(helper))],
                                     after: ResultItem(title: "app", url: app, action: .adminDelete(app))) {
            scripts.append($0)
            return Shell.Result(status: 1, output: "User canceled.")
        }
        XCTAssertFalse(result.parentRemoved)
        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: data.path))
        XCTAssertEqual(result.report.failed.map(\.0.title), ["app"])
    }

    func testOnePasswordForTheAppAndItsSystemFiles() async throws {
        let app = rootApp
        let data = try write("Library/Application Support/Acme/db", 10)
        let helper = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.acme.missing")
        var scripts: [String] = []
        let result = await uninstall([trashItem(data), ResultItem(title: "helper", url: helper, action: .adminDelete(helper))],
                                     after: ResultItem(title: "app", url: app, action: .adminDelete(app))) {
            scripts.append($0)
            return Shell.Result(status: 0, output: "OK:0\rOK:1")
        }
        XCTAssertTrue(result.parentRemoved)
        XCTAssertEqual(scripts.count, 1)
        XCTAssertTrue(scripts[0].contains("if [ ! -e "))
        XCTAssertEqual(result.report.succeeded.map(\.title), ["app", "helper", "db"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.path))
    }

    func testRefusedRootAppRunsNoScript() async {
        let app = URL(fileURLWithPath: "/System/Applications/Chess.app")
        let helper = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.acme.missing")
        let result = await uninstall([ResultItem(title: "helper", url: helper, action: .adminDelete(helper))],
                                     after: ResultItem(title: "app", url: app, action: .adminDelete(app)))
        XCTAssertFalse(result.parentRemoved)
        XCTAssertEqual(result.report.failed.map(\.0.title), ["app"])
    }

    /// The script run by a plain shell, without root.
    func testRootScriptSkipsLeftoversWhileAppIsThere() throws {
        let fm = FileManager.default
        for locked in [true, false] {
            let app = try write("\(locked)/apps/Acme's App.app/bin", 1).deletingLastPathComponent()
            let helper = try write("\(locked)/helpers/com.acme.helper", 1)
            let folder = app.deletingLastPathComponent()
            // A folder that cannot be written to makes the removal of the app fail.
            if locked { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) }
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
            let commands = [app, helper].map { Command("/bin/rm", "-rf", $0.path).shellText }
            let r = Shell.run("/bin/sh", ["-c", Executor.adminScript(commands, gate: app)])
            XCTAssertEqual(r.status, 0)
            XCTAssertEqual(Executor.outputLines(r.output), locked ? ["KO:0"] : ["OK:0", "OK:1"])
            XCTAssertEqual(fm.fileExists(atPath: helper.path), locked)
        }
    }
}
