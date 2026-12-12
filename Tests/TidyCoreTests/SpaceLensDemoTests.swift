import XCTest
@testable import TidyCore

final class SpaceLensDemoTests: XCTestCase {
    func testTheDemoListsItsHomeFolderLargestFirst() {
        let nodes = SpaceLensDemo.children(of: SpaceLensDemo.home)
        XCTAssertFalse(nodes.isEmpty)
        XCTAssertEqual(nodes.map(\.size), nodes.map(\.size).sorted(by: >))
        XCTAssertTrue(nodes.allSatisfy { $0.url.path.hasPrefix("/Users/demo/") })
    }

    func testTheDemoShowsEveryKindOfState() {
        let all = SpaceLensDemo.children(of: SpaceLensDemo.home) + SpaceLensDemo.children(of: SpaceLensDemo.home.appendingPathComponent("Library"))
            + SpaceLensDemo.children(of: SpaceLensDemo.home.appendingPathComponent("Movies"))
        let states = Set(all.map(\.state))
        XCTAssertEqual(states, [.measured, .partial, .unreadable, .waitingForPermission])
        XCTAssertTrue(all.contains { $0.sharedBytes > 0 && $0.size == 0 })
    }

    func testAFolderWaitingForPermissionIsSizedOnceAnswered() {
        func music(_ answered: Bool) -> SpaceNode? {
            SpaceLensDemo.children(of: SpaceLensDemo.home, answered: answered).first { $0.name == "Music" }
        }
        XCTAssertEqual(music(false)?.state, .waitingForPermission)
        XCTAssertEqual(music(true)?.state, .measured)
        XCTAssertGreaterThan(music(true)?.size ?? 0, 0)
    }

    func testRemovedItemsLeaveTheListAndNothingElseChanges() {
        let before = SpaceLensDemo.children(of: SpaceLensDemo.home)
        let gone = before[0].url
        let after = SpaceLensDemo.children(of: SpaceLensDemo.home, removed: [gone])
        XCTAssertEqual(after.count, before.count - 1)
        XCTAssertFalse(after.contains { $0.url == gone })
    }

    func testFoldersOutsideTheDemoAreEmptyAndNothingIsRead() {
        XCTAssertTrue(SpaceLensDemo.children(of: URL(fileURLWithPath: NSHomeDirectory())).isEmpty)
        XCTAssertTrue(SpaceLensDemo.children(of: URL(fileURLWithPath: "/Users/demo/../../etc")).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: SpaceLensDemo.home.path))
    }

    func testTheDemoHasReasonsWithFixedDates() {
        let movies = SpaceLensDemo.children(of: SpaceLensDemo.home.appendingPathComponent("Movies"))
        let wedding = movies.first { $0.name == "wedding-2023.mov" }
        XCTAssertEqual(wedding.flatMap(SpaceLensDemo.reason(for:))?.kind, .unused)
        let developer = SpaceLensDemo.children(of: SpaceLensDemo.home.appendingPathComponent("Developer/shop-web"))
        XCTAssertEqual(developer.first { $0.name == "node_modules" }.flatMap(SpaceLensDemo.reason(for:))?.kind, .rebuilds)
    }

    func testTheDemoStreamEndsWithTheFullList() async {
        var last: [SpaceNode] = []
        for await list in SpaceLensDemo.childrenProgressively(of: SpaceLensDemo.home) { last = list }
        XCTAssertEqual(last.map(\.url), SpaceLensDemo.children(of: SpaceLensDemo.home).map(\.url))
    }
}
