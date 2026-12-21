import XCTest
@testable import TidyCore

/// An update check that could not ask everybody is not one that found nothing. The apps, the network and Homebrew
/// are played: no server is asked and no `brew` runs.
final class FailedUpdateCheckTests: XCTestCase {
    private let suite = "FailedUpdateCheckTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var tmp: URL!

    override func setUpWithError() throws {
        defaults = UserDefaults(suiteName: suite)
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private typealias Brew = @Sendable ([String], TimeInterval) -> Shell.Result
    private static let offline: ApplicationsEngine.Fetch = { _ in throw URLError(.notConnectedToInternet) }
    private static let noHomebrew: Brew = { _, _ in Shell.Result(status: 127, output: "") }
    private static let brokenHomebrew: Brew = { _, _ in Shell.Result(status: 1, output: "") }
    private static let outdatedCask: Brew = { _, _ in
        Shell.Result(status: 0, output: #"{"casks":[{"name":"some-cask","installed_versions":["3.4"],"current_version":"3.5"}]}"#)
    }

    /// Version 2.0 of everything, from a Sparkle feed and from the App Store. `silent` names the hosts that do not answer.
    private static func online(silent: String...) -> ApplicationsEngine.Fetch {
        { url in
            let host = url.host ?? ""
            if silent.contains(host) { throw URLError(.timedOut) }
            guard host == "itunes.apple.com" else {
                return Data(#"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><enclosure url="https://feed.invalid/a.zip" sparkle:version="2.0" sparkle:shortVersionString="2.0"/></item></channel></rss>"#.utf8)
            }
            let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "bundleId" }?.value ?? ""
            let results = ids.split(separator: ",").map { ["trackId": 1, "version": "2.0", "bundleId": String($0)] as [String: Any] }
            return try JSONSerialization.data(withJSONObject: ["results": results])
        }
    }

    /// An app, with a Sparkle feed on `feed` or from the App Store.
    private func app(_ name: String, feed: String? = nil, version: String = "1.0") throws -> InstalledApp {
        let url = tmp.appendingPathComponent("\(name).app"), id = "com.zzfixture.\(UUID().uuidString)"
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        var info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
        info["SUFeedURL"] = feed.map { "https://\($0)/appcast.xml" }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        var app = InstalledApp(url: url, name: name, bundleID: id, size: 0)
        if feed == nil { app.store = .appStore }
        return app
    }

    /// Runs a full check and returns what is then known.
    private func check(_ apps: [InstalledApp], _ fetch: @escaping ApplicationsEngine.Fetch, _ brew: @escaping Brew = noHomebrew) async throws -> AppFacts {
        _ = await ApplicationsEngine.updates(for: apps, refreshHomebrew: false, defaults: defaults, runBrew: brew, fetch: fetch)
        return try XCTUnwrap(AppFacts.load(defaults: defaults))
    }

    // MARK: A source that stays silent

    func testACheckWithoutANetworkKeepsWhatWasFound() async throws {
        let apps = [try app("Notes Plus", feed: "a.invalid"), try app("Store App")]
        let first = try await check(apps, Self.online())
        XCTAssertEqual(first.updates, ["Notes Plus", "Store App"])
        let second = try await check(apps, Self.offline)
        XCTAssertEqual(second.updates, ["Notes Plus", "Store App"])
    }

    func testASilentAppStoreKeepsItsAnswerAndTheFeedsReplaceTheirs() async throws {
        let store = try app("Store App"), old = try app("Old", feed: "a.invalid"), new = try app("New", feed: "a.invalid")
        _ = try await check([store, old], Self.online())
        let second = try await check([store, new], Self.online(silent: "itunes.apple.com"))
        XCTAssertEqual(second.updates, ["Store App", "New"])
        XCTAssertNil(second.offline, "a feed answered: it is not asked again before tomorrow")
    }

    func testABrokenHomebrewKeepsItsAnswer() async throws {
        let app = try app("Notes Plus", feed: "a.invalid")
        _ = try await check([], Self.online(), Self.outdatedCask)
        let second = try await check([app], Self.online(), Self.brokenHomebrew)
        XCTAssertEqual(second.updates, ["Notes Plus", "some-cask"])
        let removed = try await check([app], Self.online(), Self.noHomebrew)
        XCTAssertEqual(removed.updates, ["Notes Plus"], "a Mac without Homebrew has no cask to upgrade")
    }

    func testAnAppHomebrewUpgradesIsCountedOnceWhenHomebrewIsSilent() async throws {
        let app = try app("Some Cask", feed: "a.invalid")
        for brew in [Self.outdatedCask, Self.brokenHomebrew] {
            let facts = try await check([app], Self.online(), brew)
            XCTAssertEqual(facts.updates, ["some-cask"])
        }
    }

    func testOneDeadFeedDoesNotKeepTheOthersFromAnswering() async throws {
        let apps = [try app("Alive", feed: "a.invalid"), try app("Dead", feed: "dead.invalid")]
        let facts = try await check(apps, Self.online(silent: "dead.invalid"))
        XCTAssertEqual(facts.updates, ["Alive"])
        XCTAssertNil(facts.offline)
    }

    func testAnAppRemovedSinceIsNotKept() async throws {
        let gone = try app("Gone", feed: "a.invalid"), here = try app("Here", feed: "a.invalid")
        _ = try await check([gone, here], Self.online())
        let second = try await check([here], Self.offline)
        XCTAssertEqual(second.updates, ["Here"])
    }

    func testAnAppUpdatedSinceIsNotKept() async throws {
        let store = try app("Store App"), feed = try app("Notes Plus", feed: "a.invalid")
        _ = try await check([store, feed], Self.online())
        // The same place, one version later.
        let updated = try app("Store App", version: "2.0")
        XCTAssertEqual(updated.url.path, store.url.path)
        let second = try await check([updated, feed], Self.offline)
        XCTAssertEqual(second.updates, ["Notes Plus"])
    }

    func testAServerInTroubleIsSilentAndAFeedThatIsGoneIsNot() {
        for status in [200, 304, 403, 404, 410] { XCTAssertTrue(ApplicationsEngine.isAnAnswer(status: status), "\(status)") }
        for status in [429, 500, 503] { XCTAssertFalse(ApplicationsEngine.isAnAnswer(status: status), "\(status)") }
    }

    func testAReadOnlyCheckWritesNoPreferences() async throws {
        let group = await ApplicationsEngine.updates(for: [try app("Notes Plus", feed: "a.invalid")], check: .readOnly, defaults: defaults,
                                                     runBrew: Self.brokenHomebrew, fetch: Self.online())
        XCTAssertEqual(group.items.map(\.title), ["Notes Plus"])
        XCTAssertNil(defaults.object(forKey: AppFacts.key))
        XCTAssertNil(defaults.object(forKey: ApplicationsEngine.homebrewRefreshedKey))
    }

    func testTheLastAnswerIsDroppedAfterAWeekOfSilence() throws {
        let app = try app("Notes Plus", feed: "a.invalid"), start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        func names(after days: Double, _ feeds: ApplicationsEngine.Answer<ApplicationsEngine.Update>) -> [String]? {
            AppFacts.record(apps: [app], feeds: feeds, appStore: .notAsked, homebrew: .notAsked, now: start.addingTimeInterval(days * 86_400), defaults: defaults)
            return AppFacts.load(defaults: defaults)?.updates
        }
        XCTAssertEqual(names(after: 0, .found([.init(app: app, current: "1.0", latest: "2.0", download: nil)])), ["Notes Plus"])
        XCTAssertEqual(names(after: 6, .silent), ["Notes Plus"])
        XCTAssertEqual(names(after: 7, .silent), [], "silence does not make the answer any newer")
    }

    // MARK: When the next check is due

    func testTheNextCheckComesSoonerOnlyWhenNothingOnTheNetworkAnswered() async throws {
        let app = try app("Notes Plus", feed: "a.invalid")
        func stale(_ facts: AppFacts, after hours: Double) -> Bool { facts.isStale(now: facts.date.addingTimeInterval(hours * 3_600)) }
        let offline = try await check([app], Self.offline)
        XCTAssertFalse(stale(offline, after: 0.9))
        XCTAssertTrue(stale(offline, after: 1))
        for facts in [try await check([app], Self.online()), try await check([app], Self.online(), Self.brokenHomebrew),
                      try await check([], Self.offline)] {
            XCTAssertFalse(stale(facts, after: 23.9))
            XCTAssertTrue(stale(facts, after: 24))
        }
    }

    func testARecordOfAnEarlierVersionStillLoads() throws {
        defaults.set(Data(#"{"updates":["Notes Plus"],"unused":[],"date":700000000}"#.utf8), forKey: AppFacts.key)
        let facts = try XCTUnwrap(AppFacts.load(defaults: defaults))
        XCTAssertEqual(facts.updates, ["Notes Plus"])
        XCTAssertFalse(facts.isStale(now: Date(timeIntervalSinceReferenceDate: 700_000_000 + 7_200)))
    }

    // MARK: Homebrew's package list

    /// Whether the next check, right after, runs `brew update`.
    private func nextCheckRefreshes() async -> Bool {
        let calls = Calls()
        _ = await ApplicationsEngine.updates(for: [], defaults: defaults) { arguments, _ in
            calls.add(arguments)
            return Shell.Result(status: 0, output: #"{"casks":[]}"#)
        }
        return calls.all.contains { $0.contains("update") }
    }

    func testAStoppedRefreshOfHomebrewIsNotTheOneOfTheDay() async {
        let asked = expectation(description: "Homebrew was asked to refresh")
        // `UserDefaults` is thread-safe, which not every SDK says. Swift 6.1 wants it in a box.
        let domain = Cancellation.Unchecked(defaults!)
        let check = Task {
            await ApplicationsEngine.updates(for: [], defaults: domain.value) { arguments, _ in
                if arguments.contains("update") { asked.fulfill() }
                while !Cancellation.isRequested { usleep(10_000) }
                return Shell.Result(status: Shell.cancelledStatus, output: "")
            }
        }
        await fulfillment(of: [asked], timeout: 30)
        check.cancel()
        _ = await check.value
        // The check gives up at once, and Homebrew ends a moment later.
        for _ in 0..<3_000 where defaults.object(forKey: ApplicationsEngine.homebrewRefreshedKey) != nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let refreshes = await nextCheckRefreshes()
        XCTAssertTrue(refreshes)
    }

    func testAFailedRefreshOfHomebrewIsNotTheOneOfTheDay() async {
        _ = await ApplicationsEngine.updates(for: [], defaults: defaults) { arguments, _ in
            arguments.contains("update") ? Shell.Result(status: 1, output: "") : Shell.Result(status: 0, output: #"{"casks":[]}"#)
        }
        let refreshes = await nextCheckRefreshes()
        XCTAssertTrue(refreshes)
    }

    func testAFinishedRefreshOfHomebrewIsTheOneOfTheDay() async {
        let first = await nextCheckRefreshes(), second = await nextCheckRefreshes()
        XCTAssertTrue(first)
        XCTAssertFalse(second)
    }
}

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [[String]] = []
    func add(_ call: [String]) { lock.lock(); kept.append(call); lock.unlock() }
    var all: [[String]] { lock.lock(); defer { lock.unlock() }; return kept }
}
