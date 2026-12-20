import XCTest
@testable import TidyCore

final class LeftoverAgeTests: XCTestCase {
    private var home: URL!
    private var library: URL { home.appendingPathComponent("Library") }
    private let now = Date()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("LeftoverAge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: library.appendingPathComponent("Caches"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    /// A folder of an app that is gone, with `file` written `days` ago and the folder itself as old as the file.
    @discardableResult
    private func folder(_ id: String, file: String = "data", days: Double, folderDays: Double? = nil) throws -> URL {
        let dir = library.appendingPathComponent("Caches/\(id)")
        let path = dir.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: path)
        try age(path, days: days)
        for d in [path.deletingLastPathComponent(), dir] { try age(d, days: folderDays ?? days) }
        return dir
    }

    private func age(_ url: URL, days: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
    }

    private func names(trashed: Set<String> = []) -> [String] {
        ApplicationsEngine.leftovers(installed: [], library: library, fullDiskAccess: true,
                                     trashed: trashed, now: now, isRegistered: { _ in false }).items.compactMap { $0.url?.lastPathComponent }.sorted()
    }

    func testOnlyWhatNothingWroteToForAMonthIsListed() throws {
        try folder("com.acme.old", days: 45)
        try folder("com.acme.recent", days: 3)
        XCTAssertEqual(names(), ["com.acme.old"])
    }

    func testAFreshFileDeepInAnOldFolderKeepsItOut() throws {
        // The folders' own dates are old: only the file says it is in use.
        try folder("com.acme.busy", file: "a/b/c/data", days: 2, folderDays: 90)
        XCTAssertEqual(names(), [])
    }

    func testAFolderThatCannotBeReadIsNotListed() throws {
        let dir = try folder("com.acme.locked", days: 60)
        let inner = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try age(inner, days: 60); try age(dir, days: 60)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: inner.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inner.path) }
        XCTAssertEqual(names(), [])
    }

    func testTheFilesOfAnAppInTheTrashAreListedAtOnce() throws {
        try folder("com.acme.thrown", days: 0.1)
        try folder("com.acme.thrown.helper", days: 0.1)
        try folder("com.acme.other", days: 0.1)
        XCTAssertEqual(names(trashed: ["com.acme.thrown"]), ["com.acme.thrown", "com.acme.thrown.helper"])
    }

    func testTheTrashIsReadForTheIDsOfItsApps() throws {
        let trash = home.appendingPathComponent(".Trash")
        let app = trash.appendingPathComponent("Gone.app/Contents")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": "Com.Acme.Gone"]
        try (plist as NSDictionary).write(to: app.appendingPathComponent("Info.plist"))
        try FileManager.default.createDirectory(at: trash.appendingPathComponent("notes"), withIntermediateDirectories: true)
        XCTAssertEqual(ApplicationsEngine.trashedIDs(trash: trash), ["com.acme.gone"])
        XCTAssertTrue(ApplicationsEngine.trashedIDs(trash: home.appendingPathComponent("missing")).isEmpty)
    }

    func testQuietnessStopsAtTheFirstRecentFile() throws {
        let dir = try folder("com.acme.size", days: 60)
        XCTAssertEqual(FileAge.isQuiet(dir, for: 30 * 86_400, now: now), true)
        try Data("y".utf8).write(to: dir.appendingPathComponent("new"))
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: dir.appendingPathComponent("new").path)
        XCTAssertEqual(FileAge.isQuiet(dir, for: 30 * 86_400, now: now), false)
        XCTAssertNil(FileAge.isQuiet(home.appendingPathComponent("missing"), for: 1, now: now))
    }
}
