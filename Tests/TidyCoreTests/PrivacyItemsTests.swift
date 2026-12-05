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
}
