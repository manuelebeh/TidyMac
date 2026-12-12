import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Caches of IDE versions that are no longer installed

    /// An IDE app that says which folder is its own.
    @discardableResult
    private func ide(_ path: String, dataDirectory: String?) throws -> URL {
        let app = tmp.appendingPathComponent(path)
        let info = app.appendingPathComponent("Contents/Resources/product-info.json")
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = dataDirectory.map { "{\"name\":\"IDE\",\"dataDirectoryName\":\"\($0)\"}" } ?? "{\"name\":\"IDE\"}"
        try json.write(to: info, atomically: true, encoding: .utf8)
        return app
    }

    /// A cache folder with something in it, last written `days` ago.
    @discardableResult
    private func cacheFolder(_ path: String, days: Double = 90) throws -> URL {
        _ = try write("\(path)/index/data", 100)
        let folder = tmp.appendingPathComponent(path)
        let date = Date(timeIntervalSinceNow: -days * 86_400)
        for url in [folder.appendingPathComponent("index/data"), folder.appendingPathComponent("index"), folder] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        return folder
    }

    private var toolbox: URL { tmp.appendingPathComponent("Library/Application Support/JetBrains/Toolbox") }

    private func leftOver(installed: Set<String>?) -> [String] {
        OldIDECaches.candidates(library: tmp.appendingPathComponent("Library"), installed: installed).map { RemovalGuard.physicalPath($0.url.path) }
            .map { String($0.dropFirst(RemovalGuard.physicalPath(tmp.path).count + "/Library/".count)) }.sorted()
    }

    func testOnlyAVersionedIDEFolderNameCounts() {
        for name in ["PhpStorm2026.3", "IntelliJIdea2026.1", "AndroidStudio2026.2.3", "JetBrainsGateway2026.3"] {
            XCTAssertTrue(OldIDECaches.isVersionedName(name), name)
        }
        for name in ["Toolbox", "Daemon", "PhpStorm", "PhpStorm2026", "PhpStorm26.3", "2026.3", "PhpStorm2026.3.1.2", "PhpStorm2026.x", "Chrome"] {
            XCTAssertFalse(OldIDECaches.isVersionedName(name), name)
        }
    }

    func testAFolderIsOfferedOnlyWhenNoInstalledIDENamesIt() throws {
        let apps = [try ide("Applications/PhpStorm.app", dataDirectory: "PhpStorm2026.3"),
                    try ide("Applications/Android Studio.app", dataDirectory: "AndroidStudio2026.2.3")]
        for path in ["Caches/JetBrains/PhpStorm2026.3", "Caches/JetBrains/PhpStorm2025.1", "Caches/JetBrains/WebStorm2024.3",
                     "Logs/JetBrains/PhpStorm2025.1", "Logs/JetBrains/PhpStorm2026.3", "Caches/JetBrains/Toolbox", "Caches/JetBrains/Daemon",
                     "Caches/Google/AndroidStudio2026.2.3", "Caches/Google/AndroidStudio2025.3", "Caches/Google/Chrome", "Caches/Google/Chrome2024.1",
                     "Logs/Google/AndroidStudio2025.3"] {
            try cacheFolder("Library/" + path)
        }
        let installed = try XCTUnwrap(OldIDECaches.installedNames(apps: apps, toolbox: toolbox))
        XCTAssertEqual(installed, ["phpstorm2026.3", "androidstudio2026.2.3"])
        XCTAssertEqual(leftOver(installed: installed), ["Caches/Google/AndroidStudio2025.3", "Caches/JetBrains/PhpStorm2025.1",
                                                        "Caches/JetBrains/WebStorm2024.3", "Logs/Google/AndroidStudio2025.3", "Logs/JetBrains/PhpStorm2025.1"])
        // A folder name is compared the way the volume does.
        XCTAssertEqual(leftOver(installed: installed.union(["phpstorm2025.1", "webstorm2024.3", "androidstudio2025.3"])), [])
    }

    func testAFileThatIsNotAFolderOrIsALinkIsLeftAlone() throws {
        _ = try write("Library/Caches/JetBrains/PhpStorm2024.1", 10)
        let target = try cacheFolder("elsewhere/PhpStorm2023.1")
        try FileManager.default.createSymbolicLink(atPath: tmp.appendingPathComponent("Library/Caches/JetBrains/PhpStorm2023.1").path,
                                                   withDestinationPath: target.path)
        XCTAssertEqual(leftOver(installed: []), [])
    }

    func testTheToolboxsListAndItsOwnFolderNameTheIDEsToo() throws {
        let custom = try ide("Dev/IDEs/GoLand.app", dataDirectory: "GoLand2026.1")
        let inToolbox = try ide("Library/Application Support/JetBrains/Toolbox/apps/RustRover/ch-0/261.1/RustRover.app", dataDirectory: "RustRover2026.1")
        try FileManager.default.createDirectory(at: toolbox, withIntermediateDirectories: true)
        let state = "{\"version\":1,\"tools\":[{\"toolId\":\"GoLand\",\"installLocation\":\"\(custom.path)\"},{\"toolId\":\"gone\",\"installLocation\":\"\(tmp.path)/nowhere.app\"}]}"
        try state.write(to: toolbox.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(OldIDECaches.installedNames(apps: [], toolbox: toolbox), ["goland2026.1", "rustrover2026.1"])
        XCTAssertTrue(Paths.exists(inToolbox))
    }

    func testWhatCannotBeReadKeepsEveryFolder() throws {
        try cacheFolder("Library/Caches/JetBrains/WebStorm2024.3")
        let good = try ide("Applications/PhpStorm.app", dataDirectory: "PhpStorm2026.3")
        // An IDE that does not say its folder.
        let silent = try ide("Applications/Silent.app", dataDirectory: nil)
        XCTAssertNil(OldIDECaches.installedNames(apps: [good, silent], toolbox: toolbox))
        // A product-info.json that is not JSON.
        let broken = try ide("Applications/Broken.app", dataDirectory: "X2026.1")
        try "not json".write(to: broken.appendingPathComponent("Contents/Resources/product-info.json"), atomically: true, encoding: .utf8)
        XCTAssertNil(OldIDECaches.installedNames(apps: [broken], toolbox: toolbox))
        // A Toolbox list that is there but cannot be understood.
        try FileManager.default.createDirectory(at: toolbox, withIntermediateDirectories: true)
        try "{\"tools\": 3}".write(to: toolbox.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        XCTAssertNil(OldIDECaches.installedNames(apps: [good], toolbox: toolbox))
        XCTAssertEqual(leftOver(installed: nil), [])
        // An app that is not an IDE has no product-info.json and is no reason to doubt.
        try FileManager.default.removeItem(at: toolbox.appendingPathComponent("state.json"))
        let plain = tmp.appendingPathComponent("Applications/Plain.app")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        XCTAssertEqual(OldIDECaches.installedNames(apps: [good, plain], toolbox: toolbox), ["phpstorm2026.3"])
    }

    func testTheGroupTicksOnlyWhatNothingHasWrittenToForAMonthAndItsOwnerIsClosed() throws {
        try cacheFolder("Library/Caches/JetBrains/WebStorm2023.3", days: 90)
        try cacheFolder("Library/Caches/JetBrains/WebStorm2024.1", days: 5)
        try cacheFolder("Library/Logs/JetBrains/WebStorm2023.3", days: 90)
        let nobody = FileHolders(openFiles: [:], process: { _ in nil })
        func group(running: [AppTerminator.App]?, holders: FileHolders) -> [String: ResultItem] {
            let g = CleanupEngine.oldIDECaches(home: tmp, installed: ["phpstorm2026.3"], running: running, holders: holders)
            XCTAssertEqual(g.id, "old-ide-caches")
            return Dictionary(g.items.map { (Paths.abbreviate($0.url!.deletingLastPathComponent()) + "/" + $0.title, $0) }, uniquingKeysWith: { a, _ in a })
        }
        let closed = group(running: [], holders: nobody)
        XCTAssertEqual(closed.count, 3)
        let old = try XCTUnwrap(closed.first { $0.key.hasSuffix("Caches/JetBrains/WebStorm2023.3") }?.value)
        let recent = try XCTUnwrap(closed.first { $0.key.hasSuffix("WebStorm2024.1") }?.value)
        XCTAssertTrue(old.selectedByDefault)
        XCTAssertEqual(old.level, .safe)
        XCTAssertFalse(recent.selectedByDefault)
        XCTAssertEqual(recent.level, .review)
        XCTAssertFalse(CleanupEngine.unattended.contains("old-ide-caches"))

        // Any JetBrains app that is open: the folders are left for the person to check.
        let open = [AppTerminator.App(pid: 1, name: "PhpStorm", bundleID: "com.jetbrains.PhpStorm", bundleURL: nil)]
        XCTAssertEqual(group(running: open, holders: nobody).values.filter(\.selectedByDefault).count, 0)
        XCTAssertEqual(Set(group(running: open, holders: nobody).values.compactMap(\.badge)), ["In Use"])
        // The processes cannot be read.
        XCTAssertEqual(Set(group(running: nil, holders: nobody).values.compactMap(\.badge)), ["Not Checked"])
        // A process holds a file in one of them.
        let held = FileHolders(openFiles: [RemovalGuard.physicalPath(tmp.path).lowercased() + "/library/logs/jetbrains/webstorm2023.3/index/data": "java"],
                               process: { _ in nil })
        XCTAssertEqual(group(running: [], holders: held).values.filter(\.selectedByDefault).count, 1)
    }

    func testAFolderIsJudgedAgainBeforeItGoes() async throws {
        let folder = try cacheFolder("Library/Caches/JetBrains/WebStorm2023.3")
        let group = CleanupEngine.oldIDECaches(home: tmp, installed: [], running: [], holders: FileHolders(openFiles: [:], process: { _ in nil }))
        let items = group.items
        XCTAssertEqual(items.count, 1)
        let nobody = FileHolders(openFiles: [:], process: { _ in nil })
        func run(_ names: Set<String>?, fm: FileManager = .default) async -> ActionReport {
            await Executor.run(items, fm: fm, home: tmp, processes: { [] }, holders: { nobody }, ides: IDEData(installed: { _ in names }), space: nil)
        }
        // Installed since the scan.
        let installed = await run(["webstorm2023.3"])
        XCTAssertEqual(installed.failed.map(\.1), ["Changed since the scan"])
        let unread = await run(nil)
        XCTAssertEqual(unread.failed.map(\.1), ["Could not check which IDEs are installed"])
        XCTAssertTrue(Paths.exists(folder))
        // The IDE's family is open now.
        let open = [AppTerminator.App(pid: 1, name: "IntelliJ IDEA", bundleID: "com.jetbrains.intellij", bundleURL: nil)]
        let busy = await Executor.run(items, home: tmp, processes: { open }, holders: { nobody }, ides: IDEData(installed: { _ in [] }), space: nil)
        XCTAssertEqual(busy.failed.map(\.1), ["IntelliJ IDEA is open"])
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let done = await run([], fm: fm)
        XCTAssertEqual(done.succeeded.count, 1)
        XCTAssertFalse(Paths.exists(folder))
    }

    func testWholeJetBrainsFolderAndOneVersionInItAreTakenOnce() throws {
        let folder = try cacheFolder("Library/Caches/JetBrains/WebStorm2023.3")
        let whole = tmp.appendingPathComponent("Library/Caches/JetBrains")
        let parent = ResultItem.file(whole, size: 100)
        let child = try XCTUnwrap(CleanupEngine.oldIDECaches(home: tmp, installed: [], running: [], holders: FileHolders(openFiles: [:], process: { _ in nil })).items.first)
        XCTAssertEqual(child.url.map { RemovalGuard.physicalPath($0.path) }, RemovalGuard.physicalPath(folder.path))
        XCTAssertEqual(ResultItem.distinct([child, parent]).compactMap(\.url), [whole])
    }
}
