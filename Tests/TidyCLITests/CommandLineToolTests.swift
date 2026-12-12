import ArgumentParser
import XCTest
@testable import TidyCLI

final class CommandLineToolTests: XCTestCase {
    private func code(_ arguments: [String]) -> Int32? {
        do {
            _ = try TidyMacCommand.parseAsRoot(arguments)
            return nil
        } catch {
            return CommandLineTool.exitCode(for: error)
        }
    }

    func testWrongArgumentsExitWithTwo() {
        XCTAssertEqual(code(["clean", "--bogus"]), 2)
        XCTAssertEqual(code(["scan", "nothing"]), 2)
        XCTAssertEqual(code(["scan", "cleanup", "--check-updates"]), 2)
        XCTAssertEqual(code(["scan", "cleanup", "--path", "/tmp"]), 2)
        XCTAssertEqual(code(["scan", "clutter", "--path", "/nowhere"]), 2)
    }

    func testUninstallOptionsMakeSense() {
        XCTAssertEqual(code(["uninstall"]), 2)
        XCTAssertEqual(code(["uninstall", "--list", "Fixture"]), 2)
        XCTAssertEqual(code(["uninstall", "--list", "--yes"]), 2)
        XCTAssertEqual(code(["uninstall", "Fixture", "--dry-run", "--yes"]), 2)
        XCTAssertNil(code(["uninstall", "Fixture", "--dry-run"]))
        XCTAssertNil(code(["uninstall", "Fixture", "--yes", "--keep", "/a", "--include", "/b", "--homebrew"]))
    }

    func testReceiptCommands() {
        XCTAssertNil(code(["receipt"]))
        XCTAssertNil(code(["receipt", "list", "--json"]))
        XCTAssertNil(code(["receipt", "put-back", "12345678", "--yes", "--item", "/a"]))
        XCTAssertEqual(code(["receipt", "show"]), 2)
    }

    func testWrongSizesAgesAndDepthsAreRefused() {
        XCTAssertEqual(code(["large", "--min-size", "big"]), 2)
        XCTAssertEqual(code(["large", "--unused", "soon"]), 2)
        XCTAssertEqual(code(["analyze", "--depth", "6"]), 2)
        XCTAssertEqual(code(["duplicates", "/nowhere"]), 2)
    }

    func testCleanTakesOnlyKnownCategoriesAndNoYesWithADryRun() {
        XCTAssertNil(code(["clean"]))
        XCTAssertNil(code(["clean", "user-cache", "trash", "--dry-run", "--json"]))
        XCTAssertEqual(code(["clean", "no-such-category"]), 2)
        XCTAssertEqual(code(["clean", "--dry-run", "--yes"]), 2)
    }

    func testVersionExitsWithZero() {
        XCTAssertEqual(code(["--version"]), 0)
    }

    func testScanDefaultsToTheFullScan() throws {
        let command = try XCTUnwrap(TidyMacCommand.parseAsRoot(["scan"]) as? ScanCommand)
        XCTAssertEqual(command.module, .full)
        XCTAssertFalse(command.checkUpdates)
    }

    func testRootIsRefused() {
        XCTAssertNotNil(CommandLineTool.refusal(user: 0))
        XCTAssertNil(CommandLineTool.refusal(user: 501))
    }

    func testVersionIsTheTextOfTheEmbeddedSection() {
        XCTAssertEqual(ToolVersion.parse(Array("1.2.3".utf8)), "1.2.3")
        XCTAssertEqual(ToolVersion.parse(Array("1.0.0-rc.4\n".utf8)), "1.0.0-rc.4")
        XCTAssertEqual(ToolVersion.parse(Array(" 1.2.3 \0\0".utf8)), "1.2.3")
        XCTAssertNil(ToolVersion.parse([]))
        XCTAssertNil(ToolVersion.parse(Array(" \n\0".utf8)))
        XCTAssertNil(ToolVersion.parse([0xff, 0xfe, 0x31]))
    }

    /// A build outside `bundle.sh`, such as the tests, has no section and says so rather than guess.
    func testVersionIsUnknownWithoutTheSection() {
        XCTAssertNil(ToolVersion.current)
    }

    func testPressureNames() {
        XCTAssertEqual([1, 2, 4].map(StatusReport.pressure), ["normal", "high", "critical"])
    }
}
