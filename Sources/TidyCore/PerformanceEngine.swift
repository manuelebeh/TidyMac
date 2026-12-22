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
    /// One login item per line, as name, tab, path: a name may contain the ", " AppleScript joins a list with. The
    /// names and the paths are each read as one list, since an item taken from the list one at a time is looked up again
    /// by its name, and two of them may share it.
    static let loginItemsScript = """
    on pathText(v)
        if v is missing value then return ""
        return v
    end pathText
    tell application "System Events"
        set itemNames to name of every login item
        set itemPaths to path of every login item
    end tell
    set out to ""
    repeat with i from 1 to count of itemNames
        set out to out & (item i of itemNames) & tab & pathText(item i of itemPaths) & linefeed
    end repeat
    return out
    """

    /// TidyMac's own is left out: Settings › General turns it off.
    static func loginItems(_ output: String) -> [(name: String, path: String)] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let name = fields.first, !name.isEmpty else { return nil }
            let path = fields.count > 1 ? fields[1] : ""
            return (path as NSString).lastPathComponent == "TidyMac.app" ? nil : (name, path)
        }
    }

    static func loginRows(_ output: String) -> [ResultItem] {
        let logins = loginItems(output)
        let count = Dictionary(grouping: logins, by: \.name).mapValues(\.count)
        return logins.map { login in
            let shared = count[login.name, default: 0] > 1
            let subtitle = String(localized: "Opens when you log in")
            return ResultItem(id: shared ? "login:\(login.name):\(login.path)" : "login:\(login.name)", title: login.name,
                              subtitle: shared ? subtitle + " · " + Paths.abbreviate(URL(fileURLWithPath: login.path)) : subtitle,
                              action: .removeLoginItem(name: login.name, path: login.path), selectedByDefault: false)
        }
    }

    /// Removes the login item with this name and this path, and no other, then looks again. Answers `removed`,
    /// `missing` when there is none, or `left` when it is still there.
    static func removalScript(name: String, path: String) -> String {
        """
        on pathText(v)
            if v is missing value then return ""
            return v
        end pathText
        on matches(wantedName, wantedPath)
            tell application "System Events"
                set itemNames to name of every login item
                set itemPaths to path of every login item
            end tell
            set found to {}
            considering case
                repeat with i from (count of itemNames) to 1 by -1
                    if (item i of itemNames) is wantedName and pathText(item i of itemPaths) is wantedPath then set end of found to i
                end repeat
            end considering
            return found
        end matches
        set wantedName to \(Shell.appleScriptString(name))
        set wantedPath to \(Shell.appleScriptString(path))
        set found to matches(wantedName, wantedPath)
        if found is {} then return "missing"
        repeat with i in found
            tell application "System Events" to delete login item (contents of i)
        end repeat
        if matches(wantedName, wantedPath) is {} then return "removed"
        return "left"
        """
    }
}

/// Startup & Maintenance module: maintenance tasks, login items, background items.
public struct PerformanceEngine: ScanEngine {
    /// What a scan reads. Login items are not among the default: no public API lists them, so they are read by asking
    /// System Events, which macOS may answer with a permission prompt. Only the tool that shows them does.
    public enum Part: Sendable { case tasks, loginItems, backgroundItems, snapshots }

    let parts: Set<Part>

    public init(parts: Set<Part> = [.tasks, .backgroundItems, .snapshots]) { self.parts = parts }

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
        await readInBackground { read(progress: progress) } ?? []
    }

    private func read(progress: (String) -> Void) -> [ResultGroup] {
        var groups: [ResultGroup] = []

        if parts.contains(.tasks) {
            progress(String(localized: "Maintenance tasks"))
            let lastRun = UserDefaults.standard.dictionary(forKey: "TidyMac.taskRuns") as? [String: Date] ?? [:]
            groups.append(ResultGroup(id: "maintenance", title: String(localized: "Maintenance Tasks"),
                        description: String(localized: "For when something is wrong: pick what you need. Most tasks ask for your administrator password once."),
                        symbol: "wrench.and.screwdriver",
                        items: Self.offered(Self.taskItems(lastRun: lastRun), spotlightIsBroken: Self.spotlightIsBroken),
                        verb: String(localized: "to run")))
        }

        if parts.contains(.loginItems) {
            progress(String(localized: "Login items"))
            let listing = Shell.osascript(Self.loginItemsScript)
            groups.append(ResultGroup(id: "login-items", title: String(localized: "Login Items"),
                        description: String(localized: "Apps that open automatically when you log in."), symbol: "person.badge.clock",
                        items: listing.status != 0 ? [] : Self.loginRows(listing.output), verb: String(localized: "to review")))
        }

        if parts.contains(.backgroundItems) {
            progress(String(localized: "Background items"))
            let agents = LaunchItems.all().filter { !$0.label.hasPrefix("com.apple.") }.map { li in
                ResultItem(id: "launch:\(li.plist.path)", title: li.label,
                           subtitle: (li.isDaemon ? String(localized: "System daemon") : li.isSystemWide ? String(localized: "Agent for all users") : String(localized: "User agent"))
                               + (li.isBroken ? String(localized: " · broken") : ""),
                           url: li.plist, action: .removeLaunchItem(li.plist, admin: li.isSystemWide),
                           selectedByDefault: false, badge: li.isBroken ? String(localized: "Broken") : nil)
            }
            groups.append(ResultGroup(id: "background-items", title: String(localized: "Background Items"),
                        description: String(localized: "Launch agents and daemons that run in the background."), symbol: "gearshape.arrow.triangle.2.circlepath",
                        items: agents, verb: String(localized: "to review")))
        }

        if parts.contains(.snapshots) {
            let snapshots = (LocalSnapshotReader.read()?.removable ?? []).map { s in
                ResultItem(id: "snap:\(s.uuid)", title: s.name,
                           subtitle: String(localized: "Local Time Machine snapshot") + " · " + s.date.formatted(date: .abbreviated, time: .shortened),
                           action: .deleteSnapshot(uuid: s.uuid, name: s.name), selectedByDefault: false)
            }
            groups.append(ResultGroup(id: "snapshots", title: String(localized: "Time Machine Snapshots"),
                        description: String(localized: "macOS removes these on its own after a day or when space runs low. Removing one is permanent. The newest and those kept for a backup disk stay."), symbol: "clock.arrow.circlepath",
                        items: snapshots, verb: String(localized: "to remove")))
        }

        return groups.filter { !$0.isEmpty }
    }

    /// What `mdutil -s` says about a volume whose index is gone or in a state it does not know. An index that is on, off
    /// by choice, read-only (macOS does that on its own) or being changed is no reason to rebuild it, and a command that
    /// failed says nothing.
    static func spotlightIsBroken(_ status: Int32, _ output: String) -> Bool {
        guard status == 0 else { return false }
        let text = output.lowercased()
        if text.contains("indexing enabled") || text.contains("disabled") || text.contains("read-only") || text.contains("changing state") { return false }
        return text.contains("no index") || text.contains("unknown indexing state") || text.contains("unexpected indexing state")
    }

    /// Whether the startup disk's Spotlight index needs rebuilding. Asked only when the task could be offered.
    static func spotlightIsBroken() -> Bool {
        let r = Shell.run("/usr/bin/mdutil", ["-s", "/"], timeout: 10)
        return spotlightIsBroken(r.status, r.output)
    }

    /// The tasks to list in a scan: rebuilding the index is only worth offering when it is broken. `tidymac maintenance`
    /// still lists it, for whoever asks for it.
    static func offered(_ items: [ResultItem], spotlightIsBroken: () -> Bool) -> [ResultItem] {
        guard items.contains(where: { $0.id == "task:reindexSpotlight" }), !spotlightIsBroken() else { return items }
        return items.filter { $0.id != "task:reindexSpotlight" }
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
