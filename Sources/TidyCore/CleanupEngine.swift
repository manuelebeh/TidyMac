import Foundation

/// Cleanup module: System Junk, AI Clutter, Mail Attachments, Trash Bins.
public struct CleanupEngine: ScanEngine {
    let settings: ScanSettings
    public init(settings: ScanSettings = .load()) { self.settings = settings }

    /// One per result group; Settings › Scanning lists them by title.
    public struct Category: Sendable {
        public let id: String
        public let title: String
        /// How long a scan waits for it, in seconds.
        var deadline: Double = 45
        let build: @Sendable () -> ResultGroup
    }

    public static let categories: [Category] = [
        Category(id: "user-cache", title: String(localized: "User Cache Files"), build: userCache),
        Category(id: "system-cache", title: String(localized: "System Cache Files"), build: systemCache),
        Category(id: "user-logs", title: String(localized: "User Log Files"), build: userLogs),
        Category(id: "system-logs", title: String(localized: "System Log Files"), build: systemLogs),
        Category(id: "xcode", title: String(localized: "Xcode Junk"), build: xcodeJunk),
        Category(id: "old-tool-versions", title: String(localized: "Old Tool Versions"), build: oldToolVersions),
        Category(id: "old-ide-caches", title: String(localized: "Old IDE Caches"), build: oldIDECaches),
        Category(id: "old-chromium", title: String(localized: "Old Chromium Versions"), build: oldChromiumVersions),
        Category(id: "app-caches", title: String(localized: "App Data Caches"), build: { appDataCaches() }),
        Category(id: "dev-tools", title: String(localized: "Developer Tool Caches"), build: { devToolCaches() }),
        Category(id: "sim-runtimes", title: String(localized: "Simulator Runtimes"), build: simulatorRuntimes),
        Category(id: "docker", title: String(localized: "Docker"), build: docker),
        // Homebrew loads every formula and cask and walks its prefix before it says anything: its time follows the install.
        Category(id: "homebrew", title: String(localized: "Homebrew"), deadline: 120, build: homebrewCleanup),
        Category(id: "ios-backups", title: String(localized: "iOS Device Backups"), build: iosBackups),
        Category(id: "ios-updates", title: String(localized: "iOS Software Updates"), build: { iosUpdates() }),
        Category(id: "incomplete-downloads", title: String(localized: "Incomplete Downloads"), build: incompleteDownloads),
        Category(id: "broken-prefs", title: String(localized: "Broken Preferences"), build: brokenPreferences),
        Category(id: "broken-login", title: String(localized: "Broken Login Items"), build: brokenLoginItems),
        Category(id: "deleted-users", title: String(localized: "Deleted Users"), build: deletedUsers),
        Category(id: "ai-junk", title: String(localized: "AI Junk Files"), build: aiClutter),
        Category(id: "local-models", title: String(localized: "Local Models"), build: localModels),
        Category(id: "mail", title: String(localized: "Mail Attachments"), build: mailAttachments),
        Category(id: "trash", title: String(localized: "Trash Bins"), build: trashBins),
    ]

    /// What the categories `ids` find, as the app lists it: one item in one group, minus the Ignore List. A category
    /// stuck behind a privacy prompt is given up on after 45 seconds, as in a scan. `progress` gets each title.
    public static func groups(ids: Set<String>, defaults: UserDefaults = .standard,
                              progress: @Sendable (String) -> Void = { _ in }) async -> [ResultGroup] {
        var groups: [ResultGroup] = []
        for category in categories where ids.contains(category.id) {
            progress(category.title)
            if let group = await withDeadline(category.deadline, category.build), !group.isEmpty { groups.append(group) }
        }
        let once = await readInBackground { [groups] in ResultGroup.claimOnce(groups) } ?? []
        return IgnoreList.apply(once, defaults: defaults)
    }

    /// Categories safe to clean with nobody watching: Full Scan keeps their selection and Settings › Automations offers them.
    /// Not Mail Attachments: one edited and saved in place exists nowhere else.
    /// Not Broken Login Items: a missing program may come back, so someone has to look.
    public static let unattended: Set<String> = ["user-cache", "user-logs", "xcode", "broken-prefs", "ai-junk", "trash"]

    /// Categories whose items are deleted for good: an automation that includes one always asks first.
    public static let permanent: Set<String> = ["trash"]

    public func scan(progress: @escaping @Sendable (String) -> Void) async -> [ResultGroup] {
        let wanted = Self.categories.filter { settings.scansCleanup($0.id) }
        return await withTaskGroup(of: (Int, ResultGroup?).self) { tg in
            for (i, category) in wanted.enumerated() {
                // A group stuck behind a privacy prompt is dropped instead of freezing the scan.
                tg.addTask { let g = await withDeadline(category.deadline, category.build); if let g { progress(g.title) }; return (i, g) }
            }
            var out: [(Int, ResultGroup)] = []
            for await (i, g) in tg { if let g { out.append((i, g)) } }
            let found = out.sorted { $0.0 < $1.0 }.map(\.1)
            return await readInBackground { ResultGroup.claimOnce(found) } ?? []
        }
    }

    // MARK: System Junk

    @Sendable static func userCache() -> ResultGroup { userCache(library: Paths.library, running: RunningProcesses.current()) }

    /// What `CacheSafety` never offers is left out; the rest is preselected only when it is safe and its app is closed.
    static func userCache(library: URL, running: [AppTerminator.App]?, holders: FileHolders = .current()) -> ResultGroup {
        let home = library.deletingLastPathComponent()
        let ownID = Bundle.main.bundleIdentifier ?? BundleMigration.bundleID
        let items = Paths.children(library.appendingPathComponent("Caches")).compactMap { url -> ResultItem? in
            let name = url.lastPathComponent
            let verdict = CacheSafety.verdict(name: name)
            guard verdict != .never, name != ownID else { return nil }
            return cacheItem(url, name: name, selected: verdict == .clean, running: running, home: home, holders: holders)
        }
        return group("user-cache", String(localized: "User Cache Files"),
                     String(localized: "Temporary data apps keep to load faster. Caches of open apps, browsers and developer tools are left for you to check."), "archivebox", items)
    }

    /// Not preselected while a process holds a file in it, even one whose name said nothing.
    static func heldItem(_ item: ResultItem, home: URL, holders: FileHolders) -> ResultItem {
        guard let url = item.url else { return item }
        var held = item
        switch holders.holder(of: url, home: home) {
        case .running: held.badge = String(localized: "In Use")
        case .unknown: held.badge = String(localized: "Not Checked")
        case .stopped: return item
        }
        held.selectedByDefault = false
        held.costsNothing = false
        return held
    }

    /// A cache that waits for the app `name` to be closed, and for every process to be done with its files. `selected`
    /// means its owner rebuilds it by itself, so it is also what makes it safe.
    static func cacheItem(_ url: URL, name: String, selected: Bool, size: Int64? = nil, subtitle: String? = nil,
                          badge: String? = nil, running: [AppTerminator.App]?, home: URL, holders: FileHolders) -> ResultItem {
        switch CacheSafety.owner(of: name, among: running) {
        case .running: .file(url, size: size, subtitle: subtitle, selected: false, badge: String(localized: "In Use"))
        case .unknown: .file(url, size: size, subtitle: subtitle, selected: false, badge: String(localized: "Not Checked"))
        case .stopped: heldItem(.file(url, size: size, subtitle: subtitle, selected: selected, badge: badge, costsNothing: selected),
                               home: home, holders: holders)
        }
    }

    @Sendable static func systemCache() -> ResultGroup {
        let items = Paths.children(URL(fileURLWithPath: "/Library/Caches"))
            .filter { !$0.lastPathComponent.hasPrefix("com.apple.") && !RemovalGuard.isProtectedByMacOS($0) }
            .map { ResultItem.file($0, selected: false, action: .adminDelete($0)) }
        return group("system-cache", String(localized: "System Cache Files"),
                     String(localized: "Caches of system-wide services and installers. Removal needs your administrator password."),
                     "gearshape.2", items)
    }

    @Sendable static func userLogs() -> ResultGroup { userLogs(library: Paths.library, holders: .current()) }

    static func userLogs(library: URL, holders: FileHolders) -> ResultGroup {
        let home = library.deletingLastPathComponent()
        let items = Paths.children(library.appendingPathComponent("Logs")).map { heldItem(.file($0, costsNothing: true), home: home, holders: holders) }
        return group("user-logs", String(localized: "User Log Files"), String(localized: "Activity and crash logs written by your apps."), "doc.text", items)
    }

    @Sendable static func systemLogs() -> ResultGroup {
        var items = Paths.children(URL(fileURLWithPath: "/Library/Logs"))
            .filter { !RemovalGuard.isProtectedByMacOS($0) }
            .map { ResultItem.file($0, selected: false, action: .adminDelete($0)) }
        // Only rotated archives in /var/log; live logs stay.
        items += Paths.children(URL(fileURLWithPath: "/private/var/log"))
            .filter { ["gz", "bz2"].contains($0.pathExtension) && !RemovalGuard.isProtectedByMacOS($0) }
            .map { ResultItem.file($0, selected: false, action: .adminDelete($0)) }
        return group("system-logs", String(localized: "System Log Files"),
                     String(localized: "Logs of system services. Useful for debugging only. Needs your administrator password."),
                     "doc.text.magnifyingglass", items)
    }

    @Sendable static func xcodeJunk() -> ResultGroup {
        xcodeJunk(library: Paths.library, running: RunningProcesses.current(), unavailableSimulators: unavailableSimulatorsJSON())
    }

    /// `unavailableSimulators` is what `simctl list devices unavailable -j` printed; nil when it could not be asked.
    static func xcodeJunk(library: URL, running: [AppTerminator.App]?, holders: FileHolders = .current(),
                          unavailableSimulators: Data? = nil) -> ResultGroup {
        let home = library.deletingLastPathComponent()
        let dev = library.appendingPathComponent("Developer")
        let xcode = dev.appendingPathComponent("Xcode")
        var items: [ResultItem] = []
        for d in ["DerivedData", "iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport",
                  "macOS DeviceSupport", "iOS Device Logs"] {
            let children = Paths.children(xcode.appendingPathComponent(d))
            // Without the latest version's files, the next debugging session on a device copies them all again.
            let latest = d.hasSuffix("DeviceSupport") ? latestDeviceSupport(children.map(\.lastPathComponent)) : []
            items += children.map { url in
                let keep = latest.contains(url.lastPathComponent)
                return cacheItem(url, name: "Xcode", selected: !keep, subtitle: "Xcode › \(d)",
                                 badge: keep ? String(localized: "Latest") : nil, running: running, home: home, holders: holders)
            }
        }
        items += Paths.children(xcode.appendingPathComponent("Archives"))
            .map { ResultItem.file($0, subtitle: "Xcode › Archives", selected: false) }
        items += Paths.children(dev.appendingPathComponent("CoreSimulator/Caches"))
            .map { cacheItem($0, name: "Xcode", selected: true, subtitle: "CoreSimulator › Caches", running: running, home: home, holders: holders) }
        // Offered only for simulators that exist: `simctl delete unavailable` says nothing when there are none.
        if let unavailableSimulators {
            let found = Self.unavailableSimulators(json: unavailableSimulators, devices: dev.appendingPathComponent("CoreSimulator/Devices"))
            if found.size > 0 {
                items.append(ResultItem(id: "simctl-unavailable", title: String(localized: "Unavailable Simulators"),
                                        subtitle: String(localized: "Simulators for runtimes that are no longer installed"), size: found.size,
                                        action: .run(DeveloperTools.xcrun("simctl", "delete", "unavailable"), admin: false),
                                        selectedByDefault: false))
            }
        }
        return group("xcode", String(localized: "Xcode Junk"),
                     String(localized: "Derived data, device support files and simulator caches. Xcode recreates what it needs."),
                     "hammer", items.filter { ($0.size ?? 1) > 0 })
    }

    /// What `simctl list devices unavailable -j` printed, or nil without developer tools: `xcrun` would then open the
    /// installer dialog, and `xcode-select -p` only reports.
    static func unavailableSimulatorsJSON() -> Data? {
        guard let r = DeveloperTools.runXcrun(["simctl", "list", "devices", "unavailable", "-j"]) else { return nil }
        return r.status == 0 ? r.jsonObject : nil
    }

    /// The simulators that list says cannot run, and what their data takes in `devices`. Only a device whose identifier
    /// is a UUID counts: it names a folder.
    static func unavailableSimulators(json: Data, devices: URL) -> (count: Int, size: Int64) {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let byRuntime = root["devices"] as? [String: [[String: Any]]] else { return (0, 0) }
        let ids = byRuntime.values.joined().filter { $0["isAvailable"] as? Bool != true }
            .compactMap { $0["udid"] as? String }.filter { UUID(uuidString: $0) != nil }
        return (ids.count, FileSize.allocated(all: ids.map { devices.appendingPathComponent($0) }).reduce(0, +))
    }

    /// Of folders named like "iPhone15,2 17.4 (21E219)", those of the highest version, and any whose version is not read.
    static func latestDeviceSupport(_ names: [String]) -> Set<String> {
        let versions = names.map { name -> (String, Version?) in
            let words = name.split(separator: " ")
            let number = words.first { $0.first?.isNumber == true && $0.contains(".") }
            return (name, number.map { Version(String($0)) })
        }
        let highest = versions.compactMap(\.1).max()
        return Set(versions.filter { $0.1 == nil || !($0.1! < highest!) }.map(\.0))
    }

    /// Download and build caches kept outside ~/Library/Caches, which User Cache Files already covers. Only what a tool
    /// fetches again by itself is preselected. Not preselected: Yarn's global cache and Cargo's Git
    /// checkouts, which builds read directly; pnpm's store, which projects share files with, so removing
    /// it may free little; Maven and NuGet folders, which can hold local packages; and browser and model downloads, which
    /// have to be requested again.
    static let devCaches: [(path: String, tool: String, selected: Bool)] = [
        (".npm/_cacache", "npm", true), (".npm/_logs", "npm", true),
        (".cache/yarn", "Yarn", true), (".yarn/berry/cache", "Yarn", false),
        ("Library/pnpm/store", "pnpm", false), (".pnpm-store", "pnpm", false), (".cache/pnpm", "pnpm", false),
        (".bun/install/cache", "Bun", true), (".cache/node-gyp", "node-gyp", true), (".cache/deno", "Deno", true),
        (".cache/pip", "pip", true), (".cache/pypoetry", "Poetry", true), (".cache/uv", "uv", true),
        (".cargo/registry/cache", "Cargo", true), (".cargo/registry/index", "Cargo", true),
        (".cargo/git/db", "Cargo", false), (".cargo/git/checkouts", "Cargo", false),
        ("go/pkg/mod/cache", "Go", true), (".cache/mise", "mise", true),
        (".gradle/caches", "Gradle", true), (".gradle/wrapper/dists", "Gradle", true),
        // Only downloads: the rest of ~/.pub-cache holds globally activated tools.
        (".pub-cache/hosted", "Dart pub", true), (".pub-cache/git", "Dart pub", true),
        ("Library/Application Support/Code/Cache", "VS Code", true), ("Library/Application Support/Code/CachedData", "VS Code", true),
        ("Library/Application Support/Code/CachedExtensionVSIXs", "VS Code", true), ("Library/Application Support/Code/logs", "VS Code", true),
        (".local/share/NuGet/http-cache", "NuGet", true), (".nuget/packages", "NuGet", false), (".m2/repository", "Maven", false),
        (".cache/puppeteer", "Puppeteer", false), (".cache/ms-playwright", "Playwright", false),
        (".cache/huggingface/hub", "Hugging Face", false), (".cache/huggingface/datasets", "Hugging Face", false),
    ]

    static func devToolCaches(home: URL = Paths.home, running: [AppTerminator.App]? = RunningProcesses.current(),
                              holders: FileHolders = .current(), tools: ToolCaches = .live) -> ResultGroup {
        let found = devCaches.map { (url: home.appendingPathComponent($0.path), tool: $0.tool, selected: $0.selected) }
            .filter { Paths.exists($0.url) }
        let sizes = FileSize.allocated(all: found.map(\.url))
        let items = found.indices.map { i in
            let url = found[i].url
            // Those an editor keeps in Application Support wait for it to be closed.
            let relative = String(url.path.dropFirst(home.path.count + 1))
            let item = CacheSafety.ownerName(below: relative).map {
                cacheItem(url, name: $0, selected: found[i].selected, size: sizes[i], running: running, home: home, holders: holders)
            } ?? heldItem(.file(url, size: sizes[i], selected: found[i].selected, costsNothing: found[i].selected),
                          home: home, holders: holders)
            return item.with(title: "\(found[i].tool): \(url.lastPathComponent)")
        }
        var caches = group("dev-tools", String(localized: "Developer Tool Caches"),
                           String(localized: "Packages and build files kept by npm, pnpm, Cargo, Gradle and similar tools. They are downloaded again when a project needs them."),
                           "terminal", items)
        // Ahead of the whole folders: trimming one is the gentler choice, and has to run before its folder goes.
        caches.items.insert(contentsOf: tools.items(home: home).map { var i = $0; i.category = caches.id; return i }, at: 0)
        return caches
    }

    // MARK: Caches kept outside ~/Library/Caches

    /// What an Electron or Chromium app keeps to load faster in its own data folder, which `~/Library/Caches` does not hold.
    static let chromiumCaches = ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"]

    /// Caches of Electron apps in `~/Library/Application Support`, and of sandboxed apps in their container. One line per
    /// app, ticked only when its app is closed and no process holds a file in them. The container ones need Full Disk
    /// Access: without it, macOS asks the user to let TidyMac read another app's data.
    static func appDataCaches(home: URL = Paths.home, running: [AppTerminator.App]? = RunningProcesses.current(),
                              holders: FileHolders = .current(), fullDiskAccess: Bool = Permissions.hasFullDiskAccess) -> ResultGroup {
        var items = electronCacheItems(home: home, running: running, holders: holders)
        if fullDiskAccess { items += containerCacheItems(home: home, running: running, holders: holders) }
        return group("app-caches", String(localized: "App Data Caches"),
                     String(localized: "Caches that Electron apps and sandboxed apps keep in their own folders. Apps rebuild them; those of open apps are left for you to check."),
                     "square.stack.3d.up", items)
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// `Cache`, `Code Cache` and the like inside the data folder of each app that has Chromium's `Local State` file. What
    /// the AI and developer groups already list is theirs.
    static func electronCacheItems(home: URL, running: [AppTerminator.App]?, holders: FileHolders) -> [ResultItem] {
        let support = home.appendingPathComponent("Library/Application Support")
        let listed = Set((aiPaths.map(\.0) + devCaches.map(\.path)).map { home.appendingPathComponent($0).standardizedFileURL.path })
        return Paths.children(support).compactMap { app in
            let name = app.lastPathComponent
            let verdict = CacheSafety.verdict(name: name)
            guard verdict != .never, !isLink(app), Paths.exists(app.appendingPathComponent("Local State")) else { return nil }
            let folders = chromiumCaches.map { app.appendingPathComponent($0) }
                .filter { Paths.exists($0) && !isLink($0) && !listed.contains($0.standardizedFileURL.path) }
            return cachesItem(id: app.path, title: name, folders: folders, owner: name, selected: verdict == .clean,
                              shown: app, running: running, home: home, holders: holders)
        }
    }

    /// The contents of `Data/Library/Caches` in each container of an app that is not Apple's: the folder stays.
    static func containerCacheItems(home: URL, running: [AppTerminator.App]?, holders: FileHolders) -> [ResultItem] {
        Paths.children(home.appendingPathComponent("Library/Containers")).compactMap { container in
            let id = container.lastPathComponent
            let verdict = CacheSafety.verdict(name: id)
            // Some containers are named by a UUID, and Apple's hold what its apps rely on.
            guard verdict != .never, !id.lowercased().hasPrefix("com.apple."), UUID(uuidString: id) == nil, !isLink(container) else { return nil }
            let caches = container.appendingPathComponent("Data/Library/Caches")
            return cachesItem(id: caches.path, title: id, folders: Paths.children(caches).filter { !isLink($0) }, owner: id,
                              selected: verdict == .clean, shown: caches, running: running, home: home, holders: holders)
        }
    }

    /// One line for `folders`, which go to the Trash together. Not ticked while their app is open, or while a process holds
    /// a file in any of them, and refused again for each of them right before it goes.
    static func cachesItem(id: String, title: String, folders: [URL], owner: String, selected: Bool, shown: URL,
                           running: [AppTerminator.App]?, home: URL, holders: FileHolders) -> ResultItem? {
        guard !folders.isEmpty else { return nil }
        let size = FileSize.allocated(all: folders).reduce(0, +)
        var badge: String?
        switch CacheSafety.owner(of: owner, among: running) {
        case .running: badge = String(localized: "In Use")
        case .unknown: badge = String(localized: "Not Checked")
        case .stopped:
            let states = folders.map { holders.holder(of: $0, home: home) }
            if states.contains(where: { if case .running = $0 { true } else { false } }) {
                badge = String(localized: "In Use")
            } else if states.contains(.unknown) {
                badge = String(localized: "Not Checked")
            }
        }
        let ticked = selected && badge == nil
        return ResultItem(id: "app-caches:\(id)", title: title, subtitle: Paths.abbreviate(shown), size: size, url: shown,
                          action: .trashFiles(folders), selectedByDefault: ticked, badge: badge, costsNothing: ticked)
    }

    @Sendable static func simulatorRuntimes() -> ResultGroup {
        // Without developer tools, `xcrun` opens the installer dialog; `xcode-select -p` only reports.
        var items: [ResultItem] = []
        if let r = DeveloperTools.runXcrun(["simctl", "runtime", "list", "-j"]), r.status == 0 {
            items = simulatorRuntimeItems(json: r.jsonObject, downloadBuilds: runtimeDownloadBuilds())
        }
        return group("sim-runtimes", String(localized: "Simulator Runtimes"),
                     String(localized: "iOS, watchOS, tvOS and visionOS simulator images installed for Xcode. A removed runtime has to be downloaded again from Xcode before its simulators can run."),
                     "iphone.gen3", items)
    }

    static let mobileAssets = URL(fileURLWithPath: "/System/Library/AssetsV2")

    /// The builds macOS keeps a runtime download of in `root`, lowercased; nil when a folder cannot be read, which is
    /// not the same as none. Nothing is removed there: the downloads are Apple's.
    static func runtimeDownloadBuilds(root: URL = mobileAssets) -> Set<String>? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        guard let platforms = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var builds: Set<String> = []
        for folder in platforms where folder.lastPathComponent.hasPrefix("com_apple_MobileAsset_") && folder.lastPathComponent.hasSuffix("SimulatorRuntime") {
            guard let assets = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return nil }
            for asset in assets where asset.pathExtension == "asset" {
                guard let data = try? Data(contentsOf: asset.appendingPathComponent("Info.plist")),
                      let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                      let build = (plist["MobileAssetProperties"] as? [String: Any])?["Build"] as? String, !build.isEmpty
                else { return nil }
                builds.insert(build.trimmingCharacters(in: .whitespaces).lowercased())
            }
        }
        return builds
    }

    /// Entries of `xcrun simctl runtime list -j` that are ready and that simctl says can be deleted. Never preselected.
    /// An older-format runtime (not "Patchable") is mounted from inside the download macOS keeps of its build: deleting
    /// it frees next to nothing and it comes back at the next restart. It is left out while that download is there, and
    /// whenever `downloadBuilds` is nil, since "could not read" is not "no download".
    static func simulatorRuntimeItems(json: Data, downloadBuilds: Set<String>? = [], now: Date = Date()) -> [ResultItem] {
        guard let all = (try? JSONSerialization.jsonObject(with: json)) as? [String: [String: Any]] else { return [] }
        let platforms = ["iphone": "iOS", "watch": "watchOS", "appletv": "tvOS", "xr": "visionOS"]
        // Two images under one runtime identifier: which one simulators use cannot be told.
        let images = Dictionary(grouping: all.values.compactMap { $0["runtimeIdentifier"] as? String }) { $0 }
        return all.compactMap { id, r -> ResultItem? in
            guard UUID(uuidString: id) != nil, r["deletable"] as? Bool == true, r["state"] as? String == "Ready",
                  images[r["runtimeIdentifier"] as? String ?? ""]?.count ?? 1 == 1 else { return nil }
            if !(r["kind"] as? String ?? "").hasPrefix("Patchable") {
                let build = (r["build"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                guard let downloadBuilds, !downloadBuilds.contains(build) else { return nil }
            }
            let platform = r["platformIdentifier"] as? String ?? ""
            let name = platforms.first { platform.contains($0.key + "simulator") }?.value ?? String(localized: "Simulator")
            let used = (r["lastUsedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            let usage = used.map { String(localized: "used \(RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: now))") } ?? String(localized: "never used")
            return ResultItem(id: "sim-runtime:\(id)", title: "\(name) \(r["version"] as? String ?? "")",
                              subtitle: String(localized: "Build \(r["build"] as? String ?? "?") · \(usage)"),
                              size: (r["sizeBytes"] as? NSNumber)?.int64Value,
                              action: .run(DeveloperTools.xcrun("simctl", "runtime", "delete", id), admin: false),
                              selectedByDefault: false, badge: used == nil ? String(localized: "Never Used") : nil)
        }
    }

    /// Running containers, tagged images and volumes are left alone, and a stopped Docker offers nothing. The size stays
    /// out of the totals: `docker system df` also counts unused tagged images, which `prune -f` keeps.
    @Sendable static func docker() -> ResultGroup {
        // A context can point to another machine, whose data is not this Mac's to clean.
        let endpoint = ProcessInfo.processInfo.environment["DOCKER_HOST"]
            ?? Shell.run("/usr/bin/env", ["docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"]).output
        var reclaimable: Int64 = 0
        if isLocalDocker(endpoint) {
            let r = Shell.run("/usr/bin/env", ["docker", "system", "df", "--format", "{{json .}}"])
            if r.status == 0 { reclaimable = dockerReclaimable(r.output) }
        }
        let items = reclaimable == 0 ? [] : [
            ResultItem(id: "docker-prune", title: String(localized: "Unused Docker Data"),
                       subtitle: String(localized: "Stopped containers, dangling images, unused networks and build cache. Up to \(FileSize.format(reclaimable))."),
                       action: .run(.tool("docker", "system", "prune", "-f"), admin: false), selectedByDefault: false),
        ]
        return group("docker", String(localized: "Docker"), String(localized: "What `docker system prune` removes. Running containers, tagged images and volumes stay."), "shippingbox.circle", items)
    }

    /// What `brew cleanup` would remove: old versions of what is installed and old downloads. Only a preview is read
    /// here; Homebrew does the removing, and for good.
    @Sendable static func homebrewCleanup() -> ResultGroup {
        var output: String?
        if Shell.path(of: "brew") != nil {
            let r = Shell.run("/usr/bin/env", homebrewEnvironment + ["brew", "cleanup", "-n"], timeout: 110)
            if r.status == 0 { output = r.output }
        }
        return homebrewGroup(preview: output)
    }

    /// Homebrew's own housekeeping settings: no update, no analytics, no hints.
    static let homebrewEnvironment = ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1", "HOMEBREW_NO_ENV_HINTS=1"]

    /// The paths in the "Would remove: <path> (12 files, 3.4MB)" lines of `brew cleanup -n`.
    static func homebrewPaths(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("Would remove: ") else { return nil }
            var path = line.dropFirst("Would remove: ".count)
            if path.hasSuffix(")"), let open = path.range(of: " (", options: .backwards) { path = path[..<open.lowerBound] }
            return path.hasPrefix("/") ? String(path) : nil
        }
    }

    /// One line for the whole preview, sized on disk: the figures in Homebrew's lines are rounded. Never preselected.
    static func homebrewGroup(preview: String?) -> ResultGroup {
        let paths = homebrewPaths(preview ?? "").map { URL(fileURLWithPath: $0) }.filter { Paths.exists($0) }
        let size = FileSize.allocated(all: paths).reduce(0, +)
        let items = size == 0 ? [] : [
            ResultItem(id: "homebrew-cleanup", title: String(localized: "Homebrew: old versions and downloads"),
                       subtitle: String(localized: "What `brew cleanup` removes: old versions of installed packages and old downloads."),
                       size: size, action: .run(Command("/usr/bin/env", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1",
                                                         "HOMEBREW_NO_ENV_HINTS=1", "brew", "cleanup"), admin: false),
                       selectedByDefault: false, badge: String(localized: "Deleted for Good")),
        ]
        return group("homebrew", String(localized: "Homebrew"),
                     String(localized: "Old versions and downloads Homebrew no longer needs, as `brew cleanup` would remove them."), "mug", items)
    }

    static func isLocalDocker(_ endpoint: String) -> Bool {
        endpoint.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("unix://")
    }

    /// Adds up the "Reclaimable" column of `docker system df --format '{{json .}}'`, without volumes, which a prune keeps.
    static func dockerReclaimable(_ output: String) -> Int64 {
        output.split(separator: "\n").reduce(0) { total, line in
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  row["Type"] as? String != "Local Volumes", let text = row["Reclaimable"] as? String else { return total }
            return total + decimalBytes(text)
        }
    }

    /// "1.2GB (50%)" → 1_200_000_000. Docker prints decimal units.
    static func decimalBytes(_ text: String) -> Int64 {
        let token = text.split(separator: " ").first.map(String.init) ?? ""
        let number = token.prefix { $0.isNumber || $0 == "." }
        let units: [String: Double] = ["B": 1, "kB": 1e3, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15]
        guard let value = Double(number), let unit = units[String(token.dropFirst(number.count))] else { return 0 }
        return Int64(value * unit)
    }

    @Sendable static func iosBackups() -> ResultGroup { iosBackups(library: Paths.library) }

    static func iosBackups(library: URL) -> ResultGroup {
        let backups = Paths.children(library.appendingPathComponent("Application Support/MobileSync/Backup"))
        // Newest backup per device is flagged "Latest" and never preselected. Two devices can have the same name.
        var byDevice: [String: (URL, Date)] = [:]
        var info: [URL: (String, Date)] = [:]
        for b in backups {
            let plist = NSDictionary(contentsOf: b.appendingPathComponent("Info.plist"))
            let name = plist?["Device Name"] as? String ?? b.lastPathComponent
            let date = plist?["Last Backup Date"] as? Date ?? .distantPast
            info[b] = (name, date)
            let device = plist?["Unique Identifier"] as? String ?? plist?["Target Identifier"] as? String ?? b.lastPathComponent
            if (byDevice[device]?.1 ?? .distantPast) <= date { byDevice[device] = (b, date) }
        }
        let latest = Set(byDevice.values.map(\.0))
        let items = backups.map { b -> ResultItem in
            let (name, date) = info[b] ?? (b.lastPathComponent, .distantPast)
            return ResultItem(title: name, subtitle: date == .distantPast ? nil : DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short),
                              size: FileSize.allocated(b), url: b, action: .trash(b),
                              selectedByDefault: false, badge: latest.contains(b) ? String(localized: "Latest") : nil)
        }
        return group("ios-backups", String(localized: "iOS Device Backups"), String(localized: "Local backups of your iPhone and iPad."), "iphone", items)
    }

    /// Restore images (`.ipsw`) the Mac downloaded to update or restore an iPhone, iPad or Apple TV, from the Finder or
    /// Apple Configurator. The device does not need them afterwards, and the Mac downloads one again if it is needed.
    /// Only the images: another file in those folders is none of ours, and a partial download is not one yet. Apple
    /// Configurator keeps its images in a group container, which asks for permission unless Full Disk Access is on.
    static func iosUpdates(home: URL = Paths.home, holders: FileHolders = .current(),
                           fullDiskAccess: Bool = Permissions.hasFullDiskAccess) -> ResultGroup {
        var images: [(url: URL, source: String)] = SystemData.updateFolders(home: home).flatMap { folder in
            Paths.children(folder).filter(isFirmwareImage).map { ($0, folder.lastPathComponent) }
        }
        if fullDiskAccess {
            for container in Paths.children(home.appendingPathComponent("Library/Group Containers"))
            where container.lastPathComponent.hasSuffix(".group.com.apple.configurator") {
                guard let e = FileManager.default.enumerator(at: container, includingPropertiesForKeys: nil,
                                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                images += e.compactMap { $0 as? URL }.filter(isFirmwareImage).map { ($0, "Apple Configurator") }
            }
        }
        let items = images.map { heldItem(.file($0.url, subtitle: $0.source), home: home, holders: holders) }
        return group("ios-updates", String(localized: "iOS Software Updates"),
                     String(localized: "Restore images your Mac downloaded for an iPhone, iPad or Apple TV. They are downloaded again if needed."),
                     "arrow.down.app", items)
    }

    /// A regular `.ipsw` file with one name: never a link, and never a file that shares its bytes with another.
    static func isFirmwareImage(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "ipsw" && ClutterEngine.regularFile(url)?.links == 1
    }

    /// Downloads a browser left unfinished: Safari's `.download` package, Chrome's `.crdownload` and the `.part` of
    /// Firefox and others. They do not open, and the browser starts again if it cannot resume.
    static let incompleteExtensions: Set<String> = ["download", "crdownload", "part"]

    /// How long an unfinished download has to lie untouched to be ticked: a paused one is still wanted.
    static let incompleteAge: TimeInterval = 7 * 86_400

    @Sendable static func incompleteDownloads() -> ResultGroup { incompleteDownloads(home: Paths.home, holders: .current(), now: Date()) }

    /// Directly in Downloads. One a process has open is a download under way, and one written to since the scan is
    /// refused when it is removed. Neither is ticked; a download that has not moved for a week is.
    static func incompleteDownloads(home: URL, holders: FileHolders, now: Date) -> ResultGroup {
        let items = Paths.children(home.appendingPathComponent("Downloads")).compactMap { url -> ResultItem? in
            guard incompleteExtensions.contains(url.pathExtension.lowercased()),
                  (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType != .typeSymbolicLink,
                  let written = lastWritten(url) else { return nil }
            let idle = now.timeIntervalSince(written) > incompleteAge
            let when = RelativeDateTimeFormatter().localizedString(for: written, relativeTo: now)
            return heldItem(.file(url, subtitle: String(localized: "Last written \(when)"), selected: idle), home: home, holders: holders)
        }
        return group("incomplete-downloads", String(localized: "Incomplete Downloads"),
                     String(localized: "Downloads a browser did not finish. Those untouched for a week are selected; one still being downloaded is left alone."),
                     "arrow.down.circle.dotted", items)
    }

    /// The latest change to a file, or to a package or its files. nil when it cannot be read.
    static func lastWritten(_ url: URL) -> Date? {
        func modified(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        guard let own = modified(url) else { return nil }
        return ([own] + Paths.children(url, hidden: true).compactMap(modified)).max()
    }

    @Sendable static func brokenPreferences() -> ResultGroup {
        let items = Paths.children(Paths.library.appendingPathComponent("Preferences")).filter { url in
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard url.pathExtension == "plist", v?.isRegularFile == true, (v?.fileSize ?? 0) < 20_000_000,
                  let data = try? Data(contentsOf: url) else { return false }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil
        }.map { ResultItem.file($0, costsNothing: true) }
        return group("broken-prefs", String(localized: "Broken Preferences"),
                     String(localized: "Preference files that can no longer be read and may make apps misbehave."), "wrench.adjustable", items)
    }

    @Sendable static func brokenLoginItems() -> ResultGroup { brokenLoginItems(LaunchItems.all()) }

    /// Never preselected: a program can be missing for a while, during an update for one.
    static func brokenLoginItems(_ launchItems: [LaunchItem], home: URL = Paths.home) -> ResultGroup {
        let items = launchItems.filter { !$0.isSystemWide }.compactMap { item in
            item.missingProgram(home: home).map {
                ResultItem.file(item.plist, subtitle: String(localized: "Missing: \($0)"), selected: false,
                                action: .removeLaunchItem(item.plist, admin: false))
            }
        }
        return group("broken-login", String(localized: "Broken Login Items"),
                     String(localized: "Launch agents pointing to apps that are no longer installed."), "bolt.slash", items)
    }

    @Sendable static func deletedUsers() -> ResultGroup {
        let items = Paths.children(URL(fileURLWithPath: "/Users/Deleted Users"))
            .filter { !RemovalGuard.isProtectedByMacOS($0) }
            .map { ResultItem.file($0, selected: false, action: .adminDelete($0)) }
        return group("deleted-users", String(localized: "Deleted Users"), String(localized: "Data left over from user accounts that were removed."), "person.crop.circle.badge.xmark", items)
    }

    // MARK: AI Clutter

    /// Caches, logs and temp folders - never config, history or project memory. `.gemini/tmp` is listed but never ticked: it
    /// keeps the conversations of each project.
    static let aiPaths: [(String, String)] = [
        ("Library/Caches/com.anthropic.claudefordesktop", "Claude"),
        ("Library/Caches/com.anthropic.claudefordesktop.ShipIt", "Claude"),
        ("Library/Logs/Claude", "Claude"),
        ("Library/Application Support/Claude/Cache", "Claude"),
        ("Library/Application Support/Claude/Code Cache", "Claude"),
        ("Library/Application Support/Claude/GPUCache", "Claude"),
        ("Library/Caches/com.openai.chat", "ChatGPT"),
        ("Library/Caches/com.openai.codex", "Codex"),
        (".codex/log", "Codex"),
        (".gemini/tmp", "Gemini"),
        ("Library/Application Support/Cursor/Cache", "Cursor"),
        ("Library/Application Support/Cursor/CachedData", "Cursor"),
        ("Library/Application Support/Cursor/logs", "Cursor"),
        ("Library/Caches/com.todesktop.230313mzl4w4u92.ShipIt", "Cursor"),
        (".cache/huggingface/xet", "Hugging Face"),
    ]

    @Sendable static func aiClutter() -> ResultGroup { aiClutter(home: Paths.home, running: RunningProcesses.current()) }

    static func aiClutter(home: URL, running: [AppTerminator.App]?, holders: FileHolders = .current()) -> ResultGroup {
        let items = aiPaths.map { (path: $0.0, url: home.appendingPathComponent($0.0), tool: $0.1) }.filter { Paths.exists($0.url) }
            .map { entry -> ResultItem in
                let subtitle = "\(entry.tool) · \(Paths.abbreviate(entry.url.deletingLastPathComponent()))"
                // Caches wait for their app to be closed.
                guard let owner = CacheSafety.ownerName(below: entry.path) else {
                    // Model tools keep Hugging Face's folder out of bulk removals: it is for the user to decide. Gemini's
                    // temporary folder holds each project's saved conversations: they are not rebuilt.
                    let rebuilt = !entry.path.hasPrefix(".cache/huggingface/") && !entry.path.hasPrefix(".gemini/")
                    let item = ResultItem.file(entry.url, subtitle: subtitle, selected: rebuilt, costsNothing: rebuilt)
                    return heldItem(item, home: home, holders: holders)
                }
                return cacheItem(entry.url, name: owner, selected: true, subtitle: subtitle, running: running, home: home, holders: holders)
            }
            .filter { ($0.size ?? 0) > 0 }
        return group("ai-junk", String(localized: "AI Junk Files"),
                     String(localized: "Caches, logs and temporary files created by AI tools such as Claude, Codex, Gemini and Cursor."),
                     "sparkles", items)
    }

    @Sendable static func localModels() -> ResultGroup {
        let root = OllamaModels.root(home: Paths.home)
        let models = OllamaModels.list(root: root)
        return localModels(home: Paths.home, root: root, models: models, serverRunning: models.isEmpty || OllamaModels.serverIsRunning())
    }

    static func localModels(home: URL, serverRunning: Bool = true) -> ResultGroup {
        let root = home.appendingPathComponent(".ollama/models")
        return localModels(home: home, root: root, models: OllamaModels.list(root: root), serverRunning: serverRunning)
    }

    private static func localModels(home: URL, root: URL, models: [OllamaModels.Model], serverRunning: Bool) -> ResultGroup {
        var items = models.map { model in
            var subtitle = model.shared > 0
                ? String(localized: "Ollama · \(FileSize.format(model.shared)) shared with other models, freed only if all of them go")
                : "Ollama"
            // No size rather than none of its own: a second tag of a model frees nothing and must still be offered.
            var item = ResultItem(id: "ollama:\(model.name)", title: model.name, subtitle: subtitle,
                                  size: model.own > 0 ? model.own : nil, url: model.manifest,
                                  action: .run(.tool("ollama", "rm", model.name), admin: false), selectedByDefault: false)
            item.shares = model.sharedBlobs.map {
                ResultItem.Share(key: $0.blob, bytes: $0.bytes, users: Set($0.users.map { "ollama:" + $0 }))
            }
            // `ollama rm` only talks to a running server: say so rather than offer what would fail.
            if !serverRunning {
                subtitle = String(localized: "Ollama · open Ollama and scan again to remove this model")
                item = ResultItem(id: item.id, title: item.title, subtitle: subtitle, size: item.size, url: item.url,
                                  action: .open(model.manifest), selectedByDefault: false)
                item.isInformation = true
            }
            return item
        }
        // LM Studio: <root>/<publisher>/<model>
        for root in [".lmstudio/models", ".cache/lm-studio/models"].map({ home.appendingPathComponent($0) }) {
            for pub in Paths.children(root) {
                for model in Paths.children(pub) {
                    items.append(.file(model, subtitle: "LM Studio · \(pub.lastPathComponent)", selected: false))
                }
            }
        }
        return group("local-models", String(localized: "Local Models"),
                     String(localized: "Models downloaded with Ollama and LM Studio. Removing one means downloading it again before use."),
                     "cpu", items)
    }

    // MARK: Mail & Trash

    @Sendable static func mailAttachments() -> ResultGroup {
        mailAttachments(library: Paths.library, running: RunningProcesses.current(), now: Date())
    }

    /// Mail writes one folder per opened attachment and puts the copy inside. Only a copy nobody wrote to since, a month
    /// old, is preselected, and only with Mail closed: one edited and saved there may be the only copy.
    static func mailAttachments(library: URL, running: [AppTerminator.App]?, now: Date) -> ResultGroup {
        let dl = library.appendingPathComponent("Containers/com.apple.mail/Data/Library/Mail Downloads")
        let mailIsClosed = running.map { apps in
            // macOS runs extensions shipped inside Mail.app on its own, such as the one that frees its caches: they
            // count for Mail.app too, but Mail is not open.
            let extensions = Set(apps.filter { $0.bundleURL?.pathExtension == "appex" }.map(\.pid))
            return !apps.contains { $0.bundleID == "com.apple.mail" && !extensions.contains($0.pid) }
        } ?? false
        let items = Paths.children(dl).map { url -> ResultItem in
            let copy = mailCopy(url)
            let old = copy.created.map { now.timeIntervalSince($0) > mailCopyAge } ?? false
            let item = ResultItem.file(url, selected: mailIsClosed && old && copy.state == .untouched,
                                       badge: copy.state == .modified ? String(localized: "Modified") : nil)
            // The folder has a meaningless name; the file in it is what the user recognizes.
            return copy.file.map { item.with(title: $0) } ?? item
        }
        return group("mail", String(localized: "Mail Attachments"),
                     String(localized: "Copies of attachments you opened in Mail. Copies left untouched for 30 days are selected when Mail is closed; edited ones are yours to check."),
                     "paperclip", items)
    }

    static let mailCopyAge: TimeInterval = 30 * 86_400

    enum MailCopyState { case untouched, modified, unknown }

    /// What one entry of Mail Downloads holds. A file saved over keeps a modification date later than its creation; one
    /// saved beside it (an export, a Save As, an Office lock file) is a second entry or moves the folder's own date.
    static func mailCopy(_ folder: URL) -> (state: MailCopyState, file: String?, created: Date?) {
        let fm = FileManager.default
        // `attributesOfItem` does not follow links.
        guard let outer = try? fm.attributesOfItem(atPath: folder.path), outer[.type] as? FileAttributeType == .typeDirectory,
              let names = try? fm.contentsOfDirectory(atPath: folder.path), !names.isEmpty,
              let folderCreated = outer[.creationDate] as? Date, let folderModified = outer[.modificationDate] as? Date
        else { return (.unknown, nil, nil) }
        guard names.count == 1, let name = names.first, !name.hasPrefix("."),
              let inner = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
        else { return (.modified, nil, folderCreated) }
        guard inner[.type] as? FileAttributeType == .typeRegular, (inner[.referenceCount] as? Int) == 1,
              (inner[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let created = inner[.creationDate] as? Date, let modified = inner[.modificationDate] as? Date
        else { return (.unknown, name, folderCreated) }
        // Writing the copy takes a moment, hence two seconds of slack.
        let slack: TimeInterval = 2
        let untouched = modified.timeIntervalSince(created) <= slack && created.timeIntervalSince(folderCreated) <= slack
            && folderModified.timeIntervalSince(folderCreated) <= slack
        return (untouched ? .untouched : .modified, name, folderCreated)
    }

    @Sendable static func trashBins() -> ResultGroup {
        var items = Paths.children(Paths.home(".Trash"), hidden: true)
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { ResultItem.file($0, subtitle: String(localized: "Trash"), action: .delete($0)) }
        for vol in Paths.children(URL(fileURLWithPath: "/Volumes")) {
            let t = vol.appendingPathComponent(".Trashes/\(getuid())")
            items += Paths.children(t, hidden: true).filter { $0.lastPathComponent != ".DS_Store" }
                .map { ResultItem.file($0, subtitle: String(localized: "Trash on \(vol.lastPathComponent)"), action: .delete($0)) }
        }
        return group("trash", String(localized: "Trash Bins"), String(localized: "Items you already deleted. They are removed for good."), "trash", items)
    }

    static func group(_ id: String, _ title: String, _ desc: String, _ symbol: String, _ items: [ResultItem]) -> ResultGroup {
        ResultGroup(id: id, title: title, description: desc, symbol: symbol,
                    items: items.filter { ($0.size ?? 1) > 0 }.sorted { ($0.size ?? 0) > ($1.size ?? 0) })
    }
}
