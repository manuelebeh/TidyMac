import Foundation

/// The only place that names `git`, `xcrun` and `xcode-select`. Without the command line developer tools, running `git`
/// or `xcrun` opens the installer dialog on the person's screen, while `xcode-select -p` only reports. So a program of
/// the tools is never run before `installed` said yes, and `SourceBansTests` fails when another file names one.
enum DeveloperTools {
    /// Whether the developer tools are there, so that `git` and `xcrun` can run without opening the installer.
    static var installed: Bool { Shell.run("/usr/bin/xcode-select", ["-p"]).status == 0 }

    /// An `xcrun` command to put in an action. It only describes: `Executor` runs it, for what a scan found with the tools.
    static func xcrun(_ arguments: String...) -> Command { Command("/usr/bin/xcrun", arguments: arguments) }

    /// Runs `xcrun`, or returns nil when the tools are not installed.
    static func runXcrun(_ arguments: [String], timeout: TimeInterval? = Shell.defaultTimeout) -> Shell.Result? {
        installed ? Shell.run("/usr/bin/xcrun", arguments, timeout: timeout) : nil
    }

    /// A way to run `git` that was checked once. Its answer is nil without the tools, so it is never mistaken for "no".
    static func git() -> @Sendable (_ arguments: [String], _ directory: URL?, _ timeout: TimeInterval?) -> Shell.Result? {
        let available = installed
        return { arguments, directory, timeout in
            available ? Shell.run("/usr/bin/git", arguments, in: directory, timeout: timeout) : nil
        }
    }
}
