import CoreServices
import Foundation

public struct InstalledApp: Identifiable, Sendable {
    public enum Kind: Sendable { case app, audioPlugin }

    /// Where the app came from (the Stores filter).
    public enum Store: String, CaseIterable, Sendable {
        case appStore = "App Store", setapp = "Setapp", steam = "Steam", other = "Other"

        public var title: String { self == .other ? String(localized: "Other") : rawValue }
    }

    public var id: URL { url }
    public let url: URL
    public let name: String
    public let bundleID: String?
    public var size: Int64
    public var kind: Kind = .app
    public var store: Store = .other
    /// Spotlight's last-opened date; nil when Spotlight has none.
    public var lastUsed: Date?
    /// The folder of a Steam game that no other game shares.
    public internal(set) var gameFolder: URL?

    /// What uninstalling takes and measures: the app, or the whole folder of a Steam game.
    public var removalURL: URL { gameFolder ?? url }

    public init(url: URL, name: String, bundleID: String?, size: Int64) {
        self.url = url; self.name = name; self.bundleID = bundleID; self.size = size
    }

    public var vendor: Vendor { Vendor(bundleID: bundleID) }

    /// Not opened for six months (the Unused filter). Apps without a Spotlight date are not counted.
    public func isUnused(now: Date = Date()) -> Bool {
        lastUsed.map { now.timeIntervalSince($0) > 182 * 86_400 } ?? false
    }
}

/// The Vendors filter, by bundle ID prefix.
public enum Vendor: String, CaseIterable, Sendable {
    case apple = "Apple", adobe = "Adobe", google = "Google", jetBrains = "JetBrains", microsoft = "Microsoft", other = "Other"

    public var title: String { self == .other ? String(localized: "Other") : rawValue }

    init(bundleID: String?) {
        let id = bundleID?.lowercased() ?? ""
        let prefixes: [(String, Vendor)] = [("com.apple.", .apple), ("com.adobe.", .adobe), ("com.google.", .google),
                                            ("com.jetbrains.", .jetBrains), ("com.microsoft.", .microsoft)]
        self = prefixes.first { id.hasPrefix($0.0) }?.1 ?? .other
    }
}

public struct Leftover: Identifiable, Hashable, Sendable {
    /// How the Uninstaller groups the files it found.
    public enum Kind: String, CaseIterable, Sendable {
        case supportingFiles = "Supporting Files", preferences = "Preferences", caches = "Caches", container = "Container",
             logs = "Logs", crashes = "Crashes", launchItems = "Login Items", binaries = "Binaries", plugins = "Plugins",
             installers = "Installers"

        public var title: String {
            switch self {
            case .supportingFiles: String(localized: "Supporting Files")
            case .preferences: String(localized: "Preferences")
            case .caches: String(localized: "Caches")
            case .container: String(localized: "Container")
            case .logs: String(localized: "Logs")
            case .crashes: String(localized: "Crashes")
            case .launchItems: String(localized: "Login Items")
            case .binaries: String(localized: "Binaries")
            case .plugins: String(localized: "Plugins")
            case .installers: String(localized: "Installers")
            }
        }
    }

    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let kind: Kind
    /// Files outside the home folder go through the administrator prompt; receipts are forgotten with pkgutil.
    public let action: ItemAction
    /// Whether it is removed with the app unless the user says otherwise.
    public var selected = true
    /// Why it is not preselected.
    public var note: String?

    public init(url: URL, size: Int64, kind: Kind, action: ItemAction, selected: Bool = true, note: String? = nil) {
        self.url = url; self.size = size; self.kind = kind; self.action = action; self.selected = selected; self.note = note
    }
}

public enum Uninstaller {
    static let pluginExtensions: Set<String> = ["component", "vst", "vst3", "aaxplugin"]

    /// Settings › Applications › Where TidyMac looks for apps: folders the user added, as paths.
    public static let extraFoldersKey = "TidyMac.uninstaller.folders"

    public static func extraFolders(_ d: UserDefaults = .standard) -> [URL] {
        (d.stringArray(forKey: extraFoldersKey) ?? []).map { URL(fileURLWithPath: $0) }
    }

    /// A folder that holds apps and may be searched: in the home folder (not the home folder itself), or on a drive.
    /// Anything else is where removals are refused anyway.
    public static func canSearch(_ folder: URL, home: URL = Paths.home) -> Bool {
        let path = folder.standardizedFileURL.path, h = home.standardizedFileURL.path
        guard path != h, path != "/", RemovalGuard.refusal(for: folder, home: home) == nil else { return false }
        return path.hasPrefix(h + "/") || RemovalGuard.applicationRoots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Whether a volume holds a macOS of its own: its system volume, or the data volume that goes with one. The apps in
    /// there belong to that other installation, not to this one.
    static func holdsMacOS(_ volume: URL, fm: FileManager = .default) -> Bool {
        ["System/Library/CoreServices/SystemVersion.plist", "private/var/db/dslocal"].contains {
            fm.fileExists(atPath: volume.appendingPathComponent($0).path)
        }
    }

    /// The Applications folder of every drive that is plugged in, except those of another macOS. The startup disk, which
    /// /Volumes lists as a link to "/", is one of them: /Applications is already looked in.
    static func driveFolders(volumes: URL = URL(fileURLWithPath: "/Volumes"), fm: FileManager = .default) -> [URL] {
        ((try? fm.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? [])
            .filter { !holdsMacOS($0, fm: fm) }
            .map { $0.appendingPathComponent("Applications") }
            .filter { var isDir: ObjCBool = false; return fm.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue }
    }

    /// Apps in /Applications and ~/Applications (one folder down for suites and Setapp), in the folders the user added and
    /// on plugged-in drives, plus Steam games and audio plug-ins.
    public static func installedApps(home: URL = Paths.home, system: URL = URL(fileURLWithPath: "/"),
                                     extraFolders: [URL] = Uninstaller.extraFolders(), drives: [URL]? = nil,
                                     fm: FileManager = .default) -> [InstalledApp] {
        let kids = { (d: URL) in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] }
        let dirs = [system.appendingPathComponent("Applications"), home.appendingPathComponent("Applications")]
            + extraFolders.filter { canSearch($0, home: home) }
            + (drives ?? driveFolders(volumes: system.appendingPathComponent("Volumes"), fm: fm))
        // Suites such as Adobe's install their apps one folder down.
        // The startup disk is also listed under /Volumes as a link to "/": resolve links so its apps are not listed twice.
        var bundles = Array(Set(dirs.map { $0.resolvingSymlinksInPath().standardizedFileURL })).flatMap { d in
            kids(d).flatMap { k in k.pathExtension == "app" ? [k] : kids(k).filter { $0.pathExtension == "app" } }
        }
        bundles += SteamLibrary.libraries(home: home, fm: fm).flatMap { kids($0.appendingPathComponent("common")) }
            .flatMap { kids($0).filter { $0.pathExtension == "app" } }
        var apps = bundles.filter { !isPartOfMacOS($0) }.map { u -> InstalledApp in
            var a = InstalledApp(url: u, name: u.deletingPathExtension().lastPathComponent, bundleID: Bundle(url: u)?.bundleIdentifier, size: 0)
            a.store = store(of: u, fm: fm)
            a.lastUsed = lastUsed(u)
            a.gameFolder = gameFolder(of: u, home: home, fm: fm)
            return a
        }
        let pluginDirs = [system, home].flatMap { root in
            ["Components", "VST", "VST3"].map { root.appendingPathComponent("Library/Audio/Plug-Ins/\($0)") }
        } + [system.appendingPathComponent("Library/Application Support/Avid/Audio/Plug-Ins")]
        apps += pluginDirs.flatMap(kids).filter { pluginExtensions.contains($0.pathExtension.lowercased()) }.map { u in
            var a = InstalledApp(url: u, name: u.deletingPathExtension().lastPathComponent, bundleID: Bundle(url: u)?.bundleIdentifier, size: 0)
            a.kind = .audioPlugin
            return a
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Safari and the others macOS ships on its sealed volume, linked from /Applications: nothing can remove them.
    static func isPartOfMacOS(_ url: URL) -> Bool { url.resolvingSymlinksInPath().path.hasPrefix("/System/") }

    /// A folder that holds an app's `Info.plist`, as macOS apps do (`Contents/`) and iOS apps run on a Mac do. A link can
    /// name any path ending in `.app`: a plain folder is not an app to uninstall.
    static func isBundle(_ url: URL, fm: FileManager = .default) -> Bool {
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else { return false }
        return ["Contents/Info.plist", "Info.plist", "Wrapper/Info.plist"].contains { fm.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    /// Any app bundle, wherever it is: Finder's "Uninstall with TidyMac" can point at an app outside the usual folders.
    public static func app(at url: URL, home: URL = Paths.home, fm: FileManager = .default) -> InstalledApp? {
        guard url.pathExtension == "app", isBundle(url, fm: fm), !isPartOfMacOS(url) else { return nil }
        var a = InstalledApp(url: url, name: url.deletingPathExtension().lastPathComponent, bundleID: Bundle(url: url)?.bundleIdentifier, size: 0)
        a.store = store(of: url, fm: fm)
        a.lastUsed = lastUsed(url)
        a.gameFolder = gameFolder(of: url, home: home, fm: fm)
        return a
    }

    /// Only with exactly one game recorded there: without a record, or with several, the folder is not the app's alone.
    private static func gameFolder(of app: URL, home: URL, fm: FileManager) -> URL? {
        SteamLibrary.install(of: app, home: home, fm: fm).flatMap { $0.records.count == 1 ? $0.folder : nil }
    }

    /// `tidymac://uninstall?path=/Applications/Foo.app` opens the Uninstaller on that app. Finder's service uses it,
    /// and Shortcuts can call it with "Open URLs".
    public static func uninstallURL(for app: URL) -> URL {
        var c = URLComponents()
        c.scheme = "tidymac"; c.host = "uninstall"
        c.queryItems = [URLQueryItem(name: "path", value: app.standardizedFileURL.path)]
        return c.url!
    }

    /// The app an uninstall link points at; nil for other links and for paths that are not app bundles.
    public static func appURL(fromUninstallURL url: URL) -> URL? {
        guard url.scheme == "tidymac", url.host == "uninstall",
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value,
              path.hasPrefix("/") else { return nil }
        let app = URL(fileURLWithPath: path).standardizedFileURL
        return app.pathExtension == "app" ? app : nil
    }

    static func store(of url: URL, fm: FileManager) -> InstalledApp.Store {
        if fm.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) { return .appStore }
        if url.path.contains("/steamapps/") { return .steam }
        if url.deletingLastPathComponent().lastPathComponent == "Setapp" { return .setapp }
        return .other
    }

    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// The bundle itself goes to the Trash when it sits where the executor may move it and the user can delete it;
    /// root-owned apps and system-wide plug-ins go through the administrator prompt instead.
    public static func removalAction(for app: InstalledApp, home: URL = Paths.home, fm: FileManager = .default) -> ItemAction {
        let url = app.removalURL
        let p = url.standardizedFileURL.path
        let movable = p.hasPrefix(home.standardizedFileURL.path + "/") || (p.hasPrefix("/Applications/") && url.pathExtension == "app")
        return movable && fm.isDeletableFile(atPath: p) ? .trash(url) : .adminDelete(url)
    }

    /// Removes the app, then `leftovers` only once it is gone. With `cask`, Homebrew removes the app.
    public static func uninstall(_ app: InstalledApp, leftovers: [Leftover], cask: HomebrewCask? = nil,
                                 administrator: Bool = true, source: String? = nil) async -> ParentFirstReport {
        let action = cask.map { ItemAction.homebrewUninstall(app: app.url, cask: $0) } ?? removalAction(for: app)
        var bundle = ResultItem.file(cask == nil ? app.removalURL : app.url, size: app.size, action: action)
        bundle.category = "uninstalled"
        let files = leftovers.map { leftover -> ResultItem in
            var item = ResultItem.file(leftover.url, size: leftover.size, action: leftover.action)
            item.category = "leftovers"
            return item
        }
        return await Executor.run(files, after: bundle, administrator: administrator, source: source)
    }

    /// Sizing whole bundles is slow, so it is done separately from listing.
    public static func size(of app: InstalledApp) -> Int64 { FileSize.allocated(app.removalURL) }

    /// How a file was tied to the app. Only an exact ID is certain enough to preselect.
    enum Match { case exact, related, name }

    /// Everything an app leaves behind: matched by its bundle ID or its helpers', by an ID that extends one of those
    /// (`<id>.*`), or, in support, cache and log folders, by the app's exact name. `installed` is every app on the Mac,
    /// so what belongs to another one stays. `system` is the root of /Library and /var/db; tests point it elsewhere,
    /// as they do `appGroups`, the app groups an installed app declares.
    public static func leftovers(for app: InstalledApp, installed: [InstalledApp], home: URL = Paths.home,
                                 system: URL = URL(fileURLWithPath: "/"), fm: FileManager = .default,
                                 appGroups: ((URL) -> Set<String>)? = nil,
                                 fullDiskAccess: Bool = Permissions.hasFullDiskAccess) -> [Leftover] {
        // A game without a bundle ID still has its record and shaders.
        let steam = steamFiles(app, home: home, fm: fm)
        guard let bid = app.bundleID?.lowercased() else { return steam }
        // A Safari web app owns its data: the folders named by its own ID, and nothing else of Safari's or macOS's.
        if let uuid = SafariWebApps.uuid(of: app, fm: fm) {
            let lib = home.appendingPathComponent("Library")
            var found = SafariWebApps.dataFolders(uuid: uuid, library: lib, fullDiskAccess: fullDiskAccess, fm: fm).map {
                Leftover(url: $0, size: FileSize.allocated($0), kind: .container, action: .trash($0))
            }
            let id = SafariWebApps.id(uuid: uuid)
            for (dir, name, kind) in [("Preferences", id + ".plist", Leftover.Kind.preferences),
                                      ("Saved Application State", id + ".savedState", .supportingFiles)] {
                let u = lib.appendingPathComponent(dir).appendingPathComponent(name)
                if fm.fileExists(atPath: u.path) { found.append(Leftover(url: u, size: FileSize.allocated(u), kind: kind, action: .trash(u))) }
            }
            return found
        }
        // Apple's apps share their files with macOS: only what is known to be Xcode's own is listed.
        if bid.hasPrefix("com.apple.") {
            let isOnlyXcode = bid == "com.apple.dt.xcode" && installed.filter { $0.bundleID?.lowercased() == bid && $0.url != app.url }.isEmpty
            return isOnlyXcode ? optional(xcodeFolders, home: home, fm: fm,
                                          note: String(localized: "Developer data. Other tools may use it.")) : []
        }
        let real = { (u: URL) in u.resolvingSymlinksInPath().standardizedFileURL.path }
        let appPath = real(app.url)
        let others = installed.filter { real($0.url) != appPath }
        let otherPaths = others.map { real($0.url) }
        let otherIDs = Set(others.compactMap { $0.bundleID?.lowercased() })
        let ids = Set([bid]).union(helperIDs(app, fm: fm).subtracting(otherIDs))
        // Another app's names are all taken out, a channel build's executable name included: it may share the stable app's folder.
        let names = channelNames(app).subtracting(others.flatMap { nameVariants($0) })
        let homePath = home.standardizedFileURL.path
        let userData = isListed(app, in: userLibraryApps), runsMachines = isListed(app, in: virtualMachineApps)
        // Another copy of the app uses the same files: only what points into this bundle goes with it.
        let hasCopy = otherIDs.contains(bid)
        let otherVendors = Set(otherIDs.filter { $0 != bid }.compactMap(vendorPart))
        // Read only when a group container matched: it means opening the signature of every other app.
        var claimed: Set<String>?
        func claimedGroups() -> Set<String> {
            if let claimed { return claimed }
            let read = appGroups ?? { declaredAppGroups(of: $0, fm: fm) }
            let all = others.reduce(into: Set<String>()) { all, other in all.formUnion(read(other.url).map { $0.lowercased() }) }
            claimed = all
            return all
        }
        var out = steam

        // A helper ID that does not extend the app's own may serve the vendor's other apps too.
        let exactID = { (n: String) -> Match? in
            guard ids.contains(n) else { return nil }
            return n == bid || n.hasPrefix(bid + ".") ? .exact : .related
        }
        let byID = { (n: String) -> Match? in
            if let match = exactID(n) { return match }
            guard let base = ids.first(where: { n.hasPrefix($0 + ".") }),
                  let next = n.dropFirst(base.count + 1).split(separator: ".").first,
                  !channelWords.contains(String(next)),
                  !otherIDs.contains(where: { !ids.contains($0) && (n == $0 || n.hasPrefix($0 + ".")) }) else { return nil }
            return .related
        }
        let byIDOrName = { (n: String) -> Match? in byID(n) ?? (names.contains(n) ? .name : nil) }
        let plist = { (n: String) in n.hasSuffix(".plist") ? String(n.dropLast(6)) : n }

        func add(_ u: URL, _ kind: Leftover.Kind, _ match: Match, _ action: ItemAction, size: Int64? = nil,
                 inBundle: Bool = false) {
            // A folder holding another app is not ours.
            guard !neverOffered(u, home: home, system: system),
                  !isVendorFolder(u, of: otherVendors) else { return }
            let path = real(u) + "/"
            guard !otherPaths.contains(where: { $0.hasPrefix(path) }) else { return }
            var item = Leftover(url: u, size: size ?? FileSize.allocated(u), kind: kind, action: action)
            let holdsData = kind == .supportingFiles || kind == .container
            if hasCopy && !inBundle {
                item.selected = false
                item.note = String(localized: "Another copy of this app is installed and may use it.")
            } else if kind == .container || u.path.contains("/Application Support/"), runsMachines || holdsDiskImage(u, fm: fm) {
                item.selected = false
                item.note = String(localized: "May hold virtual machine disks.")
            } else if holdsData && userData {
                item.selected = false
                item.note = String(localized: "May hold games or browser profiles.")
            } else if match != .exact {
                item.selected = false
                item.note = match == .name ? String(localized: "Found by name. Check it belongs to this app.")
                    : String(localized: "Found by a related ID. Check it belongs to this app.")
            }
            out.append(item)
        }
        func scan(_ dir: URL, _ kind: Leftover.Kind, _ match: (String) -> Match?) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                guard let found = match(u.lastPathComponent.lowercased()), !u.path.hasPrefix(app.url.path + "/") else { continue }
                let inHome = u.standardizedFileURL.path.hasPrefix(homePath + "/")
                guard inHome || !RemovalGuard.isProtectedByMacOS(u) else { continue }
                add(u, kind, found, inHome ? .trash(u) : .adminDelete(u))
            }
        }
        // Some vendors nest per-version folders under their name: Application Support/Google/AndroidStudio2025.1,
        // Caches/JetBrains/IntelliJIdea2025.2. Inside the folder named after the ID's vendor part, a child named
        // after the app (spaces removed), alone or followed by a version, belongs to the app. "Chrome Beta" does not.
        let vendor = vendorPart(bid)
        func vendorScan(_ dir: URL, _ kind: Leftover.Kind) {
            guard let vendor, vendor.count >= 3 else { return }
            for v in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where v.lastPathComponent.lowercased() == vendor {
                scan(v, kind) { n in
                    let compact = n.replacingOccurrences(of: " ", with: "")
                    return names.contains { name in
                        !name.contains(" ") && compact.hasPrefix(name)
                            && String(compact.dropFirst(name.count)).range(of: #"^((19|20)\d{2}(\.\d+)*)?$"#, options: .regularExpression) != nil
                    } ? .name : nil
                }
            }
        }
        func bundles(_ dir: URL) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                guard let id = Bundle(url: u)?.bundleIdentifier?.lowercased(), let found = byID(id) else { continue }
                let inHome = u.standardizedFileURL.path.hasPrefix(homePath + "/")
                guard inHome || !RemovalGuard.isProtectedByMacOS(u) else { continue }
                add(u, .plugins, found, inHome ? .trash(u) : .adminDelete(u))
            }
        }
        func launchItems(_ dir: URL, admin: Bool) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "plist" {
                let d = NSDictionary(contentsOf: u)
                let exe = d?["Program"] as? String ?? (d?["ProgramArguments"] as? [String])?.first ?? ""
                // A job is the app's when it starts a binary inside its bundle or is named after the app's ID.
                let inBundle = exe.hasPrefix(app.url.path + "/")
                guard let found = inBundle ? .exact : byID(u.deletingPathExtension().lastPathComponent.lowercased()) else { continue }
                add(u, .launchItems, found, .removeLaunchItem(u, admin: admin), inBundle: inBundle)
            }
        }

        let lib = home.appendingPathComponent("Library")
        scan(lib.appendingPathComponent("Application Support"), .supportingFiles, byIDOrName)
        scan(lib.appendingPathComponent("Application Scripts"), .supportingFiles, byID)
        scan(lib.appendingPathComponent("Saved Application State"), .supportingFiles) { $0.hasSuffix(".savedstate") ? exactID(String($0.dropLast(11))) : nil }
        scan(lib.appendingPathComponent("HTTPStorages"), .supportingFiles) { $0 == bid + ".binarycookies" ? .exact : byID($0) }
        scan(lib.appendingPathComponent("Cookies"), .supportingFiles) { $0 == bid + ".binarycookies" ? .exact : nil }
        // Preferences only by exact ID: a dot does not tell a subdomain from another product.
        scan(lib.appendingPathComponent("Preferences"), .preferences) { exactID(plist($0)) }
        scan(lib.appendingPathComponent("Preferences/ByHost"), .preferences) { exactID(plist($0).split(separator: ".").dropLast().joined(separator: ".")) }
        scan(lib.appendingPathComponent("Caches"), .caches, byIDOrName)
        scan(lib.appendingPathComponent("WebKit"), .caches, byID)
        scan(lib.appendingPathComponent("Containers"), .container, byID)
        // Some containers are named by a UUID, with the app's ID inside. Without Full Disk Access, reading it would
        // make macOS ask about every other app's data.
        if fullDiskAccess {
            for u in (try? fm.contentsOfDirectory(at: lib.appendingPathComponent("Containers"), includingPropertiesForKeys: nil)) ?? []
            where UUID(uuidString: u.lastPathComponent) != nil {
                let metadata = NSDictionary(contentsOf: u.appendingPathComponent(".com.apple.containermanagerd.metadata.plist"))
                guard let id = (metadata?["MCMMetadataIdentifier"] as? String)?.lowercased(), let found = byID(id) else { continue }
                add(u, .container, found, .trash(u))
            }
        }
        // Group containers are named "<team ID>.<group ID>"; the group ID usually starts with the app's ID.
        scan(lib.appendingPathComponent("Group Containers"), .container) { n in
            let parts = n.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let found = byID(String(parts[1])), !claimedGroups().contains(n) else { return nil }
            return found
        }
        scan(lib.appendingPathComponent("Logs"), .logs, byIDOrName)
        vendorScan(lib.appendingPathComponent("Application Support"), .supportingFiles)
        vendorScan(lib.appendingPathComponent("Caches"), .caches)
        vendorScan(lib.appendingPathComponent("Logs"), .logs)
        let crashPrefixes = names.flatMap { [$0 + "-", $0 + "_"] }
        scan(lib.appendingPathComponent("Logs/DiagnosticReports"), .crashes) { n in crashPrefixes.contains { n.hasPrefix($0) } ? .name : nil }
        scan(lib.appendingPathComponent("Application Support/CrashReporter"), .crashes) { n in crashPrefixes.contains { n.hasPrefix($0) } ? .name : nil }
        launchItems(lib.appendingPathComponent("LaunchAgents"), admin: false)
        for d in ["Internet Plug-Ins", "PreferencePanes", "QuickLook", "Services", "Screen Savers", "Spotlight"] {
            bundles(lib.appendingPathComponent(d))
        }

        let sys = system.appendingPathComponent("Library")
        scan(sys.appendingPathComponent("Application Support"), .supportingFiles, byIDOrName)
        scan(sys.appendingPathComponent("Preferences"), .preferences) { exactID(plist($0)) }
        scan(sys.appendingPathComponent("Logs"), .logs, byIDOrName)
        scan(sys.appendingPathComponent("PrivilegedHelperTools"), .binaries, byID)
        launchItems(sys.appendingPathComponent("LaunchAgents"), admin: true)
        launchItems(sys.appendingPathComponent("LaunchDaemons"), admin: true)
        for d in ["Internet Plug-Ins", "PreferencePanes", "QuickLook", "Screen Savers", "Spotlight"] {
            bundles(sys.appendingPathComponent(d))
        }
        // Package receipts are only forgotten; the files they list are shared too often to remove blindly.
        for u in (try? fm.contentsOfDirectory(at: system.appendingPathComponent("var/db/receipts"), includingPropertiesForKeys: nil)) ?? []
        where u.pathExtension == "plist" {
            let pkg = u.deletingPathExtension().lastPathComponent
            guard let found = byID(pkg.lowercased()) else { continue }
            add(u, .installers, found, .run(Command("/usr/sbin/pkgutil", "--forget", pkg), admin: true), size: 0)
        }

        // Machines and disks kept outside the usual folders: shown, so they are not forgotten, and never preselected.
        if !hasCopy {
            let elsewhere = machineFolders.filter { isListed(app, in: $0.apps) }.flatMap(\.folders)
            out += optional(elsewhere, home: home, fm: fm, note: String(localized: "May hold virtual machine disks."))
        }

        // A path found twice stays preselected if either match was certain.
        let certain = Set(out.filter(\.selected).map(\.url.standardizedFileURL))
        var seen = Set<URL>()
        return out.filter { seen.insert($0.url.standardizedFileURL).inserted }.map { found in
            var item = found
            if certain.contains(item.url.standardizedFileURL) { item.selected = true; item.note = nil }
            return item
        }
    }

    /// What goes with a Steam game: the record that keeps it listed as installed, and its compiled shaders. A folder
    /// the app is not alone to hold is shown, and never preselected.
    private static func steamFiles(_ app: InstalledApp, home: URL, fm: FileManager) -> [Leftover] {
        guard let install = SteamLibrary.install(of: app.url, home: home, fm: fm) else { return [] }
        func leftover(_ url: URL, _ kind: Leftover.Kind, selected: Bool = true, note: String? = nil) -> Leftover {
            Leftover(url: url, size: FileSize.allocated(url), kind: kind, action: .trash(url), selected: selected, note: note)
        }
        guard install.records.count == 1, let record = install.records.first else {
            let note = install.records.isEmpty ? String(localized: "Steam has no record of this folder. Check what it holds.")
                : String(localized: "Shared by several Steam games. Removing it removes them all.")
            return [leftover(install.folder, .supportingFiles, selected: false, note: note)]
        }
        let shaders = install.steamapps.appendingPathComponent("shadercache/" + record.id)
        return [leftover(record.manifest, .supportingFiles)]
            + (fm.fileExists(atPath: shaders.path) ? [leftover(shaders, .caches)] : [])
            + SteamLibrary.workshop(of: record.id, in: install.steamapps, fm: fm).map {
                leftover($0, .supportingFiles, note: String(localized: "Mods the player subscribed to. Steam downloads them again."))
            }
    }

    /// Those of `folders`, relative to the home folder, that exist, as files to remove only if the user ticks them.
    private static func optional(_ folders: [String], home: URL, fm: FileManager, note: String) -> [Leftover] {
        folders.map { home.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }.map {
            Leftover(url: $0, size: FileSize.allocated($0), kind: .supportingFiles, action: .trash($0), selected: false, note: note)
        }
    }

    /// Not Archives nor the user's settings, which cannot be made again.
    private static let xcodeFolders = ["Library/Developer/Xcode/DerivedData", "Library/Developer/Xcode/iOS DeviceSupport",
                                       "Library/Developer/CoreSimulator", "Library/Caches/com.apple.dt.Xcode"]

    private static let machineFolders: [(apps: Set<String>, folders: [String])] = [
        (["podman desktop", "io.podmandesktop.podmandesktop"], [".local/share/containers"]),
        (["orbstack", "dev.kdrag0n.macvirt"], [".orbstack", "Library/Group Containers/HUAQ24HBR6.dev.orbstack"]),
        (["parallels desktop", "com.parallels.desktop.console"], ["Parallels"]),
        (["virtualbox", "org.virtualbox.app.virtualbox"], ["VirtualBox VMs"]),
        (["vmware fusion", "com.vmware.fusion"], ["Virtual Machines.localized"]),
    ]

    /// The IDs of the helpers inside the bundle that share the app's vendor (`com.acme.`), so a bundled third-party
    /// updater is not taken for the app's. Privileged helpers in LaunchServices are named after their ID.
    static func helperIDs(_ app: InstalledApp, fm: FileManager) -> Set<String> {
        guard let parts = app.bundleID?.lowercased().split(separator: "."), parts.count >= 2 else { return [] }
        let vendorPrefix = parts[0] + "." + parts[1] + "."
        let kids = { (d: String) in
            (try? fm.contentsOfDirectory(at: app.url.appendingPathComponent("Contents/" + d), includingPropertiesForKeys: nil)) ?? []
        }
        let found = ["Library/LoginItems", "Helpers", "XPCServices", "PlugIns"].flatMap(kids).compactMap { Bundle(url: $0)?.bundleIdentifier }
            + kids("Library/LaunchServices").map(\.lastPathComponent)
        return Set(found.map { $0.lowercased() }.filter { $0.hasPrefix(vendorPrefix) })
    }

    /// The next part of an ID that names another release channel: `com.google.Chrome.canary` is not Chrome's data.
    static let channelWords: Set<String> = ["beta", "canary", "dev", "nightly", "preview", "insiders", "alpha", "next", "edge", "stable"]

    /// Whether the app's ID or one of its names is in `list`.
    static func isListed(_ app: InstalledApp, in list: Set<String>) -> Bool {
        let names = [app.name, Bundle(url: app.url)?.infoDictionary?["CFBundleName"] as? String].compactMap { $0?.lowercased() }
        return list.contains(app.bundleID?.lowercased() ?? "") || names.contains(where: list.contains)
    }

    /// Apps that keep virtual machines or their disks in their own folders. Bundle IDs and names, lowercased.
    static let virtualMachineApps: Set<String> = [
        "utm", "com.utmapp.utm", "virtualbuddy", "codes.rambo.virtualbuddy",
        "docker", "docker desktop", "com.docker.docker", "com.electron.dockerdesktop",
        "orbstack", "dev.kdrag0n.macvirt", "rancher desktop", "io.rancherdesktop.app",
        "podman desktop", "io.podmandesktop.podmandesktop", "parallels desktop", "com.parallels.desktop.console",
        "vmware fusion", "com.vmware.fusion", "virtualbox", "org.virtualbox.app.virtualbox"]

    /// A virtual machine or its disk a few levels inside a folder, whichever app it belongs to.
    static func holdsDiskImage(_ folder: URL, fm: FileManager) -> Bool {
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let u as URL in walk {
            let name = u.lastPathComponent.lowercased()
            if diskImageExtensions.contains(u.pathExtension.lowercased()) || name == "docker.raw" || name == "data.img" { return true }
            // Docker's disk sits five levels into its container.
            if walk.level >= 5 { walk.skipDescendants() }
        }
        return false
    }

    static let diskImageExtensions: Set<String> = ["utm", "vbvm", "pvm", "vmwarevm", "vbox", "vdi", "vmdk", "qcow2"]

    /// Apps whose own folders hold what the user made or collected: games, browser profiles. Bundle IDs and names,
    /// lowercased.
    static let userLibraryApps: Set<String> = [
        "crossover", "whisky", "openemu", "dolphin", "pcsx2", "retroarch", "minecraft", "prism launcher", "prismlauncher",
        "google chrome", "com.google.chrome", "google chrome beta", "com.google.chrome.beta", "google chrome canary",
        "com.google.chrome.canary", "chromium", "firefox", "org.mozilla.firefox", "firefox developer edition", "firefox nightly",
        "brave browser", "com.brave.browser", "microsoft edge", "com.microsoft.edgemac", "arc", "company.thebrowser.browser",
        "dia", "company.thebrowser.dia", "vivaldi", "com.vivaldi.vivaldi", "opera", "zen", "app.zen-browser.zen"]

    /// The app's display name, bundle name and executable, with and without spaces. Short and generic names are left
    /// out: a folder called "Go" or "Launcher" says nothing about who made it.
    static func nameVariants(_ app: InstalledApp) -> Set<String> {
        let info = Bundle(url: app.url)?.infoDictionary
        let raw = [app.name, info?["CFBundleName"] as? String, info?["CFBundleExecutable"] as? String].compactMap { $0?.lowercased() }
        return Set((raw + raw.map { $0.replacingOccurrences(of: " ", with: "") }).filter { $0.count >= 4 && !genericNames.contains($0) })
    }

    /// The release channel an app is on ("nightly" for Firefox Nightly), read from the end of its name or of its ID.
    static func channelWord(of app: InstalledApp) -> String? {
        let tail = { (text: String, separators: CharacterSet) -> String? in
            text.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }.last.flatMap { channelWords.contains($0) ? $0 : nil }
        }
        let words = CharacterSet.alphanumerics.inverted
        return tail(app.name, words) ?? app.bundleID.flatMap { tail($0, words) }
    }

    /// The names an app's own folders carry. On a channel, only the names that say so: Firefox Nightly's executable is
    /// "firefox", which is also the folder of the stable build and of its profiles.
    static func channelNames(_ app: InstalledApp) -> Set<String> {
        let names = nameVariants(app)
        guard let word = channelWord(of: app) else { return names }
        return names.filter { $0.contains(word) }
    }

    static let genericNames: Set<String> = ["applet", "launcher", "helper", "electron", "java", "python", "node", "main",
                                            "update", "updater", "stub", "runner", "application", "default", "studio"]
}
