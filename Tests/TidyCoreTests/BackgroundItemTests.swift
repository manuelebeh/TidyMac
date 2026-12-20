import XCTest
@testable import TidyCore

final class BackgroundItemTests: XCTestCase {
    func testDeveloperToolFoldersAreNotSuspicious() {
        func flagged(_ path: String) -> Bool { ProtectionEngine.isHiddenOrTemporary(path, home: "/Users/test") }
        XCTAssertFalse(flagged("/Users/test/.orbstack/bin/orbctl"))
        XCTAssertFalse(flagged("/Users/test/.local/bin/agent"))
        XCTAssertTrue(flagged("/Users/test/.local/.hidden/agent"))
        XCTAssertTrue(flagged("/Users/test/.updater/agent"))
        XCTAssertTrue(flagged("/Users/test/Library/.cache/agent"))
        XCTAssertTrue(flagged("/private/tmp/agent"))
    }

    func testLoginItemNamesKeepCommasAndLeaveTidyMacOut() {
        let output = "Notes, Inc. Helper\t/Applications/Helper.app\nTidyMac\t/Applications/TidyMac.app\nDock\t\n"
        XCTAssertEqual(PerformanceEngine.loginItems(output).map(\.name), ["Notes, Inc. Helper", "Dock"])
    }

    func testSandboxedSafariCookiesAreListed() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let folder = library.appendingPathComponent("Containers/com.apple.Safari/Data/Library/Cookies")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("Cookies.binarycookies"))
        let items = ProtectionEngine.privacyItems(library: library).items
        XCTAssertTrue(items.contains { $0.url?.path.hasSuffix("Data/Library/Cookies/Cookies.binarycookies") == true })
    }
}
