import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Firefox history

    private var firefoxProfile: String { "Library/Application Support/Firefox/Profiles/abc.default" }
    private var firefoxLibrary: URL { tmp.appendingPathComponent("Library") }

    func testFirefoxHistoryIsNeverOffered() throws {
        _ = try write("\(firefoxProfile)/places.sqlite", 100)
        _ = try write("\(firefoxProfile)/cookies.sqlite", 100)
        let paths = ProtectionEngine.privacyItems(library: firefoxLibrary).items.flatMap { $0.action.paths }.map(\.lastPathComponent)
        XCTAssertFalse(paths.contains("places.sqlite"), "it holds the bookmarks")
        XCTAssertTrue(paths.contains("cookies.sqlite"))
    }

    func testFirefoxHistoryOpensFirefox() throws {
        _ = try write("\(firefoxProfile)/places.sqlite", 100)
        let app = URL(fileURLWithPath: "/Applications/Firefox.app")
        let items = ProtectionEngine.firefoxHistory(library: firefoxLibrary, app: { app }).items
        XCTAssertEqual(items.map(\.action), [.open(app)])
        XCTAssertEqual(items.first?.selectedByDefault, false)
        XCTAssertEqual(items.first?.removal, Removal.none)
    }

    func testNoFirefoxRowWithoutProfileOrApp() throws {
        let app = URL(fileURLWithPath: "/Applications/Firefox.app")
        XCTAssertTrue(ProtectionEngine.firefoxHistory(library: firefoxLibrary, app: { app }).isEmpty)
        _ = try write("\(firefoxProfile)/places.sqlite", 100)
        XCTAssertTrue(ProtectionEngine.firefoxHistory(library: firefoxLibrary, app: { nil }).isEmpty)
    }

    // MARK: Removing browser data

    private func cookiesItem() throws -> ResultItem {
        _ = try write("\(firefoxProfile)/cookies.sqlite", 100)
        var item = try XCTUnwrap(ProtectionEngine.privacyItems(library: firefoxLibrary).items.first)
        item.category = "privacy"
        return item
    }

    func testBrowserDataWaitsForItsBrowser() async throws {
        let item = try cookiesItem()
        let firefox = AppTerminator.App(pid: 1, name: "Firefox", bundleID: "org.mozilla.firefox", bundleURL: nil)
        XCTAssertEqual(AppTerminator.related(to: AppTerminator.removedURLs([item]), among: [firefox]), [firefox], "asked to quit")
        for running in [[firefox], nil] {
            let report = await Executor.run([item], home: tmp, processes: { running }, space: nil)
            XCTAssertEqual(report.failed.count, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.url!.path))
        }
    }

    func testDatabaseGoesWithItsJournals() async throws {
        let item = try cookiesItem()
        // Written after the scan, as a browser does when it quits.
        let wal = try write("\(firefoxProfile)/cookies.sqlite-wal", 100)
        let report = await Executor.run([item], fm: RemovingTrash(), home: tmp, processes: { [] }, space: nil)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.url!.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: wal.path))
    }

    func testChromeCookiesAreFoundInBothPlaces() throws {
        let profile = "Library/Application Support/Google/Chrome/Default"
        let old = try write("\(profile)/Cookies", 100), new = try write("\(profile)/Network/Cookies", 100)
        let paths = ProtectionEngine.privacyItems(library: firefoxLibrary).items.compactMap { $0.url?.path }
        XCTAssertEqual(Set(paths), [old.path, new.path])
    }

    func testOnlyOpeningRowsSayOpen() throws {
        let open = ResultItem(id: "o", title: "o", action: .open(tmp), selectedByDefault: false)
        let file = ResultItem.file(try write("a", 10))
        XCTAssertTrue([open].onlyOpens)
        XCTAssertFalse([open, file].onlyOpens)
        XCTAssertFalse([ResultItem]().onlyOpens)
    }
}

/// Removes instead of moving to the Trash, so tests leave the real one alone.
private final class RemovingTrash: FileManager {
    override func trashItem(at url: URL, resultingItemURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
        try removeItem(at: url)
    }
}
