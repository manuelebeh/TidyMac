import Foundation

/// Asks GitHub whether a newer TidyMac has been published. It only reads: nothing is downloaded or installed, and the
/// request carries nothing about this Mac beyond what any web request does.
public enum SelfUpdate {
    public struct Release: Equatable, Sendable {
        public let version: String
        public let page: URL
        /// The signed, notarized zip attached to the release, when it has one.
        public var archive: URL? = nil
        /// The SHA-256 GitHub computed for the zip, in hex; nil when it gives none.
        public var digest: String? = nil
        /// What the release says about itself, in Markdown.
        public var notes: String? = nil
        public var published: Date? = nil
        /// The size of the zip.
        public var size: Int64? = nil

        public init(version: String, page: URL, archive: URL? = nil, digest: String? = nil, notes: String? = nil, published: Date? = nil, size: Int64? = nil) {
            self.version = version; self.page = page; self.archive = archive; self.digest = digest
            self.notes = notes; self.published = published; self.size = size
        }
    }

    public enum Outcome: Equatable, Sendable {
        case upToDate
        case available(Release)
    }

    public struct CheckFailed: Error {}

    static let latestRelease = URL(string: "https://api.github.com/repos/manuelebeh/TidyMac/releases/latest")!
    public static let projectPage = URL(string: "https://github.com/manuelebeh/TidyMac")!
    public static let issuesPage = URL(string: "https://github.com/manuelebeh/TidyMac/issues")!
    public static let supportPage = URL(string: "https://ko-fi.com/manuelebeh")!
    static let checkInterval: TimeInterval = 86_400
    static let lastCheckKey = "TidyMac.update.lastCheck"
    static let announcedKey = "TidyMac.update.announced"

    /// The newer version the last check found, and the one put off with "Later". The window's update card reads both.
    public static let latestKey = "TidyMac.update.latest"
    public static let skippedKey = "TidyMac.update.skipped"

    /// nil when running outside the app bundle (`swift run`, tests).
    public static var currentVersion: String? { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String }
    public static var currentBuild: String? { Bundle.main.infoDictionary?["CFBundleVersion"] as? String }

    /// Only a published, final release counts, and its page has to be on GitHub since people are sent there to download.
    public static func parse(_ data: Data) -> Release? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = root["tag_name"] as? String,
              root["draft"] as? Bool != true, root["prerelease"] as? Bool != true,
              let link = root["html_url"] as? String, let page = URL(string: link),
              page.scheme == "https", page.host == "github.com" else { return nil }
        let zip = archive(in: root)
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, page: page, archive: zip,
                       digest: zip.flatMap { digest(of: $0, in: root) }, notes: notes(in: root),
                       published: (root["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }, size: zip.flatMap { size(of: $0, in: root) })
    }

    /// The text written for the release, without what no one reads in a window: comments and an endless changelog.
    static func notes(in release: [String: Any]) -> String? {
        guard let body = release["body"] as? String else { return nil }
        let text = body.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(6_000))
    }

    static func size(of archive: URL, in release: [String: Any]) -> Int64? {
        let assets = release["assets"] as? [[String: Any]] ?? []
        return (assets.first { $0["browser_download_url"] as? String == archive.absoluteString }?["size"] as? NSNumber)?.int64Value
    }

    /// One change of a release: a title, and a sentence when there is one.
    public struct Change: Equatable, Sendable, Identifiable {
        public var id: String { title }
        public let title: String, detail: String?
    }

    /// The lists and paragraphs of the notes, as a window shows them. "- **Title**: text" is a title and its sentence.
    public static func changes(_ notes: String) -> [Change] {
        var out: [Change] = []
        for raw in notes.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Headings and rules only cut the text; the links to compare versions are for the page.
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("---"), !line.hasPrefix("**Full Changelog**") else { continue }
            let plain = line.replacingOccurrences(of: #"^([-*+]|\d+\.)\s+"#, with: "", options: .regularExpression)
            let words = plain.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            func unmarked(_ t: Substring) -> String {
                t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            }
            if words.hasPrefix("**"), let end = words.dropFirst(2).range(of: "**") {
                let detail = unmarked(words[end.upperBound...])
                out.append(Change(title: unmarked(words[..<end.lowerBound]), detail: detail.isEmpty ? nil : detail))
            } else {
                let text = unmarked(words[...])
                if !text.isEmpty { out.append(Change(title: text, detail: nil)) }
            }
        }
        return out
    }

    /// `TidyMac-<version>.zip`, served by GitHub over https. Anything else attached to the release is ignored.
    static func archive(in release: [String: Any]) -> URL? {
        let assets = release["assets"] as? [[String: Any]] ?? []
        for a in assets {
            guard let name = a["name"] as? String, name.hasPrefix("TidyMac-"), name.hasSuffix(".zip"),
                  let link = a["browser_download_url"] as? String, let url = URL(string: link),
                  url.scheme == "https", url.host == "github.com", url.lastPathComponent == name else { continue }
            return url
        }
        return nil
    }

    static func digest(of archive: URL, in release: [String: Any]) -> String? {
        let assets = release["assets"] as? [[String: Any]] ?? []
        let asset = assets.first { $0["browser_download_url"] as? String == archive.absoluteString }
        guard let value = asset?["digest"] as? String, value.hasPrefix("sha256:") else { return nil }
        return value.dropFirst("sha256:".count).lowercased()
    }

    public static func outcome(current: String, latest: Release?) -> Outcome {
        guard let latest, isNewer(latest.version, than: current) else { return .upToDate }
        return .available(latest)
    }

    /// Release order of TidyMac's own versions: 1.0.0-rc.1 < 1.0.0-rc.2 < 1.0.0 < 1.0.1. `Version` ignores a suffix, which
    /// suits other apps' build numbers but would make a release candidate look equal to its final release.
    public static func isNewer(_ latest: String, than current: String) -> Bool {
        let (l, c) = (split(latest), split(current))
        if Version(l.core) != Version(c.core) { return Version(l.core) > Version(c.core) }
        switch (l.pre, c.pre) {
        case (nil, nil): return false
        case (nil, _): return true
        case (_, nil): return false
        case (let a?, let b?): return precedes(b, a)
        }
    }

    private static func split(_ version: String) -> (core: String, pre: [String]?) {
        guard let dash = version.firstIndex(of: "-") else { return (version, nil) }
        return (String(version[..<dash]), version[version.index(after: dash)...].split(separator: ".").map(String.init))
    }

    /// Pre-release identifiers: numbers compare as numbers and come before words, and a shorter list comes first.
    private static func precedes(_ a: [String], _ b: [String]) -> Bool {
        for (x, y) in zip(a, b) where x != y {
            switch (Int(x), Int(y)) {
            case (let m?, let n?): return m < n
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return x < y
            }
        }
        return a.count < b.count
    }

    public static func check(current: String = currentVersion ?? "0") async throws -> Outcome {
        var request = URLRequest(url: latestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub rejects requests without a User-Agent.
        request.setValue("TidyMac/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            guard let release = parse(data) else { throw CheckFailed() }
            let found = outcome(current: current, latest: release)
            remember(found)
            return found
        // GitHub's answer while no release has been published.
        case 404: return .upToDate
        default: throw CheckFailed()
        }
    }

    // MARK: What the last check found

    public static func remember(_ outcome: Outcome, _ d: UserDefaults = .standard) {
        if case .available(let release) = outcome { d.set(release.version, forKey: latestKey) } else { d.removeObject(forKey: latestKey) }
        if case .available(let release) = outcome, let data = try? JSONEncoder().encode(Details(version: release.version, notes: release.notes, published: release.published, size: release.size)) {
            d.set(data, forKey: detailsKey)
        } else {
            d.removeObject(forKey: detailsKey)
        }
    }

    static let detailsKey = "TidyMac.update.details"

    /// What the last check read about the newer version, to show it without asking again.
    public struct Details: Codable, Equatable, Sendable {
        public let version: String
        public let notes: String?
        public let published: Date?
        public let size: Int64?
        public init(version: String, notes: String?, published: Date?, size: Int64?) { self.version = version; self.notes = notes; self.published = published; self.size = size }
    }

    public static func details(of version: String, _ d: UserDefaults = .standard) -> Details? {
        d.data(forKey: detailsKey).flatMap { try? JSONDecoder().decode(Details.self, from: $0) }.flatMap { $0.version == version ? $0 : nil }
    }

    /// Whether a remembered version is worth showing: still newer than this copy, and not put off.
    public static func shows(_ latest: String, skipped: String, current: String = currentVersion ?? "0") -> Bool {
        UpdateInstaller.isPlainVersion(latest) && latest != skipped && isNewer(latest, than: current)
    }

    /// Built from the version alone, so a link kept in the preferences is never opened.
    public static func page(of version: String) -> URL { projectPage.appendingPathComponent("releases/tag/v\(version)") }

    // MARK: The optional daily check

    /// Starts the interval too, so a Mac that is offline does not retry every minute.
    public static func beginAutomaticCheck(now: Date = Date(), _ d: UserDefaults = .standard) -> Bool {
        guard GeneralSettings.checksForUpdates(d) else { return false }
        if let last = d.object(forKey: lastCheckKey) as? Date, now.timeIntervalSince(last) < checkInterval { return false }
        d.set(now, forKey: lastCheckKey)
        return true
    }

    /// True once per version, so the notification does not come back every day until the update is installed.
    public static func shouldAnnounce(_ release: Release, _ d: UserDefaults = .standard) -> Bool {
        if let shown = d.string(forKey: announcedKey), !isNewer(release.version, than: shown) { return false }
        d.set(release.version, forKey: announcedKey)
        return true
    }
}
