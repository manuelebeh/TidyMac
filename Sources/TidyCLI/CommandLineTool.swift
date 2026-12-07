import ArgumentParser
import Foundation
import TidyCore

/// Entry point of `tidymac`. It only reads, apart from `ignore add` and `ignore remove`.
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
        }
    }
}

struct TidyMacCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tidymac",
        abstract: "See what TidyMac would find, from the command line.",
        discussion: """
        Nothing on your disk is removed or changed. The one thing tidymac writes is the ignore list, with \
        'ignore add' and 'ignore remove'.

        Full Disk Access is the one of the terminal you run tidymac from, not the one of the TidyMac app. \
        Run 'tidymac doctor' to check it.
        """,
        version: ToolVersion.current ?? "development build",
        subcommands: [ScanCommand.self, AnalyzeCommand.self, LargeCommand.self, DuplicatesCommand.self,
                      LeftoversCommand.self, UninstallCommand.self, HistoryCommand.self, IgnoreCommand.self,
                      StatusCommand.self, DoctorCommand.self, CompletionCommand.self])
}
