import AppKit
import Foundation

/// Privacy & Security module: suspicious launch agents (a heuristic, not a virus scan), security settings, Privacy, Application Permissions.
public struct ProtectionEngine: ScanEngine {
    public init() {}

    public func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup] {
        progress(String(localized: "Launch agents and daemons"))
        guard let threats = await readInBackground({ Self.suspiciousLaunchItems() }) else { return [] }
        progress(String(localized: "Browsers"))
        guard let privacy = await readInBackground({ Self.privacyItems() }),
              let firefox = await readInBackground({ Self.firefoxHistory() }) else { return [] }
        progress(String(localized: "Application permissions"))
        guard let perms = await readInBackground({ Self.permissions() }) else { return [] }
        progress(String(localized: "Security settings"))
        guard let security = await readInBackground({ Self.securitySettings() }) else { return [] }
        return [threats, security, privacy, firefox, perms].filter { !$0.isEmpty }
    }

    // MARK: Security settings

    public enum SecurityStatus: Sendable { case on, off, unknown }

    /// A built-in protection of macOS: how to read its setting, and what to do when it is off.
    struct SecurityCheck: Sendable {
        let id: String
        let title: String
        let tool: String
        let arguments: [String]
        let offAdvice: String
        let settings: String
        let status: @Sendable (String) -> SecurityStatus
    }

    static let securityPane = "x-apple.systempreferences:com.apple.preference.security"

    static let securityChecks: [SecurityCheck] = [
        SecurityCheck(id: "gatekeeper", title: String(localized: "Gatekeeper"), tool: "/usr/sbin/spctl", arguments: ["--status"],
                      offAdvice: String(localized: "Apps are not checked before they open. Turn it back on in Privacy & Security."),
                      settings: securityPane, status: { readStatus($0, on: "assessments enabled", off: "assessments disabled") }),
        SecurityCheck(id: "filevault", title: "FileVault", tool: "/usr/bin/fdesetup", arguments: ["status"],
                      offAdvice: String(localized: "Your disk is not encrypted. Turn it on in Privacy & Security."),
                      settings: securityPane, status: { readStatus($0, on: "FileVault is On", off: "FileVault is Off") }),
        SecurityCheck(id: "firewall", title: String(localized: "Firewall"), tool: "/usr/libexec/ApplicationFirewall/socketfilterfw", arguments: ["--getglobalstate"],
                      offAdvice: String(localized: "Incoming connections are not filtered. Turn it on in Network › Firewall."),
                      settings: "x-apple.systempreferences:com.apple.Network-Settings.extension",
                      status: { readStatus($0, on: "Firewall is enabled", off: "Firewall is disabled") }),
        SecurityCheck(id: "sip", title: String(localized: "System Integrity Protection"), tool: "/usr/bin/csrutil", arguments: ["status"],
                      offAdvice: String(localized: "System files are not protected. It can only be turned back on from Recovery, with `csrutil enable`."),
                      settings: securityPane, status: { readStatus($0, on: "status: enabled.", off: "status: disabled.") }),
    ]

    /// Anything else, such as a custom SIP configuration, stays unknown rather than being reported as fine.
    static func readStatus(_ output: String, on: String, off: String) -> SecurityStatus {
        output.contains(on) ? .on : output.contains(off) ? .off : .unknown
    }

    @Sendable static func securitySettings() -> ResultGroup {
        securityGroup(results: Dictionary(uniqueKeysWithValues: securityChecks.map { ($0.id, Shell.run($0.tool, $0.arguments)) }),
                      xprotect: xprotect())
    }

    /// Only what needs attention is listed. This reads settings; it says nothing about whether the Mac is infected.
    static func securityGroup(results: [String: Shell.Result], xprotect: XProtect) -> ResultGroup {
        var items = securityChecks.compactMap { check -> ResultItem? in
            let status = results[check.id].map { $0.status == 0 ? check.status($0.output) : .unknown } ?? .unknown
            guard status != .on else { return nil }
            var item = ResultItem(id: "security:\(check.id)", title: check.title,
                                  subtitle: status == .off ? check.offAdvice : String(localized: "TidyMac could not read this setting."),
                                  action: .open(URL(string: check.settings)!), selectedByDefault: false,
                                  badge: status == .off ? String(localized: "Off") : String(localized: "Unknown"))
            item.isUnread = status == .unknown
            return item
        }
        if !xprotect.isInstalled { items.append(xprotectItem(xprotect)) }
        return ResultGroup(id: "security-settings", title: String(localized: "Security Settings"),
                           description: String(localized: "Built-in protections of macOS that are turned off. This checks settings; it is not a virus scan."),
                           symbol: "lock.shield", items: items, verb: String(localized: "to review"))
    }

    // MARK: XProtect

    /// Apple's malware protection: its scanner and its signatures. macOS updates both on its own.
    struct XProtect: Equatable, Sendable {
        let engine: String?
        let definitions: String?
        var isInstalled: Bool { engine != nil || definitions != nil }
    }

    static let softwareUpdatePane = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!

    static func xprotect(root: URL = URL(fileURLWithPath: "/Library/Apple/System/Library/CoreServices")) -> XProtect {
        func version(_ name: String) -> String? {
            let info = NSDictionary(contentsOf: root.appendingPathComponent("\(name)/Contents/Info.plist"))
            return info?["CFBundleShortVersionString"] as? String ?? info?["CFBundleVersion"] as? String
        }
        return XProtect(engine: version("XProtect.app"), definitions: version("XProtect.bundle"))
    }

    static func xprotectItem(_ x: XProtect) -> ResultItem {
        var item = ResultItem(id: "security:xprotect", title: "XProtect",
                   subtitle: x.isInstalled
                       ? String(localized: "Apple's built-in malware protection. Engine \(x.engine ?? "?"), definitions \(x.definitions ?? "?"). macOS keeps it up to date.")
                       : String(localized: "Apple's malware protection was not found. Make sure Software Update installs security responses and system files."),
                   action: .open(softwareUpdatePane), selectedByDefault: false,
                   badge: x.isInstalled ? String(localized: "On") : String(localized: "Unknown"))
        // A missing XProtect is something to act on.
        item.isInformation = x.isInstalled
        return item
    }

    @Sendable static func xprotectStatus() -> ResultGroup {
        ResultGroup(id: "xprotect", title: "XProtect",
                    description: String(localized: "Apple's malware protection, built into macOS. TidyMac only reads its version."),
                    symbol: "checkmark.shield", items: [xprotectItem(xprotect())], verb: String(localized: "to review"))
    }

    /// Not a signature engine: flags third-party launch items whose executable is missing,
    /// unsigned, or lives in a temporary/hidden location - the usual adware persistence pattern.
    /// Folders in the home folder where developer tools install what they run in the background.
    static let toolFolders: Set<String> = [".asdf", ".bun", ".cargo", ".colima", ".docker", ".local", ".nvm", ".orbstack",
                                           ".pyenv", ".rbenv", ".rustup", ".sdkman", ".volta"]

    static func isHiddenOrTemporary(_ path: String, home: String = Paths.home.path) -> Bool {
        if path.contains("/tmp/") || path.contains("/private/var/folders/") { return true }
        var parts = path.split(separator: "/").map(String.init)
        if path.hasPrefix(home + "/") {
            parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
            if let first = parts.first, toolFolders.contains(first) { parts.removeFirst() }
        }
        return parts.contains { $0.hasPrefix(".") }
    }

    @Sendable static func suspiciousLaunchItems() -> ResultGroup {
        var items: [ResultItem] = []
        for li in LaunchItems.all() where !li.label.hasPrefix("com.apple.") {
            guard let exe = li.executable else { continue }
            if LaunchItems.isGone(exe) { continue } // reported by Cleanup as a broken login item
            var reasons: [String] = []
            // Jobs that start a system tool (sh, open, osascript...) are judged by the paths they pass it.
            let isSystemTool = !exe.hasPrefix("/") || ["/bin/", "/usr/bin/", "/usr/sbin/", "/sbin/", "/System/"].contains { exe.hasPrefix($0) }
            let paths = isSystemTool ? li.arguments.dropFirst().filter { $0.hasPrefix("/") } : [exe]
            if !isSystemTool, FileManager.default.isReadableFile(atPath: exe) {
                // Root-only helpers cannot be read without privileges: unknown, not suspicious.
                let check = Shell.run("/usr/bin/codesign", ["--verify", exe])
                if check.status != 0 { reasons.append(String(localized: "unsigned or invalid signature")) }
            }
            if paths.contains(where: { isHiddenOrTemporary($0) }) {
                reasons.append(String(localized: "runs from a hidden or temporary folder"))
            }
            guard !reasons.isEmpty else { continue }
            items.append(ResultItem(id: "threat:\(li.plist.path)", title: li.label,
                                    subtitle: "\(exe) - \(reasons.joined(separator: ", "))", url: li.plist,
                                    action: .removeLaunchItem(li.plist, admin: li.isSystemWide),
                                    selectedByDefault: false, badge: String(localized: "Suspicious")))
        }
        return ResultGroup(id: "malware", title: String(localized: "Suspicious Background Items"),
                           description: String(localized: "Background items with traits common to adware. This is not a virus scan."),
                           symbol: "ladybug", items: items, verb: String(localized: "to remove"))
    }

    @Sendable static func privacyItems(library lib: URL = Paths.library) -> ResultGroup {
        var items: [ResultItem] = []
        func add(_ rel: String, _ title: String, _ app: String) {
            let u = lib.appendingPathComponent(rel)
            guard Paths.exists(u) else { return }
            // A SQLite database goes with its journal files: one left behind would be applied to the next database.
            // All are named, so a file written between the scan and the removal goes too.
            let files = [u] + ["-wal", "-shm", "-journal"].map { URL(fileURLWithPath: u.path + $0) }
            let size = files.filter(Paths.exists).reduce(0) { $0 + FileSize.allocated($1) }
            items.append(.file(u, size: size, subtitle: app, selected: false, action: .trashFiles(files)).with(title: "\(app) \(title)"))
        }
        let chromeProfiles = Paths.children(lib.appendingPathComponent("Application Support/Google/Chrome"))
            .filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
        for p in chromeProfiles {
            let rel = "Application Support/Google/Chrome/\(p.lastPathComponent)"
            add("\(rel)/History", String(localized: "Browsing & Downloads History"), String(localized: "Chrome"))
            add("\(rel)/Cookies", String(localized: "Cookies"), String(localized: "Chrome"))
            add("\(rel)/Network/Cookies", String(localized: "Cookies"), String(localized: "Chrome"))
        }
        // Never places.sqlite: it holds the bookmarks along with the history. See `firefoxHistory`.
        for p in firefoxProfiles(lib) {
            let rel = "Application Support/Firefox/Profiles/\(p.lastPathComponent)"
            add("\(rel)/cookies.sqlite", String(localized: "Cookies"), String(localized: "Firefox"))
        }
        add("Safari/History.db", String(localized: "Browsing History"), String(localized: "Safari"))
        add("Cookies/Cookies.binarycookies", String(localized: "Cookies"), String(localized: "Safari"))
        // Where Safari keeps them since it is sandboxed.
        add("Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies", String(localized: "Cookies"), String(localized: "Safari"))
        items += recentItemsLists(library: lib)
        return ResultGroup(id: "privacy", title: String(localized: "Privacy"),
                           description: String(localized: "Browsing history, cookies and recent items lists. Quit the browser before removing its data."),
                           symbol: "hand.raised", items: items, verb: String(localized: "to remove"))
    }

    private static func firefoxProfiles(_ library: URL) -> [URL] {
        Paths.children(library.appendingPathComponent("Application Support/Firefox/Profiles"))
    }

    static let firefoxBundleIDs = ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"]

    @Sendable static func installedFirefox() -> URL? {
        firefoxBundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    /// Firefox history is cleared in Firefox, so this only opens it. A group of its own: nothing here is removed, and
    /// History must not count it as a removed privacy item.
    static func firefoxHistory(library: URL = Paths.library, app: () -> URL? = installedFirefox) -> ResultGroup {
        var items: [ResultItem] = []
        if firefoxProfiles(library).contains(where: { Paths.exists($0.appendingPathComponent("places.sqlite")) }), let url = app() {
            items.append(ResultItem(id: "firefox-history", title: String(localized: "Firefox"),
                                    subtitle: String(localized: "In Firefox: History › Clear Recent History… (⇧⌘⌫)"),
                                    action: .open(url), selectedByDefault: false))
        }
        return ResultGroup(id: "firefox-history", title: String(localized: "Firefox History"),
                           description: String(localized: "Firefox keeps your history in the same file as your bookmarks, so TidyMac leaves it to Firefox."),
                           symbol: "clock.arrow.circlepath", items: items, verb: String(localized: "to review"))
    }

    /// The lists behind Apple menu › Recent Items and Connect to Server, by their name in `com.apple.sharedfilelist`.
    static let recentLists: [(name: String, title: String)] = [
        ("RecentApplications", String(localized: "Recent Applications")), ("RecentDocuments", String(localized: "Recent Documents")),
        ("RecentServers", String(localized: "Recent Servers")), ("RecentHosts", String(localized: "Recent Hosts")),
    ]

    /// Only the recent lists, and each app's File › Open Recent. The same folder keeps the Finder sidebar favorites,
    /// favorite volumes, tags and iCloud items: they are never offered. Links are skipped, as one could lead to them.
    static func recentItemsLists(library: URL = Paths.library) -> [ResultItem] {
        let folder = library.appendingPathComponent("Application Support/com.apple.sharedfilelist")
        func lists(in directory: URL) -> [URL] {
            Paths.children(directory).filter {
                let v = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return $0.pathExtension.hasPrefix("sfl") && v?.isRegularFile == true && v?.isSymbolicLink != true
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        let system = lists(in: folder).compactMap { f -> ResultItem? in
            let name = f.deletingPathExtension().lastPathComponent
            guard let list = recentLists.first(where: { name == "com.apple.LSSharedFileList.\($0.name)" }) else { return nil }
            return .file(f, subtitle: f.lastPathComponent, selected: false).with(title: list.title)
        }
        let perApp = folder.appendingPathComponent("com.apple.LSSharedFileList.ApplicationRecentDocuments")
        // A linked folder would reach files outside this one.
        guard (try? perApp.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { return system }
        // One row for all of them: dozens of bundle identifiers would bury the rest.
        let files = lists(in: perApp)
        guard !files.isEmpty else { return system }
        return system + [ResultItem(id: perApp.path, title: String(localized: "Recent Documents of Apps"),
                                    subtitle: String(localized: "\(files.count) apps"),
                                    size: files.reduce(0) { $0 + FileSize.allocated($1) }, url: perApp,
                                    action: .trashFiles(files), selectedByDefault: false)]
    }

    /// TCC service → user-facing name, from the Application Permissions strings.
    static let tccServices: [String: String] = [
        "kTCCServiceAccessibility": String(localized: "Accessibility"), "kTCCServiceAppleEvents": String(localized: "Automation"),
        "kTCCServiceCalendar": String(localized: "Calendar"), "kTCCServiceCamera": String(localized: "Camera"), "kTCCServiceAddressBook": String(localized: "Contacts"),
        "kTCCServiceSystemPolicyDesktopFolder": String(localized: "Desktop Folder"), "kTCCServiceSystemPolicyDocumentsFolder": String(localized: "Documents Folder"),
        "kTCCServiceSystemPolicyDownloadsFolder": String(localized: "Downloads Folder"), "kTCCServiceSystemPolicyAllFiles": String(localized: "Full Disk Access"),
        "kTCCServiceListenEvent": String(localized: "Input Monitoring"), "kTCCServiceMicrophone": String(localized: "Microphone"),
        "kTCCServiceSystemPolicyNetworkVolumes": String(localized: "Network Volumes"), "kTCCServicePhotos": String(localized: "Photos"),
        "kTCCServiceReminders": String(localized: "Reminders"), "kTCCServiceSystemPolicyRemovableVolumes": String(localized: "Removable Volumes"),
        "kTCCServiceScreenCapture": String(localized: "Screen Recording"), "kTCCServiceSpeechRecognition": String(localized: "Speech Recognition"),
    ]

    @Sendable static func permissions() -> ResultGroup {
        // Per-user grants live in the user database; Accessibility, Full Disk Access and
        // Screen Recording live in the system one. Both need Full Disk Access to read.
        let dbs = [Paths.library.appendingPathComponent("Application Support/com.apple.TCC/TCC.db"),
                   URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")]
        let results = dbs.map {
            Shell.run("/usr/bin/sqlite3", ["-readonly", "-separator", "|", $0.path,
                                           "select service, client from access where auth_value = 2 and client_type = 0"])
        }
        let r = Shell.Result(status: results.allSatisfy { $0.status == 0 } ? 0 : 1,
                             output: results.map(\.output).joined(separator: "\n"))
        var items: [ResultItem] = []
        if r.status != 0 {
            items.append(ResultItem(id: "tcc-fda", title: String(localized: "Full Disk Access needed"),
                                    subtitle: String(localized: "Allow TidyMac in Privacy & Security to list app permissions."),
                                    action: .open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!),
                                    selectedByDefault: false))
        } else {
            for line in r.output.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, let name = tccServices[parts[0]], !parts[1].hasPrefix("com.apple.") else { continue }
                let service = parts[0].replacingOccurrences(of: "kTCCService", with: "")
                items.append(ResultItem(id: "tcc:\(parts[0]):\(parts[1])", title: parts[1], subtitle: name,
                                        action: .run(Command("/usr/bin/tccutil", "reset", service, parts[1]), admin: false),
                                        selectedByDefault: false))
            }
        }
        return ResultGroup(id: "permissions", title: String(localized: "Application Permissions"),
                           description: String(localized: "Apps you allowed to use your camera, files, screen and more. Revoking asks again next time."),
                           symbol: "checkmark.shield", items: items.sorted { $0.subtitle ?? "" < $1.subtitle ?? "" }, verb: String(localized: "to review"))
    }
}

extension ResultItem {
    func with(title: String) -> ResultItem {
        var item = self
        item.title = title
        return item
    }
}
