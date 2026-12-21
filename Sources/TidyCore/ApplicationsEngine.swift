import AppKit
import CoreServices
import Foundation

/// Applications module: Updater (Sparkle appcasts and the App Store), File Leftovers, installers in Downloads.
/// The Uninstaller itself is interactive and lives in `Uninstaller`.
public struct ApplicationsEngine: ScanEngine {
    /// How far the search for updates may go.
    public enum UpdateCheck: Sendable {
        /// No search: no network and no Homebrew.
        case off
        /// Looks for updates without refreshing Homebrew's package list or remembering what it found.
        case readOnly
        case full
    }

    let updateCheck: UpdateCheck
    public init(updates: UpdateCheck = .full) { updateCheck = updates }

    public func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup] {
        guard let apps = await readInBackground({ Uninstaller.installedApps() }) else { return [] }
        var updates: [ResultGroup] = []
        if updateCheck != .off {
            progress(String(localized: "Checking for updates"))
            updates = [await Self.updates(for: apps, check: updateCheck)]
        }
        progress(String(localized: "Looking for leftovers"))
        guard let leftovers = await readInBackground({ Self.leftovers(installed: apps) }) else { return [] }
        progress(String(localized: "Looking for installers"))
        guard let installers = await readInBackground({ Self.unusedInstallers() }) else { return [] }
        return (updates + [leftovers, installers]).filter { !$0.isEmpty }
    }

    // MARK: Updater

    /// Where an update comes from: the developer's Sparkle feed or the App Store.
    public enum UpdateSource: String, Sendable {
        case developer = "Developer", appStore = "App Store"

        public var title: String { self == .developer ? String(localized: "Developer") : "App Store" }
    }

    public struct Update: Sendable {
        public let app: InstalledApp
        public let current: String
        public let latest: String
        public let download: URL?
        public var source: UpdateSource = .developer
        /// App Store only: the update's size in bytes.
        public var size: Int64?
    }

    /// `updates(for:)` for every installed app. Nil when it is stopped before the apps are known.
    static func updatesForInstalledApps(check: UpdateCheck = .full, refreshHomebrew: Bool = true) async -> ResultGroup? {
        guard let apps = await readInBackground({ Uninstaller.installedApps() }) else { return nil }
        return await updates(for: apps, check: check, refreshHomebrew: refreshHomebrew)
    }

    /// Sparkle feeds, the App Store and Homebrew, checked side by side.
    /// `refreshHomebrew: false` reads Homebrew's list as it is: the Full Scan does that, so it never runs `brew update`.
    /// Where an App Store update may send the user: a web page or a store link, whatever Apple's answer holds.
    static func opensAsStorePage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["https", "macappstore", "itms-apps"].contains(scheme)
    }

    /// What an address answers. A test gives its own.
    typealias Fetch = @Sendable (URL) async throws -> Data
    static let download: Fetch = {
        let (data, response) = try await URLSession.shared.data(from: $0)
        if let status = (response as? HTTPURLResponse)?.statusCode, !isAnAnswer(status: status) { throw URLError(.badServerResponse) }
        return data
    }

    /// A server in trouble, or that has had enough of us, says nothing about updates. A feed that is gone does: it has none.
    static func isAnAnswer(status: Int) -> Bool { status < 500 && status != 429 }

    /// What an app says of itself now. `Bundle` keeps its first answer for as long as TidyMac runs, and would not see that
    /// the app was updated. It is asked only when the disk names no version, as for an iPhone app in its wrapper.
    static func info(of app: InstalledApp) -> [String: Any]? {
        let info = CFBundleCopyInfoDictionaryInDirectory(app.url as CFURL) as? [String: Any]
        return info.flatMap { version(in: $0) } == nil ? Bundle(url: app.url)?.infoDictionary : info
    }

    /// The version of an app as an update shows it.
    static func version(in info: [String: Any]) -> String? {
        info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String
    }

    /// What one source of updates said. One that was asked and stayed silent did not say that there is nothing.
    enum Answer<Found: Sendable>: Sendable {
        case notAsked, silent, found([Found])

        var found: [Found] {
            switch self {
            case .notAsked, .silent: return []
            case .found(let found): return found
            }
        }
    }

    static func updates(for apps: [InstalledApp], check: UpdateCheck = .full, refreshHomebrew: Bool = true, defaults: UserDefaults = .standard,
                        runBrew: @escaping @Sendable ([String], TimeInterval) -> Shell.Result = { Shell.run("/usr/bin/env", $0, timeout: $1) },
                        fetch: @escaping Fetch = download) async -> ResultGroup {
        // Preferences can be used from any thread, which their type does not say.
        let preferences = Cancellation.Unchecked(defaults)
        async let sparkle = sparkleUpdates(for: apps, fetch: fetch)
        async let store = appStoreUpdates(for: apps, fetch: fetch)
        // `brew update` can take a while, or hang without a network.
        async let brew = withDeadline(120) { () -> Answer<HomebrewUpdate> in
            var silent = false
            let casks = homebrewUpdates(refresh: refreshesHomebrew(check: check, allowed: refreshHomebrew, due: { homebrewRefreshIsDue(preferences.value) }), run: runBrew, onFailure: {
                switch $0 {
                case .refresh: forgetHomebrewRefresh(preferences.value)
                case .list: silent = true
                }
            })
            return silent ? .silent : .found(casks)
        }
        let homebrew = await brew ?? .silent, feeds = await sparkle, appStore = await store
        let casks = homebrew.found
        // An app Homebrew can upgrade is listed once, with the entry that does the work.
        let found = await readInBackground { [feeds, appStore] in
            (feeds.found + appStore.found).filter { u in !casks.contains { $0.isSameApp(as: u.app) } }
        } ?? []
        // A check that was stopped found nothing, or only a part: recorded, it would pass for today's.
        // It reads the disk and Spotlight, off the task pool.
        if check == .full, !Task.isCancelled {
            _ = await readInBackground { AppFacts.record(apps: apps, feeds: feeds, appStore: appStore, homebrew: homebrew, defaults: preferences.value) }
        }
        var items = found.sorted { $0.app.name < $1.app.name }.map { u in
            // Sparkle apps install their own updates when opened; App Store updates open the app's store page.
            let target = u.source == .appStore ? u.download.flatMap { opensAsStorePage($0) ? $0 : nil } ?? u.app.url : u.app.url
            let size = u.size.map { " · " + FileSize.format($0) } ?? ""
            return ResultItem(id: "update:\(u.app.url.path)", title: u.app.name,
                              subtitle: "\(u.current) → \(u.latest) · \(u.source.title)\(size)",
                              url: u.app.url, action: .open(target), selectedByDefault: false, badge: u.latest)
        }
        items += casks.sorted { $0.token < $1.token }.map(\.item)
        return ResultGroup(id: "updates", title: String(localized: "App Updater"),
                           description: String(localized: "Apps with a newer version from their developer, the App Store or Homebrew."),
                           symbol: "arrow.down.app", items: items, verb: String(localized: "to update"))
    }

    /// A cask Homebrew would upgrade. Casks that update themselves are left to their own updater, as `brew` does.
    struct HomebrewUpdate: Sendable, Equatable {
        let token: String
        let current: String
        let latest: String

        var item: ResultItem {
            ResultItem(id: "update:brew:\(token)", title: token, subtitle: "\(current) → \(latest) · Homebrew",
                       action: .run(Command("/usr/bin/env", "HOMEBREW_NO_ANALYTICS=1", "brew", "upgrade", "--cask", token), admin: false),
                       selectedByDefault: false, badge: latest)
        }

        /// By the app the cask linked, as a token need not be the app's name ("iterm2" installs iTerm).
        func isSameApp(as app: InstalledApp, owner: (URL) -> String? = { HomebrewCask.owner(of: $0)?.token }) -> Bool {
            token == app.name.lowercased().replacingOccurrences(of: " ", with: "-") || token == owner(app.url)
        }
    }

    /// Whether this check runs `brew update`. `due` is asked last, because it notes the time when it says yes.
    static func refreshesHomebrew(check: UpdateCheck, allowed: Bool, due: () -> Bool) -> Bool {
        check == .full && allowed && due()
    }

    /// `brew update` changes Homebrew's own state and takes a while: once a day is enough. Notes the time when it says yes.
    static func homebrewRefreshIsDue(now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        if let last = d.object(forKey: homebrewRefreshedKey) as? Date, now.timeIntervalSince(last) < 86_400, last <= now { return false }
        d.set(now, forKey: homebrewRefreshedKey)
        return true
    }

    static let homebrewRefreshedKey = "TidyMac.homebrewRefreshed"

    /// For a `brew update` that was stopped or failed: the list is still the old one.
    static func forgetHomebrewRefresh(_ d: UserDefaults = .standard) { d.removeObject(forKey: homebrewRefreshedKey) }

    /// What can go wrong with a Homebrew that is installed.
    enum HomebrewFailure { case refresh, list }

    /// Reads what is out of date, after refreshing Homebrew's package list when `refresh` is set.
    /// Nothing is installed. Without Homebrew there is simply nothing to report.
    static func homebrewUpdates(refresh: Bool = true,
                                run: ([String], TimeInterval) -> Shell.Result = { Shell.run("/usr/bin/env", $0, timeout: $1) },
                                onFailure: (HomebrewFailure) -> Void = { _ in }) -> [HomebrewUpdate] {
        var brew = ["HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1"]
        // `brew outdated` refreshes the list on its own once it is a day old.
        if !refresh { brew.append("HOMEBREW_NO_AUTO_UPDATE=1") }
        brew.append("brew")
        if refresh {
            let status = run(brew + ["update", "--quiet"], 120).status
            if status == 127 { return [] }
            if status != 0 { onFailure(.refresh) }
        }
        let r = run(brew + ["outdated", "--cask", "--json=v2"], 120)
        if r.status == 0 { return parseHomebrewOutdated(r.jsonObject) }
        if r.status != 127 { onFailure(.list) }
        return []
    }

    /// The JSON of `brew outdated --cask --json=v2`. Pinned casks stay as they are.
    static func parseHomebrewOutdated(_ data: Data) -> [HomebrewUpdate] {
        // A cask version can carry a build after a comma: "1.4.2,164".
        func version(_ s: String?) -> String { s?.split(separator: ",").first.map(String.init) ?? "?" }
        let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "@._+-"))
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [] }
        return casks.compactMap { c in
            guard let token = c["name"] as? String, !token.isEmpty, token.unicodeScalars.allSatisfy(allowed.contains),
                  c["pinned"] as? Bool != true else { return nil }
            return HomebrewUpdate(token: token, current: version((c["installed_versions"] as? [String])?.last),
                                  latest: version(c["current_version"] as? String))
        }
    }

    /// Apps embedding Sparkle publish an appcast feed URL in Info.plist (`SUFeedURL`).
    static func sparkleUpdates(for apps: [InstalledApp], fetch: @escaping Fetch = download) async -> Answer<Update> {
        guard let candidates = await readInBackground({
            apps.compactMap { app -> (InstalledApp, URL, String, String?, Int)? in
                guard let info = info(of: app),
                      let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:)), feed.scheme == "https" else { return nil }
                // Read here, off the network task: it asks the preferences of the other app.
                return (app, feed, version(in: info) ?? "0", info["CFBundleVersion"] as? String, AppcastParser.updateGroup(of: app))
            }
        }) else { return .silent }
        guard !candidates.isEmpty else { return .notAsked }
        let now = Date()
        // nil for a feed that did not answer. One dead feed says nothing of the others: they are silent only together.
        return await withTaskGroup(of: [Update]?.self) { tg in
            for (app, feed, current, build, group) in candidates {
                tg.addTask {
                    guard let data = try? await fetch(feed) else { return nil }
                    guard let latest = AppcastParser.latest(in: data, rollout: .init(group: group, now: now, hostVersion: build ?? current))
                    else { return [] }
                    // Sparkle itself compares build numbers (sparkle:version vs CFBundleVersion).
                    let newer = if let lb = latest.build, let build { Version(lb) > Version(build) }
                                else { Version(latest.version) > Version(current) }
                    guard newer else { return [] }
                    return [Update(app: app, current: current, latest: latest.version, download: latest.url)]
                }
            }
            var out: [Update] = [], answered = false
            for await found in tg { if let found { answered = true; out += found } }
            return answered ? .found(out) : .silent
        }
    }

    /// App Store apps are looked up by their store ID (Spotlight's `kMDItemAppStoreAdamID`), or by bundle ID when
    /// Spotlight has none, in Apple's public lookup API for the user's region.
    static func appStoreUpdates(for apps: [InstalledApp], fetch: Fetch = download) async -> Answer<Update> {
        let mas = apps.filter { $0.store == .appStore && $0.kind == .app }
        guard !mas.isEmpty else { return .notAsked }
        guard let ids = await readInBackground({ mas.map { ($0, AppStoreLookup.adamID($0.url)) } }) else { return .silent }
        var queries = stride(from: 0, to: ids.count, by: 100).compactMap { i -> [URLQueryItem]? in
            let chunk = ids[i..<min(i + 100, ids.count)].compactMap(\.1)
            return chunk.isEmpty ? nil : [URLQueryItem(name: "id", value: chunk.map(String.init).joined(separator: ","))]
        }
        let byBundle = ids.filter { $0.1 == nil }.compactMap(\.0.bundleID)
        if !byBundle.isEmpty {
            queries.append([URLQueryItem(name: "bundleId", value: byBundle.joined(separator: ",")),
                            URLQueryItem(name: "entity", value: "desktopSoftware")])
        }
        guard !queries.isEmpty else { return .notAsked }
        var entries: [AppStoreLookup.Entry] = [], answered = false
        for q in queries {
            var c = URLComponents(string: "https://itunes.apple.com/lookup")!
            c.queryItems = q + [URLQueryItem(name: "country", value: AppStoreLookup.country)]
            if let url = c.url, let data = try? await fetch(url) { answered = true; entries += AppStoreLookup.parse(data) }
        }
        guard answered else { return .silent }
        return await readInBackground { [entries] in
            .found(ids.compactMap { app, adam in
                guard let e = entries.first(where: { adam != nil ? $0.id == adam : $0.bundleID == app.bundleID }),
                      let current = info(of: app)?["CFBundleShortVersionString"] as? String,
                      Version(e.version) > Version(current) else { return nil }
                return Update(app: app, current: current, latest: e.version, download: e.storePage, source: .appStore, size: e.size)
            })
        } ?? .silent
    }

    // MARK: Leftovers

    /// Whether macOS knows an app with this ID somewhere the list of installed apps does not look. One in a Trash
    /// does not count.
    static func isRegistered(_ id: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
        return !url.path.contains("/.Trash")
    }

    /// How long nothing may have been written to a folder before it is called a leftover: an app that is closed, or
    /// that lives where this scan does not look, may still be using it.
    static let leftoverQuietTime: TimeInterval = 30 * 86_400

    /// The IDs of the apps in the Trash. Those who put an app there want its files gone, so they are listed at once. Empty
    /// without Full Disk Access, which cannot read the Trash.
    static func trashedIDs(trash: URL = Paths.home(".Trash"), fm: FileManager = .default) -> Set<String> {
        Set(((try? fm.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }
            .compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })
    }

    /// Whether a folder named `name` (an ID, in any case) may be listed: its app is in the Trash, or nothing was written
    /// to it for a month. A folder that cannot be read is left out.
    static func isLeftoverNow(_ url: URL, name: String, trashed: Set<String>, now: Date) -> Bool {
        let id = name.lowercased()
        if trashed.contains(where: { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) { return true }
        return FileAge.isQuiet(url, for: leftoverQuietTime, now: now) == true
    }

    static func leftovers(installed: [InstalledApp], library lib: URL = Paths.library,
                          fullDiskAccess: Bool = Permissions.hasFullDiskAccess,
                          trashed: Set<String>? = nil, now: Date = Date(),
                          isRegistered: (String) -> Bool = ApplicationsEngine.isRegistered) -> ResultGroup {
        let trashed = trashed ?? trashedIDs()
        var ids = Set(installed.compactMap { $0.bundleID?.lowercased() })
        // The command line tool has no bundle id of its own, and TidyMac's data is never a leftover.
        ids.formUnion([BundleMigration.bundleID, Bundle.main.bundleIdentifier].compactMap { $0?.lowercased() })
        // Vendors share data between their apps and helpers (com.adobe.*, com.microsoft.*),
        // so anything from a vendor with an installed app is kept.
        let vendors = Set(ids.map { $0.split(separator: ".").prefix(2).joined(separator: ".") })
        var items: [ResultItem] = []
        for (dir, ext) in [("Application Support", ""), ("Containers", ""), ("Caches", ""), ("Preferences", "plist"),
                           ("Saved Application State", "savedState"), ("HTTPStorages", ""), ("WebKit", "")] {
            for u in Paths.children(lib.appendingPathComponent(dir)) {
                var name = u.lastPathComponent
                if !ext.isEmpty { guard u.pathExtension == ext else { continue }; name = u.deletingPathExtension().lastPathComponent }
                guard Self.looksLikeBundleID(name) else { continue }
                let id = name.lowercased()
                // Helpers and extensions use the parent app's ID as prefix.
                if ids.contains(where: { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) { continue }
                if vendors.contains(id.split(separator: ".").prefix(2).joined(separator: ".")) { continue }
                if isRegistered(name) { continue }
                guard isLeftoverNow(u, name: name, trashed: trashed, now: now) else { continue }
                items.append(.file(u, subtitle: String(localized: "\(dir) · no matching app"), selected: false))
            }
        }
        // Data of Safari web apps that are gone. One that is installed, or that macOS still knows, keeps its data.
        let webApps = Set(installed.compactMap { SafariWebApps.uuid(of: $0) })
        for u in SafariWebApps.orphanFolders(library: lib, known: webApps, fullDiskAccess: fullDiskAccess) where !isRegistered(u.lastPathComponent) && isLeftoverNow(u, name: u.lastPathComponent, trashed: trashed, now: now) {
            items.append(.file(u, subtitle: String(localized: "Safari web app data · no matching web app"), selected: false))
        }
        return ResultGroup(id: "leftovers", title: String(localized: "App Leftovers"),
                           description: String(localized: "Support files of apps that are no longer installed. Folders written to in the last 30 days are left out, unless their app is in the Trash."),
                           symbol: "shippingbox", items: items.filter { ($0.size ?? 0) > 0 }.sorted { ($0.size ?? 0) > ($1.size ?? 0) },
                           verb: String(localized: "to remove"))
    }

    /// Frameworks and developer tools that store data under their own ID without being an app.
    static let nonAppPrefixes = ["org.swift.", "com.bugsnag.", "com.crashlytics", "io.sentry", "org.sparkle-project.",
                                 "com.google.keystone", "com.google.gtm", "com.microsoft.appcenter", "com.segment."]

    static func looksLikeBundleID(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        guard parts.count >= 3, !s.hasPrefix("com.apple."), !s.hasPrefix("group."),
              !nonAppPrefixes.contains(where: { s.lowercased().hasPrefix($0) }) else { return false }
        return ["com", "org", "net", "io", "dev", "app", "co", "de", "fr", "ru", "us", "me"].contains(parts[0].lowercased())
    }

    /// Never preselected: nothing tells whether an installer has been used.
    static func unusedInstallers(downloads: URL = Paths.home("Downloads")) -> ResultGroup {
        let items = Paths.children(downloads)
            .filter { ["dmg", "pkg", "mpkg"].contains($0.pathExtension.lowercased()) }
            .map { ResultItem.file($0, selected: false) }
        return ResultGroup(id: "installers", title: String(localized: "Installers in Downloads"),
                           description: String(localized: "Disk images and packages. Remove those whose app you have installed."),
                           symbol: "opticaldiscdrive", items: items, verb: String(localized: "to remove"))
    }
}

public enum AppcastParser {
    /// `version` is the display version; `build` is `sparkle:version` when the feed has both.
    public struct Entry {
        public let version: String
        public let build: String?
        public let url: URL?
        /// When the developer published it, if the feed says so in a form Sparkle reads.
        public var date: Date?
        /// A gradual release: each of the seven groups of users waits this many seconds more than the one before.
        public var rolloutInterval: TimeInterval?
        /// `sparkle:criticalUpdate`: for everyone, or only for those on a version below `criticalBelow`.
        public var critical = false
        public var criticalBelow: String?

        /// Whether the update has reached users of `rollout.group`. Sparkle's rule: a critical update, one with no interval
        /// and one with no readable date go out to everybody at once.
        func isOpen(to rollout: Rollout) -> Bool {
            if critical, criticalBelow.map({ Version(rollout.hostVersion) < Version($0) }) ?? true { return true }
            guard let rolloutInterval, let date else { return true }
            return rollout.now.timeIntervalSince(date) >= rolloutInterval * Double(rollout.group)
        }
    }

    /// Who is asking: the group Sparkle put this Mac in for the app, when, and the version it runs.
    public struct Rollout {
        public var group: Int, now: Date, hostVersion: String
        public init(group: Int, now: Date = Date(), hostVersion: String) { self.group = group; self.now = now; self.hostVersion = hostVersion }
    }

    /// Sparkle's number of groups.
    static let rolloutGroups = 7

    /// The group Sparkle chose for this Mac: the number it keeps in the app's preferences, modulo 7. Read from the
    /// preferences domain only, never from the app's container. Without it the app has not looked for updates yet, and
    /// the last group is the safe answer: an update is offered no sooner than it will be to the app itself.
    public static func updateGroup(of app: InstalledApp) -> Int {
        let info = Bundle(url: app.url)?.infoDictionary
        guard let domain = info?["SUDefaultsDomain"] as? String ?? app.bundleID,
              let number = CFPreferencesCopyAppValue("SUUpdateGroupIdentifier" as CFString, domain as CFString) as? NSNumber else { return rolloutGroups - 1 }
        return Int(number.uint32Value % UInt32(rolloutGroups))
    }

    /// Returns the highest version announced in a Sparkle appcast. With `rollout`, the versions that have not reached
    /// this Mac's group yet are passed over for the newest one that has.
    public static func latest(in data: Data, rollout: Rollout? = nil) -> Entry? {
        let delegate = Delegate()
        let p = XMLParser(data: data)
        p.delegate = delegate
        p.parse()
        return delegate.entries.filter { rollout.map($0.isOpen(to:)) ?? true }
            .max { Version($0.build ?? $0.version) < Version($1.build ?? $1.version) }
    }

    final class Delegate: NSObject, XMLParserDelegate {
        var entries: [Entry] = []
        var inItem = false, text = "", short: String?, build: String?, url: URL?
        /// An update on a channel is for those who asked for it; one may also need a newer macOS.
        var channel: String?, minimumSystem: String?
        var date: Date?, interval: TimeInterval?, critical = false, criticalBelow: String?
        /// An item with no channel is the default one. Some feeds (OBS) name it "stable" and keep betas on another.
        var isDefaultChannel: Bool { channel.map { $0.lowercased() == "stable" } ?? true }
        var system = Delegate.currentSystem
        static var currentSystem: String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }

        /// The one form Sparkle reads. Feeds that write a date otherwise get no gradual release.
        static let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US")
            f.dateFormat = "E, dd MMM yyyy HH:mm:ss Z"
            return f
        }()

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            if name == "item" {
                inItem = true; short = nil; build = nil; url = nil; channel = nil; minimumSystem = nil
                date = nil; interval = nil; critical = false; criticalBelow = nil
            }
            if inItem, name == "sparkle:criticalUpdate" { critical = true; criticalBelow = attributes["sparkle:version"] }
            if inItem, name == "enclosure" {
                short = attributes["sparkle:shortVersionString"] ?? short
                build = attributes["sparkle:version"] ?? build
                url = attributes["url"].flatMap(URL.init(string:))
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if inItem, name == "sparkle:shortVersionString", !t.isEmpty { short = t }
            if inItem, name == "sparkle:version", !t.isEmpty { build = t }
            if inItem, name == "sparkle:channel", !t.isEmpty { channel = t }
            if inItem, name == "sparkle:minimumSystemVersion", !t.isEmpty { minimumSystem = t }
            if inItem, name == "pubDate" { date = Self.dateFormatter.date(from: t) }
            if inItem, name == "sparkle:phasedRolloutInterval", let seconds = Int(t) { interval = TimeInterval(seconds) }
            if name == "item" {
                inItem = false
                let runsHere = minimumSystem.map { Version($0) <= Version(system) } ?? true
                if isDefaultChannel, runsHere, let v = short ?? build {
                    entries.append(Entry(version: v, build: short == nil ? nil : build, url: url, date: date, rolloutInterval: interval,
                                         critical: critical, criticalBelow: criticalBelow))
                }
            }
        }
    }
}

/// Dotted version comparison ("1.10.2" > "1.9").
public struct Version: Comparable {
    let parts: [Int]
    public init(_ s: String) {
        parts = s.split(whereSeparator: { !$0.isNumber && $0 != "." }).first.map {
            $0.split(separator: ".").map { Int($0) ?? 0 }
        } ?? [0]
    }
    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
    public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
}

/// Apple's public iTunes lookup API, as used for App Store update checks.
public enum AppStoreLookup {
    public struct Entry: Sendable, Equatable {
        public let id: Int
        public let bundleID: String?
        public let version: String
        public let size: Int64?
        /// The app's page, opened with the App Store app (`macappstore://`).
        public let storePage: URL?
    }

    /// The store region; App Store versions and availability differ between countries.
    static var country: String { (Locale.current.region?.identifier ?? "US").lowercased() }

    static func adamID(_ url: URL) -> Int? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        // The attribute has no exported constant; `mdls` lists it under this name.
        return (MDItemCopyAttribute(item, "kMDItemAppStoreAdamID" as CFString) as? NSNumber)?.intValue
    }

    public static func parse(_ data: Data) -> [Entry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { r in
            guard let id = r["trackId"] as? Int, let version = r["version"] as? String else { return nil }
            // fileSizeBytes is a string in the API's responses.
            let size = (r["fileSizeBytes"] as? String).flatMap { Int64($0) } ?? (r["fileSizeBytes"] as? NSNumber)?.int64Value
            let page = URL(string: "macappstore://apps.apple.com/app/id\(id)")
            return Entry(id: id, bundleID: r["bundleId"] as? String, version: version, size: size, storePage: page)
        }
    }
}
