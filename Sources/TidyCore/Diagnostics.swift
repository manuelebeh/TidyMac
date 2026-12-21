import Darwin
import Foundation

/// What a maintainer needs to read a bug report: versions, Mac model, permissions and settings. It is made to be pasted
/// by the user into an issue, so it holds no path, user name, app name, drive name or device name, and nothing leaves
/// the Mac by itself.
public struct DiagnosticInfo: Equatable, Sendable {
    /// Where the running copy lives. Only a category: the real path can hold a user name.
    public enum Location: String, Sendable {
        case applications = "/Applications"
        case userApplications = "~/Applications"
        case otherFolder = "another folder"
        case diskImage = "a disk image"
        case translocated = "a quarantined copy (App Translocation)"
        case development = "a development build"
    }

    public var version: String?
    public var build: String?
    public var macOS: String
    public var modelIdentifier: String
    public var architecture: String
    public var runsUnderRosetta: Bool
    public var location: Location
    public var installedByHomebrew: Bool
    public var fullDiskAccess: Bool
    /// The state of the notification permission, when the caller could read it.
    public var notifications: String?
    public var checksDaily: Bool
    public var installsAutomatically: Bool
    public var opensAtLogin: Bool?
    public var showsInMenuBar: Bool
    public var keepsDockIcon: Bool
    public var language: String
    public var commandLineToolLinked: Bool
    public var storageTotal: Int64
    public var storageAvailable: Int64
    public var memoryTotal: Int64
    public var memoryPressure: String
    public var driveHealth: String

    /// Plain text in English, whatever the language of the app, so one reader can read every report.
    public var text: String {
        let gb = { (bytes: Int64) in String(format: "%.0f GB", Double(bytes) / 1_000_000_000) }
        let yes = { (on: Bool) in on ? "yes" : "no" }
        var lines = [
            "TidyMac     " + (version.map { v in build.map { "\(v) (\($0))" } ?? v } ?? "development build"),
            "macOS       \(macOS)",
            "Mac         \(modelIdentifier), \(architecture)\(runsUnderRosetta ? ", running under Rosetta" : "")",
            "Location    \(location.rawValue)",
            "Homebrew    " + (installedByHomebrew ? "installed as a cask" : "not installed as a cask"),
            "Language    \(language)",
            "Full Disk Access   \(yes(fullDiskAccess))",
        ]
        if let notifications { lines.append("Notifications      \(notifications)") }
        lines += [
            "Daily update check \(yes(checksDaily))",
            "Automatic install  \(yes(installsAutomatically))",
        ]
        if let opensAtLogin { lines.append("Open at Login      \(yes(opensAtLogin))") }
        lines += [
            "Menu bar item      \(yes(showsInMenuBar))",
            "Dock icon kept     \(yes(keepsDockIcon))",
            "Command line tool  " + (commandLineToolLinked ? "linked" : "not linked"),
            "Startup disk       \(gb(storageAvailable)) free of \(gb(storageTotal)), \(driveHealth)",
            "Memory             \(gb(memoryTotal)), pressure \(memoryPressure.lowercased())",
        ]
        return lines.joined(separator: "\n")
    }

    /// The category of a bundle's place, from where it is. `home` is injected so a test never reads the real one.
    public static func location(of bundle: URL, hasBundleID: Bool, home: URL = Paths.home) -> Location {
        let path = bundle.standardizedFileURL.path
        if path.hasPrefix("/Volumes/") { return .diskImage }
        if path.contains("/AppTranslocation/") { return .translocated }
        if !hasBundleID { return .development }
        if path.hasPrefix("/Applications/") { return .applications }
        if path.hasPrefix(home.standardizedFileURL.path + "/Applications/") { return .userApplications }
        return .otherFolder
    }

    /// Reads this Mac. `notifications` and `opensAtLogin` come from the app, which is the one that can ask.
    public static func current(notifications: String? = nil, opensAtLogin: Bool? = nil,
                               defaults: UserDefaults = .standard) -> DiagnosticInfo {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let storage = SystemMonitor.storage(), memory = SystemMonitor.memory()
        let bundle = Bundle.main
        let health: String
        switch SystemMonitor.driveHealth() {
        case .good: health = "S.M.A.R.T. verified"
        case .failing: health = "S.M.A.R.T. failing"
        case .unknown: health = "S.M.A.R.T. unknown"
        }
        let pressure = memory.pressureLevel >= 4 ? "critical" : memory.pressureLevel >= 2 ? "high" : "normal"
        return DiagnosticInfo(
            version: SelfUpdate.currentVersion, build: SelfUpdate.currentBuild,
            macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            modelIdentifier: sysctlString("hw.model") ?? "unknown", architecture: sysctlString("hw.machine") ?? "unknown",
            runsUnderRosetta: sysctlInt("sysctl.proc_translated") == 1,
            location: location(of: bundle.bundleURL, hasBundleID: bundle.bundleIdentifier != nil),
            installedByHomebrew: HomebrewCask.owner(of: bundle.bundleURL) != nil,
            fullDiskAccess: Permissions.hasFullDiskAccess, notifications: notifications,
            checksDaily: GeneralSettings.checksForUpdates(defaults), installsAutomatically: GeneralSettings.installsUpdates(defaults),
            opensAtLogin: opensAtLogin, showsInMenuBar: GeneralSettings.showsMenuBarItem(defaults),
            keepsDockIcon: GeneralSettings.keepsDockIcon(defaults),
            language: bundle.preferredLocalizations.first ?? "en",
            commandLineToolLinked: CommandLineLink.state() == .installed,
            storageTotal: storage.total, storageAvailable: storage.available,
            memoryTotal: memory.total, memoryPressure: pressure, driveHealth: health)
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(nulTerminated: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}
