import XCTest
@testable import TidyCore

/// What an update is refused for, before anything replaces the app. These describe the code as it is.
///
/// The last step, an update that is accepted, is not covered: it takes an app notarized for the same developer as the
/// running copy, which no test can make.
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
