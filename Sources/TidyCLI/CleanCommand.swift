import ArgumentParser
import Foundation
import TidyCore

struct CleanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clean",
        abstract: "Clean what the app would clean, to the Trash.",
        discussion: """
        Without a category, cleans the ones the app cleans on its own: \(CleanupEngine.unattended.sorted().joined(separator: ", ")). \
        Name others to include them: \(CleanupEngine.categories.map(\.id).joined(separator: ", ")).

        Only items ticked in the app and marked Safe are taken, and they go to the Trash. Anything else needs an option \
        that says so: --include-review for Check First items, --permanent for what is deleted for good (emptying the \
        Trash, for one). --item takes one item by the id that --dry-run --json prints, ticked or not. Whatever needs \
        the administrator password stays for the app: tidymac never asks for it.

        Without a terminal, or with --json, nothing is removed unless --yes is given. With a terminal, the list is \
        shown and you are asked. Files used by an open app are left, and listed.

        Ctrl-C stops between two items and still writes the receipt. Exit status: 0 done, 1 something failed or was \
        left for later, 2 refused (no --yes, wrong arguments), 3 not allowed to read or remove (Full Disk Access), 130 stopped.
        """)

    @Argument(help: "What to clean.", completion: .list(CleanupEngine.categories.map(\.id)))
    var categories: [String] = []

    @Flag(help: "Show what would be cleaned, and remove nothing.")
    var dryRun = false

    @Flag(help: "Do not ask. Needed without a terminal.")
    var yes = false

    @Flag(help: "Also take Check First items: they cost something to get back.")
    var includeReview = false

    @Flag(help: "Also take what is deleted for good.")
    var permanent = false

    @Option(name: .customLong("item"), help: ArgumentHelp("Clean only this item, by its id. Can be repeated.", valueName: "id"))
    var items: [String] = []

    @Flag(help: "Print JSON. It never asks: add --yes to clean.")
    var json = false

    func validate() throws {
        let known = Set(CleanupEngine.categories.map(\.id))
        if let unknown = categories.first(where: { !known.contains($0) }) {
            throw ValidationError("No category '\(unknown)'. Categories: \(CleanupEngine.categories.map(\.id).joined(separator: ", ")).")
        }
        if dryRun && yes { throw ValidationError("--dry-run removes nothing, so --yes has nothing to confirm.") }
    }

    func run() async throws {
        // Decided before anything is looked at, so that a script missing --yes fails every time, not only when
        // there happens to be something to clean.
        let canAsk = !json && isatty(STDIN_FILENO) != 0
        if !dryRun && !yes && !canAsk {
            Output.error("Nothing is removed without --yes when there is no terminal to ask. Try --dry-run first.")
            throw ExitCode(CommandLineTool.refused)
        }
        let start = Date()
        let ids = categories.isEmpty ? CleanupEngine.unattended : Set(categories)
        let groups = await CleanupEngine.groups(ids: ids) { Output.progress($0) }
        let open = OpenApps.current()
        let plan: CleanPlan
        do {
            plan = try CleanPlan.make(groups, includeReview: includeReview, permanent: permanent,
                                      only: items.isEmpty ? nil : Set(items), open: open)
        } catch let error as ValidationError {
            Output.error(error.message)
            throw ExitCode(CommandLineTool.refused)
        }
        let names = CleanupEngine.categories.map(\.id).filter(ids.contains)
        let fullDiskAccess = Permissions.hasFullDiskAccess
        func report(outcome: CleanReport.Outcome?) -> CleanReport {
            CleanReport(plan: plan, categories: names, dryRun: dryRun, outcome: outcome, fullDiskAccess: fullDiskAccess,
                        duration: Date().timeIntervalSince(start), version: ToolVersion.current)
        }
        func show(_ report: CleanReport) throws { try Output.show(report, json: json) }

        if dryRun { try show(report(outcome: nil)); return }
        if plan.taken.isEmpty { try show(report(outcome: CleanReport.outcome(ActionReport()))); return }

        if !yes {
            Output.show(report(outcome: nil).text(.stdout))
            guard Self.confirm("Clean \(plan.taken.count) items, \(FileSize.format(plan.takenBytes))? [y/N] ") else {
                Output.error("Nothing was removed.")
                throw ExitCode(CommandLineTool.refused)
            }
        }
        if RunLock.isHeld() {
            Output.error("TidyMac is cleaning right now. Try again when it is done.")
            throw ExitCode.failure
        }

        let items = plan.taken
        let work = Task.detached { await Executor.run(items, administrator: false, source: "cli") }
        let watch = Interrupt.watch(work)
        let result = await work.value
        watch.cancel()
        signal(SIGINT, SIG_DFL)

        try show(report(outcome: CleanReport.outcome(result)))
        let code = CleanReport.exitCode(result, fullDiskAccess: fullDiskAccess)
        if code != 0 { throw ExitCode(code) }
    }

    static func confirm(_ question: String) -> Bool {
        FileHandle.standardError.write(Data(Output.question(question).utf8))
        guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return answer == "y" || answer == "yes"
    }
}

/// Ctrl-C while removing: the first stops after the item at work, so that none is left half removed and the receipt is
/// written; a second quits at once.
enum Interrupt {
    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    }

    static func watch<Result: Sendable>(_ work: Task<Result, Never>, quit: @escaping @Sendable () -> Void = { _exit(130) }) -> DispatchSourceSignal {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        let count = Count()
        source.setEventHandler {
            if count.next() == 1 {
                Output.error("Stopping after the item at work. Ctrl-C again quits at once, without a receipt.")
                work.cancel()
            } else {
                quit()
            }
        }
        source.resume()
        return source
    }
}
