import XCTest
@testable import TidyCLI
@testable import TidyCore

final class ExploreTests: XCTestCase {
    private let fm = FileManager.default
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: tmp) }

    /// The temporary folder has two spellings, `/var` and `/private/var`.
    private func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    @discardableResult
    private func file(_ path: String, bytes: Int) throws -> URL {
        let url = tmp.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    func testSizesAndAges() {
        XCTAssertEqual(ByteSize(argument: "500M")?.bytes, 500_000_000)
        XCTAssertEqual(ByteSize(argument: "1.5gb")?.bytes, 1_500_000_000)
        XCTAssertEqual(ByteSize(argument: "1000")?.bytes, 1000)
        for wrong in ["", "M", "-1M", "ten", "1e30T"] { XCTAssertNil(ByteSize(argument: wrong), wrong) }
        XCTAssertEqual(Age(argument: "30d")?.seconds, 30 * 86_400)
        XCTAssertEqual(Age(argument: "1y")?.seconds, 365 * 86_400)
        for wrong in ["", "y", "0d", "-1d", "3", "3h"] { XCTAssertNil(Age(argument: wrong), wrong) }
    }

    func testAnalyzeFollowsWhatHoldsMostOfTheFolder() async throws {
        try file("a/b/big", bytes: 3_000_000)
        try file("a/small", bytes: 100_000)
        try file("other", bytes: 100_000)
        let report = await AnalyzeReport.make(tmp, depth: 2, top: 1, fullDiskAccess: true, version: nil)
        XCTAssertEqual(report.scanStatus, "complete")
        XCTAssertEqual(report.entries.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["a"])
        XCTAssertEqual(report.more, 1)
        XCTAssertEqual(report.entries[0].children.count, 1)
        XCTAssertEqual(report.entries[0].more, 1)
        XCTAssertEqual(report.culprit.map { URL(fileURLWithPath: $0.path).lastPathComponent }, "big")
    }

    func testAnalyzeStopsAtWhatMakesOneThing() async throws {
        try file("node_modules/package/big", bytes: 2_000_000)
        let report = await AnalyzeReport.make(tmp, depth: 1, top: 20, fullDiskAccess: true, version: nil)
        XCTAssertEqual(report.culprit.map { URL(fileURLWithPath: $0.path).lastPathComponent }, "node_modules")
    }

    func testAnalyzeNamesWhatItCannotRead() async throws {
        try file("locked/inside", bytes: 10)
        try file("open", bytes: 10)
        let locked = tmp.appendingPathComponent("locked")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let report = await AnalyzeReport.make(tmp, depth: 1, top: 20, fullDiskAccess: true, version: nil)
        XCTAssertEqual(report.unreadable.map(real), [real(locked.path)])
        XCTAssertEqual(report.scanStatus, "partial")
    }

    func testUninstallPreviewListsTheAppAndItsFilesWithoutRemovingThem() throws {
        let home = tmp.appendingPathComponent("home")
        let bundle = home.appendingPathComponent("Applications/Fixture.app")
        try file("home/Applications/Fixture.app/Contents/MacOS/Fixture", bytes: 10)
        let preferences = try file("home/Library/Preferences/com.zzfixture.app.plist", bytes: 10)
        let app = InstalledApp(url: bundle, name: "Fixture", bundleID: "com.zzfixture.app", size: 0)
        let leftovers = Uninstaller.leftovers(for: app, installed: [app], home: home,
                                              system: tmp.appendingPathComponent("system"))
        let open = [AppTerminator.App(pid: 1, name: "Fixture", bundleID: "com.zzfixture.app", bundleURL: bundle),
                    AppTerminator.App(pid: 2, name: "Other", bundleID: "com.zzfixture.other", bundleURL: nil)]
        let plan = UninstallPlan.make(app, size: 10, leftovers: leftovers, cask: "fixture", fullDiskAccess: true,
                                      version: nil, home: home, open: open)
        XCTAssertEqual(plan.running, ["Fixture"])
        XCTAssertEqual(plan.items.map { real($0.path) }, [bundle.path, preferences.path].map(real))
        XCTAssertEqual(plan.items.map(\.kind), ["app", "preferences"])
        XCTAssertEqual(plan.items.map(\.action), ["trash", "trash"])
        XCTAssertTrue(plan.items.allSatisfy { $0.refused == nil && $0.preselected })
        XCTAssertTrue(plan.text.contains("Nothing was removed"))
        XCTAssertTrue(plan.text.contains("Installed by Homebrew (fixture)"))
        XCTAssertTrue(fm.fileExists(atPath: bundle.path))
        XCTAssertTrue(fm.fileExists(atPath: preferences.path))
    }

    func testAppsAreFoundByNameOrBundleID() {
        let apps = ["Fixture", "Other"].map {
            InstalledApp(url: tmp.appendingPathComponent("\($0).app"), name: $0, bundleID: "com.zzfixture.\($0)", size: 0)
        }
        XCTAssertEqual(UninstallCommand.matches("fixture.app", in: apps).map(\.name), ["Fixture"])
        XCTAssertEqual(UninstallCommand.matches("com.zzfixture.other", in: apps).map(\.name), ["Other"])
        XCTAssertTrue(UninstallCommand.matches("Fix", in: apps).isEmpty)
    }
}
