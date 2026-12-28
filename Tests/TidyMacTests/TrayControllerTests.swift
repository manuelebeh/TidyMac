import AppKit
import XCTest
@testable import TidyMac

/// The menu bar item opens its panel and closes it. A press on it can reach TidyMac as a click elsewhere, which must not
/// close the panel just before the item's own action, or that action opens it again.
@MainActor
final class TrayControllerTests: XCTestCase {
    private let item = NSRect(x: 1200, y: 1080, width: 34, height: 37)

    func testAPressOnTheItemIsNotAClickElsewhere() {
        XCTAssertTrue(TrayController.isOnItem(NSPoint(x: 1217, y: 1098), frame: item))
        XCTAssertTrue(TrayController.isOnItem(NSPoint(x: 1217, y: 1117), frame: item), "the top row of the screen")
    }

    func testAClickAnywhereElseClosesThePanel() {
        XCTAssertFalse(TrayController.isOnItem(NSPoint(x: 1190, y: 1098), frame: item), "the item beside it")
        XCTAssertFalse(TrayController.isOnItem(NSPoint(x: 1240, y: 1098), frame: item), "the item on the other side")
        XCTAssertFalse(TrayController.isOnItem(NSPoint(x: 1217, y: 600), frame: item), "under the menu bar")
        XCTAssertFalse(TrayController.isOnItem(NSPoint(x: 1217, y: 1098), frame: nil), "no item in the menu bar")
    }
}
