import ArgumentParser
import Foundation
import TidyCore

/// One run's receipt, as `receipt list` and `receipt show` print it.
struct ReceiptReport: TextReport {
    struct Move: Encodable {
        let title: String
        let original: String
        let sizeBytes: Int64
        /// Whether it was put back already.
        let restored: Bool
    }

    let id: String
    let date: String
    let movedToTrash: [Move]
    /// Only listed: deleted for good cannot be put back.
    let deletedForGood: [String]
    let waitingCount: Int

    init(_ receipt: Receipt) {
        id = receipt.id.uuidString
        date = ISO8601DateFormatter().string(from: receipt.date)
        movedToTrash = receipt.moves.map { Move(title: $0.title, original: $0.original, sizeBytes: $0.bytes, restored: $0.restored) }
        deletedForGood = receipt.deleted
        waitingCount = receipt.waiting.count
    }

    var shortID: String { String(id.prefix(8)) }

    func summary(_ paint: Paint = .plain) -> String {
        let waiting = movedToTrash.filter { !$0.restored }
        var parts = [paint.green("\(waiting.count) can be put back")]
        if waiting.count < movedToTrash.count { parts.append("\(movedToTrash.count - waiting.count) already back") }
        if !deletedForGood.isEmpty { parts.append(paint.red("\(deletedForGood.count) deleted for good")) }
        return paint.bold(shortID) + "  " + paint.dim("\(date.prefix(16).replacingOccurrences(of: "T", with: " ")) UTC") + "  "
            + parts.joined(separator: paint.separator)
    }

    func text(_ paint: Paint) -> String {
        func short(_ path: String) -> String { Output.plain(Paths.abbreviate(URL(fileURLWithPath: path))) }
        var rows = movedToTrash.map { move in
            [Cell(move.restored ? "back" : "trash", move.restored ? paint.green : paint.amber),
             Cell(FileSize.format(move.sizeBytes), right: true), Cell(short(move.original))]
        }
        rows += deletedForGood.map { [Cell("gone", paint.red), Cell(""), Cell(short($0), paint.dim)] }
        return ([summary(paint)] + Table.lines(rows)).joined(separator: "\n")
    }
}

struct ReceiptCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "receipt",
        abstract: "What a cleaning moved to the Trash, and putting it back.",
        discussion: "Every cleaning that moved or deleted something leaves a receipt, in the app and in tidymac. 'tidymac history' shows their ids.",
        subcommands: [List.self, Show.self, PutBack.self],
        defaultSubcommand: List.self)

    /// The receipt an id names: the whole id, or the start of it (at least 8 characters) when only one matches.
    static func find(_ id: String, in receipts: [Receipt]) throws -> Receipt {
        let wanted = id.lowercased()
        guard wanted.count >= 8 else { throw ValidationError("Give at least the first 8 characters of the receipt id.") }
        let found = receipts.filter { $0.id.uuidString.lowercased().hasPrefix(wanted) }
        if found.count > 1 { throw ValidationError("Several receipts start with '\(Output.plain(id))'. Give more of the id.") }
        guard let receipt = found.first else {
            throw ValidationError("No receipt '\(Output.plain(id))'. See 'tidymac receipt list'.")
        }
        return receipt
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "The receipts kept, newest first.")

        struct Listing: Encodable {
            let schemaVersion = Output.schemaVersion
            let command = "receipt_list"
            @Nullable var version: String?
            let receipts: [ReceiptReport]
        }

        @Flag(help: "Print JSON.") var json = false

        func run() throws {
            let receipts = Receipts.all().map(ReceiptReport.init)
            Output.show(json ? try Output.json(Listing(version: ToolVersion.current, receipts: receipts))
                        : receipts.isEmpty ? "No receipts." : receipts.map { $0.summary(.stdout) }.joined(separator: "\n"))
        }
    }

    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "show", abstract: "What one receipt moved, and what is still in the Trash.")

        struct Detail: Encodable {
            let schemaVersion = Output.schemaVersion
            let command = "receipt_show"
            @Nullable var version: String?
            let receipt: ReceiptReport
        }

        @Argument(help: "The receipt id, or its first 8 characters.") var id: String
        @Flag(help: "Print JSON.") var json = false

        func run() throws {
            let receipt = try Self.resolve(id)
            let report = ReceiptReport(receipt)
            Output.show(json ? try Output.json(Detail(version: ToolVersion.current, receipt: report)) : report.text(.stdout))
        }

        static func resolve(_ id: String) throws -> Receipt {
            do { return try ReceiptCommand.find(id, in: Receipts.all()) } catch let error as ValidationError {
                Output.error(error.message)
                throw ExitCode(CommandLineTool.refused)
            }
        }
    }

    struct PutBack: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "put-back",
            abstract: "Move what is still in the Trash back where it was.",
            discussion: """
            Only what is still in the Trash, unchanged, and only where nothing else has taken its place: otherwise it \
            is left and the reason is printed. Without a terminal, or with --json, --yes is needed. Exit status: 0 all back, \
            1 something could not be put back, 2 refused.
            """)

        struct Outcome: TextReport {
            let schemaVersion = Output.schemaVersion
            let command = "receipt_put_back"
            @Nullable var version: String?
            let receipt: String
            let restored: [String]
            let failed: [Failure]
            /// Back, but its job will only load at the next login.
            let notLoaded: [String]

            struct Failure: Encodable {
                let path: String
                let reason: String
            }

            func text(_ paint: Paint) -> String {
                var lines = [paint.green("✓ ") + paint.bold("\(restored.count)") + " put back."]
                for failure in failed {
                    lines.append(paint.red("Not put back: ") + Output.plain(failure.path) + paint.dim(" - " + Output.plain(failure.reason)))
                }
                for path in notLoaded { lines.append(paint.amber("Back, loads at next login: ") + Output.plain(path)) }
                return lines.joined(separator: "\n")
            }
        }

        @Argument(help: "The receipt id, or its first 8 characters.") var id: String

        @Option(name: .customLong("item"), help: ArgumentHelp("Put back only this one, by its original path. Can be repeated.", valueName: "path"),
                completion: .file())
        var items: [String] = []

        @Flag(help: "Do not ask. Needed without a terminal.") var yes = false
        @Flag(help: "Print JSON. It never asks: add --yes.") var json = false

        /// What the options select among a receipt's waiting moves; an original path that is not waiting is an error.
        static func chosen(_ receipt: Receipt, items: [String]) throws -> [TrashMove] {
            guard !items.isEmpty else { return receipt.waiting }
            let wanted = Set(items.map(UninstallSelection.path))
            let waiting = receipt.waiting
            let known = Set(waiting.map { URL(fileURLWithPath: $0.original).standardizedFileURL.path })
            if let unknown = wanted.subtracting(known).sorted().first {
                throw ValidationError("'\(Output.plain(unknown))' is not waiting in this receipt. 'tidymac receipt show' lists them.")
            }
            return waiting.filter { wanted.contains(URL(fileURLWithPath: $0.original).standardizedFileURL.path) }
        }

        func run() throws {
            let canAsk = !json && isatty(STDIN_FILENO) != 0
            if !yes && !canAsk {
                Output.error("Nothing is put back without --yes when there is no terminal to ask.")
                throw ExitCode(CommandLineTool.refused)
            }
            let receipt = try Show.resolve(id)
            let moves: [TrashMove]
            do { moves = try Self.chosen(receipt, items: items) } catch let error as ValidationError {
                Output.error(error.message)
                throw ExitCode(CommandLineTool.refused)
            }
            guard !moves.isEmpty else {
                Output.show(json ? try Output.json(Outcome(version: ToolVersion.current, receipt: receipt.id.uuidString, restored: [], failed: [], notLoaded: []))
                            : "Nothing is waiting in the Trash for this receipt.")
                return
            }
            if !yes {
                Output.show(ReceiptReport(receipt).text(.stdout))
                FileHandle.standardError.write(Data(Output.question("Put back \(moves.count) items? [y/N] ").utf8))
                guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased(), answer == "y" || answer == "yes" else {
                    Output.error("Nothing was put back.")
                    throw ExitCode(CommandLineTool.refused)
                }
            }
            if RunLock.isHeld() {
                Output.error("TidyMac is cleaning right now. Try again when it is done.")
                throw ExitCode.failure
            }
            let result = TidyCore.PutBack.run(moves)
            let outcome = Outcome(version: ToolVersion.current, receipt: receipt.id.uuidString,
                                  restored: result.restored.map(\.original),
                                  failed: result.failed.map { Outcome.Failure(path: $0.0.original, reason: $0.1) },
                                  notLoaded: result.notLoaded.map(\.original))
            try Output.show(outcome, json: json)
            if !result.failed.isEmpty { throw ExitCode.failure }
        }
    }
}
