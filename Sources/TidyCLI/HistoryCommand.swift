import ArgumentParser
import Foundation
import TidyCore

/// What the app cleaned, newest first, with what its receipts still list.
struct HistoryReport: Encodable {
    struct Run: Encodable {
        let date: String
        let items: Int
        let movedToTrashBytes: Int64
        let removedBytes: Int64
        /// The measured gain in disk space; null when it could not be told.
        @Nullable var reclaimedBytes: Int64?
        /// The one total of a run recorded before the figures were told apart.
        let unsplitBytes: Int64
        /// Only for a malware check.
        @Nullable var scanned: Int?
        @Nullable var threats: Int?
        @Nullable var receipt: String?
        /// "cli" for a run by tidymac; null for the app.
        @Nullable var source: String?
        /// Where each file still waiting in a Trash came from.
        let inTrash: [String]
        let deletedForGood: [String]
    }

    let schemaVersion = Output.schemaVersion
    let command = "history"
    @Nullable var version: String?
    /// How many runs are recorded, listed or not.
    let total: Int
    let runs: [Run]

    static func make(_ entries: [History.Entry], receipts: [Receipt], limit: Int, version: String?) -> HistoryReport {
        let byID = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let dates = ISO8601DateFormatter()
        let runs = entries.sorted { $0.date > $1.date }.prefix(limit).map { entry in
            let receipt = entry.receipt.flatMap { byID[$0] }
            return Run(date: dates.string(from: entry.date), items: entry.items, movedToTrashBytes: entry.trashed,
                       removedBytes: entry.deleted, reclaimedBytes: entry.reclaimed, unsplitBytes: entry.unsplit,
                       scanned: entry.scanned, threats: entry.threats, receipt: entry.receipt?.uuidString, source: entry.source,
                       inTrash: receipt?.waiting.map(\.original) ?? [], deletedForGood: receipt?.deleted ?? [])
        }
        return HistoryReport(version: version, total: entries.count, runs: Array(runs))
    }

    var text: String {
        if runs.isEmpty { return "No history yet." }
        var lines = runs.map { run in
            var parts = [String(run.date.prefix(16).replacingOccurrences(of: "T", with: " ")) + " UTC"]
            if let scanned = run.scanned {
                parts.append("checked \(scanned) items, \(run.threats ?? 0) suspicious")
            } else {
                parts.append("\(run.items) items")
                if run.movedToTrashBytes > 0 { parts.append("\(FileSize.format(run.movedToTrashBytes)) to the Trash") }
                if run.removedBytes > 0 { parts.append("\(FileSize.format(run.removedBytes)) deleted") }
                if run.unsplitBytes > 0 { parts.append("\(FileSize.format(run.unsplitBytes)) removed") }
                if !run.inTrash.isEmpty { parts.append("\(run.inTrash.count) can be put back: receipt \(run.receipt?.prefix(8) ?? "")") }
                if run.source == "cli" { parts.append("by tidymac") }
            }
            return parts.joined(separator: "  ")
        }
        if total > runs.count { lines.append("\(total - runs.count) older not listed.") }
        return lines.joined(separator: "\n")
    }
}

struct HistoryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "history", abstract: "What the app cleaned, and what is still in the Trash from it.",
        discussion: "Putting files back is done in the app. JSON lists the files of each run.")

    @Option(help: "How many runs to list.")
    var limit = 20

    @Flag(help: "Print JSON.")
    var json = false

    func validate() throws {
        if limit < 1 { throw ValidationError("--limit is at least 1.") }
    }

    func run() throws {
        let report = HistoryReport.make(History.entries, receipts: Receipts.all(), limit: limit, version: ToolVersion.current)
        Output.show(json ? try Output.json(report) : report.text)
    }
}
