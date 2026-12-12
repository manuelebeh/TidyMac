import XCTest
@testable import TidyCore

/// Uninstalling one app must leave what belongs to another.
extension TidyCoreTests {
    private func installedApp(_ name: String, id: String) throws -> InstalledApp {
        InstalledApp(url: try bundle("home/Applications/\(name).app", id: id), name: name, bundleID: id, size: 0)
    }

    /// What was found, as paths under the fake home's Library.
    private func found(_ app: InstalledApp, among installed: [InstalledApp], files: [String]) throws -> [String: Leftover] {
        let home = tmp.appendingPathComponent("home")
        for f in files { _ = try write("home/Library/" + f, 10) }
        let base = home.resolvingSymlinksInPath().path + "/Library/"
        let all = Uninstaller.leftovers(for: app, installed: installed, home: home, system: tmp.appendingPathComponent("sys"))
        return Dictionary(uniqueKeysWithValues: all.map { ($0.url.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: ""), $0) })
    }

    func testChromeLeavesBetaAndCanary() throws {
        let chrome = try installedApp("Google Chrome", id: "com.google.Chrome")
        // The real app's CFBundleName is what matches Google/Chrome.
        try (["CFBundleIdentifier": "com.google.Chrome", "CFBundleName": "Chrome"] as NSDictionary)
            .write(to: chrome.url.appendingPathComponent("Contents/Info.plist"))
        let items = try found(chrome, among: [chrome], files: [
            "Preferences/com.google.Chrome.plist", "Preferences/com.google.Chrome.beta.plist", "Preferences/com.google.Chrome.canary.plist",
            "Preferences/ByHost/com.google.Chrome.beta.1234-ABCD.plist", "Caches/com.google.Chrome.canary/c",
            "Application Support/Google/Chrome/Default/Bookmarks", "Application Support/Google/Chrome Beta/x",
            "Application Support/Google/Chrome Canary/x"])
        XCTAssertEqual(Set(items.keys), ["Preferences/com.google.Chrome.plist", "Application Support/Google/Chrome"])
        XCTAssertEqual(items["Application Support/Google/Chrome"]?.selected, false)
    }

    /// A build on a release channel is named after the app, and its executable often is too: that name belongs to the stable build.
    func testChannelBuildLeavesTheStableAppsFolders() throws {
        let nightly = try installedApp("Firefox Nightly", id: "org.mozilla.nightly")
        try (["CFBundleIdentifier": "org.mozilla.nightly", "CFBundleName": "Firefox", "CFBundleExecutable": "firefox"] as NSDictionary)
            .write(to: nightly.url.appendingPathComponent("Contents/Info.plist"))
        let items = try found(nightly, among: [nightly], files: [
            "Application Support/Firefox/Profiles/p/prefs.js", "Caches/Firefox/c", "Application Support/Firefox Nightly/x",
            "Caches/org.mozilla.nightly/c"])
        XCTAssertEqual(Set(items.keys), ["Application Support/Firefox Nightly", "Caches/org.mozilla.nightly"])
    }

    func testStableAppStillFindsItsOwnFoldersNextToAChannelBuild() throws {
        let stable = try installedApp("Firefox", id: "org.mozilla.firefox")
        let nightly = try installedApp("Firefox Nightly", id: "org.mozilla.nightly")
        let items = try found(stable, among: [stable, nightly], files: [
            "Application Support/Firefox/Profiles/p/prefs.js", "Application Support/Firefox Nightly/x"])
        XCTAssertEqual(Set(items.keys), ["Application Support/Firefox"])
    }

    func testInstalledSiblingIsKept() throws {
        let tool = try installedApp("Tool", id: "com.acme.Tool"), pro = try installedApp("Tool Pro", id: "com.acme.Tool.pro")
        let items = try found(tool, among: [tool, pro], files: [
            "Caches/com.acme.Tool/c", "Caches/com.acme.Tool.pro/c", "Caches/com.acme.Tool.pro.helper/c"])
        XCTAssertEqual(Set(items.keys), ["Caches/com.acme.Tool"])
    }

    func testSteamLibraryNeverOffered() throws {
        let steam = try installedApp("Steam", id: "com.valvesoftware.steam")
        let files = ["Application Support/Steam/steamapps/common/Game/data"]
        XCTAssertTrue(try found(steam, among: [steam], files: files).isEmpty)
        let game = try bundle("home/Library/Application Support/Steam/steamapps/common/Game/Game.app", id: "com.acme.game")
        let other = InstalledApp(url: game, name: "Game", bundleID: "com.acme.game", size: 0)
        XCTAssertTrue(try found(steam, among: [steam, other], files: files).isEmpty)
    }

    func testFolderHoldingAnotherAppIsNotOffered() throws {
        let hub = try installedApp("Gamehub", id: "com.acme.hub")
        let inner = try bundle("home/Library/Application Support/Gamehub/Games/Pong.app", id: "org.pong.Pong")
        let pong = InstalledApp(url: inner, name: "Pong", bundleID: "org.pong.Pong", size: 0)
        XCTAssertTrue(try found(hub, among: [hub, pong], files: []).isEmpty)
    }

    func testOnlyExactIDIsPreselected() throws {
        let app = try installedApp("Writer", id: "com.acme.writer")
        let items = try found(app, among: [app], files: [
            "Caches/com.acme.writer/c", "Caches/com.acme.writer.ShipIt/c", "Application Support/Writer/db"])
        XCTAssertEqual(items["Caches/com.acme.writer"]?.selected, true)
        XCTAssertNil(items["Caches/com.acme.writer"]?.note)
        for key in ["Caches/com.acme.writer.ShipIt", "Application Support/Writer"] {
            XCTAssertEqual(items[key]?.selected, false, key)
            XCTAssertNotNil(items[key]?.note, key)
        }
    }

    func testVirtualMachineAppDataIsNeverPreselected() throws {
        let utm = try installedApp("UTM", id: "com.utmapp.UTM")
        let items = try found(utm, among: [utm], files: ["Containers/com.utmapp.UTM/Data/vm", "Caches/com.utmapp.UTM/c"])
        XCTAssertEqual(items["Containers/com.utmapp.UTM"]?.selected, false)
        XCTAssertEqual(items["Caches/com.utmapp.UTM"]?.selected, true)
    }

    func testVendorScanNeedsExactNameOrVersion() throws {
        let app = try installedApp("SuperNotes", id: "com.acme.SuperNotes")
        let items = try found(app, among: [app], files: ["Caches/acme/SuperNotes2026.1/x", "Caches/acme/SuperNotesBeta/x"])
        XCTAssertEqual(Set(items.keys), ["Caches/acme/SuperNotes2026.1"])
    }

    func testThirdPartyHelperInsideTheBundleIsNotTheApps() throws {
        let app = try installedApp("Writer", id: "com.acme.writer")
        _ = try bundle("home/Applications/Writer.app/Contents/XPCServices/Downloader.xpc", id: "org.sparkle-project.Downloader")
        _ = try bundle("home/Applications/Writer.app/Contents/Helpers/Sync.app", id: "com.acme.sync")
        let items = try found(app, among: [app], files: ["Caches/org.sparkle-project.Downloader/c", "Caches/com.acme.sync/c"])
        XCTAssertEqual(Set(items.keys), ["Caches/com.acme.sync"])
        XCTAssertEqual(items["Caches/com.acme.sync"]?.selected, false)
    }

    func testDataSharedWithAnotherCopyIsNotPreselected() throws {
        let app = try installedApp("Writer", id: "com.acme.writer")
        let copy = InstalledApp(url: try bundle("home/Downloads/Writer.app", id: "com.acme.writer"),
                                name: "Writer", bundleID: "com.acme.writer", size: 0)
        let agent = try write("home/Library/LaunchAgents/com.acme.writer.agent.plist", 0)
        try (["Program": app.url.path + "/Contents/MacOS/Agent"] as NSDictionary).write(to: agent)
        let items = try found(app, among: [app, copy], files: ["Caches/com.acme.writer/c", "Preferences/com.acme.writer.plist"])
        for key in ["Caches/com.acme.writer", "Preferences/com.acme.writer.plist"] {
            XCTAssertEqual(items[key]?.selected, false, key)
            XCTAssertNotNil(items[key]?.note, key)
        }
        // This agent starts a binary of the copy being removed, so it goes with it.
        XCTAssertEqual(items["LaunchAgents/com.acme.writer.agent.plist"]?.selected, true)
    }
}
