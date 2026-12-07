import XCTest
@testable import TidyCore

final class LastOpenedTests: XCTestCase {
    func testSpotlightDateWinsOverTheAccessDate() {
        let read = Date(timeIntervalSince1970: 2_000), opened = Date(timeIntervalSince1970: 1_000)
        let file = ClutterEngine.FileInfo(url: URL(fileURLWithPath: "/nowhere/x"), size: 1, modified: opened, accessed: read)
        XCTAssertEqual(ClutterEngine.lastOpened(file, spotlight: { _ in opened }), opened)
        XCTAssertEqual(ClutterEngine.lastOpened(file, spotlight: { _ in nil }), read)
    }
}
