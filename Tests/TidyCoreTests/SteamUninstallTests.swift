import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Steam games

    private var steamHome: URL { tmp.appendingPathComponent("home") }
    private var steamapps: String { "home/Library/Application Support/Steam/steamapps" }

    private func record(_ id: String, _ dir: String) throws {
        let url = try write("\(steamapps)/appmanifest_\(id).acf", 0)
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"name\"\t\t\"A \\\"Game\\\"\"\n\t\"installdir\"\t\t\"\(dir)\"\n}\n"
            .write(to: url, atomically: true, encoding: .utf8)
    }

    private func game(_ dir: String = "Game", id: String = "com.acme.game") throws -> InstalledApp {
        _ = try bundle("\(steamapps)/common/\(dir)/Game.app", id: id)
        _ = try write("\(steamapps)/common/\(dir)/data.pak", 50_000)
        let apps = Uninstaller.installedApps(home: steamHome, system: tmp.appendingPathComponent("sys"), extraFolders: [])
        return try XCTUnwrap(apps.first { $0.url.lastPathComponent == "Game.app" })
    }

    private func steamLeftovers(_ app: InstalledApp) -> [Leftover] {
        Uninstaller.leftovers(for: app, installed: [app], home: steamHome, system: tmp.appendingPathComponent("sys"))
    }

    func testAGameTakesItsFolderRecordAndShaders() throws {
        try record("10", "Game")
        _ = try write("\(steamapps)/shadercache/10/s", 100)
        let app = try game()
        XCTAssertEqual(app.removalURL.lastPathComponent, "Game")
        XCTAssertEqual(Uninstaller.removalAction(for: app, home: steamHome), .trash(app.removalURL))
        XCTAssertGreaterThanOrEqual(Uninstaller.size(of: app), 50_000)
        let found = steamLeftovers(app)
        XCTAssertEqual(Set(found.map(\.url.lastPathComponent)), ["appmanifest_10.acf", "10"])
        XCTAssertTrue(found.allSatisfy(\.selected))
    }

    func testASharedFolderStays() throws {
        try record("10", "Game")
        try record("20", "game")
        let app = try game()
        XCTAssertEqual(app.removalURL, app.url)
        let found = steamLeftovers(app)
        XCTAssertEqual(found.map(\.url.lastPathComponent), ["Game"])
        XCTAssertEqual(found.first?.selected, false)
    }

    func testAFolderWithoutARecordStays() throws {
        let app = try game()
        XCTAssertEqual(app.removalURL, app.url)
        XCTAssertEqual(steamLeftovers(app).map(\.selected), [false])
    }

    func testAnAppOutsideTheLibraryIsUntouched() throws {
        let url = try bundle("home/Applications/Game/Game.app", id: "com.acme.game")
        let app = try XCTUnwrap(Uninstaller.app(at: url, home: steamHome))
        XCTAssertEqual(app.removalURL, url)
    }

    func testAGameWaitsForSteamToClose() async throws {
        try record("10", "Game")
        let app = try game()
        var folder = ResultItem.file(app.removalURL)
        folder.category = "uninstalled"
        let steam = AppTerminator.App(pid: 1, name: "Steam", bundleID: "com.valvesoftware.steam", bundleURL: nil)
        for running in [[steam], nil] {
            let report = await Executor.run([folder], home: steamHome, processes: { running }, space: nil)
            XCTAssertEqual(report.failed.count, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        }
        let report = await Executor.run([folder], fm: RemovingTrash(), home: steamHome, processes: { [] }, space: nil)
        XCTAssertTrue(report.failed.isEmpty, report.failed.first?.1 ?? "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url!.path))
    }

    func testAGameInstalledThereSinceTheScanKeepsTheFolder() async throws {
        try record("10", "Game")
        let app = try game()
        var folder = ResultItem.file(app.removalURL)
        folder.category = "uninstalled"
        try record("20", "Game")
        let report = await Executor.run([folder], fm: RemovingTrash(), home: steamHome, processes: { [] }, space: nil)
        XCTAssertEqual(report.failed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
    }

    func testAGameRemovedCanBePutBack() async throws {
        try record("10", "Game")
        let app = try game()
        let files = steamLeftovers(app).map { leftover -> ResultItem in
            var item = ResultItem.file(leftover.url, action: leftover.action)
            item.category = "leftovers"
            return item
        }
        var folder = ResultItem.file(app.removalURL)
        folder.category = "uninstalled"
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent("home/.Trash")
        let result = await Executor.run(files, after: folder, fm: fm, home: steamHome, processes: { [] }, space: nil)
        XCTAssertTrue(result.parentRemoved)
        XCTAssertTrue(PutBack.run(result.report.moved, home: steamHome).failed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertEqual(steamLeftovers(app).count, files.count)
    }
}
