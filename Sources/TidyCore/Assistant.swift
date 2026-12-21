import Foundation

/// What the Assistant knows about installed apps: pending updates and apps not opened for six months.
/// Both are slow to read (network, Spotlight), so every update check records them and History reads the copy.
public struct AppFacts: Codable, Sendable, Equatable {
    static let key = "TidyMac.appFacts"

    /// Names of the apps with an update.
    public var updates: [String]
    /// Paths of the unused apps, so an app uninstalled since the check no longer counts.
    public var unused: [String]
    public var date: Date
    /// What each source of updates last answered, used when it stays silent. nil in a record of an earlier version.
    var answers: [String: Answer]?
    /// Whether nothing on the network answered. The next check then comes sooner.
    var offline: Bool?

    struct Answer: Codable, Sendable, Equatable {
        /// The version that was installed, by path of an app or name of a Homebrew cask.
        var found: [String: String]
        var date: Date
    }

    /// How long the last answer of a source that stays silent is still worth showing.
    static let answerLifetime: TimeInterval = 7 * 86_400

    public init(updates: [String], unused: [String], date: Date = Date()) {
        self.updates = updates; self.unused = unused; self.date = date
    }

    public var unusedCount: Int { unused.filter { FileManager.default.fileExists(atPath: $0) }.count }

    public static func load(defaults: UserDefaults = .standard) -> AppFacts? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AppFacts.self, from: $0) }
    }

    public func save(defaults: UserDefaults = .standard) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.key) }
    }

    /// A source that was asked and stayed silent keeps its last answer for a week. The others replace theirs.
    static func record(apps: [InstalledApp], feeds: ApplicationsEngine.Answer<ApplicationsEngine.Update>,
                       appStore: ApplicationsEngine.Answer<ApplicationsEngine.Update>,
                       homebrew: ApplicationsEngine.Answer<ApplicationsEngine.HomebrewUpdate>,
                       now: Date = Date(), defaults: UserDefaults = .standard) {
        let earlier = load(defaults: defaults)?.answers ?? [:]
        var answers: [String: Answer] = [:]
        func keep<Found>(_ source: String, _ answer: ApplicationsEngine.Answer<Found>, _ entry: (Found) -> (String, String)) -> [String: String] {
            switch answer {
            case .notAsked: break
            case .found(let found): answers[source] = Answer(found: Dictionary(found.map(entry), uniquingKeysWith: { first, _ in first }), date: now)
            case .silent: answers[source] = earlier[source].flatMap { now.timeIntervalSince($0.date) < answerLifetime ? $0 : nil }
            }
            return answers[source]?.found ?? [:]
        }
        let versions = keep("feeds", feeds) { ($0.app.url.path, $0.current) }
            .merging(keep("appStore", appStore) { ($0.app.url.path, $0.current) }) { first, _ in first }
        let casks = keep("homebrew", homebrew) { ($0.token, $0.current) }.keys.sorted()
        // An app Homebrew can upgrade is counted once, whichever of the two answers is the older one.
        let named = apps.filter { app in
            // Another version than the one an update was for: it was installed since.
            guard let version = versions[app.url.path],
                  version == ApplicationsEngine.info(of: app).flatMap(ApplicationsEngine.version(in:)) ?? "0" else { return false }
            return !casks.contains { ApplicationsEngine.HomebrewUpdate(token: $0, current: "", latest: "").isSameApp(as: app) }
        }
        var facts = AppFacts(updates: named.map(\.name) + casks,
                             unused: apps.filter { $0.kind == .app && $0.isUnused() }.map(\.url.path), date: now)
        facts.answers = answers
        switch (feeds, appStore) {
        case (.silent, .silent), (.silent, .notAsked), (.notAsked, .silent): facts.offline = true
        case (.found, _), (_, .found), (.notAsked, .notAsked): break
        }
        facts.save(defaults: defaults)
    }

    /// Once a day, or after an hour when nothing on the network answered: the servers that did are not asked again sooner.
    func isStale(now: Date = Date()) -> Bool { now.timeIntervalSince(date) >= (offline == true ? 3_600 : 86_400) }

    /// Runs the update check when the last one that finished is stale. It sends App Store IDs to Apple's lookup API.
    public static func refreshIfStale(now: Date = Date()) async {
        if let last = load(), !last.isStale(now: now) { return }
        _ = await ApplicationsEngine.updates(for: Uninstaller.installedApps())
    }
}

/// Recommendations put aside with "Skip for now" or "Hide All". They come back the next day.
public struct SkippedRecommendations: Codable, Equatable, Sendable {
    static let key = "TidyMac.skippedRecommendations"
    public var until: [String: Date] = [:]
    public init() {}

    public static func load(defaults: UserDefaults = .standard) -> SkippedRecommendations {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SkippedRecommendations.self, from: $0) } ?? SkippedRecommendations()
    }

    public func save(defaults: UserDefaults = .standard) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.key) }
    }

    public mutating func skip(_ ids: [String], now: Date = Date()) {
        until = until.filter { $0.value > now }
        for id in ids { until[id] = SystemMonitor.IgnoreOption.untilTomorrow.until(from: now) }
    }

    public func visible(_ recs: [MacHealth.Recommendation], now: Date = Date()) -> [MacHealth.Recommendation] {
        recs.filter { (until[$0.id] ?? .distantPast) <= now }
    }
}
