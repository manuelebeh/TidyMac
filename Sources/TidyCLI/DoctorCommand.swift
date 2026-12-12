import ArgumentParser
import Foundation
import TidyCore

struct DoctorReport: TextReport {
    let schemaVersion = Output.schemaVersion
    let command = "doctor"
    @Nullable var version: String?
    let executable: String
    let macos: String
    /// Of this process, which gets it from the terminal.
    let fullDiskAccess: Bool
    /// Whether the TidyMac app has saved settings for this user.
    let appSettingsFound: Bool
    let terminal: Bool
    /// Where each tool a scan uses was found, or null.
    let tools: [String: String?]

    static let toolNames = ["xcrun", "brew", "docker", "pnpm", "uv"]

    static func current() -> DoctorReport {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return DoctorReport(
            version: ToolVersion.current,
            executable: Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0],
            macos: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            fullDiskAccess: Permissions.hasFullDiskAccess,
            appSettingsFound: UserDefaults.standard.persistentDomain(forName: BundleMigration.bundleID) != nil,
            terminal: isatty(STDIN_FILENO) != 0,
            tools: Dictionary(uniqueKeysWithValues: toolNames.map { ($0, Shell.path(of: $0)) }))
    }

    func text(_ paint: Paint) -> String {
        func label(_ text: String) -> String { paint.dim(text.padding(toLength: 18, withPad: " ", startingAt: 0)) }
        func check(_ ok: Bool, _ text: String) -> String { ok ? paint.green("✓ ") + text : paint.red("✗ ") + text }
        var lines = [label("tidymac") + paint.bold(version ?? "development build"),
                     label("Location") + Output.plain(executable),
                     label("macOS") + macos,
                     label("App") + check(appSettingsFound, appSettingsFound ? "settings found" : "no settings found"),
                     label("Full Disk Access") + check(fullDiskAccess, fullDiskAccess ? "yes" : "no")]
        if !fullDiskAccess {
            lines.append("")
            lines.append(paint.amber("  Scans are partial.") + " tidymac uses the access of your terminal, not the one of the TidyMac app.")
            lines.append("  Allow your terminal in System Settings › Privacy & Security › Full Disk Access, then restart it:")
            lines.append("  " + paint.accent("open \"\(Permissions.fullDiskAccessSettings.absoluteString)\""))
            lines.append("")
        }
        lines.append(paint.bold("Tools"))
        for name in Self.toolNames {
            let found = tools[name].flatMap { $0 }
            lines.append("  " + name.padding(toLength: 8, withPad: " ", startingAt: 0)
                            + (found.map { paint.green("✓ ") + paint.dim(Output.plain($0)) } ?? paint.dim("– not found")))
        }
        return lines.joined(separator: "\n")
    }
}

struct DoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "doctor", abstract: "Check what tidymac can read and use.")

    @Flag(help: "Print JSON.")
    var json = false

    func run() throws {
        let report = DoctorReport.current()
        try Output.show(report, json: json)
    }
}
