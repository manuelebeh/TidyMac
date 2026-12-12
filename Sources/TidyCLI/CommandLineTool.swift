import ArgumentParser
import Foundation
import TidyCore

/// Entry point of `tidymac`. It only reads, apart from `clean`, `uninstall`, `receipt put-back`, `maintenance run` and the ignore list.
public enum CommandLineTool {
    /// 0: done. 1: failed. 2: refused, such as wrong arguments or running as root. 3: not allowed to read.
    static let refused: Int32 = 2
    static let noPermission: Int32 = 3

    public static func main() async {
        if let reason = refusal(user: geteuid()) {
            Output.error(reason)
            Foundation.exit(refused)
        }
        shareAppSettings()
        do {
            var command = try TidyMacCommand.parseAsRoot()
            if var asynchronous = command as? AsyncParsableCommand {
                try await asynchronous.run()
            } else {
                try command.run()
            }
        } catch {
            let code = exitCode(for: error)
            let message = TidyMacCommand.fullMessage(for: error)
            if !message.isEmpty { code == 0 ? Output.show(message) : Output.error(message) }
            Foundation.exit(code)
        }
    }

    /// As root the tool would read, and report on, another user's home folder and settings.
    static func refusal(user: uid_t) -> String? {
        user == 0 ? "tidymac does not run as root. Run it without sudo." : nil
    }

    /// The parser's own code for wrong arguments is 64; help and version stay 0.
    static func exitCode(for error: Error) -> Int32 {
        let code = TidyMacCommand.exitCode(for: error)
        return code == .validationFailure ? refused : code.rawValue
    }

    /// TidyCore reads the ignore list, scan settings, extra app folders and task dates from `.standard`: this lets
    /// them come from the app. Anything written still goes to the tool's own domain.
    private static func shareAppSettings() {
        if Bundle.main.bundleIdentifier != BundleMigration.bundleID {
            UserDefaults.standard.addSuite(named: BundleMigration.bundleID)
            // What `clean` does goes into the app's History, not into a list of the tool's own.
            if let app = UserDefaults(suiteName: BundleMigration.bundleID) { History.defaults = app }
        }
    }
}

struct TidyMacCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tidymac",
        abstract: "What TidyMac finds and cleans, from the command line.",
        discussion: """
        Everything only looks, except 'clean' and 'uninstall', which move what you choose to the Trash, 'receipt \
        put-back', which brings it back, 'maintenance run', which runs one maintenance task, and 'ignore add' and 'ignore remove', which change the ignore list. \
        'clean --dry-run' and 'uninstall --dry-run' show what they would do. tidymac never asks \
        for the administrator password: what needs it is left for the app. The one exception is \
        'maintenance run', which from a terminal, after a question, has macOS ask for it in its own window: \
        tidymac never sees the password.

        Full Disk Access is the one of the terminal you run tidymac from, not the one of the TidyMac app. \
        Run 'tidymac doctor' to check it.

        In a terminal the text has colors. NO_COLOR=1 turns them off, CLICOLOR_FORCE=1 keeps them in a pipe. \
        Scripts should read --json: the text is for people and its layout can change.
        """,
        version: ToolVersion.current ?? "development build",
        subcommands: [ScanCommand.self, CleanCommand.self, AnalyzeCommand.self, LargeCommand.self, DuplicatesCommand.self,
                      LeftoversCommand.self, UninstallCommand.self, HistoryCommand.self, ReceiptCommand.self, MaintenanceCommand.self, IgnoreCommand.self,
                      StatusCommand.self, DoctorCommand.self, CompletionCommand.self])
}
