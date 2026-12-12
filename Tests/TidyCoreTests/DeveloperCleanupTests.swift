import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Simulator runtimes

    func testSimulatorRuntimesAreNeverPreselectedAndHonorDeletable() throws {
        let json = #"""
        {
          "857A3F94-58AF-4EBD-AA4C-418526F656D5": {"build": "24B8117", "deletable": true, "lastUsedAt": "2026-11-05T01:27:42Z",
            "platformIdentifier": "com.apple.platform.iphonesimulator", "sizeBytes": 8315434484, "state": "Ready", "version": "27.2"},
          "C99E494F-4EE0-4AF3-B0B2-63BAB8AB47B3": {"build": "24B91016s", "deletable": true,
            "platformIdentifier": "com.apple.platform.watchsimulator", "sizeBytes": 3000000000, "state": "Ready", "version": "11.0"},
          "11111111-2222-3333-4444-555555555555": {"build": "X", "deletable": false,
            "platformIdentifier": "com.apple.platform.iphonesimulator", "sizeBytes": 1, "version": "1.0"},
          "not-a-uuid; rm -rf ~": {"build": "X", "deletable": true, "sizeBytes": 1, "version": "1.0"}
        }
        """#
        let items = CleanupEngine.simulatorRuntimeItems(json: Data(json.utf8)).sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        XCTAssertEqual(items.map(\.title), ["iOS 27.2", "watchOS 11.0"])
        XCTAssertEqual(items[0].size, 8_315_434_484)
        XCTAssertEqual(items[0].action, .run(Command("/usr/bin/xcrun", "simctl", "runtime", "delete", "857A3F94-58AF-4EBD-AA4C-418526F656D5"), admin: false))
        XCTAssertNil(items[0].badge)
        XCTAssertEqual(items[1].badge, "Never Used")
        XCTAssertTrue(items.allSatisfy { !$0.selectedByDefault })
        XCTAssertTrue(CleanupEngine.simulatorRuntimeItems(json: Data()).isEmpty)
    }

    private static let runtimes = #"""
    {"857A3F94-58AF-4EBD-AA4C-418526F656D5": {"build": "24B8117", "deletable": true, "state": "Ready", "kind": "Patchable Cryptex Disk Image",
        "runtimeIdentifier": "a", "version": "27.2", "platformIdentifier": "com.apple.platform.iphonesimulator"},
     "C99E494F-4EE0-4AF3-B0B2-63BAB8AB47B3": {"build": "22A3351", "deletable": true, "state": "Ready", "kind": "Disk Image",
        "runtimeIdentifier": "b", "version": "18.0", "platformIdentifier": "com.apple.platform.iphonesimulator"}}
    """#

    func testAnOlderFormatRuntimeStaysOutWhileMacOSKeepsItsDownload() {
        func ids(_ builds: Set<String>?) -> Set<String> {
            Set(CleanupEngine.simulatorRuntimeItems(json: Data(Self.runtimes.utf8), downloadBuilds: builds).map(\.id))
        }
        let both: Set<String> = ["sim-runtime:857A3F94-58AF-4EBD-AA4C-418526F656D5", "sim-runtime:C99E494F-4EE0-4AF3-B0B2-63BAB8AB47B3"]
        XCTAssertEqual(ids([]), both)
        // The mounted image comes back at the next restart, whatever case and spacing the two sources use.
        XCTAssertEqual(ids(["22a3351"]), ["sim-runtime:857A3F94-58AF-4EBD-AA4C-418526F656D5"])
        XCTAssertEqual(ids(["other"]), both)
        // Not read is not "no download".
        XCTAssertEqual(ids(nil), ["sim-runtime:857A3F94-58AF-4EBD-AA4C-418526F656D5"])
    }

    func testRuntimeDownloadsAreReadFromMobileAssets() throws {
        let fm = FileManager.default
        let root = tmp.appendingPathComponent("AssetsV2")
        XCTAssertEqual(CleanupEngine.runtimeDownloadBuilds(root: root), [], "no folder, no download")
        func asset(_ folder: String, _ name: String, build: String?) throws {
            let dir = root.appendingPathComponent("\(folder)/\(name).asset")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let plist = ["MobileAssetProperties": build.map { ["Build": $0] } ?? [:]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: dir.appendingPathComponent("Info.plist"))
        }
        try asset("com_apple_MobileAsset_iOSSimulatorRuntime", "a", build: " 22A3351 ")
        try asset("com_apple_MobileAsset_WatchSimulatorRuntime", "b", build: "22R5000")
        try asset("com_apple_MobileAsset_Other", "c", build: nil)
        XCTAssertEqual(CleanupEngine.runtimeDownloadBuilds(root: root), ["22a3351", "22r5000"])
        // A download whose build cannot be read may be any runtime's.
        try asset("com_apple_MobileAsset_TVSimulatorRuntime", "d", build: nil)
        XCTAssertNil(CleanupEngine.runtimeDownloadBuilds(root: root))
    }

    // MARK: Unavailable simulators

    func testUnavailableSimulatorsAreCountedByTheirDataAndNeverPreselected() throws {
        let one = "11111111-2222-3333-4444-555555555555", two = "66666666-2222-3333-4444-555555555555"
        _ = try write("Library/Developer/CoreSimulator/Devices/\(one)/data/a", 20_000)
        _ = try write("Library/Developer/CoreSimulator/Devices/\(two)/data/a", 20_000)
        let json = #"""
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-16-0": [
          {"udid": "\#(one)", "isAvailable": false}, {"udid": "\#(two)", "isAvailable": true}, {"udid": "../../etc", "isAvailable": false}]}}
        """#
        let library = tmp.appendingPathComponent("Library")
        let found = CleanupEngine.unavailableSimulators(json: Data(json.utf8), devices: library.appendingPathComponent("Developer/CoreSimulator/Devices"))
        XCTAssertEqual(found.count, 1)
        XCTAssertGreaterThanOrEqual(found.size, 20_000)
        XCTAssertLessThan(found.size, 40_000, "only the unavailable one")

        let item = CleanupEngine.xcodeJunk(library: library, running: [], unavailableSimulators: Data(json.utf8)).items.first { $0.id == "simctl-unavailable" }
        XCTAssertEqual(item?.size, found.size)
        XCTAssertEqual(item?.selectedByDefault, false)
        XCTAssertEqual(item?.level, .review)
        // Nothing to remove, or no way to ask: no line.
        for none in [Data(#"{"devices": {}}"#.utf8), Data(), nil] {
            XCTAssertNil(CleanupEngine.xcodeJunk(library: library, running: [], unavailableSimulators: none).items.first { $0.id == "simctl-unavailable" })
        }
    }

    // MARK: Homebrew cleanup

    func testHomebrewPreviewLinesAreReadForTheirPaths() {
        let output = """
        Warning: something
        Would remove: /opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.7 (1,707 files, 34.6MB)
        Would remove: /Users/a b/Library/Caches/Homebrew/downloads/abc--x.tar.gz (1 file, 3KB)
        Would remove: /opt/homebrew/Cellar/foo/1.0
        Would remove: not-a-path (1 file, 1KB)
        ==> This operation would free approximately 1GB of disk space.
        """
        XCTAssertEqual(CleanupEngine.homebrewPaths(output), ["/opt/homebrew/Library/Homebrew/vendor/portable-ruby/4.0.7",
                                                              "/Users/a b/Library/Caches/Homebrew/downloads/abc--x.tar.gz",
                                                              "/opt/homebrew/Cellar/foo/1.0"])
        XCTAssertTrue(CleanupEngine.homebrewPaths("").isEmpty)
    }

    func testHomebrewCleanupIsOneUntickedLineSizedOnDisk() throws {
        let old = try write("Cellar/foo/1.0/a", 30_000), download = try write("Caches/Homebrew/downloads/a.tar.gz", 20_000)
        let preview = "Would remove: \(old.deletingLastPathComponent().path) (1 file, 1KB)\nWould remove: \(download.path) (1 file, 1KB)\nWould remove: \(tmp.path)/gone (1 file, 9GB)"
        let group = CleanupEngine.homebrewGroup(preview: preview)
        XCTAssertEqual(group.id, "homebrew")
        XCTAssertEqual(group.items.count, 1)
        let item = group.items[0]
        XCTAssertGreaterThanOrEqual(item.size ?? 0, 50_000)
        XCTAssertLessThan(item.size ?? 0, 1_000_000, "a path that is gone adds nothing")
        XCTAssertFalse(item.selectedByDefault)
        XCTAssertEqual(item.level, .review)
        XCTAssertEqual(item.removal, .delete)
        XCTAssertFalse(CleanupEngine.unattended.contains("homebrew"), "deleted for good: never with nobody there")
        XCTAssertEqual(item.action, .run(Command("/usr/bin/env", "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ANALYTICS=1",
                                                  "HOMEBREW_NO_ENV_HINTS=1", "brew", "cleanup"), admin: false))
        // Without Homebrew, a failed preview or nothing to remove: no line.
        for none in [nil, "", "Warning: nothing", "Would remove: \(tmp.path)/gone (1 file, 1KB)"] {
            XCTAssertTrue(CleanupEngine.homebrewGroup(preview: none).isEmpty)
        }
        XCTAssertEqual(CleanupEngine.categories.first { $0.id == "homebrew" }?.deadline, 120)
        XCTAssertEqual(CleanupEngine.categories.first { $0.id == "docker" }?.deadline, 45)
    }

    func testACancelledRunStopsALongCommand() async {
        let started = Date()
        let task = Task.detached { Shell.run("/bin/sleep", ["30"], timeout: nil) }
        try? await Task.sleep(nanoseconds: 700_000_000)
        task.cancel()
        let r = await task.value
        XCTAssertEqual(r.status, Shell.cancelledStatus)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    // MARK: Docker

    func testDockerReclaimableLeavesVolumesOut() {
        let output = """
        {"Active":"1","Reclaimable":"1.2GB (50%)","Size":"2.4GB","TotalCount":"5","Type":"Images"}
        {"Active":"0","Reclaimable":"300MB (100%)","Size":"300MB","TotalCount":"2","Type":"Containers"}
        {"Active":"0","Reclaimable":"9GB (100%)","Size":"9GB","TotalCount":"3","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"500kB","Size":"500kB","TotalCount":"1","Type":"Build Cache"}
        WARNING: something on the shared error pipe
        """
        XCTAssertEqual(CleanupEngine.dockerReclaimable(output), 1_200_000_000 + 300_000_000 + 500_000)
        XCTAssertEqual(CleanupEngine.dockerReclaimable(""), 0)
        XCTAssertEqual(CleanupEngine.decimalBytes("0B (0%)"), 0)
        XCTAssertEqual(CleanupEngine.decimalBytes("4.5TB"), 4_500_000_000_000)
        XCTAssertEqual(CleanupEngine.decimalBytes("nonsense"), 0)
    }

    // MARK: Project build folders

    func testProjectArtifactsNeedEvidenceOfAProject() throws {
        for p in ["web/package.json", "web/node_modules/a.bin", "rust/Cargo.toml", "rust/target/a.bin", "py/.venv/pyvenv.cfg", "py/.venv/a.bin",
                  "cpp/CMakeLists.txt", "cpp/cmake-build-debug/a.bin", "swift/Package.swift", "swift/.build/a.bin"] {
            _ = try write(p, p.hasSuffix("a.bin") ? 20_000 : 10)
        }
        // Same names, nothing around them to show they can be recreated.
        for p in ["shop/target/plan.pdf", "docs/node_modules/a.bin", "py2/venv/a.bin", ".gradle/caches/a.bin", "app/.gradle/a.bin"] {
            _ = try write(p, 20_000)
        }
        let g = ClutterEngine.projectArtifacts(root: tmp, minSize: 1)
        XCTAssertEqual(Set(g.items.map(\.title)),
                       ["web: node_modules", "rust: target", "py: .venv", "cpp: cmake-build-debug", "swift: .build"])
    }

    func testProjectArtifactsSkipTheirContentsAndHiddenFolders() throws {
        for p in ["web/package.json", "web/node_modules/a.bin", "web/node_modules/dep/package.json", "web/node_modules/dep/node_modules/b.bin",
                  ".hidden/package.json", ".hidden/node_modules/a.bin"] {
            _ = try write(p, 20_000)
        }
        let g = ClutterEngine.projectArtifacts(root: tmp, minSize: 1)
        XCTAssertEqual(g.items.map(\.title), ["web: node_modules"])
        XCTAssertEqual(g.id, "project-artifacts")
        guard case .trash = g.items[0].action else { return XCTFail("must go to the Trash") }
    }

    func testOnlyArtifactsOfIdleProjectsArePreselected() throws {
        let fm = FileManager.default
        let long = Date(timeIntervalSinceNow: -200 * 86_400)
        for p in ["idle/package.json", "idle/node_modules/a.bin", "busy/package.json", "busy/node_modules/a.bin",
                  "edited/package.json", "edited/node_modules/a.bin"] {
            _ = try write(p, 20_000)
        }
        // `busy` was just installed, `edited` only has a recent change to its project file.
        for p in ["idle/package.json", "idle/node_modules", "idle", "edited/node_modules", "edited"] {
            try fm.setAttributes([.modificationDate: long], ofItemAtPath: tmp.appendingPathComponent(p).path)
        }
        let items = ClutterEngine.projectArtifacts(root: tmp, minSize: 1).items
        let selected = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0.selectedByDefault) })
        XCTAssertEqual(selected, ["idle: node_modules": true, "busy: node_modules": false, "edited: node_modules": false])
        XCTAssertEqual(items.first { $0.title == "idle: node_modules" }?.badge, "Stale")
    }

    func testProjectArtifactsRespectTheMinimumSize() throws {
        _ = try write("web/package.json", 10)
        _ = try write("web/node_modules/a.bin", 1_000)
        XCTAssertTrue(ClutterEngine.projectArtifacts(root: tmp).items.isEmpty)
    }

    // MARK: Security settings

    func testSecuritySettingsReadRealOutput() {
        func status(_ id: String, _ output: String) -> ProtectionEngine.SecurityStatus {
            ProtectionEngine.securityChecks.first { $0.id == id }!.status(output)
        }
        XCTAssertEqual(status("gatekeeper", "assessments enabled"), .on)
        XCTAssertEqual(status("gatekeeper", "assessments disabled"), .off)
        XCTAssertEqual(status("filevault", "FileVault is On."), .on)
        XCTAssertEqual(status("filevault", "FileVault is Off."), .off)
        XCTAssertEqual(status("firewall", "Firewall is enabled. (State = 1)"), .on)
        XCTAssertEqual(status("firewall", "Firewall is disabled. (State = 0)"), .off)
        XCTAssertEqual(status("sip", "System Integrity Protection status: enabled."), .on)
        XCTAssertEqual(status("sip", "System Integrity Protection status: disabled."), .off)
        // Partly off is not reported as on.
        XCTAssertEqual(status("sip", "System Integrity Protection status: enabled (Custom Configuration)."), .unknown)
    }

    func testSecurityGroupListsOnlyWhatNeedsAttention() {
        let ok = Shell.Result(status: 0, output: "")
        func result(_ output: String) -> Shell.Result { Shell.Result(status: 0, output: output) }
        let allOn = ["gatekeeper": result("assessments enabled"), "filevault": result("FileVault is On."),
                     "firewall": result("Firewall is enabled. (State = 1)"), "sip": result("System Integrity Protection status: enabled.")]
        XCTAssertTrue(ProtectionEngine.securityGroup(results: allOn, xprotect: .init(engine: "1", definitions: "1")).isEmpty)

        var some = allOn
        some["filevault"] = result("FileVault is Off.")
        some["firewall"] = Shell.Result(status: 1, output: "Firewall is enabled. (State = 1)")
        some["sip"] = ok
        let items = ProtectionEngine.securityGroup(results: some, xprotect: .init(engine: "1", definitions: "1")).items
        XCTAssertEqual(items.map(\.title), ["FileVault", "Firewall", "System Integrity Protection"])
        XCTAssertEqual(items.map(\.badge), ["Off", "Unknown", "Unknown"], "a failed command proves nothing")
        XCTAssertTrue(items.allSatisfy { !$0.selectedByDefault })
    }

    // MARK: Homebrew

    func testHomebrewOutdatedParsing() {
        let json = """
        {"formulae": [], "casks": [
          {"name": "iina", "installed_versions": ["1.4.2,164"], "current_version": "1.5.0,170", "pinned": false, "pinned_version": null},
          {"name": "temurin@17", "installed_versions": ["17.0.1"], "current_version": "17.0.2", "pinned": false},
          {"name": "held", "installed_versions": ["1"], "current_version": "2", "pinned": true},
          {"name": "bad; rm -rf ~", "installed_versions": ["1"], "current_version": "2", "pinned": false}
        ]}
        """
        XCTAssertEqual(ApplicationsEngine.parseHomebrewOutdated(Data(json.utf8)), [
            .init(token: "iina", current: "1.4.2", latest: "1.5.0"),
            .init(token: "temurin@17", current: "17.0.1", latest: "17.0.2"),
        ])
        XCTAssertTrue(ApplicationsEngine.parseHomebrewOutdated(Data()).isEmpty)
    }

    func testHomebrewUpdateItemUpgradesOnlyWhenAsked() {
        let u = ApplicationsEngine.HomebrewUpdate(token: "visual-studio-code", current: "1", latest: "2")
        XCTAssertFalse(u.item.selectedByDefault)
        XCTAssertEqual(u.item.action, .run(Command("/usr/bin/env", "HOMEBREW_NO_ANALYTICS=1", "brew", "upgrade", "--cask", "visual-studio-code"), admin: false))
        XCTAssertTrue(u.isSameApp(as: InstalledApp(url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"),
                                                   name: "Visual Studio Code", bundleID: nil, size: 0)))
        XCTAssertFalse(u.isSameApp(as: InstalledApp(url: URL(fileURLWithPath: "/Applications/Xcode.app"), name: "Xcode", bundleID: nil, size: 0)))
    }

    func testJSONIsFoundAmongToolWarnings() {
        let r = Shell.Result(status: 0, output: "Warning: something\n{\"casks\": []}\nWarning: more")
        XCTAssertEqual(String(decoding: r.jsonObject, as: UTF8.self), "{\"casks\": []}")
        XCTAssertTrue(Shell.Result(status: 0, output: "no json").jsonObject.isEmpty)
    }

    // MARK: Full Disk Access

    func testPermissionErrorsAreRecognizedByCodeNotByMessage() {
        XCTAssertTrue(Executor.blockedByMacOS(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)))
        XCTAssertTrue(Executor.blockedByMacOS(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)))
        XCTAssertTrue(Executor.blockedByMacOS(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
        XCTAssertFalse(Executor.blockedByMacOS(NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)))
        XCTAssertFalse(Executor.blockedByMacOS(Executor.Failure("Outside home folder")))
    }

    func testRetryReportKeepsEarlierResultsAndNeverRetriesTwice() {
        func item(_ name: String) -> ResultItem { ResultItem(title: name, size: 10, action: .run(Command("/usr/bin/true"), admin: false)) }
        var first = ActionReport()
        first.succeeded = [item("done")]
        first.failed = [(item("blocked"), "No permission"), (item("still-blocked"), "No permission"), (item("in-use"), "In use")]
        first.needsAccess = [item("blocked"), item("still-blocked")]
        var retry = ActionReport()
        retry.succeeded = [item("blocked")]
        retry.failed = [(item("still-blocked"), "No permission")]
        retry.needsAccess = [item("still-blocked")]
        let merged = first.merging(retry: retry)
        XCTAssertEqual(merged.succeeded.map(\.title), ["done", "blocked"])
        XCTAssertEqual(Set(merged.failed.map(\.0.title)), ["still-blocked", "in-use"])
        XCTAssertTrue(merged.needsAccess.isEmpty)
        XCTAssertEqual(merged.deleted, 20)
    }

    // MARK: Catalog

    func testNewGroupsAreMappedEverywhere() {
        for id in ["sim-runtimes", "docker", "homebrew", "project-artifacts", "git-worktrees", "external-drives", "old-tool-versions", "old-ide-caches", "ios-updates", "incomplete-downloads", "app-caches", "old-chromium"] {
            XCTAssertEqual(ActivityCategory(group: id), .systemJunk, id)
            XCTAssertEqual(IgnoreList.Section(group: id), .systemJunk, id)
            XCTAssertFalse(CleanupEngine.unattended.contains(id), id)
        }
        XCTAssertTrue(Toolbox.tools.contains { $0.id == "developerJunk" && $0.matches("node_modules") })
        XCTAssertTrue(Toolbox.tools.contains { $0.id == "securitySettings" && $0.matches("filevault") })
    }
}

extension TidyCoreTests {
    // MARK: Pruning a tool's own cache

    private func tools(_ executable: String, root: String, running: Bool?) -> ToolCaches {
        ToolCaches(executable: { $0 == "uv" ? executable : nil }, output: { _, _ in "warning: noise\n\(root)" },
                   isRunning: { _ in running })
    }

    func testPruneIsOnlyOfferedOnAKnownCacheAndNeverAutomatic() throws {
        _ = try write(".cache/uv/a", 10)
        _ = try write("Documents/a", 10)
        let cache = tmp.appendingPathComponent(".cache/uv").path
        XCTAssertTrue(tools("/x/uv", root: tmp.appendingPathComponent("Documents").path, running: false).items(home: tmp).isEmpty)
        let items = tools("/x/uv", root: cache, running: false).items(home: tmp)
        XCTAssertEqual(items.map(\.id), ["prune:uv"])
        XCTAssertFalse(items[0].selectedByDefault)
        XCTAssertFalse(Automations.runsUnattended(items[0].action))
        XCTAssertEqual(items[0].removal, .delete)
        let group = CleanupEngine.devToolCaches(home: tmp, running: [], holders: FileHolders(openFiles: [:], process: { _ in nil }),
                                                tools: tools("/x/uv", root: cache, running: false))
        XCTAssertEqual(group.items.first?.id, "prune:uv")
        XCTAssertEqual(group.items.first?.category, "dev-tools")
    }

    func testPruneWaitsForItsToolAndForTheSameFolder() async throws {
        _ = try write(".cache/uv/a", 10)
        let cache = tmp.appendingPathComponent(".cache/uv").path
        let fake = tmp.appendingPathComponent("uv"), ran = tmp.appendingPathComponent("ran")
        try "#!/bin/sh\ntouch '\(ran.path)'\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let items = tools(fake.path, root: cache, running: false).items(home: tmp)
        func run(_ tools: ToolCaches) async -> ActionReport {
            await Executor.run(items, home: tmp, processes: { [] }, tools: tools, space: nil)
        }

        for running in [true, nil] {
            let report = await run(tools(fake.path, root: cache, running: running))
            XCTAssertEqual(report.busy.count, 1)
            XCTAssertTrue(report.succeeded.isEmpty && report.failed.isEmpty && report.needsAccess.isEmpty)
            XCTAssertFalse(Paths.exists(ran))
        }
        let moved = await run(tools(fake.path, root: tmp.path, running: false))
        XCTAssertEqual(moved.failed.map(\.1), ["Changed since the scan"])
        XCTAssertFalse(Paths.exists(ran))
        let done = await run(tools(fake.path, root: cache, running: false))
        XCTAssertEqual(done.succeeded.map(\.id), ["prune:uv"])
        XCTAssertTrue(Paths.exists(ran))
    }

    func testAToolIsRecognisedThroughItsInterpreter() {
        let pnpm = ToolCaches.all[0].processNames
        XCTAssertTrue(RunningProcesses.matches(pnpm, executable: "/opt/homebrew/bin/node", arguments: ["node", "/x/bin/pnpm.cjs", "install"]))
        XCTAssertTrue(RunningProcesses.matches(pnpm, executable: "/x/node", arguments: ["pnpm install"]))
        XCTAssertFalse(RunningProcesses.matches(pnpm, executable: "/x/node", arguments: ["node", "server.js", "pnpm"]))
        XCTAssertEqual(RunningProcesses.isRunning(["no-such-tool-here"]), false)
    }

    func testArgumentsOfAProcessAreRead() throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }
        XCTAssertEqual(RunningProcesses.arguments(of: sleeper.processIdentifier), ["/bin/sleep", "30"])
    }
}

extension TidyCoreTests {
    func testAGroupBoxNeverTicksAPrune() {
        let prune = ResultItem(id: "p", title: "p", action: .prune(Command("/x"), tool: "uv", root: tmp))
        let cache = ResultItem(id: "c", title: "c", action: .trash(tmp.appendingPathComponent("c")))
        let items = [prune, cache]
        let all = ResultItem.clickingBox(items, selected: [])
        XCTAssertEqual(all, ["c"])
        XCTAssertEqual(ResultItem.boxState(items, selected: all), true)
        XCTAssertEqual(ResultItem.boxState(items, selected: ["p"]), nil)
        XCTAssertEqual(ResultItem.clickingBox(items, selected: ["p"]), ["p", "c"])
        // Clearing the box clears what was ticked by hand too.
        XCTAssertEqual(ResultItem.clickingBox(items, selected: ["p", "c"]), [])
        XCTAssertEqual(ResultItem.clickingBox([prune], selected: []), [])
    }
}
