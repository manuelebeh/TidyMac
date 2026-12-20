import XCTest
@testable import TidyCore

final class UninstallerOtherPlacesTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func write(_ path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("data".utf8).write(to: url)
    }

    private func app(_ name: String, _ id: String) -> InstalledApp {
        InstalledApp(url: home.appendingPathComponent("Applications/\(name).app"), name: name, bundleID: id, size: 0)
    }

    private func leftovers(_ app: InstalledApp, installed: [InstalledApp] = [], fullDiskAccess: Bool = true) -> [Leftover] {
        Uninstaller.leftovers(for: app, installed: installed, home: home, system: home.appendingPathComponent("system"),
                              fullDiskAccess: fullDiskAccess)
    }

    func testAContainerNamedByAUUIDIsFoundByTheIDInside() throws {
        let container = "Library/Containers/" + UUID().uuidString
        try write(container + "/Data/file")
        try (["MCMMetadataIdentifier": "com.acme.writer"] as NSDictionary)
            .write(to: home.appendingPathComponent(container + "/.com.apple.containermanagerd.metadata.plist"))
        let writer = app("Writer", "com.acme.writer")
        XCTAssertEqual(leftovers(writer).map(\.kind), [.container])
        XCTAssertTrue(leftovers(writer, fullDiskAccess: false).isEmpty)
        XCTAssertTrue(leftovers(app("Reader", "com.other.reader")).isEmpty)
    }

    func testMachinesKeptElsewhereAreShownButNotPreselected() throws {
        try write(".local/share/containers/disk")
        let found = leftovers(app("Podman Desktop", "io.podmandesktop.PodmanDesktop"))
        XCTAssertEqual(found.map(\.url.lastPathComponent), ["containers"])
        XCTAssertEqual(found.map(\.selected), [false])
    }

    func testOnlyTheLastXcodeListsDeveloperDataAndNeverArchives() throws {
        try write("Library/Developer/Xcode/DerivedData/a")
        try write("Library/Developer/Xcode/Archives/a")
        let xcode = app("Xcode", "com.apple.dt.Xcode")
        let found = leftovers(xcode)
        XCTAssertEqual(found.map(\.url.lastPathComponent), ["DerivedData"])
        XCTAssertEqual(found.map(\.selected), [false])
        XCTAssertTrue(leftovers(xcode, installed: [app("Xcode-beta", "com.apple.dt.Xcode")]).isEmpty)
        XCTAssertTrue(leftovers(app("Pages", "com.apple.iWork.Pages")).isEmpty)
    }

    func testAnAppKnownToMacOSLeavesNoLeftovers() throws {
        try write("Library/Caches/com.acme.writer/a")
        let library = home.appendingPathComponent("Library")
        XCTAssertEqual(ApplicationsEngine.leftovers(installed: [], library: library, now: Date().addingTimeInterval(40 * 86_400)) { _ in false }.items.count, 1)
        XCTAssertTrue(ApplicationsEngine.leftovers(installed: [], library: library, now: Date().addingTimeInterval(40 * 86_400)) { _ in true }.items.isEmpty)
    }
}
