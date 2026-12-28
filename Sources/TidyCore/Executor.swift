import Darwin
import Foundation

public enum Executor {
    /// Runs the actions of `items`. Every action that needs root is collected into a single
    /// shell script and run through one administrator prompt, so the user authenticates once.
    /// With `measure`, a deletion is followed by a few seconds spent reading what the disk gained.
    /// `onMeasure` is called when that reading starts.
    /// Waits for any other run, in the app or in `tidymac`, to finish first. With `administrator` false, nothing
    /// asks for the password: what would is refused. `source` tells History what started the run.
    /// If the task is cancelled, the items not yet started are left alone and listed in `notStarted`.
    public static func run(_ items: [ResultItem], fm: FileManager = .default, measure: Bool = true,
                           administrator: Bool = true, source: String? = nil,
                           onMeasure: @Sendable () -> Void = {}) async -> ActionReport {
        guard let turn = await RunLock.acquire() else {
            var report = ActionReport()
            report.notStarted = items
            return report
        }
        defer { turn.release() }
        let admin: (String) -> Shell.Result = if administrator { Shell.runAsAdministrator } else { refuseAdministrator }
        return await run(items, fm: fm, home: Paths.home, processes: RunningProcesses.current,
                         admin: admin,
                         space: measure ? .live : nil, source: source, onMeasure: onMeasure)
    }

    static func run(_ items: [ResultItem], fm: FileManager = .default, home homeURL: URL,
                    processes: @escaping () -> [AppTerminator.App]?,
                    artifactUsage: @escaping () -> ClutterEngine.ArtifactUsage = ClutterEngine.ArtifactUsage.current,
                    holders: @escaping () -> FileHolders = FileHolders.current,
                    tools: ToolCaches = .live,
                    versions: ToolVersions = .live,
                    worktrees: Worktrees = .live,
                    drives: ExternalVolumes = .live,
                    ides: IDEData = .live,
                    cloud: CloudFiles = .live,
                    launch: LaunchJobs = LaunchJobs(),
                    admin: @escaping (String) -> Shell.Result = Shell.runAsAdministrator,
                    space: VolumeSpace? = .live,
                    source: String? = nil,
                    onMeasure: @Sendable () -> Void = {}) async -> ActionReport {
        let before = space?.before(items, home: homeURL) ?? []
        // Everything `perform` does waits on programs and files: not on a thread of the task pool, and with a token that
        // a cancelled run (Ctrl-C) ends the wait of.
        var report = await Cancellation.offload(stopsReaders: false) {
            perform(items, fm: fm, home: homeURL, processes: processes, artifactUsage: artifactUsage,
                    holders: holders, tools: tools, versions: versions, worktrees: worktrees, drives: drives, ides: ides, cloud: cloud, launch: launch, admin: admin)
        }
        report.reclaimed = await space?.reclaimed(since: before, removed: report.succeeded, onMeasure: onMeasure)
        keep(&report, home: homeURL)
        History.record(report, source: source)
        return report
    }

    /// Stands in for the administrator prompt where nobody may be asked: it runs nothing.
    static func refuseAdministrator(_ script: String) -> Shell.Result {
        Shell.Result(status: administratorRefused, output: "")
    }

    static let administratorRefused: Int32 = -3

    /// Removes `parent`, then `children` only once it is gone: an app that stays keeps its files. Children never
    /// attempted are not in the report.
    /// Like `run`, it waits for any other run, and `administrator` and `source` mean the same.
    public static func run(_ children: [ResultItem], after parent: ResultItem, fm: FileManager = .default,
                           administrator: Bool = true, source: String? = nil) async -> ParentFirstReport {
        guard let turn = await RunLock.acquire() else {
            var report = ActionReport()
            report.notStarted = [parent] + children
            return ParentFirstReport(report: report, parentRemoved: false)
        }
        defer { turn.release() }
        let admin: (String) -> Shell.Result = if administrator { Shell.runAsAdministrator } else { refuseAdministrator }
        return await run(children, after: parent, fm: fm, home: Paths.home, processes: RunningProcesses.current,
                         admin: admin, source: source)
    }

    static func run(_ children: [ResultItem], after parent: ResultItem, fm: FileManager = .default, home homeURL: URL,
                    processes: @escaping () -> [AppTerminator.App]?,
                    launch: LaunchJobs = LaunchJobs(),
                    admin: @escaping (String) -> Shell.Result = Shell.runAsAdministrator,
                    space: VolumeSpace? = .live,
                    source: String? = nil) async -> ParentFirstReport {
        // When the parent needs root, what else needs it goes in the same script, so the password is asked once.
        var rootChildren: [ResultItem] = [], later = children
        var gate: URL?
        if case .adminDelete(let url) = parent.action {
            gate = url
            rootChildren = children.filter { needsRoot($0.action) }
            later = children.filter { !needsRoot($0.action) }
        }
        let before = space?.before([parent] + children, home: homeURL) ?? []
        var report = await Cancellation.offload(stopsReaders: false) {
            perform([parent] + rootChildren, fm: fm, home: homeURL, processes: processes, gate: gate, launch: launch, admin: admin)
        }
        let removed = report.succeeded.contains { $0.id == parent.id } && parent.url.map(isGone) == true
        if removed {
            if let app = parent.url, app.pathExtension == "app" { await forget(app) }
            // The cask's own uninstall steps may have taken some of the files already.
            if case .homebrewUninstall = parent.action { later = later.filter { $0.url.map(isGone) != true } }
            let rest = await Cancellation.offload(stopsReaders: false) {
                perform(later, fm: fm, home: homeURL, processes: processes, launch: launch, admin: admin)
            }
            report.succeeded += rest.succeeded
            report.failed += rest.failed
            report.busy += rest.busy
            report.needsAccess += rest.needsAccess
            report.moved += rest.moved.map { var m = $0; m.receipt = report.receipt; return m }
        }
        report.reclaimed = await space?.reclaimed(since: before, removed: report.succeeded)
        keep(&report, home: homeURL)
        History.record(report, source: source)
        return ParentFirstReport(report: report, parentRemoved: removed)
    }

    /// So that "Open With" stops offering an app that is gone. Put Back needs nothing: the Finder registers it again.
    private static func forget(_ app: URL) async {
        _ = await Shell.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                      ["-u", app.path])
    }

    private static func keep(_ report: inout ActionReport, home: URL) {
        let done = Set(report.succeeded.map(\.id))
        for i in report.moved.indices { report.moved[i].counted = done.contains(report.moved[i].itemID) }
        let deleted = report.succeeded.filter { $0.removal == .delete }.map { $0.url?.path ?? $0.title }
        guard !report.moved.isEmpty || !deleted.isEmpty else { return }
        Receipts.save(Receipt(id: report.receipt, date: Date(), moves: report.moved, deleted: deleted), home: home)
    }

    /// With `gate`, the first item is the one the others depend on: they are only removed once `gate` is gone.
    private static func perform(_ items: [ResultItem], fm: FileManager, home homeURL: URL,
                                processes: () -> [AppTerminator.App]?,
                                artifactUsage: () -> ClutterEngine.ArtifactUsage = ClutterEngine.ArtifactUsage.current,
                                holders: () -> FileHolders = FileHolders.current,
                                tools: ToolCaches = .live,
                                versions: ToolVersions = .live,
                                worktrees: Worktrees = .live,
                                drives: ExternalVolumes = .live,
                                ides: IDEData = .live,
                                cloud: CloudFiles = .live,
                                gate: URL? = nil,
                                launch: LaunchJobs = LaunchJobs(),
                                admin: (String) -> Shell.Result = Shell.runAsAdministrator) -> ActionReport {
        var usage: ClutterEngine.ArtifactUsage?
        var report = ActionReport()
        var adminItems: [(item: ResultItem, command: String, guarded: String?)] = []
        // Where the plists removed as root are kept, made only when there is one.
        let stamp = Date().formatted(.iso8601.timeSeparator(.omitted)) + "-" + UUID().uuidString.prefix(4)
        let kept = homeURL.appendingPathComponent("Library/Application Support/TidyMac/Removed Launch Items/\(stamp)")
        var keptFolders: [URL] = []
        let home = homeURL.standardizedFileURL.path
        // Read once, and only if a cache that waits for its app is being removed.
        var seen: [AppTerminator.App]??
        func running() -> [AppTerminator.App]? {
            if let seen { return seen }
            let now = processes()
            seen = .some(now)
            return now
        }
        // Open files, read once too.
        var held: FileHolders?
        func openFiles() -> FileHolders {
            if let held { return held }
            let now = holders()
            held = now
            return now
        }
        // The old versions of nvm, rustup, pyenv and uv, judged and the processes read once.
        var judged: (candidates: [OldToolVersions.Candidate], processes: [String]?)?
        // Whether each drive a file is deleted from is still an external one, asked once.
        var externalDrives: [String: Bool] = [:]
        // The IDEs that are installed, read once.
        var ideNames: Set<String>?, ideNamesRead = false
        /// An app may have been opened, or a build started, since the scan.
        func checkCache(_ url: URL, _ item: ResultItem) throws {
            if item.category == "project-artifacts" {
                let current = usage ?? artifactUsage()
                usage = current
                if let reason = current.refusal(for: url, shown: item.badge) { throw Failure(reason) }
            }
            // A Mail attachment saved over since the scan may be the only copy. One already marked was ticked knowingly.
            if item.category == "mail", item.badge != String(localized: "Modified"), CleanupEngine.mailCopy(url).state == .modified {
                throw Failure(String(localized: "Changed since the scan"))
            }
            // An open browser writes its databases back, or loses part of one.
            if item.category == "privacy", AppTerminator.browserData.contains(where: { url.standardizedFileURL.path.lowercased().contains($0.path) }) {
                guard let now = running() else { throw Failure(String(localized: "Could not check whether its app is open")) }
                if let browser = AppTerminator.browsers(using: url, among: now).first { throw Failure(String(localized: "\(browser.name) is open")) }
                // Safari's history is written by a service of its own, which runs on with Safari closed. All the files
                // of a database are asked about before one goes, so that it is never parted from its journal.
                for file in item.action.paths where !isGone(file) {
                    switch openFiles().holder(of: file, home: homeURL) {
                    case .running("com.apple.Safari.History"):
                        throw Failure(String(localized: "Safari is still saving its history. Try again in a moment."))
                    case .running(let process): throw Failure(String(localized: "\(process) is using it"))
                    case .unknown: throw Failure(String(localized: "Could not check whether something is using it"))
                    case .stopped: break
                    }
                }
            }
            // An old Chromium version is only old while `Current` points elsewhere and its app is closed.
            if item.category == "old-chromium", let reason = OldFrameworkVersions.refusal(for: url, running: running()) { throw Failure(reason) }
            // A worktree is only finished while git still says so: it may have been used since the scan.
            if item.category == "git-worktrees", let reason = worktrees.refusal(url) { throw Failure(reason) }
            if item.category == "old-tool-versions" {
                let now = judged ?? (versions.candidates(homeURL), versions.processes())
                judged = now
                if let reason = OldToolVersions.refusal(for: url, candidates: now.candidates, processes: now.processes) { throw Failure(reason) }
            }
            if item.category == "old-ide-caches" {
                if !ideNamesRead { ideNames = ides.installed(homeURL); ideNamesRead = true }
                if let reason = OldIDECaches.refusal(for: url, home: homeURL, installed: ideNames) { throw Failure(reason) }
            }
            if let reason = SteamLibrary.refusal(for: url, category: item.category, running: running) { throw Failure(reason) }
            if let reason = CacheSafety.refusal(for: url, category: item.category, home: homeURL, running: running) { throw Failure(reason) }
            if let reason = CacheSafety.openRefusal(for: url, category: item.category, home: homeURL, holders: openFiles) {
                throw Failure(reason)
            }
        }

        func trash(_ url: URL, _ item: ResultItem) throws {
            try trashAndNote(url, item, in: &report) { try moveToTrash(url, home: home, fm: fm) }
        }

        // The same file twice, or a file along with its folder, would fail the second time.
        for item in ResultItem.distinct(items) {
            // Ctrl-C in `tidymac`: stop between two items, so that none is left half removed.
            if Cancellation.isRequested { report.notStarted.append(item); continue }
            do {
                switch item.action {
                case .trash(let url):
                    try unchanged(url, item)
                    try checkCache(url, item)
                    try trash(url, item)
                case .trashFiles(let urls):
                    // One refused file does not keep the others. A list macOS has already dropped is not a failure.
                    var firstError: Error?
                    for url in urls where fm.fileExists(atPath: url.path) {
                        do {
                            try unchanged(url, item)
                            try checkCache(url, item)
                            try trash(url, item)
                        } catch { firstError = firstError ?? error }
                    }
                    if let firstError { throw firstError }
                case .trashDuplicate(let url, let keep, let digest):
                    try unchanged(url, item)
                    try verifyDuplicate(url, of: keep, digest: digest)
                    try checkCache(url, item)
                    try trash(url, item)
                case .delete(let url):
                    try unchanged(url, item, permanent: true)
                    try allowNoLinkOnTheWay(url, home: homeURL)
                    try allow(url, permanent: true)
                    // Only items already inside a Trash bin are deleted permanently.
                    guard RemovalGuard.isInsideTrash(url) else { throw Failure(String(localized: "Refusing permanent delete outside a Trash")) }
                    if fm.isDeletableFile(atPath: url.path) {
                        try fm.removeItem(at: url)
                    } else {
                        adminItems.append(try rootRemoval(url, item)); continue
                    }
                case .deleteFiles(let urls):
                    // One refused file does not keep the others. The drive is asked about once.
                    var firstError: Error?
                    for url in urls where !isGone(url) {
                        do {
                            try unchanged(url, item, permanent: true)
                            try allow(url, permanent: true)
                            if let reason = ExternalDrives.refusal(for: url, isExternal: { drive in
                                if let known = externalDrives[drive.path] { return known }
                                let now = drives.isExternal(drive)
                                externalDrives[drive.path] = now
                                return now
                            }) { throw Failure(reason) }
                            try fm.removeItem(at: url)
                        } catch { firstError = firstError ?? error }
                    }
                    if let firstError { throw firstError }
                case .adminDelete(let url):
                    try unchanged(url, item, permanent: true)
                    try allow(url, permanent: true)
                    adminItems.append(try rootRemoval(url, item)); continue
                case .deleteSnapshot(let uuid, let name):
                    try LocalSnapshotReader.remove(uuid: uuid, name: name)
                case .homebrewUninstall(let url, let cask):
                    try unchanged(url, item, permanent: true)
                    if let reason = RemovalGuard.refusal(for: url, permanent: true, home: homeURL) { throw Failure(reason) }
                    guard HomebrewCask.owner(of: url, prefixes: [cask.prefix], fm: fm) == cask else {
                        throw Failure(String(localized: "Homebrew no longer lists this app"))
                    }
                    let r = cask.uninstall()
                    // The last lines say why. A success that leaves the app there is not one.
                    if r.status != 0 || !isGone(url) {
                        let why = r.output.split(separator: "\n").suffix(3).joined(separator: "\n")
                        throw Failure(why.isEmpty ? String(localized: "Exit \(r.status)") : why)
                    }
                case .prune(let command, let tool, let root):
                    if let reason = try tools.busy(tool, command: command, root: root, home: homeURL) {
                        report.busy.append((item, reason))
                        continue
                    }
                    let r = Shell.run(command.executable, command.arguments, in: homeURL, timeout: nil)
                    if r.status == Shell.cancelledStatus { throw Failure(String(localized: "Cancelled")) }
                    if r.status != 0 { throw Failure(r.output.isEmpty ? String(localized: "Exit \(r.status)") : r.output) }
                case .run(let command, let admin):
                    if admin { adminItems.append((item, command.shellText, nil)); continue }
                    let r = Shell.run(command.executable, command.arguments, timeout: nil)
                    if r.status == Shell.cancelledStatus { throw Failure(String(localized: "Cancelled")) }
                    if r.status != 0 { throw Failure(r.output.isEmpty ? String(localized: "Exit \(r.status)") : r.output) }
                case .removeLaunchItem(let url, let admin):
                    // Before the job is stopped, so a refused item is left running as it was.
                    try unchanged(url, item, permanent: admin)
                    if admin {
                        try allow(url, permanent: true)
                        guard let domains = launch.domains(for: url) else { throw Failure(String(localized: "Not a launch item folder")) }
                        // Agents and daemons may share a file name.
                        let folder = kept.appendingPathComponent(url.deletingLastPathComponent().lastPathComponent)
                        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                        keptFolders.append(folder)
                        let copy = folder.appendingPathComponent(url.lastPathComponent)
                        // Checked before the job is stopped: nothing is, if the plist is not the one scanned.
                        adminItems.append((item, launch.removalScript(for: url, domains: domains, copy: copy), rootGuard(url, item)))
                        continue
                    }
                    // Checked before the job is stopped, so a refused item is left running as it was.
                    try allowInTrash(url, home: home)
                    let loaded = launch.loadedDomains(url)
                    try launch.stop(url)
                    try trashAndNote(url, item, in: &report) {
                        var to: NSURL?
                        try fm.trashItem(at: url, resultingItemURL: &to)
                        return to as URL?
                    }
                    if report.moved.last?.itemID == item.id { report.moved[report.moved.count - 1].loadedIn = loaded }
                case .removeLoginItem(let name, let path):
                    let r = Shell.osascript(PerformanceEngine.removalScript(name: name, path: path), timeout: nil)
                    if r.status != 0 { throw Failure(r.output) }
                    if r.output == "missing" { throw Failure(String(localized: "Changed since the scan")) }
                    if r.output != "removed" { throw Failure(String(localized: "macOS kept this login item")) }
                case .evict(let url):
                    // The copy may have changed, or stopped being droppable, since the scan: read it all again.
                    try unchanged(url, item)
                    try allowNoLinkOnTheWay(url, home: homeURL)
                    try checkCache(url, item)
                    if let reason = cloud.refusal(for: url) { throw Failure(reason) }
                    try fm.evictUbiquitousItem(at: url)
                case .open(let url):
                    // Store pages are macappstore:// links, which `open` takes whole. Nothing else is handed to `open`.
                    guard url.isFileURL || ApplicationsEngine.opensAsStorePage(url) else { throw Failure("Not a store page.") }
                    _ = Shell.run("/usr/bin/open", [url.isFileURL ? url.path : url.absoluteString], timeout: 30)
                }
                report.succeeded.append(item)
            } catch {
                report.failed.append((item, error.localizedDescription))
                // The kind of action only: what it touched, and why it failed, may name files.
                let kind = Mirror(reflecting: item.action).children.first?.label ?? "action"
                Log.executor.error("\(kind, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
                if blockedByMacOS(error) { report.needsAccess.append(item) }
            }
        }

        // `sharedfilelistd` keeps the lists in memory and would write a removed one back with its old entries. macOS
        // starts it again by itself.
        if removesSharedList(report.succeeded + report.failed.map(\.0), fm: fm) {
            _ = Shell.run("/usr/bin/killall", ["sharedfilelistd"], timeout: 10)
        }

        // The item the others depend on was refused before reaching the script: nothing else may run.
        if gate != nil, adminItems.first?.item.url != gate { adminItems = [] }

        if Cancellation.isRequested {
            report.notStarted += adminItems.map(\.item)
        } else if !adminItems.isEmpty {
            let r = admin(adminScript(adminItems.map(\.command), guards: adminItems.map(\.guarded), gate: gate))
            let lines = outputLines(r.output)
            for (i, pair) in adminItems.enumerated() {
                if r.status == 0 && lines.contains("OK:\(i)") { report.succeeded.append(pair.item); continue }
                let changed = r.status == 0 && lines.contains("CHANGED:\(i)")
                // Behind a gate, an item without its own answer was never attempted.
                if gate != nil, i > 0, !changed, r.status != 0 || !lines.contains("KO:\(i)") { continue }
                report.failed.append((pair.item, changed ? String(localized: "Changed since the scan") : adminFailure(r)))
            }
        }
        // Nothing was kept after a cancelled prompt or a failure: leave no empty folder behind.
        for folder in keptFolders + [kept] where (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fm.removeItem(at: folder)
        }
        return report
    }

    private static func rootRemoval(_ url: URL, _ item: ResultItem) throws -> (ResultItem, String, String?) {
        let path = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        return (item, Command("/bin/rm", "-rf", path).shellText, rootGuard(url, item))
    }

    /// The password prompt can stay open for minutes, so the script looks at the item again, as root, right before
    /// acting: no folder on the way may have become a link, and it must still be what the scan listed. Nothing left
    /// there is fine.
    static func rootGuard(_ url: URL, _ item: ResultItem) -> String {
        let path = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        let p = quote(path), gone = "[ ! -e \(p) ] && [ ! -L \(p) ]"
        // Without an identity there was nothing to read, and there must still be nothing.
        guard let then = item.identities[url.path] else { return gone }
        var folder = "", checks: [String] = []
        for name in path.split(separator: "/").dropLast() {
            folder += "/" + name
            checks.append("[ ! -L \(quote(folder)) ]")
        }
        let isLink = then.type == S_IFLNK
        checks.append(isLink ? "[ -L \(p) ]" : "[ ! -L \(p) ]")
        if item.category.map(rewrittenByTheirApp.contains) == true {
            checks.append("[ \"$(/usr/bin/stat -f %d \(p))\" = '\(then.device)' ]")
            if !isLink { checks.append(then.type == S_IFDIR ? "[ -d \(p) ]" : "[ ! -d \(p) ]") }
        } else {
            checks.append("[ \"$(/usr/bin/stat -f %d:%i \(p))\" = '\(then.device):\(then.inode)' ]")
        }
        return "{ \(gone); } || { \(checks.joined(separator: " && ")); }"
    }

    /// What a run says when the person closed the password window.
    public static let authorizationCancelled = String(localized: "Administrator authorization was cancelled")

    /// Only error -128 means the user closed the prompt.
    static func adminFailure(_ r: Shell.Result) -> String {
        if r.status == administratorRefused { return String(localized: "Needs the administrator password. Use the app.") }
        if r.status == 0 { return String(localized: "Command failed") }
        if r.output.contains("(-128)") { return authorizationCancelled }
        return String(localized: "Administrator command failed: \(r.output)")
    }

    /// Each command reports its own status so one failure does not hide the others. With `gate`, the commands after the
    /// first one run only if nothing is left at that path.
    static func adminScript(_ commands: [String], guards: [String?] = [], gate: URL?) -> String {
        let steps = commands.enumerated().map { i, command in
            let step = "( \(command) ) >/dev/null 2>&1 && echo OK:\(i) || echo KO:\(i)"
            guard i < guards.count, let check = guards[i] else { return step }
            return "if \(check); then \(step); else echo CHANGED:\(i); fi"
        }
        guard let gate, steps.count > 1 else { return steps.joined(separator: "; ") }
        let path = quote(gate.path)
        return "\(steps[0]); if [ ! -e \(path) ] && [ ! -L \(path) ]; then \(steps.dropFirst().joined(separator: "; ")); fi"
    }

    /// Whether running the action asks for the administrator password.
    public static func needsRoot(_ action: ItemAction) -> Bool {
        switch action {
        case .adminDelete: true
        case .run(_, let admin), .removeLaunchItem(_, let admin): admin
        case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .deleteSnapshot, .removeLoginItem, .open, .homebrewUninstall, .prune, .evict: false
        }
    }

    /// Nothing at that path, not even a broken link. A path that cannot be read does not count as gone.
    static func isGone(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) != 0 && errno == ENOENT
    }

    /// Whether a shared file list is now gone. Failed items count too: a grouped row can fail after removing some.
    static func removesSharedList(_ items: [ResultItem], fm: FileManager = .default) -> Bool {
        AppTerminator.removedURLs(items).contains {
            $0.pathComponents.contains("com.apple.sharedfilelist") && !fm.fileExists(atPath: $0.path)
        }
    }

    /// Whole lines, so that "OK:10" does not also report item 1 as done. `do shell script` ends its lines with a return.
    static func outputLines(_ output: String) -> Set<String> {
        Set(output.split(whereSeparator: \.isNewline).map(String.init))
    }

    /// A file operation refused for lack of permission. The message is localized, so the error code is what counts.
    static func blockedByMacOS(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileReadNoPermissionError || e.code == NSFileWriteNoPermissionError { return true }
        return e.domain == NSPOSIXErrorDomain && e.code == Int(EPERM)
    }

    static func allow(_ url: URL, permanent: Bool) throws {
        if let reason = RemovalGuard.refusal(for: url, permanent: permanent) { throw Failure(reason) }
    }

    /// Returns where the item now is, when macOS says.
    @discardableResult
    static func moveToTrash(_ url: URL, home: String, fm: FileManager) throws -> URL? {
        try allowInTrash(url, home: home)
        var to: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &to)
        return to as URL?
    }

    /// Runs `move` and records what Put Back will need. Without it, the item is only in the Trash, as before.
    private static func trashAndNote(_ url: URL, _ item: ResultItem, in report: inout ActionReport, move: () throws -> URL?) throws {
        let original = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        let folder = TrashMove.folderKey((original as NSString).deletingLastPathComponent)
        let bytes = item.action.paths.count > 1 ? FileSize.allocated(url) : item.size ?? 0
        guard let to = try move(), let folder, let identity = FileIdentity.read(to) else { return }
        report.moved.append(TrashMove(receipt: report.receipt, itemID: item.id, title: item.action.paths.count > 1 ? url.lastPathComponent : item.title,
                                      original: original, trashed: RemovalGuard.physicalPath(to.path), identity: identity,
                                      folder: folder, bytes: bytes, category: item.category))
    }

    static func allowInTrash(_ url: URL, home: String) throws {
        try allow(url, permanent: false)
        guard RemovalGuard.isTrashable(url, home: home) else { throw Failure(String(localized: "Outside home folder")) }
        try allowNoLinkOnTheWay(url, home: URL(fileURLWithPath: home))
    }

    static func allowNoLinkOnTheWay(_ url: URL, home: URL) throws {
        if RemovalGuard.linkOnTheWay(url, home: home) { throw Failure(String(localized: "A folder on the way is a link")) }
    }

    /// Categories of files their app keeps rewriting, often as it quits just before the removal: browser history,
    /// recent items, preferences, logs, caches. For these, something of the same kind at the same place is enough.
    static let rewrittenByTheirApp: Set<String> = ["privacy", "uninstalled", "leftovers", "user-logs", "system-logs", "user-cache", "system-cache", "app-caches"]

    /// What is at `url` must still be what the scan listed. Without a Trash to go back to, an item the scan could not
    /// read is refused too.
    static func unchanged(_ url: URL, _ item: ResultItem, permanent: Bool = false) throws {
        // Nothing there: the action itself says so.
        if isGone(url) { return }
        let now = FileIdentity.read(url), then = item.identities[url.path]
        let same: Bool
        if let then, let now {
            same = item.category.map(rewrittenByTheirApp.contains) == true ? now.isSameKind(as: then) : now == then
        } else {
            same = then == nil && !permanent
        }
        guard same else { throw Failure(String(localized: "Changed since the scan")) }
    }

    /// Time passes between a scan and a cleanup. Both files are read again, so the copy being kept is known to still
    /// be there, to be a separate file and to have the same content before the other one goes.
    static func verifyDuplicate(_ url: URL, of keep: URL, digest: String) throws {
        guard let kept = ClutterEngine.regularFile(keep), ClutterEngine.hash(keep, limit: nil) == digest else {
            throw Failure(String(localized: "The copy to keep is gone or has changed"))
        }
        guard let copy = ClutterEngine.regularFile(url), ClutterEngine.hash(url, limit: nil) == digest else {
            throw Failure(String(localized: "Changed since the scan"))
        }
        guard kept.id != copy.id else { throw Failure(String(localized: "Same file as the copy to keep")) }
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    struct Failure: LocalizedError {
        let message: String
        init(_ m: String) { message = m }
        var errorDescription: String? { message }
    }
}

/// How the old versions of nvm, rustup, pyenv and uv are judged again right before one goes.
struct ToolVersions: Sendable {
    var candidates: @Sendable (URL) -> [OldToolVersions.Candidate]
    var processes: @Sendable () -> [String]?

    static let live = ToolVersions(candidates: { OldToolVersions.current(home: $0) }, processes: { RunningProcesses.programsAndFolders() })
}

public enum Shell {
    public struct Result: Sendable {
        public let status: Int32
        public let output: String
        /// The program ran past its time limit and was stopped; `status` is -2 and `output` what it had written.
        public var timedOut = false

        /// The JSON object in `output`. Errors share the pipe, so a tool's warnings can surround it.
        var jsonObject: Data {
            guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else { return Data() }
            return Data(output[start...end].utf8)
        }
    }

    /// An app opened from the Finder only gets the system folders in its PATH, so tools installed with Homebrew or their
    /// own installer (such as `ollama`) would not be found. They go last, so system tools keep priority.
    static func environment(_ base: [String: String] = ProcessInfo.processInfo.environment, home: URL = Paths.home) -> [String: String] {
        var env = base
        let current = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        // pnpm's own installer uses Library/pnpm.
        let tools = ["/opt/homebrew/bin", "/usr/local/bin"] + [".local/bin", "Library/pnpm"].map { home.appendingPathComponent($0).path }
        env["PATH"] = (current + tools.filter { !current.contains($0) }).joined(separator: ":")
        return env
    }

    /// Where a tool is installed, looked for as `Command.tool` would find it.
    public static func path(of tool: String) -> String? {
        (environment()["PATH"] ?? "").split(separator: ":").map { "\($0)/\(tool)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The status of a program stopped because the run was cancelled.
    static let cancelledStatus: Int32 = -4

    /// How long a reading may take. A tool that hangs, such as `docker` with a dead daemon or a Bluetooth query, would
    /// otherwise hold a scan or the menu bar for good.
    public static let defaultTimeout: TimeInterval = 60

    /// Collects what a program writes while it is still running, so a full pipe cannot stall it.
    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        let finished = DispatchSemaphore(value: 0)
        func append(_ more: Data) { lock.lock(); data.append(more); lock.unlock() }
        var text: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Runs a program and waits for it. Past `timeout` it is stopped (nil waits for as long as it takes, for what the
    /// user asked for). Output and errors come back together.
    ///
    /// A program the user asked for (no `timeout`) is also stopped when the run is cancelled, which is what Ctrl-C in
    /// `tidymac` expects. One that only reads something is stopped when the scan it belongs to is cancelled or has given
    /// up on it (`withDeadline`), and not when a removal is: its answer would be taken for a real one.
    ///
    /// This waits on the thread it is called on: in code that is `async`, use the version that is.
    @discardableResult
    public static func run(_ launchPath: String, _ args: [String], in directory: URL? = nil,
                           timeout: TimeInterval? = defaultTimeout) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        p.environment = environment()
        if let directory { p.currentDirectoryURL = directory }
        let pipe = Pipe(), output = Output(), exited = DispatchSemaphore(value: 0)
        p.standardOutput = pipe; p.standardError = pipe
        p.terminationHandler = { _ in exited.signal() }
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let more = handle.availableData
            if more.isEmpty { handle.readabilityHandler = nil; output.finished.signal() } else { output.append(more) }
        }
        do { try p.run() } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            Log.shell.error("could not start \(launchPath, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return Result(status: -1, output: error.localizedDescription)
        }
        let token = Cancellation.current
        func stopRequested() -> Bool {
            timeout == nil ? Cancellation.isRequested : token.map { $0.stopsReaders && $0.isCancelled } ?? false
        }
        func stop() {
            // What the program started (`brew` runs `curl`, `git`...) goes with it, instead of running on unattended.
            let children = Cancellation.descendants(of: p.processIdentifier)
            if p.isRunning { p.terminate() }
            for child in children { kill(child, SIGTERM) }
            let patience = DispatchTime.now() + 2
            if exited.wait(timeout: patience) == .timedOut { kill(p.processIdentifier, SIGKILL); exited.wait() }
            // They have as long as the program itself to end what they were doing.
            while DispatchTime.now() < patience, children.contains(where: { kill($0, 0) == 0 }) { usleep(50_000) }
            for child in children where kill(child, 0) == 0 { kill(child, SIGKILL) }
        }
        let deadline = timeout.map { DispatchTime.now() + $0 }
        var timedOut = false, cancelled = false
        while exited.wait(timeout: .now() + 0.1) == .timedOut {
            if stopRequested() { cancelled = true; stop(); break }
            if let deadline, DispatchTime.now() >= deadline {
                timedOut = true
                Log.shell.error("\(launchPath, privacy: .public) took more than \(Int(timeout ?? 0)) s and was stopped")
                stop()
                break
            }
        }
        // A program can leave a child behind that keeps the pipe open: take what is there once it has had a moment.
        _ = output.finished.wait(timeout: .now() + 2)
        pipe.fileHandleForReading.readabilityHandler = nil
        return Result(status: timedOut ? -2 : cancelled ? cancelledStatus : p.terminationStatus, output: output.text, timedOut: timedOut)
    }

    /// The same, for code that is `async`: the wait is on a Dispatch thread, not on one of the task pool, and the program
    /// is stopped when the task is cancelled.
    @discardableResult
    public static func run(_ launchPath: String, _ args: [String], in directory: URL? = nil,
                           timeout: TimeInterval? = defaultTimeout) async -> Result {
        await Cancellation.offload(stopsReaders: true) { run(launchPath, args, in: directory, timeout: timeout) }
    }

    @discardableResult
    public static func osascript(_ source: String, timeout: TimeInterval? = defaultTimeout) -> Result {
        run("/usr/bin/osascript", ["-e", source], timeout: timeout)
    }

    /// `text` as an AppleScript string, whatever it contains.
    static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func administratorScript(_ script: String) -> String {
        "do shell script \(appleScriptString(script)) with administrator privileges"
    }

    /// Runs a shell script as root, after the standard macOS password prompt. The one way TidyMac gets root, so the
    /// quoting cannot be forgotten at a call site.
    @discardableResult
    static func runAsAdministrator(_ script: String) -> Result { osascript(administratorScript(script), timeout: nil) }
}


