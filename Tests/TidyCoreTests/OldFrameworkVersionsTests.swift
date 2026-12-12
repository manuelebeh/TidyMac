import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Old Chromium versions

    private var nobody: FileHolders { FileHolders(openFiles: [:], process: { _ in nil }) }

    /// An app with a framework, one folder per version name and `Current` pointing at `current`.
    @discardableResult
    private func chromiumApp(_ name: String = "Brave", versions: [String], current: String?) throws -> URL {
        let app = tmp.appendingPathComponent("Apps/\(name).app")
        let versionsFolder = app.appendingPathComponent("Contents/Frameworks/\(name) Framework.framework/Versions")
        for v in versions { _ = try write("Apps/\(name).app/Contents/Frameworks/\(name) Framework.framework/Versions/\(v)/engine", 20_000) }
        if let current {
            try FileManager.default.createSymbolicLink(atPath: versionsFolder.appendingPathComponent("Current").path, withDestinationPath: current)
        }
        return app
    }

    private func later(_ url: URL, by seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: seconds)], ofItemAtPath: url.path)
    }

    func testOnlyChromiumBuildsBesideCurrentAreOld() throws {
        let app = try chromiumApp(versions: ["150.0.1.2", "151.0.1.3", "A", "1.2.3", "148.0.0.1"], current: "151.0.1.3")
        let versions = app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions")
        try FileManager.default.createSymbolicLink(atPath: versions.appendingPathComponent("149.0.0.0").path, withDestinationPath: "150.0.1.2")
        for (v, age) in [("151.0.1.3", -1_000.0), ("150.0.1.2", -2_000), ("148.0.0.1", -3_000), ("A", -3_000), ("1.2.3", -3_000)] {
            try later(versions.appendingPathComponent(v), by: age)
        }
        XCTAssertEqual(Set(OldFrameworkVersions.candidates(in: app).map(\.lastPathComponent)), ["150.0.1.2", "148.0.0.1"])
        // Electron and Sparkle name theirs `A` or `B`.
        let electron = try chromiumApp("Slack", versions: ["A", "B"], current: "B")
        XCTAssertTrue(OldFrameworkVersions.candidates(in: electron).isEmpty)
    }

    func testAnUpdateWaitingForTheNextLaunchStays() throws {
        let app = try chromiumApp(versions: ["150.0.1.2", "151.0.1.3", "152.0.0.1", "153.0.0.1"], current: "151.0.1.3")
        let versions = app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions")
        try later(versions.appendingPathComponent("151.0.1.3"), by: -1_000)
        try later(versions.appendingPathComponent("152.0.0.1"), by: -500)
        try later(versions.appendingPathComponent("153.0.0.1"), by: -100)
        try later(versions.appendingPathComponent("150.0.1.2"), by: -2_000)
        XCTAssertEqual(Set(OldFrameworkVersions.candidates(in: app).map(\.lastPathComponent)), ["150.0.1.2", "152.0.0.1"])
    }

    func testWhatCannotBeReadKeepsTheWholeFramework() throws {
        // No `Current`, `Current` pointing at nothing, or at itself.
        XCTAssertTrue(OldFrameworkVersions.candidates(in: try chromiumApp("A1", versions: ["150.0.1.2", "151.0.1.3"], current: nil)).isEmpty)
        XCTAssertTrue(OldFrameworkVersions.candidates(in: try chromiumApp("A2", versions: ["150.0.1.2", "151.0.1.3"], current: "999.0.0.0")).isEmpty)
        XCTAssertTrue(OldFrameworkVersions.candidates(in: try chromiumApp("A3", versions: ["150.0.1.2"], current: "Current")).isEmpty)
        XCTAssertTrue(OldFrameworkVersions.candidates(in: tmp.appendingPathComponent("Apps/Missing.app")).isEmpty)
    }

    func testOldVersionsOfAnOpenAppAreNotTicked() throws {
        let app = try chromiumApp(versions: ["150.0.1.2", "151.0.1.3"], current: "151.0.1.3")
        let open = [AppTerminator.App(pid: 1, name: "Brave", bundleID: "com.brave.browser", bundleURL: app)]
        func item(_ running: [AppTerminator.App]?, _ holders: FileHolders? = nil) throws -> ResultItem {
            try XCTUnwrap(CleanupEngine.oldChromiumVersions(apps: [app], running: running, holders: holders ?? nobody, home: tmp).items.first)
        }
        let closed = try item([])
        XCTAssertEqual(closed.title, "Brave 150.0.1.2")
        XCTAssertTrue(closed.selectedByDefault)
        XCTAssertEqual(closed.level, .safe)
        XCTAssertEqual(closed.removal, .trash)
        XCTAssertGreaterThanOrEqual(closed.size ?? 0, 20_000)
        XCTAssertEqual(try item(open).badge, "In Use")
        XCTAssertFalse(try item(open).selectedByDefault)
        XCTAssertEqual(try item(nil).badge, "Not Checked")
        XCTAssertFalse(try item(nil).selectedByDefault)
        let file = app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions/150.0.1.2/engine")
        let busy = FileHolders(openFiles: [RemovalGuard.physicalPath(file.path).lowercased(): "helper"], process: { _ in nil })
        XCTAssertEqual(try item([], busy).badge, "In Use")
        XCTAssertFalse(CleanupEngine.unattended.contains("old-chromium"))
    }

    func testAnOldVersionIsCheckedAgainRightBeforeItGoes() async throws {
        let app = try chromiumApp(versions: ["150.0.1.2", "151.0.1.3"], current: "151.0.1.3")
        let items = CleanupEngine.oldChromiumVersions(apps: [app], running: [], holders: nobody, home: tmp).items
        let version = app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions/150.0.1.2")
        let open = [AppTerminator.App(pid: 1, name: "Brave", bundleID: nil, bundleURL: app)]

        let refused = await Executor.run(items, home: tmp, processes: { open }, holders: { self.nobody }, space: nil)
        XCTAssertEqual(refused.failed.map(\.1), ["Brave is open"])
        XCTAssertTrue(Paths.exists(version))
        let unknown = await Executor.run(items, home: tmp, processes: { nil }, holders: { self.nobody }, space: nil)
        XCTAssertEqual(unknown.failed.map(\.1), ["Could not check whether its app is open"])

        // `Current` now points at the folder that was scanned: it is the one in use.
        let link = app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions/Current")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "150.0.1.2")
        let moved = await Executor.run(items, home: tmp, processes: { [] }, holders: { self.nobody }, space: nil)
        XCTAssertEqual(moved.failed.map(\.1), ["Changed since the scan"])
        XCTAssertTrue(Paths.exists(version))

        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "151.0.1.3")
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let done = await Executor.run(items, fm: fm, home: tmp, processes: { [] }, holders: { self.nobody }, space: nil)
        XCTAssertEqual(done.succeeded.count, 1)
        XCTAssertFalse(Paths.exists(version))
        XCTAssertTrue(Paths.exists(app.appendingPathComponent("Contents/Frameworks/Brave Framework.framework/Versions/151.0.1.3/engine")))
    }

    func testOnlyAVersionFolderOfAnAppInApplicationsMayGoToTheTrash() {
        let home = tmp.path
        let base = "/Applications/Brave.app/Contents/Frameworks/Brave Framework.framework/Versions"
        XCTAssertTrue(RemovalGuard.isTrashable(URL(fileURLWithPath: base + "/150.0.1.2"), home: home))
        for path in [base + "/A", base + "/Current", base + "/150.0.1.2/engine", base, "/Applications/Brave.app/Contents/Frameworks/Brave Framework.framework/Versions/150.0.1",
                     "/Applications/Sub/Brave.app/Contents/Frameworks/Brave Framework.framework/Versions/150.0.1.2",
                     "/Applications/Brave.app/Contents/Frameworks/Helper.framework/Versions/150.0.1.2",
                     "/Applications/Brave.app/Contents/Resources/Brave Framework.framework/Versions/150.0.1.2",
                     "/Library/Brave.app/Contents/Frameworks/Brave Framework.framework/Versions/150.0.1.2"] {
            XCTAssertFalse(RemovalGuard.isTrashable(URL(fileURLWithPath: path), home: home), path)
        }
    }
}
