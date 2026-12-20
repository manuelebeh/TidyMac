import XCTest
@testable import TidyCore

/// Uninstalling a Safari web app takes its own container, never the one every web app shares.
extension TidyCoreTests {
    private static let uuidA = "1BDF9435-19A0-4F95-9721-5D410D15648F", uuidB = "7C1E2A44-5B0F-4C57-8E7B-0F6A3D9B2A10"

    private func webApp(_ name: String, uuid: String, templateUUID: String? = nil, template: String = "com.apple.Safari.WebApp") throws -> InstalledApp {
        let url = tmp.appendingPathComponent("home/Applications/\(name).app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let id = "com.apple.Safari.WebApp.\(uuid)"
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "AAPL",
                                   "LSTemplateApplication": true,
                                   "LSTemplateApplicationParameters": ["CFBundleIdentifier": template, "TemplateAppUUID": templateUUID ?? uuid]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        return InstalledApp(url: url, name: name, bundleID: id, size: 0)
    }

    /// The container every web app shares, with the folders of the given web apps in it.
    private func shareData(of uuids: [String]) throws {
        let shared = "home/Library/Containers/com.apple.Safari.WebApp/Data"
        _ = try write("\(shared)/Library/Preferences/shared.plist", 10)
        for u in uuids {
            _ = try write("\(shared)/Library/Containers/com.apple.Safari.WebApp.\(u)/Data/Library/WebKit/site", 10)
            _ = try write("\(shared)/tmp/WebApp/com.apple.Safari.WebApp.\(u)/cache", 10)
        }
    }

    private func found(_ app: InstalledApp, installed: [InstalledApp], fullDiskAccess: Bool = true) -> Set<String> {
        let home = tmp.appendingPathComponent("home")
        let base = home.resolvingSymlinksInPath().path + "/Library/"
        return Set(Uninstaller.leftovers(for: app, installed: installed, home: home, system: tmp.appendingPathComponent("sys"),
                                         fullDiskAccess: fullDiskAccess)
            .map { $0.url.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "") })
    }

    private var sharedPrefix: String { "Containers/com.apple.Safari.WebApp/Data/" }

    func testUninstallingAWebAppTakesItsOwnFoldersOnly() throws {
        let a = try webApp("Netflix", uuid: Self.uuidA), b = try webApp("Chat", uuid: Self.uuidB)
        try shareData(of: [Self.uuidA, Self.uuidB])
        _ = try write("home/Library/Preferences/com.apple.Safari.WebApp.\(Self.uuidA).plist", 10)
        let id = "com.apple.Safari.WebApp.\(Self.uuidA)"
        XCTAssertEqual(found(a, installed: [a, b]), [
            sharedPrefix + "Library/Containers/\(id)", sharedPrefix + "tmp/WebApp/\(id)", "Preferences/\(id).plist",
        ])
    }

    func testTheSharedContainerItselfIsNeverOffered() throws {
        let a = try webApp("Netflix", uuid: Self.uuidA)
        try shareData(of: [Self.uuidA])
        let all = found(a, installed: [a])
        XCTAssertFalse(all.contains("Containers/com.apple.Safari.WebApp"))
        XCTAssertFalse(all.contains { $0.hasSuffix("shared.plist") || $0 == sharedPrefix + "Library/Containers" || $0 == sharedPrefix + "tmp/WebApp" })
    }

    func testWithoutFullDiskAccessTheSharedContainerIsNotRead() throws {
        let a = try webApp("Netflix", uuid: Self.uuidA)
        try shareData(of: [Self.uuidA])
        XCTAssertEqual(found(a, installed: [a], fullDiskAccess: false), [])
    }

    func testABundleThatOnlyBorrowsTheIDIsNotAWebApp() throws {
        let wrongUUID = try webApp("Fake", uuid: Self.uuidA, templateUUID: Self.uuidB)
        let wrongTemplate = try webApp("Other", uuid: Self.uuidA, template: "com.example.template")
        try shareData(of: [Self.uuidA])
        XCTAssertNil(SafariWebApps.uuid(of: wrongUUID))
        XCTAssertNil(SafariWebApps.uuid(of: wrongTemplate))
        XCTAssertEqual(found(wrongUUID, installed: [wrongUUID]), [])
    }

    func testSafariItselfStillHasNoLeftovers() throws {
        let safari = InstalledApp(url: try bundle("home/Applications/Safari.app", id: "com.apple.Safari"), name: "Safari", bundleID: "com.apple.Safari", size: 0)
        try shareData(of: [Self.uuidA])
        XCTAssertEqual(found(safari, installed: [safari]), [])
    }

    func testDataOfARemovedWebAppShowsAsALeftover() throws {
        let b = try webApp("Chat", uuid: Self.uuidB)
        try shareData(of: [Self.uuidA, Self.uuidB])
        let library = tmp.appendingPathComponent("home/Library")
        let items = ApplicationsEngine.leftovers(installed: [b], library: library, fullDiskAccess: true, now: Date().addingTimeInterval(40 * 86_400)) { _ in false }.items
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.url?.lastPathComponent.hasSuffix(Self.uuidA) == true && !$0.selectedByDefault })
        // A web app macOS still knows, or none at all without Full Disk Access, leaves nothing to offer.
        XCTAssertTrue(ApplicationsEngine.leftovers(installed: [b], library: library, fullDiskAccess: true, now: Date().addingTimeInterval(40 * 86_400)) { _ in true }.items.isEmpty)
        XCTAssertTrue(ApplicationsEngine.leftovers(installed: [b], library: library, fullDiskAccess: false, now: Date().addingTimeInterval(40 * 86_400)) { _ in false }.items.isEmpty)
    }

    func testTheFoldersOfAWebAppCanGoToTheTrash() throws {
        let a = try webApp("Netflix", uuid: Self.uuidA)
        try shareData(of: [Self.uuidA])
        let home = tmp.appendingPathComponent("home")
        for l in Uninstaller.leftovers(for: a, installed: [a], home: home, system: tmp.appendingPathComponent("sys"), fullDiskAccess: true) {
            XCTAssertNil(RemovalGuard.refusal(for: l.url, home: home), l.url.path)
        }
    }
}
