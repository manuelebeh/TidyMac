import XCTest
@testable import TidyCore

final class UpdateChoiceTests: XCTestCase {
    func testAnUpdateOnAChannelOrForANewerSystemIsNotOffered() {
        func item(_ version: String, _ extra: String = "") -> String {
            "<item>\(extra)<enclosure url=\"https://example.com/a.zip\" sparkle:shortVersionString=\"\(version)\"/></item>"
        }
        let feed = "<rss><channel>" + item("2.0")
            + item("3.0", "<sparkle:channel>beta</sparkle:channel>")
            + item("4.0", "<sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>")
            + item("2.5", "<sparkle:minimumSystemVersion>11.0</sparkle:minimumSystemVersion>") + "</channel></rss>"
        XCTAssertEqual(AppcastParser.latest(in: Data(feed.utf8))?.version, "2.5")
    }

    func testACaskIsMatchedByTheAppItLinked() {
        let cask = ApplicationsEngine.HomebrewUpdate(token: "iterm2", current: "1", latest: "2")
        let app = InstalledApp(url: URL(fileURLWithPath: "/Applications/iTerm.app"), name: "iTerm", bundleID: nil, size: 0)
        XCTAssertTrue(cask.isSameApp(as: app) { _ in "iterm2" })
        XCTAssertFalse(cask.isSameApp(as: app) { _ in nil })
    }

    func testHomebrewIsRefreshedOnceADay() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        XCTAssertTrue(ApplicationsEngine.homebrewRefreshIsDue(now: now, defaults))
        XCTAssertFalse(ApplicationsEngine.homebrewRefreshIsDue(now: now.addingTimeInterval(3_600), defaults))
        XCTAssertTrue(ApplicationsEngine.homebrewRefreshIsDue(now: now.addingTimeInterval(90_000), defaults))
    }
}
