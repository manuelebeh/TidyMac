import XCTest
@testable import TidyCore

/// Moves what is trashed aside instead, so tests leave the real Trash alone.
private final class LaunchTrash: FileManager {
    var trashed: [URL] = []
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        trashed.append(url)
        try removeItem(at: url)
    }
}

extension TidyCoreTests {
    /// A `launchctl` that records its calls. `print` finds the job while the `loaded` file is there, and `bootout`
    /// removes that file unless `stuck` is.
    private func fakeLaunchctl(users: [uid_t] = [501]) throws -> LaunchJobs {
        let tool = try write("fake/launchctl", 0)
        let dir = Executor.quote(tool.deletingLastPathComponent().path)
        try """
        #!/bin/sh
        cd \(dir)
        echo "$@" >> log
        if [ "$1" = print ]; then [ -e loaded ] && exit 0; exit 113; fi
        if [ "$1" = bootstrap ]; then [ -e broken ] && exit 5; touch loaded; exit 0; fi
        [ -e stuck ] || rm -f loaded
        exit 5
        """.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        try write("fake/loaded", 0)
        // No `sudo` in tests: the copy is written by the user running them.
        return LaunchJobs(launchctl: tool.path, users: { users }, asUser: [], checks: 1, pause: 0)
    }

    func testALaunchItemPutBackIsLoadedAgain() async throws {
        for broken in [false, true] {
            let jobs = try fakeLaunchctl()
            if broken { try write("fake/broken", 0) }
            let plist = try agent("Library/LaunchAgents/com.acme.\(broken).plist", label: "com.acme.agent")
            let moves = try await trashedAgent(plist, jobs)
            let result = PutBack.run(moves, home: tmp, launch: jobs)
            XCTAssertEqual(result.restored.count, 1, "\(result.failed.map(\.1))")
            XCTAssertTrue(FileManager.default.fileExists(atPath: plist.path))
            XCTAssertTrue(launchLog.contains { $0.hasPrefix("bootstrap gui/\(getuid()) ") })
            XCTAssertEqual(result.notLoaded.count, broken ? 1 : 0)
        }
    }

    private func trashedAgent(_ plist: URL, _ jobs: LaunchJobs) async throws -> [TrashMove] {
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let r = await Executor.run([launchResult(plist, admin: false)], fm: fm, home: tmp, processes: { [] }, launch: jobs, space: nil)
        XCTAssertTrue(r.failed.isEmpty, "\(r.failed.map(\.1))")
        return r.moved
    }

    private var launchLog: [String] {
        let text = (try? String(contentsOf: tmp.appendingPathComponent("fake/log"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    private func agent(_ path: String, label: String) throws -> URL {
        let url = try write(path, 0)
        let plist: [String: Any] = ["Label": label, "ProgramArguments": ["/bin/sleep", "600"], "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
        return url
    }

    private func launchResult(_ url: URL, admin: Bool) -> ResultItem {
        ResultItem(title: url.lastPathComponent, url: url, action: .removeLaunchItem(url, admin: admin))
    }

    func testDomainFollowsTheFolder() {
        let jobs = LaunchJobs(users: { [501, 502] })
        XCTAssertEqual(jobs.domains(for: URL(fileURLWithPath: "/Library/LaunchDaemons/a.plist")), ["system"])
        XCTAssertEqual(jobs.domains(for: URL(fileURLWithPath: "/Library/LaunchAgents/a.plist")),
                       ["gui/501", "user/501", "gui/502", "user/502"])
        XCTAssertNil(jobs.domains(for: URL(fileURLWithPath: "/Library/Other/a.plist")))
        XCTAssertTrue(LaunchJobs.loggedInUsers().contains(getuid()))
    }

    /// The script of an agent for all users, run by a plain shell on a plist of the test folder.
    func testRootScriptKeepsTheAgentThatStillRuns() throws {
        let jobs = try fakeLaunchctl()
        let plist = try agent("Library/LaunchAgents/Acme's agent.plist", label: "com.acme.it's; touch x")
        let copy = tmp.appendingPathComponent("kept.plist")
        let original = try Data(contentsOf: plist)
        let script = jobs.removalScript(for: plist, domains: jobs.domains(for: plist)!, copy: copy)
        try write("fake/stuck", 0)

        XCTAssertNotEqual(Shell.run("/bin/sh", ["-c", script]).status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plist.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))

        try FileManager.default.removeItem(at: tmp.appendingPathComponent("fake/stuck"))
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("fake/log"))
        XCTAssertEqual(Shell.run("/bin/sh", ["-c", script]).status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plist.path))
        XCTAssertEqual(try Data(contentsOf: copy), original)
        XCTAssertEqual(launchLog, [
            "bootout gui/501 \(plist.path)", "print gui/501/com.acme.it's; touch x",
            "bootout user/501 \(plist.path)", "print user/501/com.acme.it's; touch x",
        ])
    }

    func testRootScriptKeepsThePlistWhenTheCopyFails() throws {
        let jobs = try fakeLaunchctl()
        let plist = try agent("Library/LaunchDaemons/com.acme.helper.plist", label: "com.acme.helper")
        let script = jobs.removalScript(for: plist, domains: ["system"], copy: tmp.appendingPathComponent("missing/kept.plist"))
        XCTAssertNotEqual(Shell.run("/bin/sh", ["-c", script]).status, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plist.path))
    }

    func testAdminAgentIsNotStoppedAsADaemon() async {
        let plist = URL(fileURLWithPath: "/Library/LaunchAgents/com.acme.missing-\(UUID().uuidString).plist")
        var script = ""
        let report = await Executor.run([launchResult(plist, admin: true)], home: tmp, processes: { [] },
                                        launch: LaunchJobs(users: { [501] }),
                                        admin: { script = $0; return Shell.Result(status: 1, output: "") })
        XCTAssertTrue(script.contains("bootout 'gui/501'"))
        XCTAssertFalse(script.contains("'system'"))
        XCTAssertEqual(report.failed.count, 1)
        let kept = tmp.appendingPathComponent("Library/Application Support/TidyMac/Removed Launch Items")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? [], [], "no empty folder left")
    }

    func testAdminItemOutsideLaunchFoldersIsRefused() async {
        let plist = URL(fileURLWithPath: "/Library/Application Support/Acme/com.acme.plist")
        let report = await Executor.run([launchResult(plist, admin: true)], home: tmp, processes: { [] },
                                        admin: { _ in XCTFail("no password expected"); return Shell.Result(status: 1, output: "") })
        XCTAssertEqual(report.failed.first?.1, "Not a launch item folder")
    }

    func testUserAgentThatStillRunsIsNotTrashed() async throws {
        let jobs = try fakeLaunchctl()
        let plist = try agent("Library/LaunchAgents/com.acme.agent.plist", label: "com.acme.agent")
        try write("fake/stuck", 0)
        let fm = LaunchTrash()
        let report = await Executor.run([launchResult(plist, admin: false)], fm: fm, home: tmp, processes: { [] }, launch: jobs)
        XCTAssertEqual(report.failed.first?.1, "Still running after being stopped")
        XCTAssertEqual(fm.trashed, [])
    }

    func testUserAgentIsStoppedInBothDomainsThenTrashed() async throws {
        let jobs = try fakeLaunchctl()
        let plist = try agent("Library/LaunchAgents/com.acme.agent.plist", label: "com.acme.agent")
        let fm = LaunchTrash()
        let report = await Executor.run([launchResult(plist, admin: false)], fm: fm, home: tmp, processes: { [] }, launch: jobs)
        XCTAssertEqual(report.succeeded.count, 1)
        XCTAssertEqual(fm.trashed.map(\.lastPathComponent), ["com.acme.agent.plist"])
        XCTAssertEqual(launchLog.filter { $0.hasPrefix("bootout") }.map { $0.split(separator: " ")[1] },
                       ["gui/\(getuid())", "user/\(getuid())"])
    }

    /// With the real `launchd`, on a throwaway agent. Skipped without a graphical session.
    func testRealAgentIsStoppedBeforeItsPlistGoes() async throws {
        let domain = "gui/\(getuid())"
        try XCTSkipIf(blockingShell("/bin/launchctl", ["print", domain]).status != 0, "no graphical session")
        let label = "com.tidymac.tests.\(UUID().uuidString)"
        let plist = try agent("Library/LaunchAgents/\(label).plist", label: label)
        defer { _ = blockingShell("/bin/launchctl", ["bootout", "\(domain)/\(label)"]) }
        let loaded = blockingShell("/bin/launchctl", ["bootstrap", domain, plist.path])
        XCTAssertEqual(loaded.status, 0, loaded.output)
        XCTAssertEqual(blockingShell("/bin/launchctl", ["print", "\(domain)/\(label)"]).status, 0)

        let report = await Executor.run([launchResult(plist, admin: false)], fm: LaunchTrash(), home: tmp, processes: { [] })
        XCTAssertEqual(report.succeeded.count, 1, report.failed.first?.1 ?? "")
        XCTAssertNotEqual(blockingShell("/bin/launchctl", ["print", "\(domain)/\(label)"]).status, 0)
    }
}


/// A program run and waited for on the spot, for a test that is `async` and has nothing to wait on but the program.
func blockingShell(_ path: String, _ args: [String]) -> Shell.Result { Shell.run(path, args) }
