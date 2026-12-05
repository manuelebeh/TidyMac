import XCTest
@testable import TidyCore

/// Uninstalling one app must leave what several apps live off.
extension TidyCoreTests {
    private func sharedApp(_ name: String, id: String) throws -> InstalledApp {
        InstalledApp(url: try bundle("home/Applications/\(name).app", id: id), name: name, bundleID: id, size: 0)
    }

    /// What was found, as paths under the fake home or the fake system's Library.
    private func sharedFound(_ app: InstalledApp, among installed: [InstalledApp], files: [String],
                             appGroups: @escaping (URL) -> Set<String> = { _ in [] }) throws -> Set<String> {
        for f in files { _ = try write(f, 10) }
        let bases = ["home", "sys"].map { tmp.appendingPathComponent($0).resolvingSymlinksInPath().path + "/Library/" }
        let all = Uninstaller.leftovers(for: app, installed: installed, home: tmp.appendingPathComponent("home"),
                                        system: tmp.appendingPathComponent("sys"), appGroups: appGroups)
        return Set(all.map { found in
            bases.reduce(found.url.resolvingSymlinksInPath().path) { $0.replacingOccurrences(of: $1, with: "") }
        })
    }

    func testSoundLibrariesNeverOffered() throws {
        // Named so that the library folders match by name.
        for name in ["GarageBand", "Logic"] {
            let app = try sharedApp(name, id: "org.example.\(name)")
            XCTAssertEqual(try sharedFound(app, among: [app], files: ["sys/Library/Application Support/\(name)/Instruments/piano"]), [])
        }
    }

    func testVendorFolderStaysWhileAnotherAppOfTheVendorIsInstalled() throws {
        let hub = try sharedApp("JetBrains", id: "com.jetbrains.toolbox"), idea = try sharedApp("Idea", id: "com.jetbrains.intellij")
        let files = ["home/Library/Application Support/JetBrains/Idea2025.2/options"]
        XCTAssertEqual(try sharedFound(hub, among: [hub, idea], files: files), [])
        XCTAssertEqual(try sharedFound(idea, among: [hub, idea], files: files), ["Application Support/JetBrains/Idea2025.2"])
        XCTAssertEqual(try sharedFound(hub, among: [hub], files: files), ["Application Support/JetBrains"])
    }

    func testGroupContainerAnotherAppDeclaresStays() throws {
        let tool = try sharedApp("Tool", id: "com.acme.tool"), other = try sharedApp("Other", id: "com.acme.other")
        let files = ["home/Library/Group Containers/TEAM123.com.acme.tool.shared/x",
                     "home/Library/Group Containers/TEAM123.com.acme.tool/x"]
        let found = try sharedFound(tool, among: [tool, other], files: files) {
            $0 == other.url ? ["TEAM123.com.acme.tool.shared"] : []
        }
        XCTAssertEqual(found, ["Group Containers/TEAM123.com.acme.tool"])
    }

    func testAppGroupsOfAnUnsignedBundleAreEmpty() throws {
        let app = try sharedApp("Plain", id: "com.acme.plain")
        XCTAssertEqual(Uninstaller.declaredAppGroups(of: app.url), [])
    }
}
