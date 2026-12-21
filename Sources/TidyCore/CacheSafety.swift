import Darwin
import Foundation

/// What may be done with a folder of `~/Library/Caches`. Not all of them hold something an app rebuilds by itself, and
/// emptying one under a running app can break it.
public enum CacheSafety {
    public enum Verdict: Equatable, Sendable {
        /// Not offered.
        case never
        /// Offered, never preselected: tools, models or downloads that cost something to get back.
        case review
        case clean
    }

    /// Sync, account and identity state, and folders named "caches" that hold installed software. Emptying the account
    /// ones brings up a series of login keychain prompts.
    static let neverNames: Set<String> = lowercased([
        "com.apple.bird", "CloudKit", "com.apple.cloudkit", "com.apple.cloudd", "com.apple.FileProvider",
        "com.apple.containermanagerd", "FamilyCircle", "com.apple.HomeKit",
        "com.apple.Safari.SafeBrowsing", "com.apple.akd", "com.apple.ap.adprivacyd", "GeoServices",
        "com.apple.identityservicesd", "com.apple.itunescloudd", "com.apple.passd",
        // The JDK installed by `cs setup`, and packages that project environments only link to.
        "Coursier", "pdm",
        // Its `api` folder feeds zsh completion; its downloads go through `brew cleanup`, which keeps what is in use.
        "Homebrew",
    ])
    /// Matched anywhere in the name, so a daemon or password manager nobody listed is still left alone.
    static let neverFragments = [
        "account", "icloud", "appleid", "keychain", "authkit", "authentication", "passkit", "screentime", "inputmethod",
        "1password", "agilebits", "bitwarden", "lastpass", "dashlane", "keepass", "authy", "yubico",
    ]
    /// System interface, whose panels can stay blank until logout, and security agents, which can report a removal as
    /// tampering.
    static let neverPrefixes = [
        "com.apple.finder", "com.apple.dock", "com.apple.controlcenter", "com.apple.systempreferences",
        "com.apple.systemsettings", "com.apple.settings", "com.apple.spotlight", "com.apple.fontregistry",
        "com.crowdstrike.", "com.sentinelone.", "com.sentinel-labs.", "com.eset.", "com.jamf.", "com.jamfsoftware.",
        "com.paloaltonetworks.", "com.cisco.anyconnect", "com.cisco.secureclient",
    ]
    /// Browsers, browsers that test tools launch, models, tool environments and the caches of apps that rely on them.
    static let reviewNames: Set<String> = lowercased([
        "Google", "Chromium", "BraveSoftware", "Microsoft Edge", "Vivaldi", "Arc", "Dia", "com.ardia.browser",
        "Cypress", "camoufox", "llama.cpp", "Buzz", "JetBrains", "pypoetry", "pnpm", "mbx", "Adobe", "Media Cache Files",
        "kitty", "com.apple.Safari",
    ])
    static let reviewPrefixes = ["company.thebrowser.", "ms-playwright", "com.adobe."]

    /// Bundle IDs behind folders that are not named after one. An entry ending in a dot covers a whole vendor.
    static let owners: [String: [String]] = [
        "google": ["com.google.chrome", "com.google.android.studio"], "chromium": ["org.chromium.chromium"],
        "bravesoftware": ["com.brave.browser"], "microsoft edge": ["com.microsoft.edgemac"],
        "vivaldi": ["com.vivaldi.vivaldi"], "arc": ["company.thebrowser.browser"], "dia": ["company.thebrowser.dia"], "mozilla": ["org.mozilla."],
        "firefox": ["org.mozilla.firefox"], "zen": ["app.zen-browser.zen"], "jetbrains": ["com.jetbrains."],
        "adobe": ["com.adobe."], "kitty": ["net.kovidgoyal.kitty"], "code": ["com.microsoft.vscode"],
        "xcode": ["com.apple.dt.xcode"],
    ]

    public static func verdict(name: String) -> Verdict {
        let n = name.lowercased()
        if neverNames.contains(n) || neverFragments.contains(where: n.contains) || neverPrefixes.contains(where: n.hasPrefix) { return .never }
        if reviewNames.contains(n) || reviewPrefixes.contains(where: n.hasPrefix) { return .review }
        return .clean
    }

    public enum Owner: Equatable, Sendable {
        case running(String)
        case stopped
        /// The running processes could not be read: treated like an open app.
        case unknown
    }

    public static func owner(of name: String, among running: [AppTerminator.App]?) -> Owner {
        guard let running else { return .unknown }
        let folder = URL(fileURLWithPath: "/Library/Caches").appendingPathComponent(name)
        if let app = AppTerminator.related(to: [folder], among: running).first { return .running(app.name) }
        let aliases = owners[name.lowercased()] ?? []
        let app = running.first { app in
            guard let id = app.bundleID?.lowercased() else { return false }
            return aliases.contains { $0.hasSuffix(".") ? id.hasPrefix($0) : id == $0 || id.hasPrefix($0 + ".") }
        }
        return app.map { .running($0.name) } ?? .stopped
    }

    /// Xcode's build products and device files, which it reads and writes while open.
    static let xcodeFolders = ["DerivedData", "iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport",
                               "macOS DeviceSupport", "iOS Device Logs"].map { "Library/Developer/Xcode/" + $0 }
        + ["Library/Developer/CoreSimulator/Caches"]

    /// The app a path below the home folder waits for: the folder of `~/Library/Caches` it is or is inside, the app of
    /// an AI or developer tool cache kept in `~/Library/Application Support`, or Xcode.
    static func ownerName(below relative: String) -> String? {
        let parts = relative.split(separator: "/").map(String.init)
        let lower = relative.lowercased() + "/"
        if lower.hasPrefix("library/caches/") { return parts.count > 2 ? parts[2] : nil }
        // An Electron app's caches in its data folder, and the caches inside a sandboxed app's container.
        let low = parts.map { $0.lowercased() }
        if low.count > 3, low[0] == "library", low[1] == "application support",
           CleanupEngine.chromiumCaches.contains(where: { $0.lowercased() == low[3] }) { return parts[2] }
        if low.count > 5, low[0] == "library", low[1] == "containers", low[3] == "data", low[4] == "library", low[5] == "caches" { return parts[2] }
        func isIn(_ folder: String) -> Bool { lower.hasPrefix(folder.lowercased() + "/") }
        if xcodeFolders.contains(where: isIn) { return "Xcode" }
        let appCaches = CleanupEngine.aiPaths.map(\.0) + CleanupEngine.devCaches.map(\.path)
        return appCaches.contains { $0.hasPrefix("Library/Application Support/") && isIn($0) } ? parts[2] : nil
    }

    /// `ownerName` for `url`, where it is written or where it really is.
    static func folderName(of url: URL, home: URL) -> String? {
        let literal = url.standardizedFileURL.path, literalHome = home.standardizedFileURL.path
        let pairs = [(literal, literalHome), (RemovalGuard.physicalPath(literal), RemovalGuard.resolved(literalHome))]
        for (path, home) in pairs {
            guard path.lowercased().hasPrefix(home.lowercased() + "/") else { continue }
            if let name = ownerName(below: String(path.dropFirst(home.count + 1))) { return name }
        }
        return nil
    }

    /// Categories where the user picked these very files, such as an app being uninstalled: what the scans never offer
    /// may still go, but not while its app is open.
    static let pickedByUser: Set<String> = ["leftovers", "space-lens"]

    /// Why this removal must not happen now, or nil. `running` is only read when an app has to be closed first.
    static func refusal(for url: URL, category: String?, home: URL, running: () -> [AppTerminator.App]?) -> String? {
        guard let name = folderName(of: url, home: home) else { return nil }
        if verdict(name: name) == .never, !pickedByUser.contains(category ?? "") { return String(localized: "Kept: macOS or an app relies on it") }
        return switch owner(of: name, among: running()) {
        case .running(let app): String(localized: "\(app) is open")
        case .unknown: String(localized: "Could not check whether its app is open")
        case .stopped: nil
        }
    }

    /// Categories of files a running process may be writing, checked for open files right before they are removed.
    static let heldCategories: Set<String> = ["user-cache", "user-logs", "dev-tools", "ai-junk", "xcode", "ios-updates", "incomplete-downloads", "icloud-downloads", "app-caches", "old-chromium", "old-tool-versions", "old-ide-caches"]

    /// Why this removal must not happen while a process holds what it takes, or nil. `holders` is only read for the
    /// categories that need it.
    static func openRefusal(for url: URL, category: String?, home: URL, holders: () -> FileHolders) -> String? {
        guard let category, heldCategories.contains(category) else { return nil }
        return switch holders().holder(of: url, home: home) {
        case .running(let process): String(localized: "\(process) is using it")
        case .unknown: String(localized: "Could not check whether something is using it")
        case .stopped: nil
        }
    }

    private static func lowercased(_ names: [String]) -> Set<String> { Set(names.map { $0.lowercased() }) }
}

/// Every process of this Mac that can be read, not only apps with a Dock icon: a menu bar app or a helper holds its
/// caches just as well.
public enum RunningProcesses {
    /// nil when the list cannot be read.
    public static func current() -> [AppTerminator.App]? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard found > 0 else { return nil }

        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var ids: [String: String?] = [:]
        var apps: Set<AppTerminator.App> = []
        for pid in pids.prefix(Int(found)) where pid > 0 && pid != getpid() {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let executable = URL(fileURLWithPath: String(nulTerminated: path))
            let bundles = bundles(containing: executable)
            if bundles.isEmpty {
                apps.insert(.init(pid: pid, name: executable.lastPathComponent, bundleID: nil, bundleURL: nil))
            }
            // A helper inside an app counts for that app too.
            for bundle in bundles {
                let id = ids[bundle.path] ?? Bundle(url: bundle)?.bundleIdentifier
                ids[bundle.path] = id
                apps.insert(.init(pid: pid, name: bundle.deletingPathExtension().lastPathComponent, bundleID: id, bundleURL: bundle))
            }
        }
        return apps.isEmpty ? nil : Array(apps)
    }

    /// The current folder of every process that lets itself be read; nil when none does.
    public static func workingFolders() -> [String]? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var folders: Set<String> = []
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        for pid in pids.prefix(max(Int(found), 0)) where pid > 0 && pid != getpid() {
            var info = proc_vnodepathinfo()
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty, path != "/" { folders.insert(path) }
        }
        return folders.isEmpty ? nil : Array(folders)
    }

    /// The files and folders processes have open, with the name of one process holding each; nil when no process lets
    /// itself be read. Descriptors that only watch a folder for changes are left out.
    public static func openFiles() -> [String: String]? {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var files: [String: String] = [:]
        let stride = MemoryLayout<proc_fdinfo>.stride, size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        for pid in pids.prefix(max(Int(found), 0)) where pid > 0 && pid != getpid() {
            let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard bytes > 0 else { continue }
            var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
            let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
            var process: String?
            for fd in descriptors.prefix(max(Int(used), 0) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
                var info = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
                let watching = info.pfi.fi_openflags & UInt32(O_EVTONLY) != 0
                if watching, info.pvip.vip_vi.vi_stat.vst_mode & S_IFMT == S_IFDIR { continue }
                let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                guard !path.isEmpty, path != "/" else { continue }
                if process == nil { process = name(pid) ?? String(pid) }
                files[path.lowercased()] = process
            }
        }
        return files.isEmpty ? nil : files
    }

    /// nil when no process has this ID.
    @Sendable static func name(_ pid: pid_t) -> String? {
        guard kill(pid, 0) == 0 || errno == EPERM else { return nil }
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(nulTerminated: buffer) : String(pid)
    }

    static func bundles(containing executable: URL) -> [URL] {
        var url = executable, out: [URL] = []
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if ["app", "appex", "xpc"].contains(url.pathExtension) { out.append(url) }
        }
        return out
    }
}

/// What running processes hold on disk, whatever their names say: the files they have open, and the lock a Chromium or
/// Electron app keeps in its data folder.
public struct FileHolders: Sendable {
    /// Process name by open path, lowercased since the volume ignores case. nil when no process let itself be read.
    var openFiles: [String: String]?
    /// The name of a running process, nil when there is none with this ID.
    var process: @Sendable (pid_t) -> String?

    public static func current() -> FileHolders {
        FileHolders(openFiles: RunningProcesses.openFiles(), process: RunningProcesses.name)
    }

    /// Who holds `url` or something inside it.
    public func holder(of url: URL, home: URL) -> CacheSafety.Owner {
        guard let openFiles else { return .unknown }
        let path = RemovalGuard.physicalPath(url.path).lowercased()
        let inside = path + "/"
        if let open = openFiles.first(where: { $0.key == path || $0.key.hasPrefix(inside) }) { return .running(open.value) }
        return lock(for: url, home: home).map { .running($0) } ?? .stopped
    }

    /// The process whose `SingletonLock` guards the app folder `url` belongs to. A cache named `Google` or `obsidian`
    /// is locked from the folder of the same name in Application Support, or one level below it (`Google/Chrome`).
    private func lock(for url: URL, home: URL) -> String? {
        let literalHome = home.standardizedFileURL.path.lowercased() + "/"
        let path = url.standardizedFileURL.path
        guard path.lowercased().hasPrefix(literalHome) else { return nil }
        let parts = path.dropFirst(literalHome.count).split(separator: "/").map(String.init)
        guard parts.count > 2, parts[0].lowercased() == "library",
              ["caches", "application support"].contains(parts[1].lowercased()) else { return nil }
        let data = home.appendingPathComponent("Library/Application Support").appendingPathComponent(parts[2])
        for folder in [data] + Paths.children(data) {
            // A link named "host-pid". The host is not compared: a Mac's name changes with the network it joins, and a
            // process ID taken over by something else only leaves a cache alone.
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("SingletonLock").path),
                  let pid = target.split(separator: "-").last.flatMap({ pid_t($0) }), pid > 0,
                  let name = process(pid) else { continue }
            return name
        }
        return nil
    }
}
