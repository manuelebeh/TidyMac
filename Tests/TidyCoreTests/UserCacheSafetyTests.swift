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
                     "PassKit", "com.apple.passd", "com.apple.Spotlight", "com.apple.FontRegistry", "com.apple.finder", "com.crowdstrike.falcon"]
        let items = try userCacheItems(never + ["com.acme.app"], running: [])
        XCTAssertEqual(Array(items.keys), ["com.acme.app"])
    }

    func testToolAndBrowserCachesAreNeverPreselected() throws {
        let review = ["Homebrew", "Google", "BraveSoftware", "Microsoft Edge", "Vivaldi", "Arc", "Dia", "com.ardia.browser",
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
}
