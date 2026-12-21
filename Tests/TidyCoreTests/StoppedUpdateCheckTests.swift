import XCTest
@testable import TidyCore

/// Leaving Overview or pressing Stop cancels the update check. What it had found by then is not what there is to find.
/// No app is given to the check, so it asks nothing of the network, and Homebrew is played by a closure.
final class StoppedUpdateCheckTests: XCTestCase {
    private let suite = "StoppedUpdateCheckTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!

    override func setUp() { defaults = UserDefaults(suiteName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    /// Starts a full check, and cancels it once Homebrew was asked and has not answered.
    private func stopACheck() async {
        let asked = expectation(description: "Homebrew was asked")
        // `UserDefaults` is thread-safe, which not every SDK says. Swift 6.1 wants it in a box.
        let domain = Cancellation.Unchecked(defaults!)
        let check = Task {
            await ApplicationsEngine.updates(for: [], refreshHomebrew: false, defaults: domain.value) { _, _ in
                asked.fulfill()
                while !Cancellation.isRequested { usleep(10_000) }
                return Shell.Result(status: Shell.cancelledStatus, output: "")
            }
        }
        await fulfillment(of: [asked], timeout: 30)
        check.cancel()
        _ = await check.value
    }

    func testAStoppedCheckKeepsTheEarlierList() async {
        let earlier = AppFacts(updates: ["Notes Plus"], unused: ["/nonexistent/Old.app"], date: Date(timeIntervalSinceReferenceDate: 700_000_000))
        earlier.save(defaults: defaults)
        await stopACheck()
        XCTAssertEqual(AppFacts.load(defaults: defaults), earlier, "its date also says when the next check is due")
    }

    func testAStoppedFirstCheckRecordsNothing() async {
        await stopACheck()
        XCTAssertNil(AppFacts.load(defaults: defaults))
    }

    func testAFinishedCheckReplacesTheEarlierList() async throws {
        AppFacts(updates: ["Notes Plus"], unused: [], date: .distantPast).save(defaults: defaults)
        let start = Date()
        _ = await ApplicationsEngine.updates(for: [], refreshHomebrew: false, defaults: defaults) { _, _ in
            Shell.Result(status: 0, output: #"{"casks":[{"name":"iterm2","installed_versions":["3.4"],"current_version":"3.5"}]}"#)
        }
        let recorded = try XCTUnwrap(AppFacts.load(defaults: defaults))
        XCTAssertEqual(recorded.updates, ["iterm2"])
        XCTAssertGreaterThanOrEqual(recorded.date, start)
    }
}
