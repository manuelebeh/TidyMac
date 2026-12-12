import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Hidden in System Data

    func testSystemDataSizesItsFoldersAndSkipsSmallOnes() throws {
        _ = try write("Library/Caches/app/blob", 300_000)
        _ = try write("Library/Logs/app.log", 100_000)
        _ = try write(".ollama/models/blobs/sha256-1", 50_000)
        let caches = try XCTUnwrap(SystemData.entry(.caches, home: tmp, fullDiskAccess: false, minimum: 1))
        XCTAssertGreaterThanOrEqual(caches.size ?? 0, 400_000)
        XCTAssertNotNil(SystemData.entry(.localModels, home: tmp, fullDiskAccess: false, minimum: 1))
        // Nothing there, or less than the threshold: no row.
        XCTAssertNil(SystemData.entry(.developer, home: tmp, fullDiskAccess: false, minimum: 1))
        XCTAssertNil(SystemData.entry(.caches, home: tmp, fullDiskAccess: false))
    }

    func testDockerIsOnlyMeasuredWithFullDiskAccess() {
        let docker = tmp.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms")
        XCTAssertFalse(SystemData.developerFolders(home: tmp, fullDiskAccess: false).contains(docker))
        XCTAssertTrue(SystemData.developerFolders(home: tmp, fullDiskAccess: true).contains(docker))
    }

    /// A record shaped like macOS's: the model's description is a keyed archive inside the state file.
    func appleModelRecord(bytes: Int64, onDisk: Bool) throws -> Data {
        let descriptor: [String: Any] = ["downloadedFilesystemBytes": bytes, "isOnFilesystem": onDisk, "isPatch": false]
        let archive = try PropertyListSerialization.data(fromPropertyList: ["$archiver": "NSKeyedArchiver", "$objects": ["$null", descriptor]],
                                                         format: .binary, options: 0)
        let state: [String: Any] = ["SUCorePersistedStateContentsType": "SoftwareUpdateCorePersistedStateFile",
                                    "SUCorePersistedStatePolicySecureCodedObjectsFields": ["assetDescriptor": archive]]
        return try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    func testAppleModelsAddUpWhatMacOSRecordsByKind() throws {
        let records = tmp.appendingPathComponent("AutoAssetDescriptors")
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        func record(_ type: String, _ name: String, _ bytes: Int64, onDisk: Bool = true) throws {
            try appleModelRecord(bytes: bytes, onDisk: onDisk)
                .write(to: records.appendingPathComponent("AutoAssetDescriptors_Entry_com.apple.MobileAsset.UAF.\(type)_\(name)_1.0_0.state"))
        }
        try record("FM.GenerativeModels", "com.apple.fm.base", 6_000_000_000)
        try record("FM.GenerativeModels", "com.apple.fm.adapter", 500_000_000)
        try record("FM.GenerativeModels", "com.apple.fm.old", 9_000_000_000, onDisk: false)
        try record("FM.CodeLM", "com.apple.code", 5_200_000_000)
        try record("Siri.TextToSpeech", "com.apple.voice", 600_000_000)
        try Data("not a plist".utf8).write(to: records.appendingPathComponent("AutoAssetDescriptors_Entry_com.apple.MobileAsset.UAF.FM.Visual_x_0.state"))

        let parts = Dictionary(uniqueKeysWithValues: AppleModels.measure(records: records).map { ($0.kind, $0.bytes) })
        XCTAssertEqual(parts[.core], 6_500_000_000)
        XCTAssertEqual(parts[.code], 5_200_000_000)
        XCTAssertEqual(parts[.image], 0)
        XCTAssertEqual(parts.count, AppleModels.Kind.allCases.count)
        XCTAssertTrue(AppleModels.measure(records: tmp.appendingPathComponent("nowhere")).isEmpty)
    }

    func testDeviceFilesCountBackupsAndUpdates() throws {
        _ = try write("Library/Application Support/MobileSync/Backup/0000-1111/Manifest.db", 200_000)
        _ = try write("Library/iTunes/iPhone Software Updates/iPhone_27.2_Restore.ipsw", 300_000)
        let entry = try XCTUnwrap(SystemData.entry(.deviceFiles, home: tmp, fullDiskAccess: true, minimum: 1))
        XCTAssertGreaterThanOrEqual(entry.size ?? 0, 500_000)

        let updates = CleanupEngine.iosUpdates(home: tmp)
        XCTAssertEqual(updates.items.map(\.title), ["iPhone_27.2_Restore.ipsw"])
        XCTAssertEqual(updates.items.first?.subtitle, "iPhone Software Updates")
        XCTAssertTrue(CleanupEngine.iosUpdates(home: tmp.appendingPathComponent("nowhere")).isEmpty)
    }

    func testOnlyRestoreImagesAreOfferedAndNotLinksOrSharedFiles() throws {
        let fm = FileManager.default
        let idle = FileHolders(openFiles: [:], process: { _ in nil })
        _ = try write("Library/iTunes/iPhone Software Updates/a.ipsw", 20_000)
        _ = try write("Library/iTunes/iPad Software Updates/b.IPSW", 20_000)
        _ = try write("Library/iTunes/Apple TV Software Updates/c.ipsw", 20_000)
        _ = try write("Library/iTunes/iPhone Software Updates/notes.txt", 20_000)
        _ = try write("Library/iTunes/iPhone Software Updates/d.ipsw.part", 20_000)
        let shared = try write("Library/iTunes/iPhone Software Updates/shared.ipsw", 20_000)
        try fm.linkItem(at: shared, to: tmp.appendingPathComponent("Library/iTunes/iPhone Software Updates/second-name.ipsw"))
        try fm.createSymbolicLink(at: tmp.appendingPathComponent("Library/iTunes/iPhone Software Updates/link.ipsw"), withDestinationURL: shared)
        // Apple Configurator, two levels down; reading it needs Full Disk Access.
        _ = try write("Library/Group Containers/K36BKF7T3D.group.com.apple.configurator/Library/Caches/Firmware/e.ipsw", 20_000)
        _ = try write("Library/Group Containers/K36BKF7T3D.group.com.apple.other/f.ipsw", 20_000)

        let without = CleanupEngine.iosUpdates(home: tmp, holders: idle, fullDiskAccess: false)
        XCTAssertEqual(Set(without.items.map(\.title)), ["a.ipsw", "b.IPSW", "c.ipsw"])
        let with = CleanupEngine.iosUpdates(home: tmp, holders: idle, fullDiskAccess: true)
        XCTAssertEqual(Set(with.items.map(\.title)), ["a.ipsw", "b.IPSW", "c.ipsw", "e.ipsw"])
        XCTAssertEqual(with.items.first { $0.title == "e.ipsw" }?.subtitle, "Apple Configurator")
        XCTAssertTrue(with.items.allSatisfy { $0.level == .review })
    }

    func testAnImageSomethingHasOpenIsNotTicked() throws {
        let image = try write("Library/iTunes/iPhone Software Updates/a.ipsw", 20_000)
        let busy = FileHolders(openFiles: [RemovalGuard.physicalPath(image.path).lowercased(): "Finder"], process: { _ in nil })
        let item = try XCTUnwrap(CleanupEngine.iosUpdates(home: tmp, holders: busy, fullDiskAccess: false).items.first)
        XCTAssertEqual(item.badge, "In Use")
        XCTAssertFalse(item.selectedByDefault)
        XCTAssertNotNil(CacheSafety.openRefusal(for: image, category: "ios-updates", home: tmp, holders: { busy }))
    }

    func testIncompleteDownloadsWaitAWeekAndForTheirBrowser() throws {
        let fm = FileManager.default
        let idle = FileHolders(openFiles: [:], process: { _ in nil })
        let now = Date()
        let long = now.addingTimeInterval(-10 * 86_400)
        let files = ["old.crdownload", "fresh.crdownload", "open.part", "movie.download/Info.plist", "movie.download/movie.mp4", "done.zip", "notes.part.txt"]
        for f in files { _ = try write("Downloads/\(f)", 20_000) }
        let downloads = tmp.appendingPathComponent("Downloads")
        for f in ["old.crdownload", "open.part", "movie.download/Info.plist", "movie.download/movie.mp4", "movie.download"] {
            try fm.setAttributes([.modificationDate: long], ofItemAtPath: downloads.appendingPathComponent(f).path)
        }
        try fm.createSymbolicLink(at: downloads.appendingPathComponent("link.crdownload"), withDestinationURL: downloads.appendingPathComponent("done.zip"))
        _ = try write("Downloads/sub/deep.crdownload", 20_000)
        let open = FileHolders(openFiles: [RemovalGuard.physicalPath(downloads.appendingPathComponent("open.part").path).lowercased(): "Firefox"], process: { _ in nil })

        let group = CleanupEngine.incompleteDownloads(home: tmp, holders: open, now: now)
        XCTAssertEqual(group.id, "incomplete-downloads")
        let byTitle = Dictionary(uniqueKeysWithValues: group.items.map { ($0.title, $0) })
        XCTAssertEqual(Set(byTitle.keys), ["old.crdownload", "fresh.crdownload", "open.part", "movie.download"])
        XCTAssertEqual(byTitle["old.crdownload"]?.selectedByDefault, true)
        XCTAssertEqual(byTitle["movie.download"]?.selectedByDefault, true, "a package's files count, not only the folder")
        XCTAssertEqual(byTitle["fresh.crdownload"]?.selectedByDefault, false)
        XCTAssertEqual(byTitle["open.part"]?.selectedByDefault, false)
        XCTAssertEqual(byTitle["open.part"]?.badge, "In Use")
        // Getting it back means starting again: it is never "safe".
        XCTAssertTrue(group.items.allSatisfy { $0.level == .review })
        XCTAssertFalse(CleanupEngine.unattended.contains("incomplete-downloads"))
        // A file written into the package since the scan makes it fresh.
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: downloads.appendingPathComponent("movie.download/movie.mp4").path)
        let again = CleanupEngine.incompleteDownloads(home: tmp, holders: idle, now: now)
        XCTAssertEqual(again.items.first { $0.title == "movie.download" }?.selectedByDefault, false)
        XCTAssertTrue(CleanupEngine.incompleteDownloads(home: tmp.appendingPathComponent("nowhere"), holders: idle, now: now).isEmpty)
    }

    func testAFinishedOrUnfinishedDownloadIsNoFileToReview() throws {
        let downloads = Paths.home("Downloads")
        XCTAssertTrue(ClutterEngine.isIncompleteDownload(downloads.appendingPathComponent("a.crdownload")))
        XCTAssertTrue(ClutterEngine.isIncompleteDownload(downloads.appendingPathComponent("a.DOWNLOAD")))
        XCTAssertFalse(ClutterEngine.isIncompleteDownload(downloads.appendingPathComponent("a.zip")))
        XCTAssertFalse(ClutterEngine.isIncompleteDownload(downloads.appendingPathComponent("sub/a.part")))
        XCTAssertFalse(ClutterEngine.isIncompleteDownload(Paths.home("Documents/a.part")))
    }

    // MARK: What is left of the used space

    private func parts(_ kinds: [StorageBreakdown.Kind], each bytes: Int64 = 10) -> [StorageBreakdown.Part] {
        kinds.map { .init(kind: $0, bytes: bytes) }
    }

    func testTheRestIsSystemDataOnlyOnceEveryGroupIsMeasured() {
        let all = StorageBreakdown.Kind.allCases
        let split = StorageBreakdown.split(used: 100, parts: parts(all), expected: all)
        XCTAssertEqual(split.kind, .systemData)
        XCTAssertEqual(split.rest, 100 - 10 * Int64(all.count))
    }

    func testTheRestIsNotKnownWhileAGroupIsStillBeingSized() {
        let all = StorageBreakdown.Kind.allCases
        XCTAssertEqual(StorageBreakdown.split(used: 100, parts: [], expected: all).kind, .measuring)
        XCTAssertEqual(StorageBreakdown.split(used: 100, parts: parts([.applications]), expected: all).kind, .measuring)
    }

    func testWithoutFullDiskAccessTheRestAlsoHoldsWhatWasNotMeasured() {
        let expected = StorageBreakdown.kinds(fullDiskAccess: false)
        let split = StorageBreakdown.split(used: 100, parts: parts(expected), expected: expected)
        XCTAssertEqual(split.kind, .notMeasured)
        XCTAssertEqual(split.rest, 100 - 10 * Int64(expected.count))
    }

    func testMeasuredMoreThanUsedLeavesNoSystemData() {
        // Clones and compressed files take less room than their size: the groups can add up to more than the disk uses.
        let all = StorageBreakdown.Kind.allCases
        XCTAssertEqual(StorageBreakdown.split(used: 5, parts: parts(all, each: 10), expected: all).rest, 0)
    }

    func testGroupsAreSortedAndEmptyOnesLeftOut() {
        let split = StorageBreakdown.split(used: 100, parts: [
            .init(kind: .photos, bytes: 5), .init(kind: .documents, bytes: 0), .init(kind: .media, bytes: 9), .init(kind: .applications, bytes: 7)],
                                               expected: StorageBreakdown.Kind.allCases)
        XCTAssertEqual(split.parts.map { $0.kind }, [StorageBreakdown.Kind.media, .applications, .photos])
    }
}
