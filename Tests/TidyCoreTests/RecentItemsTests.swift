import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Recent items lists

    private var sharedLists: String { "Library/Application Support/com.apple.sharedfilelist" }

    private func offeredLists() -> [ResultItem] {
        ProtectionEngine.recentItemsLists(library: tmp.appendingPathComponent("Library"))
    }

    func testOnlyRecentListsAreOffered() throws {
        let never = ["com.apple.LSSharedFileList.FavoriteItems.sfl3", "com.apple.LSSharedFileList.FavoriteVolumes.sfl3",
                     "com.apple.LSSharedFileList.ProjectsItems.sfl3", "com.apple.LSSharedFileList.iCloudItems.sfl3",
                     "com.apple.LSSharedFileList.RecentDocumentsBackup.sfl3", "RecentDocuments.sfl3", "Other.sfl3"]
        let recent = ["com.apple.LSSharedFileList.RecentApplications.sfl", "com.apple.LSSharedFileList.RecentDocuments.sfl2",
                      "com.apple.LSSharedFileList.RecentServers.sfl3", "com.apple.LSSharedFileList.RecentHosts.sfl4"]
        for name in never + recent { _ = try write("\(sharedLists)/\(name)", 100) }
        let items = offeredLists()
        XCTAssertEqual(items.compactMap { $0.url?.lastPathComponent }.sorted(), recent.sorted())
        XCTAssertTrue(items.allSatisfy { !$0.selectedByDefault })
    }

    func testAppRecentDocumentsShareOneRow() throws {
        let folder = "\(sharedLists)/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        let one = try write("\(folder)/com.acme.app.sfl3", 100)
        let two = try write("\(folder)/com.other.app.sfl4", 100)
        _ = try write("\(folder)/com.acme.app.plist", 100)
        _ = try write("\(folder)/nested.sfl3/blob", 100)
        let items = offeredLists()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.selectedByDefault, false)
        guard case .trashFiles(let files)? = items.first?.action else { return XCTFail("expected the lists themselves") }
        XCTAssertEqual(files.map(\.lastPathComponent), [one.lastPathComponent, two.lastPathComponent])
        XCTAssertEqual(AppTerminator.removedURLs(items), files, "the quit sheet sees every file")
    }

    func testEveryFileOfAGroupedRowIsChecked() async throws {
        let outside = try write("outside/kept.sfl3", 100)
        let home = tmp.appendingPathComponent("home")
        let gone = home.appendingPathComponent("gone.sfl3")
        let item = ResultItem(title: "lists", action: .trashFiles([gone, outside]), selectedByDefault: false)
        let report = await Executor.run([item], home: home, processes: { [] })
        XCTAssertEqual(report.failed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testOnlyARemovedListRestartsTheListService() throws {
        let folder = tmp.appendingPathComponent(sharedLists)
        let kept = try write("\(sharedLists)/kept.sfl4", 100)
        let gone = folder.appendingPathComponent("gone.sfl4")
        func item(_ action: ItemAction) -> ResultItem { ResultItem(title: "list", action: action) }
        XCTAssertTrue(Executor.removesSharedList([item(.trash(gone))]))
        XCTAssertTrue(Executor.removesSharedList([item(.trashFiles([kept, gone]))]), "part of a row was removed")
        XCTAssertFalse(Executor.removesSharedList([item(.trash(kept))]), "nothing was removed")
        XCTAssertFalse(Executor.removesSharedList([item(.trash(tmp.appendingPathComponent("other.sfl4")))]))
    }

    func testLinkedListsAreNotOffered() throws {
        let favorites = try write("\(sharedLists)/com.apple.LSSharedFileList.FavoriteItems.sfl3", 100)
        let folder = favorites.deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("com.apple.LSSharedFileList.RecentDocuments.sfl3"), withDestinationURL: favorites)
        // The per-app folder itself being a link back to this one must not expose the favorites either.
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("com.apple.LSSharedFileList.ApplicationRecentDocuments"), withDestinationURL: folder)
        XCTAssertEqual(offeredLists().map(\.title), [])
    }

    func testMissingListFolderOffersNothing() {
        XCTAssertTrue(offeredLists().isEmpty)
    }
}
