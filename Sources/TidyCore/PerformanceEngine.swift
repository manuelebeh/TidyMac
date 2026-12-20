import Foundation

public struct LaunchItem: Sendable {
    public let plist: URL
    public let label: String
    public let executable: String?
    public let arguments: [String]
    public let isSystemWide: Bool
    public let isDaemon: Bool

    /// The job points to a program or a script that no longer exists.
    public var isBroken: Bool { missingProgram() != nil }

    /// The file the job cannot run without, when it is known to be gone. An interpreter says nothing about the job:
    /// the script it is given is checked too.
    func missingProgram(home: URL = Paths.home) -> String? {
        [executable, script].compactMap { $0 }.first { LaunchItems.isGone($0, home: home) }
    }

    /// The script an interpreter is started with, or nil when it cannot be told apart from the other arguments.
    private var script: String? {
        guard let name = executable.map({ ($0 as NSString).lastPathComponent }),
              name.range(of: #"^(sh|bash|zsh|dash|ksh|csh|tcsh|python[0-9.]*|ruby|perl|php|node|osascript)$"#,
                         options: .regularExpression) != nil else { return nil }
        for argument in arguments.dropFirst() {
            guard argument.hasPrefix("-") else { return argument }
            // The code or the module is given instead of a script, or a long option may take the next argument.
            if argument.hasPrefix("--") ? !argument.contains("=") : argument.contains(where: { "cem".contains($0) }) { return nil }
        }
        return nil
    }
}

public enum LaunchItems {
    /// Folders where macOS may hide what is there, or ask the user before showing it.
    private static let privateFolders = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents",
                                         "Library/CloudStorage", "Library/Containers", "Library/Group Containers"]

    /// Whether `path` is known not to exist: a file that is only out of reach is not gone. False for a relative path,
    /// for what is on another drive or in a private folder, and whenever the disk gives any answer but "no such file".
    /// Links are followed one step at a time, so nothing behind one is read before it is checked.
    static func isGone(_ path: String, home: URL = Paths.home) -> Bool {
        guard path.hasPrefix("/") else { return false }
        // `realpath`, not `resolvingSymlinksInPath`, which drops the `/private` the walk below goes through.
        let homePath = realpath(home.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        } ?? home.path
        let unreadable = (["/Volumes"] + privateFolders.flatMap { [homePath + "/" + $0, home.path + "/" + $0] })
            .map { $0.lowercased() }
        var remaining = (path as NSString).pathComponents.filter { $0 != "/" }
        var folder = "/", links = 0
        while !remaining.isEmpty {
            // The whole path, so a private folder is left alone even when one above it is already missing.
            let whole = NSString.path(withComponents: [folder] + remaining).lowercased()
            if unreadable.contains(where: { whole == $0 || whole.hasPrefix($0 + "/") }) { return false }
            let next = (folder as NSString).appendingPathComponent(remaining.removeFirst())
            var info = stat()
            if lstat(next, &info) != 0 {
                guard errno == ENOENT, let listing = opendir(folder) else { return false }
                closedir(listing)
                return true
            }
            if info.st_mode & S_IFMT == S_IFLNK {
                links += 1
                guard links <= 32, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: next) else { return false }
                let parts = (target as NSString).pathComponents.filter { $0 != "/" }
                remaining = parts + remaining
                if target.hasPrefix("/") { folder = "/" }
            } else if remaining.first == ".." {
                remaining.removeFirst()
                folder = (next as NSString).deletingLastPathComponent
            } else {
                folder = next
            }
        }
        return false
    }

    public static func all() -> [LaunchItem] {
        let dirs: [(URL, Bool, Bool)] = [
            (Paths.library.appendingPathComponent("LaunchAgents"), false, false),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), true, false),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), true, true),
        ]
        return dirs.flatMap { dir, system, daemon in
            Paths.children(dir).filter { $0.pathExtension == "plist" }.map { url in
                let d = NSDictionary(contentsOf: url)
                let args = d?["ProgramArguments"] as? [String] ?? []
                let exe = d?["Program"] as? String ?? args.first
                return LaunchItem(plist: url, label: d?["Label"] as? String ?? url.deletingPathExtension().lastPathComponent,
                                  executable: exe, arguments: args, isSystemWide: system, isDaemon: daemon)
            }
        }
    }
}

extension PerformanceEngine {
    /// One login item per line, as name, tab, path: a name may contain the ", " AppleScript joins a list with.
    static let loginItemsScript = """
    set out to ""
    tell application "System Events"
        repeat with i in login items
            set out to out & (name of i) & tab & (path of i) & linefeed
        end repeat
    end tell
    return out
    """

    /// TidyMac's own is left out: Settings › General turns it off.
    static func loginItemNames(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let name = fields.first, !name.isEmpty else { return nil }
            let path = fields.count > 1 ? fields[1] : ""
            return (path as NSString).lastPathComponent == "TidyMac.app" ? nil : name
        }
    }
}

/// Performance module: maintenance tasks, login items, background items.
public struct PerformanceEngine: ScanEngine {
    public init() {}

    public struct Task: Sendable {
        public let id, title, detail, symbol: String
        public let command: Command
        public let admin: Bool
        /// Long-running or disruptive tasks are never marked Safe.
        public var heavy = false
    }

    /// `killall` run as root would signal any process of that name. As the account mDNSResponder runs under, it can only
    /// reach that account's.
    static let flushDNS: StaticString = "/usr/bin/dscacheutil -flushcache && /usr/bin/sudo -n -u _mdnsresponder /usr/bin/killall -u _mdnsresponder -HUP mDNSResponder"

    public static let tasks: [Task] = [
        Task(id: "flushDNSCache", title: String(localized: "Flush DNS Cache"), detail: String(localized: "Clears cached domain lookups that may be stale."),
             symbol: "network", command: .script(PerformanceEngine.flushDNS), admin: true),
        Task(id: "reindexSpotlight", title: String(localized: "Reindex Spotlight"), detail: String(localized: "Rebuilds the Spotlight index for the startup disk."),
             symbol: "magnifyingglass", command: Command("/usr/bin/mdutil", "-E", "/"), admin: true, heavy: true),
        Task(id: "repairDiskPermissions", title: String(localized: "Repair Disk Permissions"),
             detail: String(localized: "Resets permissions on your home folder files."),
             symbol: "lock.shield", command: Command("/usr/sbin/diskutil", "resetUserPermissions", "/", String(getuid())), admin: true, heavy: true),
        Task(id: "periodicScripts", title: String(localized: "Run Maintenance Scripts"),
             detail: String(localized: "Runs the daily, weekly and monthly system scripts."),
             symbol: "clock.arrow.circlepath", command: Command("/usr/sbin/periodic", "daily", "weekly", "monthly"), admin: true),
    ]

    /// The tasks this Mac can run. macOS drops old tools over time (macOS 27 has no `periodic`), and a task that can only
    /// fail should not be offered.
    public static func availableTasks(isInstalled: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> [Task] {
        tasks.filter { isInstalled($0.command.executable) }
    }

    static func taskItems(lastRun: [String: Date]) -> [ResultItem] {
        availableTasks().map { t -> ResultItem in
            let last = lastRun[t.id]
            // Never preselected: these are for when something is wrong, not for a routine.
            return ResultItem(id: "task:\(t.id)", title: t.title,
                              subtitle: t.detail + (last.map { String(localized: " Last run \(RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date())).") } ?? ""),
                              action: .run(t.command, admin: t.admin), selectedByDefault: false,
                              costsNothing: !t.heavy)
        }
    }

    public func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup] {
        progress(String(localized: "Maintenance tasks"))
        let lastRun = UserDefaults.standard.dictionary(forKey: "TidyMac.taskRuns") as? [String: Date] ?? [:]
        let tasks = Self.taskItems(lastRun: lastRun)

        progress(String(localized: "Login items"))
        let listing = Shell.osascript(Self.loginItemsScript)
        let logins = listing.status != 0 ? [] : Self.loginItemNames(listing.output).map {
            ResultItem(id: "login:\($0)", title: $0, subtitle: String(localized: "Opens when you log in"),
                       action: .removeLoginItem(name: $0), selectedByDefault: false)
        }

        progress(String(localized: "Background items"))
        let agents = LaunchItems.all().filter { !$0.label.hasPrefix("com.apple.") }.map { li in
            ResultItem(id: "launch:\(li.plist.path)", title: li.label,
                       subtitle: (li.isDaemon ? String(localized: "System daemon") : li.isSystemWide ? String(localized: "Agent for all users") : String(localized: "User agent"))
                           + (li.isBroken ? String(localized: " · broken") : ""),
                       url: li.plist, action: .removeLaunchItem(li.plist, admin: li.isSystemWide),
                       selectedByDefault: false, badge: li.isBroken ? String(localized: "Broken") : nil)
        }

        let snapshots = (LocalSnapshotReader.read()?.removable ?? []).map { s in
            ResultItem(id: "snap:\(s.uuid)", title: s.name,
                       subtitle: String(localized: "Local Time Machine snapshot") + " · " + s.date.formatted(date: .abbreviated, time: .shortened),
                       action: .deleteSnapshot(uuid: s.uuid, name: s.name), selectedByDefault: false)
        }

        return [
            ResultGroup(id: "maintenance", title: String(localized: "Maintenance Tasks"),
                        description: String(localized: "For when something is wrong: pick what you need. Most tasks ask for your administrator password once."),
                        symbol: "wrench.and.screwdriver", items: tasks, verb: String(localized: "to run")),
            ResultGroup(id: "login-items", title: String(localized: "Login Items"),
                        description: String(localized: "Apps that open automatically when you log in."), symbol: "person.badge.clock",
                        items: logins, verb: String(localized: "to review")),
            ResultGroup(id: "background-items", title: String(localized: "Background Items"),
                        description: String(localized: "Launch agents and daemons that run in the background."), symbol: "gearshape.arrow.triangle.2.circlepath",
                        items: agents, verb: String(localized: "to review")),
            ResultGroup(id: "snapshots", title: String(localized: "Time Machine Snapshots"),
                        description: String(localized: "macOS removes these on its own after a day or when space runs low. Removing one is permanent. The newest and those kept for a backup disk stay."), symbol: "clock.arrow.circlepath",
                        items: snapshots, verb: String(localized: "to remove")),
        ].filter { !$0.isEmpty }
    }

    public static func markRun(_ items: [ResultItem], defaults: UserDefaults = .standard) {
        var runs = defaults.dictionary(forKey: "TidyMac.taskRuns") as? [String: Date] ?? [:]
        for i in items where i.id.hasPrefix("task:") { runs[String(i.id.dropFirst(5))] = Date() }
        defaults.set(runs, forKey: "TidyMac.taskRuns")
    }

    /// What runs the task `id`, if this Mac can run it.
    public static func item(forTask id: String) -> ResultItem? {
        taskItems(lastRun: [:]).first { $0.id == "task:\(id)" }
    }
}
