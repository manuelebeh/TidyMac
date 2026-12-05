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

    func testAppRecentDocumentsAreOffered() throws {
        let folder = "\(sharedLists)/com.apple.LSSharedFileList.ApplicationRecentDocuments"
        _ = try write("\(folder)/com.acme.app.sfl3", 100)
        _ = try write("\(folder)/com.acme.app.plist", 100)
        _ = try write("\(folder)/nested.sfl3/blob", 100)
        let items = offeredLists()
        XCTAssertEqual(items.map(\.title), ["com.acme.app"])
        XCTAssertEqual(items.first?.selectedByDefault, false)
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
