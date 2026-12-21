import XCTest
@testable import TidyCore

final class SmallDefectTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: tmp) }

    func testOnlyTheHomeFolderIsAbbreviated() {
        XCTAssertEqual(Paths.abbreviate(Paths.home), "~")
        XCTAssertEqual(Paths.abbreviate(Paths.home("a")), "~/a")
        let neighbour = URL(fileURLWithPath: Paths.home.path + "er/a")
        XCTAssertEqual(Paths.abbreviate(neighbour), neighbour.path)
    }

    func testTwoDevicesWithTheSameNameEachKeepALatestBackup() throws {
        for (folder, device) in [("a", "first"), ("b", "second")] {
            let backup = tmp.appendingPathComponent("Application Support/MobileSync/Backup/" + folder)
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            let info: NSDictionary = ["Device Name": "iPhone", "Unique Identifier": device, "Last Backup Date": Date()]
            try info.write(to: backup.appendingPathComponent("Info.plist"))
        }
        let items = CleanupEngine.iosBackups(library: tmp).items
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.map(\.badge)).count, 1)
        XCTAssertNotNil(items.first?.badge)
    }

    /// An old backup can be the only copy of what was since deleted from the device.
    func testNoDeviceBackupIsTickedOrCalledSafe() throws {
        for (folder, age) in [("old", 400.0), ("older", 800.0), ("latest", 1.0)] {
            let backup = tmp.appendingPathComponent("Application Support/MobileSync/Backup/" + folder)
            try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
            let info: NSDictionary = ["Device Name": "iPhone", "Unique Identifier": "one", "Last Backup Date": Date(timeIntervalSinceNow: -age * 86_400)]
            try info.write(to: backup.appendingPathComponent("Info.plist"))
        }
        let items = CleanupEngine.iosBackups(library: tmp).items
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.filter { $0.badge != nil }.compactMap(\.url?.lastPathComponent), ["latest"])
        for item in items {
            XCTAssertFalse(item.selectedByDefault, item.url?.lastPathComponent ?? "")
            XCTAssertEqual(item.level, .review, item.url?.lastPathComponent ?? "")
        }
    }

    func testOnlyALocalDockerEngineIsCleaned() {
        XCTAssertTrue(CleanupEngine.isLocalDocker("unix:///var/run/docker.sock\n"))
        for endpoint in ["ssh://me@server", "tcp://10.0.0.1:2376", ""] {
            XCTAssertFalse(CleanupEngine.isLocalDocker(endpoint), endpoint)
        }
    }

    func testAFinalVersionIsAnnouncedAfterItsReleaseCandidate() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func announces(_ version: String) -> Bool {
            SelfUpdate.shouldAnnounce(SelfUpdate.Release(version: version, page: SelfUpdate.page(of: version)), defaults)
        }
        XCTAssertTrue(announces("1.0.0-rc.2"))
        XCTAssertFalse(announces("1.0.0-rc.2"))
        XCTAssertTrue(announces("1.0.0"))
        XCTAssertFalse(announces("1.0.0-rc.3"))
    }

    func testInstallersAreNeverPreselected() throws {
        try Data("image".utf8).write(to: tmp.appendingPathComponent("App.dmg"))
        let items = ApplicationsEngine.unusedInstallers(downloads: tmp).items
        XCTAssertEqual(items.map(\.selectedByDefault), [false])
    }
}
