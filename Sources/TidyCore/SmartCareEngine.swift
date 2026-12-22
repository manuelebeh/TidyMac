import Foundation

/// Full Scan: one scan across modules, one tile per module, one Run for all.
public struct SmartCareEngine: ScanEngine {
    let settings: ScanSettings
    let updateCheck: ApplicationsEngine.UpdateCheck
    public init(settings: ScanSettings = .load(), updates: ApplicationsEngine.UpdateCheck = .full) {
        self.settings = settings; updateCheck = updates
    }

    public func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup] {
        // Modules turned off in Settings › Scanning are not scanned and get no tile.
        let s = settings
        // The Applications tile only lists updates, so it goes when they are not searched for.
        let check = updateCheck
        let scans = { (id: String) in s.scansSmartCare(id) && (id != "applications" || check != .off) }
        async let cleanup = s.scansSmartCare("cleanup") ? CleanupEngine(settings: s).scan(progress: progress) : []
        async let performance = s.scansSmartCare("performance") ? PerformanceEngine(parts: [.tasks]).scan(progress: progress) : []
        async let protection = s.scansSmartCare("protection") ? readInBackground { ProtectionEngine.suspiciousLaunchItems().items } ?? [] : []
        async let updates = scans("applications") ? ApplicationsEngine.updatesForInstalledApps(check: check, refreshHomebrew: false)?.items ?? [] : []
        async let clutter = s.scansSmartCare("clutter") ? readInBackground { Self.clutter(progress: progress) } ?? [] : []

        // Only categories offered to run unattended are listed under Cleanup.
        let junk = await cleanup.filter { CleanupEngine.unattended.contains($0.id) }.flatMap(\.items).filter(\.selectedByDefault)
        let tasks = await performance.first { $0.id == "maintenance" }?.items ?? []

        return [
            ResultGroup(id: "cleanup", title: String(localized: "Cleanup"), description: String(localized: "Junk files. Only the safe ones are selected."),
                        symbol: "trash.circle", items: junk, verb: String(localized: "of junk to clean")),
            ResultGroup(id: "protection", title: String(localized: "Privacy & Security"), description: String(localized: "Suspicious background items."),
                        symbol: "hand.raised", items: await protection, verb: String(localized: "to review")),
            ResultGroup(id: "performance", title: String(localized: "Startup & Maintenance"), description: String(localized: "Maintenance tasks, for when something is wrong."),
                        symbol: "bolt", items: tasks, verb: String(localized: "to review")),
            ResultGroup(id: "applications", title: String(localized: "Applications"), description: String(localized: "Vital updates."),
                        symbol: "square.grid.2x2", items: await updates, verb: String(localized: "updates available")),
            ResultGroup(id: "clutter", title: String(localized: "Files to Review"), description: String(localized: "Duplicate downloads and large files."),
                        symbol: "folder", items: await clutter, verb: String(localized: "to review")),
        ].filter { scans($0.id) }.map {
            var group = $0
            group.items = Self.oneClick(group.items)
            return group
        }
    }

    /// Full Scan runs with one click, so it only ticks what is safe; the rest is listed for the user to pick.
    static func oneClick(_ items: [ResultItem]) -> [ResultItem] {
        items.map { $0.level == .safe ? $0 : $0.unticked() }
    }

    static func clutter(progress: @escaping @Sendable (String) -> Void) -> [ResultItem] {
        progress(String(localized: "Downloads"))
        let files = ClutterEngine.index(Paths.home("Downloads"))
        let dups = ClutterEngine.duplicates(files).items
        let large = ClutterEngine.largeAndOld(files, minSize: 500_000_000).items
        return ResultItem.distinct(dups + large)
    }
}
