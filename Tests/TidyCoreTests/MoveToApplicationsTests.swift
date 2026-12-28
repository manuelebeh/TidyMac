import XCTest
@testable import TidyCore

/// "Move to Applications" as the window asks for it.
final class MoveToApplicationsTests: XCTestCase {
    private var tmp: URL!
    private var applications: URL { tmp.appendingPathComponent("Applications") }
    private var bundle: URL { tmp.appendingPathComponent("Downloads/Tidy Test.app") }

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: applications.path)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Copying the app, and waiting for a password, would otherwise freeze the window.
    @MainActor
    func testTheMoveLeavesTheMainThread() async throws {
        let onMain = Cancellation.Unchecked<[Bool]>([])
        let moved = try await MoveToApplications.install(bundle, to: applications, trash: { url in
            onMain.value.append(Thread.isMainThread)
            try FileManager.default.removeItem(at: url)
        }, asAdministrator: { _, _ in throw MoveToApplications.Failure.needsAdministrator })
        XCTAssertEqual(moved.path, applications.appendingPathComponent("Tidy Test.app").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
        XCTAssertEqual(onMain.value, [false], "the original goes to the Trash, off the main thread")
    }

    @MainActor
    func testAFolderThatCannotBeWrittenGoesThroughTheAdministrator() async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: applications.path)
        let asked = Cancellation.Unchecked<[URL]>([]), onMain = Cancellation.Unchecked(true)
        let moved = try await MoveToApplications.install(bundle, to: applications, trash: { _ in XCTFail("nothing goes to the Trash") },
                                                         asAdministrator: { from, to in
            asked.value = [from, to]; onMain.value = Thread.isMainThread
            return to
        })
        XCTAssertEqual(asked.value, [bundle, applications])
        XCTAssertEqual(moved, applications)
        XCTAssertFalse(onMain.value)
    }
}
