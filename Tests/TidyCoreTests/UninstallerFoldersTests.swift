import XCTest
@testable import TidyCore

final class UninstallerFoldersTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UninstallerFolders-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testOnlyFoldersInHomeOrOnDrivesCanBeSearched() {
        let home = Paths.home
        XCTAssertTrue(Uninstaller.canSearch(home.appendingPathComponent("Games"), home: home))
        XCTAssertTrue(Uninstaller.canSearch(URL(fileURLWithPath: "/Volumes/Backup/Apps"), home: home))
        XCTAssertFalse(Uninstaller.canSearch(home, home: home))
        XCTAssertFalse(Uninstaller.canSearch(URL(fileURLWithPath: "/System/Applications"), home: home))
        XCTAssertFalse(Uninstaller.canSearch(URL(fileURLWithPath: "/"), home: home))
    }

    func testAppsInAddedFoldersAndDrivesAreListed() throws {
        let fm = FileManager.default
        let home = root.appendingPathComponent("home"), extra = home.appendingPathComponent("Games")
        let drive = root.appendingPathComponent("Drive/Applications")
        for app in [extra.appendingPathComponent("Chess.app"), drive.appendingPathComponent("Paint.app")] {
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
        }
        let names = Uninstaller.installedApps(home: home, system: root.appendingPathComponent("system"), extraFolders: [extra], drives: [drive]).map(\.name)
        XCTAssertEqual(Set(names), ["Chess", "Paint"])
    }

    func testStartupDiskLinkedUnderVolumesIsNotListedTwice() throws {
        let fm = FileManager.default
        let system = root.appendingPathComponent("system"), home = root.appendingPathComponent("home")
        try fm.createDirectory(at: system.appendingPathComponent("Applications/OBS.app"), withIntermediateDirectories: true)
        // /Volumes/Macintosh HD is a link to "/", so its Applications folder is /Applications again.
        let volumes = system.appendingPathComponent("Volumes")
        try fm.createDirectory(at: volumes, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: volumes.appendingPathComponent("Macintosh HD"), withDestinationURL: system)
        let apps = Uninstaller.installedApps(home: home, system: system, extraFolders: [])
        XCTAssertEqual(apps.map(\.name), ["OBS"])
    }

    func testAppsOfAnotherMacOSAreNotListed() throws {
        let fm = FileManager.default
        let system = root.appendingPathComponent("system"), home = root.appendingPathComponent("home")
        let volumes = system.appendingPathComponent("Volumes")
        func app(_ path: String) throws { try fm.createDirectory(at: volumes.appendingPathComponent(path), withIntermediateDirectories: true) }
        try app("Plain/Applications/Paint.app")
        // Another macOS: its system volume, and the data volume that goes with it.
        try app("Other macOS/Applications/Old.app")
        try app("Other macOS/System/Library/CoreServices")
        try Data().write(to: volumes.appendingPathComponent("Other macOS/System/Library/CoreServices/SystemVersion.plist"))
        try app("Other macOS - Data/Applications/Older.app")
        try app("Other macOS - Data/private/var/db/dslocal")
        let names = Uninstaller.installedApps(home: home, system: system, extraFolders: []).map(\.name)
        XCTAssertEqual(names, ["Paint"])
    }
}
