import Foundation
import TidyCore

/// What `clean` prints: the plan, and, once it ran, what happened.
struct CleanReport: Encodable {
    struct Item: Encodable {
        let id: String
        let title: String
        @Nullable var path: String?
        @Nullable var sizeBytes: Int64?
        /// "safe" or "review".
        let level: String
        let removal: String
        let action: String
        /// Whether `clean` takes it with these options.
        let selected: Bool
        /// Why it stays, as `CleanPlan.Reason` names it.
        @Nullable var skipped: String?
        /// Open apps that use its files.
        let openApps: [String]
    }

    struct Ref: Encodable {
        let id: String
        let title: String
        @Nullable var sizeBytes: Int64?
    }

    struct Problem: Encodable {
        let id: String
        let title: String
        let reason: String
    }

    struct Outcome: Encodable {
        /// Bytes now waiting in a Trash.
        let movedToTrashBytes: Int64
        /// Bytes deleted for good.
        let removedBytes: Int64
        /// The gain in disk space, measured, as in `history`; null when nothing was deleted for good or it could not be told. Bytes in a
        /// Trash are not freed until it is emptied.
        @Nullable var reclaimedBytes: Int64?
        /// The receipt of the run, for putting back what went to the Trash. Null when nothing was removed.
        @Nullable var receipt: String?
        let done: [Ref]
        let failed: [Problem]
        /// Left for later because their tool was at work.
        let busy: [Problem]
        /// Left alone because Ctrl-C came before them.
        let notStarted: [Ref]
    }

    let schemaVersion = Output.schemaVersion
    let command = "clean"
    let dryRun: Bool
    @Nullable var version: String?
    /// "partial" without Full Disk Access, or when part of the scan took too long and was left out.
    let scanStatus: String
    let fullDiskAccess: Bool
    let durationSeconds: Double
    let categories: [String]
    /// What `clean` takes with these options.
    let selectedBytes: Int64
    let items: [Item]
    /// Null for a dry run, or when nothing was selected.
    @Nullable var result: Outcome?

    init(plan: CleanPlan, categories: [String], dryRun: Bool, outcome: Outcome?, fullDiskAccess: Bool, duration: TimeInterval,
         version: String?, timedOut: Bool = Deadlines.missedCount > 0) {
        self.dryRun = dryRun
        self.version = version
        scanStatus = fullDiskAccess && !timedOut ? "complete" : "partial"
        self.fullDiskAccess = fullDiskAccess
        durationSeconds = (duration * 10).rounded() / 10
        self.categories = categories
        selectedBytes = plan.takenBytes
        items = plan.entries.map { entry in
            let item = entry.item
            return Item(id: item.id, title: item.title, path: item.url?.path, sizeBytes: item.size, level: item.level.rawValue,
                        removal: ScanReport.name(item.removal), action: ScanReport.name(item.action),
                        selected: entry.skipped == nil, skipped: entry.skipped?.rawValue, openApps: entry.apps)
        }
        result = outcome
    }

    static func outcome(_ report: ActionReport) -> Outcome {
        func ref(_ item: ResultItem) -> Ref { Ref(id: item.id, title: item.title, sizeBytes: item.size) }
        func problem(_ pair: (ResultItem, String)) -> Problem { Problem(id: pair.0.id, title: pair.0.title, reason: pair.1) }
        let receipt = Receipts.all().contains { $0.id == report.receipt } ? report.receipt.uuidString : nil
        return Outcome(movedToTrashBytes: report.trashed, removedBytes: report.deleted, reclaimedBytes: report.reclaimed, receipt: receipt,
                       done: report.succeeded.map(ref), failed: report.failed.map(problem), busy: report.busy.map(problem),
                       notStarted: report.notStarted.map(ref))
    }

    /// 0 when everything asked for was done, or nothing was selected. 1 when part failed, or a tool was busy. 3 when
    /// everything that failed was blocked by macOS for want of Full Disk Access. 130 when Ctrl-C stopped it.
    static func exitCode(_ report: ActionReport, fullDiskAccess: Bool) -> Int32 {
        if !report.notStarted.isEmpty { return 130 }
        if report.failed.isEmpty && report.busy.isEmpty { return 0 }
        let blocked = Set(report.needsAccess.map(\.id))
        if report.busy.isEmpty, !fullDiskAccess, report.failed.allSatisfy({ blocked.contains($0.0.id) }) { return CommandLineTool.noPermission }
        return 1
    }

    var text: String {
        var lines = [dryRun ? "Cleanup, dry run" : "Cleanup"]
        for item in items {
            let removal = switch item.removal {
            case "trash": "to the Trash"
            case "delete": "deleted for good"
            case "evict": "kept only in iCloud"
            default: ""
            }
            let note = item.skipped.flatMap { CleanPlan.Reason(rawValue: $0)?.advice }.map { "- " + $0 }
            let apps = item.openApps.isEmpty ? nil : "(" + item.openApps.joined(separator: ", ") + ")"
            let details = [item.sizeBytes.map(FileSize.format) ?? "", item.level, removal,
                           item.path.map { Paths.abbreviate(URL(fileURLWithPath: $0)) } ?? "", apps ?? "", note ?? ""]
            lines.append("   [\(item.selected ? "x" : " ")] " + Output.plain(([item.title] + details).filter { !$0.isEmpty }.joined(separator: "  ")))
        }
        if items.isEmpty { lines.append("Nothing found.") }
        let taken = items.filter(\.selected).count
        if dryRun {
            lines.append("\(taken) of \(items.count) items selected, \(FileSize.format(selectedBytes)). Nothing was removed.")
        } else if let result {
            lines += Self.lines(of: result, selected: taken)
        }
        if !fullDiskAccess {
            lines.append("Partial: this terminal has no Full Disk Access, so some files may be missing. See 'tidymac doctor'.")
        }
        return lines.joined(separator: "\n")
    }

    /// The part after the plan: what was done, what was not, and what to do about it.
    static func lines(of result: Outcome, selected: Int) -> [String] {
        var lines: [String] = []
        var done: [String] = []
        if result.movedToTrashBytes > 0 { done.append("\(FileSize.format(result.movedToTrashBytes)) moved to the Trash") }
        if result.removedBytes > 0 { done.append("\(FileSize.format(result.removedBytes)) deleted for good") }
        if selected == 0 {
            lines.append("Nothing to clean with these options.")
        } else if done.isEmpty {
            lines.append("Nothing was removed.")
        } else {
            lines.append(done.joined(separator: ", ") + ".")
        }
        if let gained = result.reclaimedBytes, gained > 0 { lines.append("Disk space gained: \(FileSize.format(gained)).") }
        for problem in result.failed { lines.append("Failed: \(Output.plain(problem.title)) - \(Output.plain(problem.reason))") }
        for problem in result.busy { lines.append("Left for later: \(Output.plain(problem.title)) - \(Output.plain(problem.reason))") }
        if !result.notStarted.isEmpty { lines.append("Stopped: \(result.notStarted.count) items were not touched.") }
        if let receipt = result.receipt, result.movedToTrashBytes > 0 {
            lines.append("Receipt \(receipt.prefix(8)). Put it back with 'tidymac receipt put-back \(receipt.prefix(8))', or from the app's History.")
        }
        return lines
    }
}
