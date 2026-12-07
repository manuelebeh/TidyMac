import ArgumentParser
import Foundation
import TidyCore

enum ScanModule: String, CaseIterable, ExpressibleByArgument {
    /// The app's Full Scan.
    case full, cleanup, protection, performance, applications, clutter

    /// The same engines as the app, except that updates are only looked for when asked.
    func engine(checkUpdates: Bool, root: URL) -> any ScanEngine {
        let updates: ApplicationsEngine.UpdateCheck = checkUpdates ? .readOnly : .off
        return switch self {
        case .full: SmartCareEngine(updates: updates)
        case .cleanup: CleanupEngine()
        case .protection: ProtectionEngine()
        case .performance: PerformanceEngine()
        case .applications: ApplicationsEngine(updates: updates)
        case .clutter: ClutterEngine(root: root)
        }
    }
}

struct ScanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scan",
        abstract: "List what a module finds. Nothing is removed.",
        discussion: """
        Without a module, runs the app's Full Scan. The app's ignore list and scan settings apply.

        The performance scan asks System Events for your login items: macOS may ask to allow your terminal to do so.
        """)

    @Argument(help: "What to scan.")
    var module: ScanModule = .full

    @Flag(help: "Print JSON.")
    var json = false

    @Flag(help: "Also look for app updates. This asks developers' update feeds, the App Store and Homebrew.")
    var checkUpdates = false

    @Option(help: ArgumentHelp("The folder 'clutter' looks in. Default: your home folder. Downloads are always listed.",
                               valueName: "folder"))
    var path: String?

    func validate() throws {
        if checkUpdates, module != .full, module != .applications {
            throw ValidationError("--check-updates only applies to 'scan' and 'scan applications'.")
        }
        guard let path else { return }
        if module != .clutter { throw ValidationError("--path only applies to 'scan clutter'.") }
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) || !isFolder.boolValue {
            throw ValidationError("No folder at '\(path)'.")
        }
    }

    func run() async throws {
        let root = path.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? Paths.home
        // Progress goes to the error stream, and only to a person: it never mixes with the results.
        let watched = isatty(STDERR_FILENO) != 0
        let start = Date()
        let groups = IgnoreList.apply(await module.engine(checkUpdates: checkUpdates, root: root).scan { step in
            if watched { Output.error("Scanning: " + Output.plain(step)) }
        })
        let report = ScanReport(module: module.rawValue, groups: groups, fullDiskAccess: Permissions.hasFullDiskAccess,
                                duration: Date().timeIntervalSince(start), version: ToolVersion.current)
        print(json ? try Output.json(report) : report.text)
    }
}
