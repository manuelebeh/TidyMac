import XCTest
@testable import TidyCore

extension TidyCoreTests {
    func testMenuBarAppsAreAskedToQuitButNotTheSystemOnes() {
        func asked(dock: Bool, background: Bool = false, _ id: String, _ path: String) -> Bool {
            AppTerminator.canBeAsked(hasDockIcon: dock, isBackgroundOnly: background, bundleID: id, bundleURL: URL(fileURLWithPath: path))
        }
        XCTAssertTrue(asked(dock: true, "com.acme.app", "/Applications/Acme.app"))
        XCTAssertTrue(asked(dock: false, "com.acme.menu", "/Applications/Menu.app"))
        XCTAssertTrue(asked(dock: true, "com.apple.TextEdit", "/System/Applications/TextEdit.app"))
        XCTAssertFalse(asked(dock: false, "com.apple.controlcenter", "/System/Library/CoreServices/ControlCenter.app"))
        XCTAssertFalse(asked(dock: true, "com.apple.finder", "/System/Library/CoreServices/Finder.app"))
        XCTAssertFalse(asked(dock: false, background: true, "com.acme.agent", "/Applications/Agent.app"))
    }
}
