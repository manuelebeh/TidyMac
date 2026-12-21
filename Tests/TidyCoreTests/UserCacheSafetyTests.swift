import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: ~/Library/Caches

    private func app(_ name: String, _ id: String?) -> AppTerminator.App {
        AppTerminator.App(pid: 1, name: name, bundleID: id, bundleURL: nil)
    }

    private func userCacheItems(_ names: [String], running: [AppTerminator.App]?) throws -> [String: ResultItem] {
        for name in names { _ = try write("Library/Caches/\(name)/blob", 5_000) }
        let g = CleanupEngine.userCache(library: tmp.appendingPathComponent("Library"), running: running)
        return Dictionary(uniqueKeysWithValues: g.items.map { ($0.title, $0) })
    }

    func testDangerousCachesAreNeverOffered() throws {
        let never = ["com.apple.bird", "CloudKit", "Coursier", "pdm", "com.apple.accountsd", "com.apple.appleaccountd",
                     "com.apple.amsaccountsd", "com.apple.akd", "com.apple.identityservicesd", "com.apple.itunescloudd",
                     "com.apple.iCloudNotificationAgent", "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
                     "PassKit", "com.apple.passd", "Homebrew", "com.apple.Spotlight", "com.apple.FontRegistry", "com.apple.finder", "com.crowdstrike.falcon"]
        let items = try userCacheItems(never + ["com.acme.app"], running: [])
        XCTAssertEqual(Array(items.keys), ["com.acme.app"])
    }

    func testToolAndBrowserCachesAreNeverPreselected() throws {
        let review = ["Google", "BraveSoftware", "Microsoft Edge", "Vivaldi", "Arc", "Dia", "com.ardia.browser",
                      "company.thebrowser.dia", "ms-playwright", "ms-playwright-go", "Cypress", "camoufox", "llama.cpp", "Buzz",
                      "JetBrains", "pypoetry", "pnpm", "mbx", "Adobe", "com.adobe.Photoshop", "Media Cache Files", "kitty",
                      "com.apple.Safari"]
        let items = try userCacheItems(review + ["com.acme.app"], running: [])
        XCTAssertEqual(items.count, review.count + 1)
        XCTAssertEqual(items.values.filter(\.selectedByDefault).map(\.title), ["com.acme.app"])
    }

    func testFragmentsCatchUnknownNames() {
        for name in ["com.example.KeychainHelper", "com.foo.1Password7", "org.example.inputmethod.pinyin"] {
            XCTAssertEqual(CacheSafety.verdict(name: name), .never, name)
        }
        XCTAssertEqual(CacheSafety.verdict(name: "com.example.Author"), .clean)
    }

    func testCacheOfARunningAppIsNotPreselected() throws {
        let running = [app("Acme", "com.acme.app"), app("typeshelf", nil)]
        let items = try userCacheItems(["com.acme.app", "com.acme.app.ShipIt", "typeshelf", "com.other.app"], running: running)
        for name in ["com.acme.app", "com.acme.app.ShipIt", "typeshelf"] {
            XCTAssertEqual(items[name]?.selectedByDefault, false, name)
            XCTAssertEqual(items[name]?.badge, "In Use", name)
        }
        XCTAssertEqual(items["com.other.app"]?.selectedByDefault, true)
    }

    func testUnknownProcessListPreselectsNothing() throws {
        let items = try userCacheItems(["com.acme.app", "com.other.app"], running: nil)
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.values.allSatisfy { !$0.selectedByDefault && $0.badge == "Not Checked" })
    }

    func testAliasesMatchTheirApps() {
        for (folder, id) in [("Google", "com.google.Chrome"), ("Google", "com.google.Chrome.helper"),
                             ("BraveSoftware", "com.brave.Browser"), ("Arc", "company.thebrowser.Browser"),
                             ("Microsoft Edge", "com.microsoft.edgemac"), ("JetBrains", "com.jetbrains.intellij"),
                             ("Mozilla", "org.mozilla.firefox")] {
            XCTAssertEqual(CacheSafety.owner(of: folder, among: [app("X", id)]), .running("X"), folder)
        }
        XCTAssertEqual(CacheSafety.owner(of: "Google", among: [app("Drive", "com.google.drivefs")]), .stopped)
    }

    func testHelpersCountForTheAppAroundThem() {
        let helper = URL(fileURLWithPath: "/Applications/Acme.app/Contents/Frameworks/Acme Helper.app/Contents/MacOS/Acme Helper")
        XCTAssertEqual(RunningProcesses.bundles(containing: helper).map(\.lastPathComponent), ["Acme Helper.app", "Acme.app"])
        XCTAssertNotNil(RunningProcesses.current())
    }

    func testExecutorRefusesACacheThatMustStay() async throws {
        let open = try write("Library/Caches/com.acme.app/blob", 10)
        let account = try write("Library/Caches/com.apple.akd/blob", 10)
        let items = [open.deletingLastPathComponent(), account.deletingLastPathComponent()].map { ResultItem.file($0) }
        let report = await Executor.run(items, home: tmp, processes: { [self.app("Acme", "com.acme.app")] })
        XCTAssertTrue(report.succeeded.isEmpty)
        XCTAssertEqual(report.failed.map(\.1), ["Acme is open", "Kept: macOS or an app relies on it"])
        XCTAssertTrue(Paths.exists(open) && Paths.exists(account))

        let unknown = await Executor.run([items[0]], home: tmp, processes: { nil })
        XCTAssertEqual(unknown.failed.map(\.1), ["Could not check whether its app is open"])
        XCTAssertTrue(Paths.exists(open))
    }

    func testTheCheckBeforeRemovalFollowsLinksAndSparesTheUsersPicks() throws {
        let inside = try write("Library/Caches/com.acme.app/deep/blob", 10)
        let elsewhere = try write("Documents/blob", 10)
        let link = tmp.appendingPathComponent("shortcut")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: inside.deletingLastPathComponent())
        let running = [app("Acme", "com.acme.app")]
        func refusal(_ url: URL, _ category: String? = "user-cache", running: [AppTerminator.App]) -> String? {
            CacheSafety.refusal(for: url, category: category, home: tmp, running: { running })
        }
        XCTAssertNotNil(refusal(inside, running: running))
        XCTAssertNotNil(refusal(link.appendingPathComponent("blob"), running: running))
        XCTAssertNil(refusal(elsewhere, running: running))
        XCTAssertNil(refusal(inside, running: []))

        let vault = tmp.appendingPathComponent("Library/Caches/com.1password.1password")
        XCTAssertNotNil(refusal(vault, running: []))
        XCTAssertNil(refusal(vault, "leftovers", running: []))
        XCTAssertNotNil(refusal(vault, "leftovers", running: [app("1Password", "com.1password.1password")]))
    }

    func testAIToolCachesInApplicationSupportWaitForTheirApp() async throws {
        let cache = try write("Library/Application Support/Claude/Cache/blob", 5_000)
        _ = try write("Library/Application Support/Cursor/logs/blob", 5_000)
        let running = [app("Claude", "com.anthropic.claudefordesktop")]
        let items = CleanupEngine.aiClutter(home: tmp, running: running).items
        XCTAssertEqual(items.first { $0.title == "Cache" }?.selectedByDefault, false)
        XCTAssertEqual(items.first { $0.title == "Cache" }?.badge, "In Use")
        XCTAssertEqual(items.first { $0.title == "logs" }?.selectedByDefault, true)

        let report = await Executor.run([.file(cache.deletingLastPathComponent())], home: tmp, processes: { running })
        XCTAssertEqual(report.failed.map(\.1), ["Claude is open"])
        XCTAssertTrue(Paths.exists(cache))
        XCTAssertNil(CacheSafety.folderName(of: tmp.appendingPathComponent("Library/Application Support/Claude/config.json"), home: tmp))
    }

    func testGeminiConversationsAreListedButNotPreselected() throws {
        _ = try write(".gemini/tmp/abc123/chats/session.json", 5_000)
        let item = try XCTUnwrap(CleanupEngine.aiClutter(home: tmp, running: []).items.first { $0.title == "tmp" })
        XCTAssertFalse(item.selectedByDefault)
        XCTAssertNotEqual(item.level, .safe)
    }

    func testDeveloperCachesThatBuildsReadAreNotPreselected() throws {
        for p in [".yarn/berry/cache/a", ".cargo/git/db/a", ".cargo/git/checkouts/a", ".npm/_cacache/a",
                  "Library/Application Support/Code/Cache/a"] { _ = try write(p, 5_000) }
        let closed = CleanupEngine.devToolCaches(home: tmp, running: []).items
        XCTAssertEqual(Set(closed.filter(\.selectedByDefault).map(\.title)), ["npm: _cacache", "VS Code: Cache"])
        let code = app("Visual Studio Code", "com.microsoft.VSCode")
        let open = CleanupEngine.devToolCaches(home: tmp, running: [code]).items
        XCTAssertEqual(open.first { $0.title == "VS Code: Cache" }?.badge, "In Use")
        XCTAssertEqual(Set(open.filter(\.selectedByDefault).map(\.title)), ["npm: _cacache"])
        let cache = tmp.appendingPathComponent("Library/Application Support/Code/Cache")
        XCTAssertEqual(CacheSafety.refusal(for: cache, category: "dev-tools", home: tmp, running: { [code] }), "Visual Studio Code is open")
    }

    func testXcodeKeepsTheLatestDeviceSupportAndWaitsForXcode() throws {
        for p in ["iPhone15,2 17.4 (21E219)", "iPhone15,2 17.10 (21H1)", "16.0 (20A1)"] {
            _ = try write("Library/Developer/Xcode/iOS DeviceSupport/\(p)/a", 5_000)
        }
        let derived = try write("Library/Developer/Xcode/DerivedData/App-abc/a", 5_000)
        let library = tmp.appendingPathComponent("Library")
        let items = CleanupEngine.xcodeJunk(library: library, running: []).items.filter { $0.url != nil }
        XCTAssertEqual(Set(items.filter { !$0.selectedByDefault }.map(\.title)), ["iPhone15,2 17.10 (21H1)"])
        let xcode = [app("Xcode", "com.apple.dt.Xcode")]
        let open = CleanupEngine.xcodeJunk(library: library, running: xcode).items.filter { $0.url != nil }
        XCTAssertTrue(open.allSatisfy { !$0.selectedByDefault && $0.badge == "In Use" })
        XCTAssertNotNil(CacheSafety.refusal(for: derived, category: "xcode", home: tmp, running: { xcode }))
        XCTAssertNil(CacheSafety.refusal(for: library.appendingPathComponent("Developer/Xcode/Archives/a"), category: "xcode", home: tmp, running: { xcode }))
    }

    func testOnlyReadySimulatorRuntimesAloneUnderTheirIdentifierAreOffered() {
        let json = #"""
        {"857A3F94-58AF-4EBD-AA4C-418526F656D5": {"deletable": true, "state": "Ready", "runtimeIdentifier": "a", "version": "1"},
         "C99E494F-4EE0-4AF3-B0B2-63BAB8AB47B3": {"deletable": true, "state": "Ready", "runtimeIdentifier": "b", "version": "2"},
         "11111111-2222-3333-4444-555555555555": {"deletable": true, "state": "Ready", "runtimeIdentifier": "b", "version": "2"},
         "22222222-2222-3333-4444-555555555555": {"deletable": true, "state": "Verifying", "runtimeIdentifier": "c", "version": "3"}}
        """#
        XCTAssertEqual(CleanupEngine.simulatorRuntimeItems(json: Data(json.utf8)).map(\.id), ["sim-runtime:857A3F94-58AF-4EBD-AA4C-418526F656D5"])
    }

    func testBuildFoldersInUseAreNotPreselected() throws {
        for name in ["idle", "worked", "served", "committed", "unread"] {
            _ = try write("\(name)/package.json", 10)
            _ = try write("\(name)/node_modules/a.bin", 20_000)
        }
        for name in ["committed", "unread"] { _ = try write("\(name)/.git/HEAD", 1) }
        // The home folder is never a project, whatever stray file it holds.
        _ = try write("package.json", 10)
        _ = try write("node_modules/a.bin", 20_000)
        let usage = ClutterEngine.ArtifactUsage(
            workingFolders: [tmp.appendingPathComponent("worked/src").path],
            servicePaths: [tmp.appendingPathComponent("served/node_modules/bin/run").path],
            tracked: { $0.path.contains("committed") ? true : nil })
        func badges(_ usage: ClutterEngine.ArtifactUsage) -> [String: String] {
            let items = ClutterEngine.projectArtifacts(root: tmp, home: tmp, minSize: 1, staleDays: 0,
                                                       now: Date(timeIntervalSinceNow: 60), usage: usage).items
            XCTAssertEqual(items.filter(\.selectedByDefault).count, items.filter { $0.badge == "Stale" }.count)
            return Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0.badge ?? "") })
        }
        XCTAssertEqual(badges(usage), ["idle: node_modules": "Stale", "worked: node_modules": "In Use",
                                       "served: node_modules": "Used by a Service", "committed: node_modules": "Tracked by Git",
                                       "unread: node_modules": "Not Checked"])
        var blind = usage
        blind.workingFolders = nil
        XCTAssertEqual(badges(blind)["idle: node_modules"], "Not Checked")
    }

    func testBuildFoldersAreCheckedAgainBeforeRemoval() async throws {
        _ = try write("app/node_modules/a.bin", 10)
        let dir = tmp.appendingPathComponent("app/node_modules")
        let idle = ClutterEngine.ArtifactUsage(workingFolders: [], servicePaths: [], tracked: { _ in false })
        var busy = idle
        busy.workingFolders = [tmp.appendingPathComponent("app").path]
        var blind = idle
        blind.workingFolders = nil
        XCTAssertNil(idle.refusal(for: dir, shown: "Stale"))
        XCTAssertNotNil(busy.refusal(for: dir, shown: nil))
        XCTAssertNotNil(busy.refusal(for: dir, shown: "In Use"))
        XCTAssertNotNil(blind.refusal(for: dir, shown: "Stale"))
        // The user picked it knowing it could not be checked.
        XCTAssertNil(blind.refusal(for: dir, shown: "Not Checked"))
        _ = try write("app/.git/HEAD", 1)
        var committed = idle
        committed.tracked = { _ in true }
        XCTAssertNotNil(committed.refusal(for: dir, shown: "Stale"))
        XCTAssertNil(committed.refusal(for: dir, shown: "Tracked by Git"))

        var item = ResultItem.file(dir)
        item.category = "project-artifacts"
        let report = await Executor.run([item], home: tmp, processes: { [] }, artifactUsage: { busy })
        XCTAssertEqual(report.failed.map(\.1), ["Now in use or changed since the scan: In Use"])
        XCTAssertTrue(Paths.exists(dir))
    }

    func testRunningProcessesReportTheFoldersTheyWorkIn() {
        XCTAssertNotNil(RunningProcesses.workingFolders())
    }
}

extension TidyCoreTests {
    // MARK: Open files

    private func holders(_ open: [URL: String], processes: [pid_t: String] = [:]) -> FileHolders {
        FileHolders(openFiles: Dictionary(uniqueKeysWithValues: open.map { (RemovalGuard.resolved($0.key.path).lowercased(), $0.value) }),
                    process: { processes[$0] })
    }

    func testACacheWithAnOpenFileIsLeftWhateverItsName() async throws {
        let wal = try write("Library/Caches/com.unknown.thing/store.db-wal", 5_000)
        let idle = try write("Library/Caches/com.other.app/blob", 5_000)
        let held = holders([wal: "helperd"])
        let items = CleanupEngine.userCache(library: tmp.appendingPathComponent("Library"), running: [], holders: held).items
        XCTAssertEqual(items.first { $0.title == "com.unknown.thing" }?.badge, "In Use")
        XCTAssertEqual(items.filter(\.selectedByDefault).map(\.title), ["com.other.app"])

        // Opened since the scan: refused when it comes to removing it.
        var item = ResultItem.file(wal.deletingLastPathComponent())
        item.category = "user-cache"
        let report = await Executor.run([item], home: tmp, processes: { [] }, holders: { held })
        XCTAssertEqual(report.failed.map(\.1), ["helperd is using it"])
        XCTAssertTrue(Paths.exists(wal) && Paths.exists(idle))

        let blind = FileHolders(openFiles: nil, process: { _ in nil })
        let unread = await Executor.run([item], home: tmp, processes: { [] }, holders: { blind })
        XCTAssertEqual(unread.failed.map(\.1), ["Could not check whether something is using it"])
        // Other categories are the user's own picks.
        XCTAssertNil(CacheSafety.openRefusal(for: wal, category: "space-lens", home: tmp, holders: { blind }))
    }

    func testTheSingletonLockOfALiveProcessKeepsItsCache() throws {
        _ = try write("Library/Caches/Acme/blob", 10)
        let data = tmp.appendingPathComponent("Library/Application Support/Acme")
        try FileManager.default.createDirectory(at: data.appendingPathComponent("Browser"), withIntermediateDirectories: true)
        let cache = tmp.appendingPathComponent("Library/Caches/Acme")
        let held = holders([:], processes: [42: "Acme"])
        XCTAssertEqual(held.holder(of: cache, home: tmp), .stopped)
        // The Mac's name has changed since the lock was written.
        let lock = data.appendingPathComponent("Browser/SingletonLock")
        try FileManager.default.createSymbolicLink(atPath: lock.path, withDestinationPath: "Old-Name.local-42")
        XCTAssertEqual(held.holder(of: cache, home: tmp), .running("Acme"))
        XCTAssertEqual(held.holder(of: data.appendingPathComponent("Browser/Cache"), home: tmp), .running("Acme"))
        // Left behind by a process that is gone.
        XCTAssertEqual(holders([:]).holder(of: cache, home: tmp), .stopped)
    }

    func testAnAutomationLeavesALogBeingWritten() throws {
        let log = try write("Library/Logs/acme.log", 5_000)
        _ = try write("Library/Logs/old.log", 5_000)
        let session = try write("Library/Logs/Claude/main.log", 5_000)
        let held = holders([log: "acme", session: "Claude"])
        let items = CleanupEngine.userLogs(library: tmp.appendingPathComponent("Library"), holders: held).items
        XCTAssertEqual(items.filter(\.selectedByDefault).map(\.title).sorted(), ["old.log"])
        // Automations only take what is preselected.
        let ai = CleanupEngine.aiClutter(home: tmp, running: [], holders: held).items
        XCTAssertEqual(ai.map(\.selectedByDefault), [false])
    }

    func testOpenFilesOfOtherProcessesAreRead() throws {
        let file = try write("held.log", 10)
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        sleeper.standardOutput = try FileHandle(forWritingTo: file)
        try sleeper.run()
        defer { sleeper.terminate() }
        XCTAssertEqual(FileHolders.current().holder(of: file, home: tmp), .running("sleep"))
        XCTAssertEqual(RunningProcesses.name(sleeper.processIdentifier), "sleep")
    }
}

extension TidyCoreTests {
    // MARK: Caches kept in an app's own folders

    private func process(_ name: String, _ id: String?) -> AppTerminator.App { app(name, id) }
    private var nobody: FileHolders { FileHolders(openFiles: [:], process: { _ in nil }) }

    func testElectronCachesAreOneLinePerAppAndWaitForTheApp() throws {
        for p in ["Obsidian/Local State", "Obsidian/Cache/a", "Obsidian/Code Cache/a", "Obsidian/GPUCache/a", "Obsidian/Local Storage/keep",
                  "Notes/Cache/a", "Bitwarden/Local State", "Bitwarden/Cache/a", "Claude/Local State", "Claude/Cache/a", "Claude/GPUCache/a",
                  "Code/Local State", "Code/Cache/a", "Code/GPUCache/a", "Microsoft Edge/Local State", "Microsoft Edge/GPUCache/a"] {
            _ = try write("Library/Application Support/\(p)", 5_000)
        }
        let support = tmp.appendingPathComponent("Library/Application Support")
        let items = CleanupEngine.electronCacheItems(home: tmp, running: [], holders: nobody)
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })
        // No `Local State`, no Chromium data folder; a password manager's is never offered; the AI and developer lists own theirs.
        XCTAssertEqual(Set(byTitle.keys), ["Obsidian", "Code", "Microsoft Edge"])
        XCTAssertEqual(byTitle["Obsidian"]?.action.paths.map(\.lastPathComponent), ["Cache", "Code Cache", "GPUCache"])
        XCTAssertEqual(byTitle["Code"]?.action.paths.map(\.lastPathComponent), ["GPUCache"])
        XCTAssertEqual(byTitle["Obsidian"]?.selectedByDefault, true)
        XCTAssertEqual(byTitle["Obsidian"]?.level, .safe)
        XCTAssertGreaterThanOrEqual(byTitle["Obsidian"]?.size ?? 0, 15_000)
        // A browser costs more to refill than an app's own rendering cache.
        XCTAssertEqual(byTitle["Microsoft Edge"]?.selectedByDefault, false)

        let open = CleanupEngine.electronCacheItems(home: tmp, running: [process("Obsidian", "md.obsidian")], holders: nobody)
        XCTAssertEqual(open.first { $0.title == "Obsidian" }?.badge, "In Use")
        XCTAssertEqual(open.first { $0.title == "Obsidian" }?.selectedByDefault, false)
        XCTAssertEqual(CleanupEngine.electronCacheItems(home: tmp, running: nil, holders: nobody).first { $0.title == "Obsidian" }?.badge, "Not Checked")
        // A process with a file open in one of the folders counts, whatever its name says.
        let busy = FileHolders(openFiles: [RemovalGuard.physicalPath(support.appendingPathComponent("Obsidian/GPUCache/a").path).lowercased(): "helper"],
                               process: { _ in nil })
        let held = CleanupEngine.electronCacheItems(home: tmp, running: [], holders: busy).first { $0.title == "Obsidian" }
        XCTAssertEqual(held?.badge, "In Use")
        XCTAssertEqual(held?.selectedByDefault, false)
        XCTAssertEqual(held?.level, .review)
        XCTAssertFalse(CleanupEngine.unattended.contains("app-caches"))
    }

    func testContainerCachesKeepTheFolderAndSkipAppleAndUnnamedContainers() throws {
        for p in ["com.acme.app", "com.apple.mail", "com.agilebits.onepassword7", "11111111-2222-3333-4444-555555555555", "com.empty.app"] {
            _ = try write("Library/Containers/\(p)/Data/Library/Caches/a/blob", 5_000)
            _ = try write("Library/Containers/\(p)/Data/Library/Caches/b", 5_000)
        }
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("Library/Containers/com.empty.app/Data/Library/Caches/a"))
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("Library/Containers/com.empty.app/Data/Library/Caches/b"))
        let items = CleanupEngine.containerCacheItems(home: tmp, running: [], holders: nobody)
        XCTAssertEqual(items.map(\.title), ["com.acme.app"])
        XCTAssertEqual(Set(items[0].action.paths.map(\.lastPathComponent)), ["a", "b"])
        // Reading another app's data needs Full Disk Access: without it the group has no container line at all.
        XCTAssertTrue(CleanupEngine.appDataCaches(home: tmp, running: [], holders: nobody, fullDiskAccess: false).items.isEmpty)
        XCTAssertEqual(CleanupEngine.appDataCaches(home: tmp, running: [], holders: nobody, fullDiskAccess: true).items.map(\.title), ["com.acme.app"])
        XCTAssertEqual(CleanupEngine.containerCacheItems(home: tmp, running: [process("Acme", "com.acme.app")], holders: nobody).first?.badge, "In Use")
    }

    func testAnAppDataCacheIsRefusedWhileItsAppIsOpenAndTheCachesFolderStays() async throws {
        _ = try write("Library/Containers/com.acme.app/Data/Library/Caches/a/blob", 5_000)
        _ = try write("Library/Application Support/Obsidian/Local State", 100)
        _ = try write("Library/Application Support/Obsidian/Cache/a", 5_000)
        let items = CleanupEngine.containerCacheItems(home: tmp, running: [], holders: nobody)
            + CleanupEngine.electronCacheItems(home: tmp, running: [], holders: nobody)
        XCTAssertEqual(items.count, 2)
        let open = [process("Acme", "com.acme.app"), process("Obsidian", "md.obsidian")]
        let refused = await Executor.run(items, home: tmp, processes: { open }, holders: { self.nobody }, space: nil)
        XCTAssertTrue(refused.succeeded.isEmpty)
        XCTAssertEqual(Set(refused.failed.map(\.1)), ["Acme is open", "Obsidian is open"])
        XCTAssertTrue(Paths.exists(tmp.appendingPathComponent("Library/Containers/com.acme.app/Data/Library/Caches/a")))

        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let done = await Executor.run(items, fm: fm, home: tmp, processes: { [] }, holders: { self.nobody }, space: nil)
        XCTAssertEqual(done.succeeded.count, 2)
        XCTAssertFalse(Paths.exists(tmp.appendingPathComponent("Library/Containers/com.acme.app/Data/Library/Caches/a")))
        XCTAssertTrue(Paths.exists(tmp.appendingPathComponent("Library/Containers/com.acme.app/Data/Library/Caches")), "the folder stays")
        XCTAssertTrue(Paths.exists(tmp.appendingPathComponent("Library/Application Support/Obsidian/Local State")))
        XCTAssertFalse(Paths.exists(tmp.appendingPathComponent("Library/Application Support/Obsidian/Cache")))
    }
}
