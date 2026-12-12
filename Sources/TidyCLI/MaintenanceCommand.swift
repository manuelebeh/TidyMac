import ArgumentParser
import Foundation
import TidyCore

/// The app's maintenance tasks. All of them need the administrator password, which `tidymac` never asks for or sees: `run`
/// has macOS ask for it in its own window, from a terminal and after a question.
struct MaintenanceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "maintenance",
        abstract: "The maintenance tasks the app can run.",
        discussion: "Every task needs the administrator password. 'run' asks you first, then macOS asks for the password in its own window; tidymac never sees it. Without a terminal nothing runs.",
        subcommands: [List.self, Run.self],
        defaultSubcommand: List.self)

    struct Listing: TextReport {
        struct Task: Encodable {
            let id: String
            let title: String
            let detail: String
            /// The command the app would run.
            let command: String
            /// Needs the administrator password: only the app runs it.
            let admin: Bool
            /// Long-running or disruptive.
            let heavy: Bool
            @Nullable var lastRun: String?
        }

        let schemaVersion = Output.schemaVersion
        let command = "maintenance_list"
        @Nullable var version: String?
        let tasks: [Task]

        static func make(_ tasks: [PerformanceEngine.Task], lastRun: [String: Date], version: String?) -> Listing {
            let dates = ISO8601DateFormatter()
            return Listing(version: version, tasks: tasks.map {
                Task(id: $0.id, title: $0.title, detail: $0.detail, command: ([$0.command.executable] + $0.command.arguments).joined(separator: " "),
                     admin: $0.admin, heavy: $0.heavy, lastRun: lastRun[$0.id].map(dates.string(from:)))
            })
        }

        func text(_ paint: Paint) -> String {
            if tasks.isEmpty { return paint.dim("No maintenance task is available on this Mac.") }
            var lines = Table.lines(tasks.map { task in
                var notes: [Cell] = []
                if task.admin { notes.append(Cell("needs the administrator password", paint.dim)) }
                if task.heavy { notes.append(Cell("slow", paint.amber)) }
                notes.append(Cell(task.lastRun.map { "last run \($0.prefix(16).replacingOccurrences(of: "T", with: " ")) UTC" } ?? "never run", paint.dim))
                return [Cell(Output.plain(task.id), paint.bold), Cell(Output.plain(task.title)), Cell(joining: notes, paint: paint)]
            }, indent: "")
            lines.append("")
            lines.append(paint.dim("Nothing was run. Run one with: ") + "tidymac maintenance run <id>")
            return lines.joined(separator: "\n")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "The tasks this Mac can run, and when each last ran.")

        @Flag(help: "Print JSON.") var json = false

        func run() throws {
            let runs = UserDefaults.standard.dictionary(forKey: "TidyMac.taskRuns") as? [String: Date] ?? [:]
            let listing = Listing.make(PerformanceEngine.availableTasks(), lastRun: runs, version: ToolVersion.current)
            try Output.show(listing, json: json)
        }
    }

    /// What `run` says and returns once the task has been tried.
    static func outcome(_ report: ActionReport, task: PerformanceEngine.Task) -> (text: String, code: Int32) {
        if !report.succeeded.isEmpty { return ("\(Output.plain(task.title)): done.", 0) }
        if let reason = report.failed.first?.1 {
            return ("\(Output.plain(task.title)): \(Output.plain(reason))", reason == Executor.authorizationCancelled ? 130 : 1)
        }
        return ("\(Output.plain(task.title)): not run.", 130)
    }

    struct Run: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "run", abstract: "Run one maintenance task, after macOS asks for the administrator password.",
            discussion: "Needs a terminal: it shows the task and asks 'y/N', then macOS opens its own password window. There is no --yes: someone has to be at the screen. Exit status: 0 done, 1 failed, 2 refused (no terminal, unknown task), 130 cancelled.")

        @Argument(help: ArgumentHelp("A task from 'maintenance list'.", valueName: "id")) var task: String

        func run() async throws {
            let tasks = PerformanceEngine.availableTasks()
            guard let found = tasks.first(where: { $0.id == task }), let item = PerformanceEngine.item(forTask: task) else {
                Output.error("No task '\(Output.plain(task))'. Tasks: \(tasks.map(\.id).joined(separator: ", ")).")
                throw ExitCode(CommandLineTool.refused)
            }
            guard isatty(STDIN_FILENO) != 0 else {
                Output.error("A maintenance task needs a terminal to ask you first, and someone at the screen for the password window. Nothing was run.")
                throw ExitCode(CommandLineTool.refused)
            }
            Output.show("\(found.title): \(found.detail)\n\(([found.command.executable] + found.command.arguments).joined(separator: " "))" + (found.heavy ? "\nThis one is slow." : ""))
            guard CleanCommand.confirm("Run it as administrator? macOS will ask for your password. [y/N] ") else {
                Output.error("Nothing was run.")
                throw ExitCode(CommandLineTool.refused)
            }
            if RunLock.isHeld() {
                Output.error("TidyMac is cleaning right now. Try again when it is done.")
                throw ExitCode.failure
            }
            let work = Task.detached { await Executor.run([item], administrator: true, source: "cli") }
            let watch = Interrupt.watch(work)
            let result = await work.value
            watch.cancel()
            signal(SIGINT, SIG_DFL)
            let outcome = MaintenanceCommand.outcome(result, task: found)
            if outcome.code == 0 {
                PerformanceEngine.markRun(result.succeeded, defaults: UserDefaults(suiteName: BundleMigration.bundleID) ?? .standard)
                Output.show(outcome.text)
            } else {
                Output.error(outcome.text)
                throw ExitCode(outcome.code)
            }
        }
    }
}
