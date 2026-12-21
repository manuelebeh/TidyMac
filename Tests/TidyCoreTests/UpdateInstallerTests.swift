import XCTest
@testable import TidyCore

final class UpdateInstallerTests: XCTestCase {
    private let fm = FileManager.default
    /// One domain per test: `swift test --parallel` runs them in separate processes, which would share a fixed name.
    private let suite = "UpdateInstallerTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var tmp: URL!
    var tmpFolder: URL { tmp }
    private var root: URL { tmp.appendingPathComponent("Update") }

    override func setUpWithError() throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        try? fm.removeItem(at: tmp)
    }

    private func remember(_ path: String, version: String) {
        defaults.set(path, forKey: UpdateInstaller.stagedKey)
        defaults.set(version, forKey: UpdateInstaller.stagedVersionKey)
    }

    private func pending() -> (version: String, app: URL)? {
        UpdateInstaller.pending(current: "1.0.0", defaults: defaults, fm: fm, root: root)
    }

    private func folder(_ url: URL) throws -> URL {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// An ad hoc signed bundle, as anyone can make one. `mark` tells two copies apart.
    fileprivate func app(_ url: URL, mark: String) throws -> URL {
        let executable = try folder(url.appendingPathComponent("Contents/MacOS")).appendingPathComponent("TidyMac")
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: executable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleIdentifier": "test.app", "CFBundleExecutable": "TidyMac", "CFBundlePackageType": "APPL", "Mark": mark]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", url.path]).status, 0)
        return url
    }

    private func mark(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["Mark"] as? String
    }

    // MARK: What is remembered

    func testAcceptsWhatStagingPutThere() throws {
        let staged = try folder(UpdateInstaller.stagedApp("1.2.0", in: root))
        remember(staged.path, version: "1.2.0")
        XCTAssertEqual(pending()?.app.path, staged.path)
    }

    func testForgetsAPathOutsideTheStagingFolderAndDeletesOnlyThatFolder() throws {
        let other = try folder(tmp.appendingPathComponent("Applications/Other.app"))
        _ = try folder(root)
        remember(other.path, version: "99.0.0")
        XCTAssertNil(pending())
        XCTAssertNil(defaults.string(forKey: UpdateInstaller.stagedKey))
        XCTAssertNil(defaults.string(forKey: UpdateInstaller.stagedVersionKey))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        XCTAssertFalse(fm.fileExists(atPath: root.path))

        remember("/Applications/Safari.app", version: "99.0.0")
        XCTAssertNil(pending(), "the path the audit proved was accepted")
    }

    func testForgetsAPathThatDoesNotMatchTheVersion() throws {
        let staged = try folder(UpdateInstaller.stagedApp("1.2.0", in: root))
        remember(staged.path, version: "1.3.0")
        XCTAssertNil(pending())
        _ = try folder(tmp.appendingPathComponent("TidyMac.app"))
        remember(UpdateInstaller.stagedApp("..", in: root).path, version: "..")
        XCTAssertNil(pending())
        for version in ["..", "../1.2.0", "1.2.0/x", "1.2.0\n", ""] { XCTAssertFalse(UpdateInstaller.isPlainVersion(version), version) }
        for version in ["1.2.0", "1.0.0-rc.2"] { XCTAssertTrue(UpdateInstaller.isPlainVersion(version), version) }
    }

    func testForgetsAStagingFolderThatLeadsElsewhere() throws {
        let elsewhere = try folder(tmp.appendingPathComponent("elsewhere/TidyMac.app"))
        let staged = UpdateInstaller.stagedApp("1.2.0", in: root)

        _ = try folder(root)
        try fm.createSymbolicLink(at: staged.deletingLastPathComponent(), withDestinationURL: elsewhere.deletingLastPathComponent())
        remember(staged.path, version: "1.2.0")
        XCTAssertNil(pending(), "version folder is a link")

        _ = try folder(staged.deletingLastPathComponent())
        try fm.createSymbolicLink(at: staged, withDestinationURL: elsewhere)
        remember(staged.path, version: "1.2.0")
        XCTAssertNil(pending(), "app is a link")

        let real = try folder(tmp.appendingPathComponent("real/1.2.0/TidyMac.app"))
        try fm.createSymbolicLink(at: root, withDestinationURL: tmp.appendingPathComponent("real"))
        remember(staged.path, version: "1.2.0")
        XCTAssertNil(pending(), "staging folder is a link")
        XCTAssertTrue(fm.fileExists(atPath: real.path))
        XCTAssertTrue(fm.fileExists(atPath: elsewhere.path))
    }

    // MARK: The requirement

    func testTheRequirementNamesTheAppAndTheTeam() {
        XCTAssertEqual(UpdateInstaller.requirement(team: "ABCDE12345", identifier: "io.github.manuelebeh.TidyMac"),
                       "identifier \"io.github.manuelebeh.TidyMac\" and anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\"")
        XCTAssertNil(UpdateInstaller.requirement(team: "ABC", identifier: "test.app"))
        XCTAssertNil(UpdateInstaller.requirement(team: "ABCDE1234\"", identifier: "test.app"))
        XCTAssertNil(UpdateInstaller.requirement(team: "ABCDE12345", identifier: "a\" or anchor apple"))
    }

    // MARK: The swap

    /// Runs the swap with a plain shell. `true` stands for Gatekeeper, which no test app can pass.
    private func swap(requirement: String, gatekeeper: String = "/usr/bin/true") throws -> (status: Int32, target: URL, trash: URL) {
        let staged = try app(UpdateInstaller.stagedApp("1.2.0", in: root), mark: "new")
        let target = try app(tmp.appendingPathComponent("Applications/TidyMac.app"), mark: "old")
        let trash = try folder(tmp.appendingPathComponent("Trash"))
        let finished = Process()
        finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try finished.run()
        finished.waitUntilExit()
        let status = Shell.run("/bin/sh", ["-c", UpdateInstaller.swapScript, "sh", String(finished.processIdentifier), staged.path,
                                           target.path, "0", root.path, requirement, trash.path, gatekeeper]).status
        return (status, target, trash)
    }

    func testSwapReplacesTheAppAndKeepsTheOldCopyInTheTrash() throws {
        let neighbour = try folder(tmp.appendingPathComponent("neighbour"))
        let result = try swap(requirement: "identifier \"test.app\"")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(mark(result.target), "new")
        let old = try fm.contentsOfDirectory(at: result.trash, includingPropertiesForKeys: nil)
        XCTAssertEqual(old.map(mark), ["old"])
        XCTAssertFalse(fm.fileExists(atPath: root.path))
        XCTAssertTrue(fm.fileExists(atPath: neighbour.path))
    }

    func testSwapRefusesAnAppThatAnotherDeveloperSigned() throws {
        let requirement = try XCTUnwrap(UpdateInstaller.requirement(team: "ABCDE12345", identifier: "test.app"))
        let result = try swap(requirement: requirement)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(mark(result.target), "old")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: result.trash.path), [])
        XCTAssertFalse(fm.fileExists(atPath: root.path))
    }

    func testSwapRefusesWhatGatekeeperRejects() throws {
        let result = try swap(requirement: "identifier \"test.app\"", gatekeeper: "/usr/bin/false")
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(mark(result.target), "old")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: result.trash.path), [])
    }

    /// The second look: the copy is checked too, and the old app comes back when it fails.
    func testSwapRestoresTheOldAppWhenWhatWasCopiedFails() throws {
        let gatekeeper = tmp.appendingPathComponent("gatekeeper")
        try Data("#!/bin/sh\ncase \"$4\" in */Applications/*) exit 3;; esac\nexit 0\n".utf8).write(to: gatekeeper)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gatekeeper.path)
        let result = try swap(requirement: "identifier \"test.app\"", gatekeeper: gatekeeper.path)
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(mark(result.target), "old")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: result.trash.path), [])
        XCTAssertFalse(fm.fileExists(atPath: root.path))
    }
}

extension UpdateInstallerTests {
    func testTheCardShowsANewerVersionThatWasNotPutOff() {
        XCTAssertTrue(SelfUpdate.shows("1.2.0", skipped: "", current: "1.1.0"))
        XCTAssertTrue(SelfUpdate.shows("1.3.0", skipped: "1.2.0", current: "1.1.0"))
        XCTAssertFalse(SelfUpdate.shows("1.2.0", skipped: "1.2.0", current: "1.1.0"))
        XCTAssertFalse(SelfUpdate.shows("1.1.0", skipped: "", current: "1.1.0"), "installed since")
        XCTAssertFalse(SelfUpdate.shows("", skipped: "", current: "1.1.0"))
        XCTAssertFalse(SelfUpdate.shows("9.0/../../x", skipped: "", current: "1.1.0"))
    }

    func testACheckRemembersOrForgetsTheNewVersion() {
        let suite = "UpdateCardTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let d = UserDefaults(suiteName: suite)!
        SelfUpdate.remember(.available(.init(version: "1.2.0", page: SelfUpdate.page(of: "1.2.0"))), d)
        XCTAssertEqual(d.string(forKey: SelfUpdate.latestKey), "1.2.0")
        SelfUpdate.remember(.upToDate, d)
        XCTAssertNil(d.string(forKey: SelfUpdate.latestKey))
    }

    func testAnAdHocCopyCannotReplaceItself() throws {
        XCTAssertFalse(UpdateInstaller.canInstall(bundle: try app(tmpFolder.appendingPathComponent("TidyMac.app"), mark: "a")))
    }

    func testACopyThatCannotInstallDownloadsNothing() async throws {
        let bundle = try app(tmpFolder.appendingPathComponent("TidyMac.app"), mark: "a")
        // The archive address is unreachable: reaching the download would fail with another error.
        let release = SelfUpdate.Release(version: "9.9.9", page: SelfUpdate.page(of: "9.9.9"),
                                         archive: URL(string: "http://127.0.0.1:9/TidyMac.zip"), digest: nil)
        do {
            try await UpdateInstaller.stage(release, bundle: bundle, fm: fm, defaults: defaults)
            XCTFail("an ad hoc copy must not stage an update")
        } catch {
            XCTAssertEqual(error as? UpdateInstaller.Failure, .notSigned)
        }
        XCTAssertFalse(fm.fileExists(atPath: UpdateInstaller.stagingRoot.appendingPathComponent("9.9.9").path))
    }
}
