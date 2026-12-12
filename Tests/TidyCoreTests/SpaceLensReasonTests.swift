import XCTest
@testable import TidyCore

final class SpaceLensReasonTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/someone")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func node(_ path: String, dir: Bool = true, state: SpaceNode.State = .measured) -> SpaceNode {
        SpaceNode(url: URL(fileURLWithPath: path), size: 1_000, isDirectory: dir, isHidden: false, state: state)
    }

    private func reason(_ path: String, dir: Bool = true, opened: Date? = nil, cloud: Bool = false) -> SpaceReason? {
        SpaceLens.reason(for: node(path, dir: dir), home: home, now: now, lastOpened: { _ in opened }, inCloud: { _ in cloud })
    }

    func testSystemFoldersAreTheSystems() {
        XCTAssertEqual(reason("/System")?.kind, .system)
        XCTAssertEqual(reason("/Users/someone/Library/Keychains")?.kind, .system)
    }

    func testStandardFoldersAreTheUsersAndTheTrashIsTheTrash() {
        XCTAssertEqual(reason("/Users/someone/Documents")?.kind, .yours)
        XCTAssertEqual(reason("/Users/someone/.Trash")?.tool, "trashBin")
    }

    func testToolsThatKeepFilesNameTheirOwnCommandAndTheTidyMacTool() {
        let simulators = reason("/Users/someone/Library/Developer/CoreSimulator/Devices")
        XCTAssertEqual(simulators?.command, "xcrun simctl delete unavailable")
        XCTAssertEqual(simulators?.tool, "developerJunk")
        XCTAssertEqual(reason("/opt/homebrew")?.command, "brew cleanup")
        XCTAssertEqual(reason("/Users/someone/.ollama/models")?.tool, "aiClutter")
        XCTAssertEqual(reason("/Users/someone/Library/Application Support/MobileSync/Backup")?.tool, "deviceFiles")
        XCTAssertEqual(reason("/Users/someone/Library/Caches/com.example.app")?.kind, .rebuilds)
        XCTAssertEqual(reason("/Users/someone/Library/Containers/com.docker.docker/Data")?.command, "docker system prune")
    }

    func testGeneratedFoldersRebuild() {
        XCTAssertEqual(reason("/Users/someone/code/app/node_modules")?.kind, .rebuilds)
        XCTAssertEqual(reason("/Users/someone/code/app/target")?.kind, .rebuilds)
        // A file called like a build folder is only a file.
        XCTAssertNil(reason("/Users/someone/code/dist", dir: false))
    }

    func testAGitFolderIsNotSomethingToRebuild() {
        XCTAssertEqual(reason("/Users/someone/code/app/.git")?.kind, .yours)
    }

    func testICloudComesBeforeWhatTheFolderIs() {
        XCTAssertEqual(reason("/Users/someone/code/app/node_modules", cloud: true)?.kind, .cloud)
    }

    func testInstallersAndDownloadedArchives() {
        XCTAssertEqual(reason("/Users/someone/Downloads/App.dmg", dir: false)?.kind, .unused)
        XCTAssertEqual(reason("/Users/someone/Downloads/photos.zip", dir: false)?.kind, .unused)
        XCTAssertNil(reason("/Users/someone/code/photos.zip", dir: false))
    }

    func testOtherwiseItIsTheLastOpenedDate() {
        let old = now.addingTimeInterval(-400 * 86_400), recent = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(reason("/Users/someone/Movies/film.mov", dir: false, opened: old)?.kind, .unused)
        XCTAssertEqual(reason("/Users/someone/Movies/film.mov", dir: false, opened: recent)?.kind, .yours)
        XCTAssertNil(reason("/Users/someone/Movies/film.mov", dir: false, opened: nil))
    }

    func testItemsWithoutASizeHaveNoReason() {
        XCTAssertNil(SpaceLens.reason(for: node("/Users/someone/code", state: .unreadable), home: home, now: now,
                                      lastOpened: { _ in now }, inCloud: { _ in false }))
    }
}
