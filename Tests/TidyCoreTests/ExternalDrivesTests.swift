import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Finder files on external drives

    private func plist(_ values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    private var good: [String: Any] {
        ["Internal": false, "BusProtocol": "USB", "WritableVolume": true, "FilesystemType": "exfat"]
    }

    private func drive(_ format: String = "exfat") -> ExternalDrives.Volume {
        ExternalDrives.Volume(url: tmp.appendingPathComponent("Drive"), format: format)
    }

    @discardableResult
    private func side(_ path: String, magic: [UInt8] = [0x00, 0x05, 0x16, 0x07]) throws -> URL {
        let url = tmp.appendingPathComponent("Drive/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(magic + [UInt8](repeating: 0, count: 60)).write(to: url)
        return url
    }

    @discardableResult
    private func finderFile(_ path: String) throws -> URL {
        try side(path, magic: [0, 0, 0, 1] + Array("Bud1".utf8))
    }

    private func names(_ urls: [URL]) -> [String] {
        let prefix = RemovalGuard.physicalPath(tmp.path) + "/Drive/"
        return urls.map { String(RemovalGuard.physicalPath($0.path).dropFirst(prefix.count)) }.sorted()
    }

    func testOnlyAnExternalWritableDriveOfItsOwnCounts() throws {
        let url = URL(fileURLWithPath: "/Volumes/Stick")
        XCTAssertEqual(ExternalDrives.decide(plist: try plist(good), url: url), ExternalDrives.Volume(url: url, format: "exfat"))
        func changed(_ key: String, _ value: Any?) throws -> Data {
            var values = good
            values[key] = value
            return try plist(values)
        }
        XCTAssertNil(ExternalDrives.decide(plist: try changed("Internal", true), url: url))
        XCTAssertNil(ExternalDrives.decide(plist: try changed("Internal", nil), url: url))
        XCTAssertNil(ExternalDrives.decide(plist: try changed("Internal", "false"), url: url))
        for bus in ["Disk Image", "SMB", "NFS", "AFP", "CIFS", "WebDAV", ""] { XCTAssertNil(ExternalDrives.decide(plist: try changed("BusProtocol", bus), url: url), bus) }
        XCTAssertNil(ExternalDrives.decide(plist: try changed("BusProtocol", nil), url: url))
        XCTAssertNil(ExternalDrives.decide(plist: try changed("WritableVolume", false), url: url))
        XCTAssertNil(ExternalDrives.decide(plist: try changed("FilesystemType", nil), url: url))
        XCTAssertNil(ExternalDrives.decide(plist: Data("not a plist".utf8), url: url))
    }

    func testTheDriveIsLookedThroughForFinderFilesOnly() throws {
        try side("._orphan")
        try side("sub/deep/._orphan2")
        _ = try write("Drive/with", 5)
        try side("._with")
        try finderFile(".DS_Store")
        try finderFile("sub/.DS_Store")
        // Not what their names say, or not in reach.
        try side("._notappledouble", magic: [1, 2, 3, 4])
        try side("._.DS_Store_like", magic: [9, 9, 9, 9])
        try side(".Trashes/501/._trashed")
        try finderFile(".Trashes/501/.DS_Store")
        try side(".Spotlight-V100/._index")
        try side("pkg.app/Contents/._inside")
        try FileManager.default.createSymbolicLink(atPath: tmp.appendingPathComponent("Drive/._link").path, withDestinationPath: tmp.appendingPathComponent("Drive/._orphan").path)
        let found = try XCTUnwrap(ExternalDrives.find(in: drive()))
        XCTAssertEqual(names(found.orphans), ["._orphan", "sub/deep/._orphan2"])
        XCTAssertEqual(names(found.companions), ["._with"])
        XCTAssertEqual(names(found.finderFiles), [".DS_Store", "sub/.DS_Store"])
        XCTAssertTrue(found.temporary.isEmpty)
    }

    func testTemporaryItemsAreOfferedOnlyAfterAWeek() throws {
        try side(".TemporaryItems/old/file")
        try side(".TemporaryItems/new/file")
        let oldFolder = tmp.appendingPathComponent("Drive/.TemporaryItems/old")
        for url in [oldFolder.appendingPathComponent("file"), oldFolder] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -9 * 86_400)], ofItemAtPath: url.path)
        }
        let found = try XCTUnwrap(ExternalDrives.find(in: drive()))
        XCTAssertEqual(names(found.temporary), [".TemporaryItems/old"])
    }

    func testADriveWithTooManyFilesOffersNothing() throws {
        for i in 0..<30 { try side("a/._f\(i)") }
        XCTAssertNil(ExternalDrives.find(in: drive(), limit: 10))
        let groups = ExternalDrives.groups(volumes: [drive()], limit: 10)
        XCTAssertEqual(groups.first?.items.map(\.title), ["Drive"])
        XCTAssertEqual(groups.first?.items.first?.action, .open(drive().url))
    }

    func testTheGroupDeletesForGoodAndTicksOnlyWhatCarriesNothing() throws {
        try side("._orphan")
        _ = try write("Drive/with", 5)
        try side("._with")
        try finderFile(".DS_Store")
        func ticked(_ format: String) throws -> [String: Bool] {
            let group = try XCTUnwrap(ExternalDrives.groups(volumes: [drive(format)]).first)
            XCTAssertEqual(group.id, "external-drives")
            for item in group.items {
                XCTAssertEqual(item.removal, .delete)
                XCTAssertEqual(item.level, .review)
                XCTAssertFalse(CleanupEngine.unattended.contains(group.id))
            }
            return Dictionary(uniqueKeysWithValues: group.items.map { ($0.id.split(separator: ":").last.map(String.init)!, $0.selectedByDefault) })
        }
        XCTAssertEqual(try ticked("exfat"), ["orphans": true, "finder": true, "companions": false])
        XCTAssertEqual(try ticked("apfs"), ["orphans": true, "finder": true, "companions": true])
        XCTAssertEqual(try ticked("msdos")["companions"], false)
    }

    func testOnlyFinderFilesOnADriveMayGoForGood() {
        for path in ["/Volumes/Stick/.DS_Store", "/Volumes/Stick/a/b/._photo.jpg", "/Volumes/Stick/.TemporaryItems/folders.501/x"] {
            XCTAssertTrue(ExternalDrives.mayGoForGood(path), path)
        }
        for path in ["/Volumes/Stick/photo.jpg", "/Volumes/Stick/._", "/Volumes/Stick/.TemporaryItems", "/Volumes/Stick/.Trashes/501/._x",
                     "/Volumes/Stick/.Trashes/501/.DS_Store", "/Volumes/Stick/.Spotlight-V100/.DS_Store", "/Volumes/Stick/.fseventsd/._a",
                     "/Volumes/.DS_Store", "/Volumes", "/Users/me/Library/._x", "/Library/Caches/._x", "/Volumes/Stick/._x/readme"] {
            XCTAssertFalse(ExternalDrives.mayGoForGood(path), path)
        }
        // The guard says yes to the text, and nothing else is deleted for good because of it.
        XCTAssertNil(RemovalGuard.refusal(for: URL(fileURLWithPath: "/Volumes/Stick/a/._x"), permanent: true))
        XCTAssertNotNil(RemovalGuard.refusal(for: URL(fileURLWithPath: "/Volumes/Stick/a/x.txt"), permanent: true))
    }

    func testTheDriveIsJudgedAgainBeforeAnythingGoes() {
        let url = URL(fileURLWithPath: "/Volumes/Stick/a/._x")
        // Not an external drive any more (or never): the startup disk's name is a link to "/".
        XCTAssertEqual(ExternalDrives.refusal(for: url, isExternal: { _ in false }), "Not an external drive any more")
        XCTAssertEqual(ExternalDrives.refusal(for: URL(fileURLWithPath: "/Volumes/Stick/a/photo.jpg"), isExternal: { _ in true }), "Protected folder")
        // On an external drive, but the file is not there or is no AppleDouble file any more.
        XCTAssertEqual(ExternalDrives.refusal(for: url, isExternal: { _ in true }), "Changed since the scan")
        XCTAssertEqual(ExternalDrives.refusal(for: URL(fileURLWithPath: "/Volumes/Stick/.TemporaryItems/x"), isExternal: { _ in true }), "Changed since the scan")
    }

    func testNothingOutsideADriveIsDeletedByThisAction() async throws {
        let orphan = try side("._orphan")
        let group = try XCTUnwrap(ExternalDrives.groups(volumes: [drive()]).first)
        let report = await Executor.run(group.items, home: tmp, processes: { [] }, drives: ExternalVolumes(isExternal: { _ in true }), space: nil)
        XCTAssertTrue(report.succeeded.isEmpty)
        XCTAssertEqual(report.failed.map(\.1), ["Protected folder"])
        XCTAssertTrue(Paths.exists(orphan))
    }
}
