import XCTest
@testable import TidyCore

/// A test that forgets to pass its own home folder must not read, or remove, anything of the real one.
final class FixtureHomeTests: XCTestCase {
    func testTestsDoNotSeeTheRealHome() throws {
        let real = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertNotEqual(Paths.home.path, real)
        XCTAssertFalse(Paths.home.path.hasPrefix(real + "/"), "the fixture home must not sit inside the real one")
        XCTAssertEqual(Paths.library.path, Paths.home.path + "/Library")
        // Empty but for what the run made: nothing of the person's.
        let names = try FileManager.default.contentsOfDirectory(atPath: Paths.home.path)
        XCTAssertEqual(names, ["Library"])
    }

    func testAnEngineThatIsNotGivenAHomeFindsNothing() async {
        XCTAssertEqual(Paths.abbreviate(Paths.home("Downloads/a")), "~/Downloads/a")
        let found = await CleanupEngine.groups(ids: ["user-cache", "user-logs", "xcode", "trash"]).flatMap(\.items)
        let real = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(found.compactMap(\.url).map(\.path).filter { $0.hasPrefix(real + "/") }, [])
    }
}
