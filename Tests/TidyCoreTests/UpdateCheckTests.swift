import XCTest
@testable import TidyCore

/// What an update is refused for, before anything replaces the app, and what happens to one that is accepted. No test can
/// make an app notarized for a developer, so in the second part two scripts answer for `codesign` and Gatekeeper.
final class UpdateCheckTests: XCTestCase {
    private let fm = FileManager.default
    private let suite = "UpdateCheckTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var tmp: URL!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        URLProtocol.registerClass(CannedDownload.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(CannedDownload.self)
        CannedDownload.answer = nil
        UserDefaults().removePersistentDomain(forName: suite)
        try? fm.removeItem(at: UpdateInstaller.stagingRoot)
        try? fm.removeItem(at: tmp)
    }

    // MARK: Fixtures

    // Versions are compared with the program that runs the tests, whose version is Xcode's: hence 9999.

    /// An app signed by a developer, copied to a folder this test can write to. It comes from the Xcode that runs the
    /// tests, so it is there wherever they run.
    private func signedApp() throws -> URL {
        let xcode = Bundle(for: XCTestCase.self).bundlePath.components(separatedBy: "/Contents/Developer/")[0]
        let source = URL(fileURLWithPath: xcode).appendingPathComponent("Contents/Applications/FileMerge.app")
        guard fm.fileExists(atPath: source.path) else { throw XCTSkip("FileMerge is not in \(xcode)") }
        let copy = tmp.appendingPathComponent("Applications/TidyMac.app")
        try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: copy)
        XCTAssertNotNil(UpdateInstaller.requirement(of: copy), "the fixture must have a developer")
        return copy
    }

    /// An ad hoc signed app, as anyone can make one.
    private func adHocApp(_ url: URL, identifier: String, version: String = "9999.0.0") throws -> URL {
        let executable = url.appendingPathComponent("Contents/MacOS/TidyMac")
        try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: executable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "TidyMac", "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", url.path]).status, 0)
        return url
    }

    /// The zip of a release that holds `app`, answered to the next download.
    private func serve(_ app: URL) throws {
        let zip = tmp.appendingPathComponent("release.zip")
        XCTAssertEqual(Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).status, 0)
        CannedDownload.answer = (200, try Data(contentsOf: zip))
    }

    private func release(_ version: String = "9999.0.0", digest: String? = nil) -> SelfUpdate.Release {
        SelfUpdate.Release(version: version, page: SelfUpdate.page(of: "9999.0.0"),
                           archive: URL(string: "http://update.test/TidyMac.zip"), digest: digest)
    }

    /// Stages the release, expects `failure`, and checks that nothing is left to install.
    private func assertRefused(_ release: SelfUpdate.Release, bundle: URL, _ failure: UpdateInstaller.Failure,
                               line: UInt = #line) async {
        do {
            _ = try await UpdateInstaller.stage(release, bundle: bundle, fm: fm, defaults: defaults)
            XCTFail("the update was accepted", line: line)
        } catch {
            XCTAssertEqual(error as? UpdateInstaller.Failure, failure, "\(error)", line: line)
        }
        XCTAssertFalse(fm.fileExists(atPath: UpdateInstaller.stagingRoot.path), "the download stayed", line: line)
        XCTAssertNil(defaults.string(forKey: UpdateInstaller.stagedKey), "the update is remembered", line: line)
        XCTAssertNil(defaults.string(forKey: UpdateInstaller.stagedVersionKey), line: line)
    }

    // MARK: The signature

    func testACopyWithNoDeveloperAcceptsNoUpdate() throws {
        let current = try adHocApp(tmp.appendingPathComponent("current.app"), identifier: "test.app")
        XCTAssertThrowsError(try UpdateInstaller.verify(try signedApp(), against: current)) {
            XCTAssertEqual($0 as? UpdateInstaller.Failure, .notSigned)
        }
    }

    func testAnotherAppIsNotAnUpdate() throws {
        let other = try adHocApp(tmp.appendingPathComponent("other.app"), identifier: "test.other")
        XCTAssertThrowsError(try UpdateInstaller.verify(other, against: try signedApp())) {
            XCTAssertEqual($0 as? UpdateInstaller.Failure, .wrongApp)
        }
    }

    func testTheSameIdentifierFromNoDeveloperIsRefused() throws {
        let current = try signedApp()
        let identifier = try XCTUnwrap(UpdateInstaller.identifier(of: current))
        let copy = try adHocApp(tmp.appendingPathComponent("copy.app"), identifier: identifier)
        XCTAssertThrowsError(try UpdateInstaller.verify(copy, against: current)) {
            XCTAssertEqual($0 as? UpdateInstaller.Failure, .wrongDeveloper)
        }
    }

    /// The right app and the right team are not enough: the certificate has to be that team's own. Apple signs FileMerge
    /// itself, and Gatekeeper accepts it.
    func testTheTeamsOwnCertificateIsRequired() throws {
        let app = try signedApp()
        XCTAssertThrowsError(try UpdateInstaller.verify(app, against: app)) {
            XCTAssertEqual($0 as? UpdateInstaller.Failure, .damaged)
        }
    }

    // MARK: Before the download

    func testWhatCannotBeInstalledIsNotDownloaded() async throws {
        let bundle = try adHocApp(tmp.appendingPathComponent("TidyMac.app"), identifier: "test.app")
        await assertRefused(release("../../x"), bundle: bundle, .damaged)
        await assertRefused(SelfUpdate.Release(version: "9999.0.0", page: SelfUpdate.page(of: "9999.0.0")), bundle: bundle, .noArchive)
        await assertRefused(release(), bundle: URL(fileURLWithPath: "/System/Applications/Calculator.app"), .folderNotWritable)
        XCTAssertEqual(CannedDownload.requests, 0)
    }

    // MARK: After the download

    func testAnErrorPageIsNotAnUpdate() async throws {
        CannedDownload.answer = (404, Data("Not Found".utf8))
        await assertRefused(release(), bundle: try signedApp(), .damaged)
        XCTAssertEqual(CannedDownload.requests, 1, "the refusal must come from the answer")
    }

    func testAFileThatIsNotThePublishedOneIsRefused() async throws {
        let bundle = try signedApp()
        try serve(try adHocApp(tmp.appendingPathComponent("new/TidyMac.app"), identifier: "test.app"))
        await assertRefused(release(digest: String(repeating: "0", count: 64)), bundle: bundle, .damaged)
    }

    func testAnArchiveWithoutTheAppIsRefused() async throws {
        let bundle = try signedApp()
        try serve(try adHocApp(tmp.appendingPathComponent("new/Other.app"), identifier: "test.app"))
        await assertRefused(release(), bundle: bundle, .damaged)
    }

    func testAnAppOfAnotherVersionThanAnnouncedIsRefused() async throws {
        let bundle = try signedApp()
        try serve(try adHocApp(tmp.appendingPathComponent("new/TidyMac.app"), identifier: "test.app", version: "1.0.0"))
        await assertRefused(release(), bundle: bundle, .notNewer)
    }

    func testADownloadedAppGoesThroughTheSignatureCheck() async throws {
        let bundle = try signedApp()
        let identifier = try XCTUnwrap(UpdateInstaller.identifier(of: bundle))
        try serve(try adHocApp(tmp.appendingPathComponent("new/TidyMac.app"), identifier: identifier))
        await assertRefused(release(), bundle: bundle, .wrongDeveloper)
    }

    // MARK: An update that is accepted

    /// Stand-ins that write down how they were called: every app is signed by one developer, and Gatekeeper gives `verdict`.
    private func tools(gatekeeper verdict: Int = 0) throws -> UpdateInstaller.Tools {
        func script(_ name: String, _ body: String) throws -> String {
            let url = tmp.appendingPathComponent(name)
            try Data("#!/bin/sh\necho \"\(name) $*\" >> '\(calls.path)'\n\(body)\n".utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        return UpdateInstaller.Tools(codesign: try script("codesign", "[ \"$1\" = -dvv ] && echo TeamIdentifier=ABCDE12345; exit 0"),
                                     gatekeeper: try script("gatekeeper", "exit \(verdict)"))
    }

    private var calls: URL { tmp.appendingPathComponent("calls") }
    private let requirement = "identifier \"test.app\" and anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\""

    private func installedApp() throws -> URL {
        try adHocApp(tmp.appendingPathComponent("Applications/TidyMac.app"), identifier: "test.app", version: "1.0.0")
    }

    /// Stages version 9999.0.0 over `bundle`.
    private func stageUpdate(over bundle: URL, _ tools: UpdateInstaller.Tools) async throws -> URL {
        try serve(try adHocApp(tmp.appendingPathComponent("new/TidyMac.app"), identifier: "test.app"))
        return try await UpdateInstaller.stage(release(), bundle: bundle, fm: fm, defaults: defaults, tools: tools)
    }

    func testAnAcceptedUpdateIsKeptForTheNextQuit() async throws {
        let bundle = try installedApp()
        let staged = try await stageUpdate(over: bundle, try tools())

        XCTAssertEqual(staged.path, UpdateInstaller.stagedApp("9999.0.0", in: UpdateInstaller.stagingRoot).path)
        XCTAssertTrue(fm.isExecutableFile(atPath: staged.appendingPathComponent("Contents/MacOS/TidyMac").path))
        XCTAssertEqual(UpdateInstaller.pending(current: "1.0.0", defaults: defaults)?.version, "9999.0.0")
        let log = try String(contentsOf: calls, encoding: .utf8)
        XCTAssertTrue(log.contains("codesign --verify --deep --strict -R =\(requirement) \(staged.path)\n"), log)
        XCTAssertTrue(log.contains("gatekeeper --assess --type execute \(staged.path)\n"), log)
        XCTAssertEqual(NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String,
                       "1.0.0", "nothing of the running app is touched yet")

        let again = try await UpdateInstaller.stage(release(), bundle: bundle, fm: fm, defaults: defaults, tools: try tools())
        XCTAssertEqual(again, staged)
        XCTAssertEqual(CannedDownload.requests, 1, "an update that is ready is not downloaded again")
    }

    func testAnUpdateGatekeeperRejectsIsNotKept() async throws {
        do {
            _ = try await stageUpdate(over: try installedApp(), try tools(gatekeeper: 3))
            XCTFail("the update was accepted")
        } catch {
            XCTAssertEqual(error as? UpdateInstaller.Failure, .damaged)
        }
        XCTAssertFalse(fm.fileExists(atPath: UpdateInstaller.stagingRoot.path))
        XCTAssertNil(UpdateInstaller.pending(current: "1.0.0", defaults: defaults))
    }

    // MARK: Starting the swap

    func testApplyingStartsTheSwapWithWhatWasChecked() async throws {
        let bundle = try installedApp(), tools = try tools()
        let staged = try await stageUpdate(over: bundle, tools)
        var started: [String] = []
        XCTAssertTrue(UpdateInstaller.apply(bundle: bundle, relaunch: true, defaults: defaults, tools: tools) { process in
            XCTAssertEqual(process.executableURL?.path, "/bin/sh")
            started = process.arguments ?? []
        })
        XCTAssertEqual(started, ["-c", UpdateInstaller.swapScript, "sh", String(ProcessInfo.processInfo.processIdentifier), staged.path, bundle.path, "1",
                                 UpdateInstaller.stagingRoot.path, requirement, Paths.home(".Trash").path, tools.gatekeeper])
        XCTAssertNil(defaults.string(forKey: UpdateInstaller.stagedKey), "it is not applied twice")
        XCTAssertTrue(fm.fileExists(atPath: staged.path), "the swap still needs it")
    }

    /// The swap asks the real `codesign`, whatever was accepted before: an app no developer signed never lands.
    func testTheStartedSwapChecksAgain() async throws {
        let bundle = try installedApp(), tools = try tools()
        _ = try await stageUpdate(over: bundle, tools)
        let finished = Process()
        finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try finished.run()
        finished.waitUntilExit()
        var status: Int32 = -1
        XCTAssertTrue(UpdateInstaller.apply(bundle: bundle, relaunch: false, defaults: defaults, tools: tools) { process in
            process.arguments?[3] = String(finished.processIdentifier)
            try process.run()
            process.waitUntilExit()
            status = process.terminationStatus
        })
        XCTAssertEqual(status, 1)
        XCTAssertEqual(NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String, "1.0.0")
        XCTAssertFalse(fm.fileExists(atPath: UpdateInstaller.stagingRoot.path), "what was refused is deleted")
    }

    func testNothingStartsWithoutAnUpdateOrADeveloper() async throws {
        let bundle = try installedApp()
        func applies(_ tools: UpdateInstaller.Tools) -> Bool {
            UpdateInstaller.apply(bundle: bundle, relaunch: false, defaults: defaults, tools: tools) { _ in XCTFail("the swap was started") }
        }
        XCTAssertFalse(applies(try tools()), "nothing was staged")
        _ = try await stageUpdate(over: bundle, try tools())
        XCTAssertFalse(applies(UpdateInstaller.Tools()), "an ad hoc copy has no developer to compare with")
        XCTAssertNil(UpdateInstaller.pending(current: "1.0.0", defaults: defaults))
    }

    func testAnUpdateThatCouldNotStartIsTriedAgain() async throws {
        let bundle = try installedApp(), tools = try tools()
        _ = try await stageUpdate(over: bundle, tools)
        XCTAssertFalse(UpdateInstaller.apply(bundle: bundle, relaunch: false, defaults: defaults, tools: tools) { _ in throw CocoaError(.executableLoad) })
        XCTAssertEqual(UpdateInstaller.pending(current: "1.0.0", defaults: defaults)?.version, "9999.0.0")
    }
}

/// Answers every request to `update.test`, so that no test reaches the network.
private final class CannedDownload: URLProtocol {
    nonisolated(unsafe) static var answer: (status: Int, body: Data)? { didSet { requests = 0 } }
    nonisolated(unsafe) static var requests = 0

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "update.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests += 1
        guard let url = request.url, let answer = Self.answer,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
