import ArgumentParser
import Foundation
import TidyCore

struct DoctorReport: Encodable {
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

    var text: String {
        var lines = ["tidymac    \(version ?? "development build")",
                     "Location   \(Output.plain(executable))",
                     "macOS      \(macos)",
                     "App        " + (appSettingsFound ? "settings found" : "no settings found")]
        lines.append("Full Disk Access   " + (fullDiskAccess ? "yes" : "no"))
        if !fullDiskAccess {
            lines.append("""
              Scans are partial. tidymac uses the access of your terminal, not the one of the TidyMac app.
              Allow your terminal in System Settings › Privacy & Security › Full Disk Access, then restart it:
              open "\(Permissions.fullDiskAccessSettings.absoluteString)"
            """)
        }
        lines.append("Tools")
        for name in Self.toolNames {
            lines.append("  \(name.padding(toLength: 8, withPad: " ", startingAt: 0))\(tools[name].flatMap { $0 } ?? "not found")")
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
        Output.show(json ? try Output.json(report) : report.text)
    }
}
