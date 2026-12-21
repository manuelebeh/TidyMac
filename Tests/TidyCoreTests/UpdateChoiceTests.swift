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

    /// OBS's real feed lists a beta first and names its default channel "stable".
    func testAFeedThatNamesItsDefaultChannelStableIsStillOffered() {
        func item(_ version: String, _ channel: String) -> String {
            "<item><sparkle:channel>\(channel)</sparkle:channel><enclosure url=\"https://example.com/a.zip\" sparkle:shortVersionString=\"\(version)\" sparkle:version=\"\(version)\"/></item>"
        }
        let feed = "<rss><channel>" + item("33.1.0", "beta") + item("33.0.3", "stable") + item("33.0.2", "Stable") + "</channel></rss>"
        XCTAssertEqual(AppcastParser.latest(in: Data(feed.utf8))?.version, "33.0.3")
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

    // MARK: Gradual release

    private static let day: TimeInterval = 86_400
    private static let released = Date(timeIntervalSince1970: 1_800_000_000)

    private func feed(date: String? = nil, extra: String = "", interval: Int? = 86_400) -> String {
        func item(_ v: String, _ inner: String) -> String {
            "<item>\(inner)<enclosure url=\"https://example.com/a.zip\" sparkle:shortVersionString=\"\(v)\" sparkle:version=\"\(v)\"/></item>"
        }
        let stamp = date ?? {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "E, dd MMM yyyy HH:mm:ss Z"
            return f.string(from: Self.released)
        }()
        let phased = interval.map { "<sparkle:phasedRolloutInterval>\($0)</sparkle:phasedRolloutInterval>" } ?? ""
        return "<rss><channel>" + item("2.0", "") + item("3.0", "<pubDate>\(stamp)</pubDate>\(phased)\(extra)") + "</channel></rss>"
    }

    private func version(_ feed: String, group: Int, daysAfter: Double, host: String = "2.0") -> String? {
        let rollout = AppcastParser.Rollout(group: group, now: Self.released.addingTimeInterval(daysAfter * Self.day + 1), hostVersion: host)
        return AppcastParser.latest(in: Data(feed.utf8), rollout: rollout)?.version
    }

    func testAGradualReleaseWaitsForTheGroupOfThisMac() {
        let f = feed()
        // The first group has it at once, the last after six intervals; until then the version before is the answer.
        XCTAssertEqual(version(f, group: 0, daysAfter: 0), "3.0")
        XCTAssertEqual(version(f, group: 6, daysAfter: 0), "2.0")
        XCTAssertEqual(version(f, group: 6, daysAfter: 5), "2.0")
        XCTAssertEqual(version(f, group: 6, daysAfter: 6), "3.0")
        XCTAssertEqual(version(f, group: 3, daysAfter: 3), "3.0")
        // Without a group to go by, the feed is read as it was.
        XCTAssertEqual(AppcastParser.latest(in: Data(f.utf8))?.version, "3.0")
    }

    func testACriticalUpdateOrAFeedWithNoUsableDateGoesToEveryone() {
        XCTAssertEqual(version(feed(extra: "<sparkle:criticalUpdate/>"), group: 6, daysAfter: 0), "3.0")
        let below = feed(extra: "<sparkle:criticalUpdate sparkle:version=\"2.5\"/>")
        XCTAssertEqual(version(below, group: 6, daysAfter: 0, host: "2.0"), "3.0")
        XCTAssertEqual(version(below, group: 6, daysAfter: 0, host: "2.7"), "2.0", "a version past the critical one waits like the others")
        XCTAssertEqual(version(feed(date: "Sun December 20 19:00:36 2026"), group: 6, daysAfter: 0), "3.0")
        XCTAssertEqual(version(feed(interval: nil), group: 6, daysAfter: 0), "3.0")
    }

    func testTheGroupIsTheNumberSparkleKeptModuloSeven() throws {
        let domain = "TidyMacTests.sparkle.\(UUID().uuidString)"
        let app = InstalledApp(url: FileManager.default.temporaryDirectory.appendingPathComponent("None.app"), name: "None", bundleID: domain, size: 0)
        XCTAssertEqual(AppcastParser.updateGroup(of: app), 6, "never asked: the last group")
        CFPreferencesSetAppValue("SUUpdateGroupIdentifier" as CFString, NSNumber(value: UInt32(4_000_000_003)), domain as CFString)
        defer { CFPreferencesSetAppValue("SUUpdateGroupIdentifier" as CFString, nil, domain as CFString) }
        XCTAssertEqual(AppcastParser.updateGroup(of: app), Int(UInt32(4_000_000_003) % 7))
    }

    func testOnlyStoreLinksAreOpenedForAnAppStoreUpdate() {
        for ok in ["https://apps.apple.com/app/id1", "macappstore://apps.apple.com/app/id1", "itms-apps://itunes.apple.com/app/id1"] {
            XCTAssertTrue(ApplicationsEngine.opensAsStorePage(URL(string: ok)!), ok)
        }
        for refused in ["http://example.com", "javascript:alert(1)", "ssh://host", "x-man-page://ls", "file:///Applications/Calculator.app"] {
            XCTAssertFalse(ApplicationsEngine.opensAsStorePage(URL(string: refused)!), refused)
        }
    }
}
