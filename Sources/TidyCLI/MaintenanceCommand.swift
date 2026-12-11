import ArgumentParser
import Foundation
import TidyCore

/// The app's maintenance tasks. All of them need the administrator password, which the command line never asks for,
/// so they can be listed here and run from the app, not from here.
struct MaintenanceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "maintenance",
        abstract: "The maintenance tasks the app can run.",
        discussion: "Tasks are listed, not run: they need the administrator password, which tidymac never asks for. Run them from the app's Performance screen.",
        subcommands: [List.self],
        defaultSubcommand: List.self)

    struct Listing: Encodable {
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

        var text: String {
            if tasks.isEmpty { return "No maintenance task is available on this Mac." }
            var lines = tasks.map { task in
                var parts = [task.id, task.title]
                if task.admin { parts.append("needs the administrator password: run it from the app") }
                if task.heavy { parts.append("slow") }
                parts.append(task.lastRun.map { "last run \($0.prefix(16).replacingOccurrences(of: "T", with: " ")) UTC" } ?? "never run")
                return Output.plain(parts.joined(separator: "  "))
            }
            lines.append("Nothing was run.")
            return lines.joined(separator: "\n")
        }
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "list", abstract: "The tasks this Mac can run, and when each last ran.")

        @Flag(help: "Print JSON.") var json = false

        func run() throws {
            let runs = UserDefaults.standard.dictionary(forKey: "TidyMac.taskRuns") as? [String: Date] ?? [:]
            let listing = Listing.make(PerformanceEngine.availableTasks(), lastRun: runs, version: ToolVersion.current)
            Output.show(json ? try Output.json(listing) : listing.text)
        }
    }
}
