import Foundation
import TidyCore

/// What `clean` prints: the plan, and, once it ran, what happened.
struct CleanReport: TextReport {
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

    func text(_ paint: Paint) -> String {
        var lines = [paint.bold("Cleanup") + (dryRun ? paint.amber("  dry run") : "")]
        lines += Table.lines(items.map { item in
            var notes: [Cell] = []
            if !item.openApps.isEmpty { notes.append(Cell("(" + item.openApps.map(Output.plain).joined(separator: ", ") + ")", paint.amber)) }
            if let advice = item.skipped.flatMap({ CleanPlan.Reason(rawValue: $0)?.advice }) { notes.append(Cell("- " + advice, paint.dim)) }
            return ItemRow.cells(mark: item.selected, size: item.sizeBytes, title: item.title, level: item.level, removal: item.removal,
                                 path: item.path, notes: notes, paint: paint)
        })
        if items.isEmpty { lines.append(paint.dim("Nothing found.")) }
        let taken = items.filter(\.selected).count
        lines.append("")
        if dryRun {
            lines.append(paint.bold("\(taken)") + paint.dim(" of \(items.count) items selected") + paint.separator
                            + paint.bold(FileSize.format(selectedBytes)) + paint.dim(". Nothing was removed."))
            if taken > 0 { lines += paint.hints([("tidymac clean", "clean these, after a question"), ("--item <id>", "take one more")]) }
        } else if let result {
            lines += Self.lines(of: result, selected: taken, paint: paint)
        }
        if !fullDiskAccess {
            lines.append(paint.amber("Partial: this terminal has no Full Disk Access, so some files may be missing. See 'tidymac doctor'."))
        }
        return lines.joined(separator: "\n")
    }

    /// The part after the plan: what was done, what was not, and what to do about it.
    static func lines(of result: Outcome, selected: Int, paint: Paint = .plain) -> [String] {
        var lines: [String] = []
        var done: [String] = []
        if result.movedToTrashBytes > 0 { done.append(paint.bold(FileSize.format(result.movedToTrashBytes)) + " moved to the Trash") }
        if result.removedBytes > 0 { done.append(paint.bold(FileSize.format(result.removedBytes)) + " " + paint.red("deleted for good")) }
        if selected == 0 {
            lines.append(paint.dim("Nothing to clean with these options."))
        } else if done.isEmpty {
            lines.append(paint.dim("Nothing was removed."))
        } else {
            lines.append(paint.green("✓ ") + done.joined(separator: ", ") + ".")
        }
        if let gained = result.reclaimedBytes, gained > 0 { lines.append(paint.dim("Disk space gained: ") + paint.green(FileSize.format(gained)) + ".") }
        for problem in result.failed {
            lines.append(paint.red("Failed: ") + Output.plain(problem.title) + paint.dim(" - " + Output.plain(problem.reason)))
        }
        for problem in result.busy {
            lines.append(paint.amber("Left for later: ") + Output.plain(problem.title) + paint.dim(" - " + Output.plain(problem.reason)))
        }
        if !result.notStarted.isEmpty { lines.append(paint.amber("Stopped: \(result.notStarted.count) items were not touched.")) }
        if let receipt = result.receipt, result.movedToTrashBytes > 0 {
            lines.append(paint.dim("Receipt ") + paint.bold(String(receipt.prefix(8))) + paint.dim(". Put it back with ")
                            + "tidymac receipt put-back \(receipt.prefix(8))" + paint.dim(", or from the app's History."))
        }
        return lines
    }
}
