import XCTest
@testable import TidyCore

final class ReadOnlyUpdateCheckTests: XCTestCase {
    private func calls(refresh: Bool) -> [[String]] {
        var calls: [[String]] = []
        _ = ApplicationsEngine.homebrewUpdates(refresh: refresh) { arguments, _ in
            calls.append(arguments)
            return Shell.Result(status: 0, output: "")
        }
        return calls
    }

    func testFullCheckRefreshesHomebrewFirst() {
        let calls = calls(refresh: true)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.first?.suffix(3), ["brew", "update", "--quiet"])
        XCTAssertFalse(calls.joined().contains("HOMEBREW_NO_AUTO_UPDATE=1"))
    }

    func testReadOnlyCheckNeverRefreshesHomebrew() {
        let calls = calls(refresh: false)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.suffix(4), ["brew", "outdated", "--cask", "--json=v2"])
        XCTAssertEqual(calls.first?.contains("HOMEBREW_NO_AUTO_UPDATE=1"), true)
    }

    func testNothingElseRunsWithoutHomebrew() {
        var count = 0
        let found = ApplicationsEngine.homebrewUpdates(refresh: true) { _, _ in
            count += 1
            return Shell.Result(status: 127, output: "")
        }
        XCTAssertEqual(count, 1)
        XCTAssertTrue(found.isEmpty)
    }

    func testFullScanNeverAsksToRefreshHomebrew() {
        var asked = 0
        let due = { asked += 1; return true }
        XCTAssertFalse(ApplicationsEngine.refreshesHomebrew(check: .full, allowed: false, due: due))
        XCTAssertFalse(ApplicationsEngine.refreshesHomebrew(check: .readOnly, allowed: true, due: due))
        XCTAssertEqual(asked, 0, "a refusal must not note the time of a refresh that did not happen")
        XCTAssertTrue(ApplicationsEngine.refreshesHomebrew(check: .full, allowed: true, due: due))
        XCTAssertEqual(asked, 1)
    }
}
