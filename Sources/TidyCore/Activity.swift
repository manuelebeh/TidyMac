import Foundation

/// What History counts, one category per kind of work TidyMac does.
public enum ActivityCategory: String, CaseIterable, Codable, Sendable {
    case systemJunk, mailAttachments, trashBin, privacyItems, appPermissions, backgroundItems, loginItems,
         maintenanceTasks, leftovers, installers, applicationsUpdated, applicationsUninstalled,
         duplicates, largeFiles, similarImages, downloads, malwares, spaceLens

    /// Result group IDs from the engines (see `ResultItem.category`).
    public init?(group: String) {
        switch group {
        case "user-cache", "system-cache", "user-logs", "system-logs", "xcode", "dev-tools", "sim-runtimes", "docker", "homebrew", "old-tool-versions", "old-ide-caches", "old-chromium", "app-caches", "incomplete-downloads",
             "project-artifacts", "git-worktrees", "external-drives", "ios-backups", "ios-updates", "broken-prefs",
             "broken-login", "deleted-users", "ai-junk", "local-models", "snapshots": self = .systemJunk
        case "mail": self = .mailAttachments
        case "trash": self = .trashBin
        case "privacy": self = .privacyItems
        case "permissions": self = .appPermissions
        case "background-items": self = .backgroundItems
        case "login-items": self = .loginItems
        case "maintenance": self = .maintenanceTasks
        case "leftovers": self = .leftovers
        case "installers": self = .installers
        case "updates": self = .applicationsUpdated
        case "uninstalled": self = .applicationsUninstalled
        case "duplicates": self = .duplicates
        case "large-old", "icloud-downloads": self = .largeFiles
        case "similar": self = .similarImages
        case "downloads": self = .downloads
        case "malware": self = .malwares
        case "space-lens": self = .spaceLens
        default: return nil
        }
    }

    public var title: String {
        switch self {
        case .systemJunk: String(localized: "System Junk Cleaned")
        case .mailAttachments: String(localized: "Mail Attachments Cleaned")
        case .trashBin: String(localized: "Trash Bin Cleaned")
        case .privacyItems: String(localized: "Privacy Items Removed")
        case .appPermissions: String(localized: "App Permissions Revoked")
        case .backgroundItems: String(localized: "Background Items Removed")
        case .loginItems: String(localized: "Login Items Removed")
        case .maintenanceTasks: String(localized: "Maintenance Tasks Run")
        case .leftovers: String(localized: "Leftovers Removed")
        case .installers: String(localized: "Installers Removed")
        case .applicationsUpdated: String(localized: "Applications Updated")
        case .applicationsUninstalled: String(localized: "Applications Uninstalled")
        case .duplicates: String(localized: "Duplicates Removed")
        case .largeFiles: String(localized: "Large Files Removed")
        case .similarImages: String(localized: "Similar Images Removed")
        case .downloads: String(localized: "Downloads Removed")
        case .malwares: String(localized: "Background Items Checked")
        case .spaceLens: String(localized: "Storage Map Used")
        }
    }

    /// The three parts of "Local Storage Cleaned".
    public enum Storage: String, CaseIterable, Sendable {
        case systemJunk = "System Junk", applications = "Applications", personalFiles = "Personal Files"

        public var title: String {
            switch self {
            case .systemJunk: String(localized: "System Junk")
            case .applications: String(localized: "Applications")
            case .personalFiles: String(localized: "Personal Files")
            }
        }
    }

    public var storage: Storage {
        switch self {
        case .leftovers, .installers, .applicationsUninstalled, .applicationsUpdated: .applications
        case .duplicates, .largeFiles, .similarImages, .downloads, .spaceLens: .personalFiles
        default: .systemJunk
        }
    }

    /// Minutes a person would spend doing this by hand: finding where it lives, deciding, removing it.
    /// These are TidyMac's estimates.
    var minutes: (perRun: Double, perItem: Double) {
        switch self {
        case .systemJunk: (10, 0.2)
        case .mailAttachments: (5, 0.2)
        case .trashBin: (1, 0)
        case .privacyItems: (5, 0.5)
        case .appPermissions: (3, 1)
        case .backgroundItems: (5, 2)
        case .loginItems: (3, 1)
        case .maintenanceTasks: (0, 5)
        case .leftovers: (5, 1)
        case .installers: (1, 0.5)
        case .applicationsUpdated: (0, 3)
        case .applicationsUninstalled: (0, 5)
        case .duplicates: (10, 0.5)
        case .largeFiles: (5, 1)
        case .similarImages: (10, 0.5)
        case .downloads: (5, 0.3)
        case .malwares: (15, 0)
        case .spaceLens: (5, 0.5)
        }
    }

    public func minutesSaved(items: Int) -> Double { minutes.perRun + minutes.perItem * Double(items) }
}

/// Every run and scan History adds up, persisted in user defaults.
public enum History {
    static let key = "TidyMac.history"

    /// Where the list is kept. The command line tool points it at the app's own settings, so that what it cleans
    /// shows up in the app's History, and the other way round.
    nonisolated(unsafe) public static var defaults: UserDefaults = .standard

    public struct Stat: Codable, Sendable { public var items: Int; public var bytes: Int64 }

    public struct Entry: Codable, Sendable {
        public let date: Date
        public internal(set) var items: Int
        /// Bytes moved to a Trash, and bytes deleted for good.
        public internal(set) var trashed: Int64
        public let deleted: Int64
        /// Bytes of iCloud files whose copy on this Mac was dropped: they stay in iCloud.
        public internal(set) var evicted: Int64 = 0
        /// The receipt of the run, to correct the figures when something is put back.
        public internal(set) var receipt: UUID?
        /// The measured gain in disk space; nil when it was not measured or could not be told.
        public let reclaimed: Int64?
        /// The total of an entry saved before the two were told apart.
        public let unsplit: Int64
        /// Per `ActivityCategory` raw value; missing in entries saved before categories existed.
        public var categories: [String: Stat]?
        /// Malware scans: how many items were checked and how many looked suspicious.
        public var scanned: Int?
        public var threats: Int?
        /// What started the run, when it was not the app: "cli" for the command line tool.
        public internal(set) var source: String?

        public var removed: Int64 { trashed + deleted + evicted + unsplit }

        init(date: Date, items: Int, trashed: Int64 = 0, deleted: Int64 = 0, reclaimed: Int64? = nil, unsplit: Int64 = 0,
             categories: [String: Stat]? = nil, scanned: Int? = nil, threats: Int? = nil) {
            self.date = date; self.items = items
            self.trashed = trashed; self.deleted = deleted; self.reclaimed = reclaimed; self.unsplit = unsplit
            self.categories = categories; self.scanned = scanned; self.threats = threats
        }

        private enum CodingKeys: String, CodingKey {
            case date, items, trashed, deleted, evicted, reclaimed, unsplit, categories, scanned, threats, receipt, source
        }
        /// The one total older versions saved. It is still written, so that going back to one keeps the history.
        private enum LegacyKeys: String, CodingKey { case total = "freed" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let split = c.contains(.trashed)
            let old = split ? nil : try decoder.container(keyedBy: LegacyKeys.self).decode(Int64.self, forKey: .total)
            self.init(date: try c.decode(Date.self, forKey: .date), items: try c.decode(Int.self, forKey: .items),
                      trashed: try c.decodeIfPresent(Int64.self, forKey: .trashed) ?? 0,
                      deleted: try c.decodeIfPresent(Int64.self, forKey: .deleted) ?? 0,
                      reclaimed: try c.decodeIfPresent(Int64.self, forKey: .reclaimed),
                      unsplit: try old ?? c.decodeIfPresent(Int64.self, forKey: .unsplit) ?? 0,
                      categories: try c.decodeIfPresent([String: Stat].self, forKey: .categories),
                      scanned: try c.decodeIfPresent(Int.self, forKey: .scanned),
                      threats: try c.decodeIfPresent(Int.self, forKey: .threats))
            evicted = try c.decodeIfPresent(Int64.self, forKey: .evicted) ?? 0
            receipt = try c.decodeIfPresent(UUID.self, forKey: .receipt)
            source = try c.decodeIfPresent(String.self, forKey: .source)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(date, forKey: .date)
            try c.encode(items, forKey: .items)
            try c.encode(trashed, forKey: .trashed)
            try c.encode(deleted, forKey: .deleted)
            try c.encode(evicted, forKey: .evicted)
            try c.encodeIfPresent(reclaimed, forKey: .reclaimed)
            try c.encode(unsplit, forKey: .unsplit)
            try c.encodeIfPresent(categories, forKey: .categories)
            try c.encodeIfPresent(scanned, forKey: .scanned)
            try c.encodeIfPresent(threats, forKey: .threats)
            try c.encodeIfPresent(receipt, forKey: .receipt)
            try c.encodeIfPresent(source, forKey: .source)
            var legacy = encoder.container(keyedBy: LegacyKeys.self)
            try legacy.encode(removed, forKey: .total)
        }

        public var minutesSaved: Double {
            (categories ?? [:]).reduce(0) { sum, kv in
                sum + (ActivityCategory(rawValue: kv.key)?.minutesSaved(items: kv.value.items) ?? 0)
            }
        }
    }

    public static func record(_ r: ActionReport, source: String? = nil) {
        let done = counted(r.succeeded)
        guard !done.isEmpty else { return }
        var cats: [String: Stat] = [:]
        var byCategory: [String: [ResultItem]] = [:]
        for item in done {
            // A moved Downloads duplicate counts as a duplicate; anything unknown is still counted in the totals.
            guard let c = item.category.flatMap(ActivityCategory.init(group:)) else { continue }
            cats[c.rawValue, default: Stat(items: 0, bytes: 0)].items += 1
            byCategory[c.rawValue, default: []].append(item)
        }
        for (name, items) in byCategory {
            // A layer two models share counts once, when every model using it was removed.
            cats[name]!.bytes = ResultItem.jointSize(items.filter { $0.removal != .none || !$0.shares.isEmpty }, among: done)
        }
        var entry = Entry(date: Date(), items: done.count, trashed: r.trashed, deleted: r.deleted,
                          reclaimed: r.reclaimed, categories: cats)
        entry.evicted = r.evicted
        entry.receipt = r.receipt
        entry.source = source
        append(entry)
    }

    /// Opening an app or its store page changes nothing yet, so it is not counted.
    static func counted(_ items: [ResultItem]) -> [ResultItem] {
        items.filter { if case .open = $0.action { false } else { true } }
    }

    /// Runs finish on several threads, and each rewrites the whole list.
    private static let lock = NSLock()

    static func putBack(_ restored: [TrashMove], from receipt: Receipt) {
        lock.lock(); defer { lock.unlock() }
        save(entries.compactMap { $0.receipt == receipt.id ? without(restored, from: $0, receipt: receipt) : $0 })
    }

    /// `entry` as if what was put back had never gone; nil when nothing of the run is left.
    static func without(_ restored: [TrashMove], from entry: Entry, receipt: Receipt) -> Entry? {
        var e = entry
        let waiting = Set(receipt.waiting.map(\.itemID))
        var counted = Set<String>()
        for move in restored where move.counted {
            e.trashed = max(e.trashed - move.bytes, 0)
            let category = move.category.flatMap(ActivityCategory.init(group:))?.rawValue
            if let category { e.categories?[category]?.bytes -= move.bytes }
            // An item counts again once none of its files is left in the Trash.
            guard !waiting.contains(move.itemID), counted.insert(move.itemID).inserted else { continue }
            e.items -= 1
            if let category {
                e.categories?[category]?.items -= 1
                if e.categories?[category]?.items == 0 { e.categories?[category] = nil }
            }
        }
        return e.items > 0 ? e : nil
    }

    public static func recordMalwareScan(scanned: Int, threats: Int) {
        append(Entry(date: Date(), items: 0, categories: [ActivityCategory.malwares.rawValue: Stat(items: 0, bytes: 0)],
                     scanned: scanned, threats: threats))
    }

    static func append(_ e: Entry) {
        lock.lock(); defer { lock.unlock() }
        save(entries + [e])
    }

    private static func save(_ all: [Entry]) {
        if let d = try? JSONEncoder().encode(all) { defaults.set(d, forKey: key) }
    }

    public static var entries: [Entry] {
        guard let d = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: d)) ?? []
    }
}

/// The figures on the History dashboard, computed from `History` entries.
public struct ActivitySummary: Sendable {
    public let since: Date?
    /// Everything removed, wherever it went: the sum of `trashed`, `deleted`, `evicted` and `unsplit`.
    public let removed: Int64
    public let removedThisMonth: Int64
    public let removedBy: [(ActivityCategory.Storage, Int64)]
    public let trashed: Int64
    public let deleted: Int64
    public let evicted: Int64
    public let unsplit: Int64
    /// The sum of the gains that could be measured.
    public let reclaimed: Int64
    public let minutesSaved: Double
    public let minutesThisMonth: Double
    public let savedBy: [(ActivityCategory, Double)]
    public let recentSaves: [(Date, Double)]
    public let malwareScans: Int
    public let itemsScanned: Int
    public let threatsFound: Int
    public let lastMalwareScan: Date?

    public init(_ entries: [Entry] = History.entries, now: Date = Date()) {
        let monthStart = Calendar.current.dateInterval(of: .month, for: now)?.start ?? now
        since = entries.first?.date
        removed = entries.reduce(0) { $0 + $1.removed }
        removedThisMonth = entries.filter { $0.date >= monthStart }.reduce(0) { $0 + $1.removed }
        trashed = entries.reduce(0) { $0 + $1.trashed }
        deleted = entries.reduce(0) { $0 + $1.deleted }
        evicted = entries.reduce(0) { $0 + $1.evicted }
        unsplit = entries.reduce(0) { $0 + $1.unsplit }
        reclaimed = entries.reduce(0) { $0 + ($1.reclaimed ?? 0) }
        var storage: [ActivityCategory.Storage: Int64] = [:], minutes: [ActivityCategory: Double] = [:]
        for e in entries {
            for (k, v) in e.categories ?? [:] {
                guard let c = ActivityCategory(rawValue: k) else { continue }
                storage[c.storage, default: 0] += v.bytes
                minutes[c, default: 0] += c.minutesSaved(items: v.items)
            }
        }
        removedBy = ActivityCategory.Storage.allCases.map { ($0, storage[$0] ?? 0) }
        minutesSaved = entries.reduce(0) { $0 + $1.minutesSaved }
        minutesThisMonth = entries.filter { $0.date >= monthStart }.reduce(0) { $0 + $1.minutesSaved }
        savedBy = minutes.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        recentSaves = entries.filter { $0.minutesSaved > 0 }.suffix(5).reversed().map { ($0.date, $0.minutesSaved) }
        let scans = entries.filter { $0.scanned != nil }
        malwareScans = scans.count
        itemsScanned = scans.reduce(0) { $0 + ($1.scanned ?? 0) }
        threatsFound = scans.reduce(0) { $0 + ($1.threats ?? 0) }
        lastMalwareScan = scans.last?.date
    }
    public typealias Entry = History.Entry

    /// A line of encouragement, chosen by this month's total.
    public var timeSavedHint: String {
        switch minutesThisMonth {
        case 0: String(localized: "Time savings dipped. Easy to improve!")
        case ..<60: String(localized: "Going steady - let's save more time!")
        case ..<420: String(localized: "Good progress on time saved!")
        default: String(localized: "That’s a solid time-saving win!")
        }
    }

    public static func format(minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? String(localized: "\(m) min") : m % 60 == 0 ? String(localized: "\(m / 60) h") : String(localized: "\(m / 60) h \(m % 60) min")
    }
}

/// "Mac Health" with the recommendations that make it up .
public struct MacHealth: Sendable {
    public enum State: String, Sendable {
        case excellent = "Excellent", good = "Good", normal = "Fair", requiresAttention = "Requires Attention", critical = "Critical"

        public var title: String {
            switch self {
            case .excellent: String(localized: "Excellent")
            case .good: String(localized: "Good")
            case .normal: String(localized: "Fair")
            case .requiresAttention: String(localized: "Requires Attention")
            case .critical: String(localized: "Critical")
            }
        }
    }

    public struct Recommendation: Identifiable, Sendable {
        public enum Target: Sendable { case smartCare, cleanup, protection, performance, applications, uninstaller, clutter, fullDiskAccess, screenCleaning, restart, backup }
        public let id: String
        public let title: String
        public let detail: String
        public let target: Target
        /// Severe items (critical battery, almost no disk space) pull the state down on their own.
        public let severe: Bool
    }

    public let state: State
    public let recommendations: [Recommendation]

    public var description: String {
        switch state {
        case .excellent: String(localized: "Your Mac is doing great. Run regular maintenance to keep it this way.")
        case .good: String(localized: "Your Mac is in good shape. Run some maintenance to make it perform even better.")
        case .normal: String(localized: "Your Mac is OK, but some maintenance activities are recommended to avoid performance degradation.")
        case .requiresAttention: String(localized: "Your Mac is not doing well. Run some maintenance to bring it back into shape.")
        case .critical: String(localized: "We strongly recommend to take action and bring your Mac back to normal.")
        }
    }

    /// Graded by the number of open recommendations; severe ones weigh more.
    public init(recommendations: [Recommendation]) {
        self.recommendations = recommendations
        let severe = recommendations.filter(\.severe).count
        switch (recommendations.count, severe) {
        case (_, 2...): state = .critical
        case (_, 1): state = .requiresAttention
        case (0, _): state = .excellent
        case (1...2, _): state = .good
        case (3...5, _): state = .normal
        default: state = .requiresAttention
        }
    }

    /// - Parameters:
    ///   - driveHealth: nil while it has not been read; reading it runs `diskutil`.
    ///   - apps: the last update check's findings (`AppFacts`).
    ///   - skipped: recommendations put aside for today; they do not count towards the state either.
    ///   - trash: nil without Full Disk Access.
    ///   - storage, batteryHealth, memoryPressure: what the caller has just read, so that it is not read twice.
    public static func current(entries: [History.Entry] = History.entries, now: Date = Date(),
                               hasFullDiskAccess: Bool, screenCleaningDue: Bool,
                               uptime: TimeInterval = SystemMonitor.uptime(), driveHealth: SystemMonitor.DriveHealth? = nil,
                               apps: AppFacts? = AppFacts.load(), skipped: SkippedRecommendations = .load(),
                               trash: TrashSize.Reading? = TrashSize.shared.read(),
                               limits: HealthAlerts.Settings = .load(),
                               storage knownStorage: SystemMonitor.Storage? = nil, batteryHealth knownBattery: Int?? = nil,
                               memoryPressure knownPressure: Int? = nil) -> MacHealth {
        var out = assistant(uptime: uptime, driveHealth: driveHealth, apps: apps)
        let storage = knownStorage ?? SystemMonitor.storage()
        if storage.total > 0, storage.available < limits.freeSpaceLimit {
            out.append(Recommendation(id: "space", title: String(localized: "You are low on space."),
                                      detail: String(localized: "Only \(FileSize.format(storage.available)) left. Remove unneeded items to reclaim space."),
                                      target: .clutter, severe: storage.available < storage.total / 50))
        }
        if let h = knownBattery ?? SystemMonitor.battery()?.healthPercent, h < 70 {
            out.append(Recommendation(id: "battery", title: String(localized: "Critical battery health."),
                                      detail: String(localized: "Your battery is in bad condition and should be replaced soon."), target: .smartCare, severe: true))
        }
        if !hasFullDiskAccess {
            out.append(Recommendation(id: "fda", title: String(localized: "Allow Full Disk Access"),
                                      detail: String(localized: "TidyMac needs it to scan protected folders without repeated prompts."), target: .fullDiskAccess, severe: false))
        }
        let cleanups = entries.filter { $0.removed > 0 }
        if cleanups.isEmpty {
            out.append(Recommendation(id: "smartcare-first", title: String(localized: "Run Full Scan for the first time ever."),
                                      detail: String(localized: "Quick maintenance that takes care of the essentials."), target: .smartCare, severe: false))
        }
        // Only for a Mac that was never checked: a clock is no reason to ask again.
        if !entries.contains(where: { $0.scanned != nil }) {
            out.append(Recommendation(id: "malware", title: String(localized: "Check your security settings and background items."),
                                      detail: String(localized: "No scans yet."), target: .protection, severe: false))
        }
        if let t = trash, t.size > limits.trashLimit {
            out.append(Recommendation(id: "trash", title: String(localized: "Empty the contents of your Trash Bins."),
                                      detail: String(localized: "Your Trash holds \(FileSize.format(t.size))."), target: .cleanup, severe: false))
        }
        if (knownPressure ?? SystemMonitor.memory().pressureLevel) >= 4 {
            out.append(Recommendation(id: "memory", title: String(localized: "Heavy memory usage"),
                                      detail: String(localized: "Quitting unused apps can help."), target: .performance, severe: false))
        }
        if screenCleaningDue {
            out.append(Recommendation(id: "screen", title: String(localized: "Your screen deserves some care"),
                                      detail: String(localized: "Keep your Mac clean inside and out with Screen Cleaning Mode."), target: .screenCleaning, severe: false))
        }
        return MacHealth(recommendations: skipped.visible(out, now: now))
    }

    /// The Assistant's recommendations about apps, restarts and the drive.
    public static func assistant(uptime: TimeInterval, driveHealth: SystemMonitor.DriveHealth?, apps: AppFacts?) -> [Recommendation] {
        var out: [Recommendation] = []
        if driveHealth == .failing {
            out.append(Recommendation(id: "drive", title: String(localized: "Critical drive health"),
                                      detail: String(localized: "Avoid data loss by backing up your storage. This drive is in bad condition and should be replaced."),
                                      target: .backup, severe: true))
        }
        if let updates = apps?.updates, !updates.isEmpty {
            let detail = updates.count == 1
                ? String(localized: "\(updates[0]) is ready to be updated. Get the latest features and security fixes.")
                : String(localized: "\(updates.count) apps are ready to be updated. Get the latest features and security fixes.")
            out.append(Recommendation(id: "updates", title: String(localized: "Install application updates"),
                                      detail: detail,
                                      target: .applications, severe: false))
        }
        if let n = apps?.unusedCount, n > 0 {
            out.append(Recommendation(id: "unused-apps", title: String(localized: "Uninstall unused apps"),
                                      detail: String(localized: "You haven't used \(n) of your applications for a very long time. Remove them to free up space."),
                                      target: .uninstaller, severe: false))
        }
        // Same week-long cut-off as the menu's Uptime reading.
        if uptime > 7 * 86_400 {
            out.append(Recommendation(id: "restart", title: String(localized: "Restart your Mac once in a while"),
                                      detail: String(localized: "It's been \(Int(uptime / 86_400)) days since your last restart. A restart clears memory and finishes pending updates."),
                                      target: .restart, severe: false))
        }
        return out
    }
}
