import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Mail attachments

    private var mailDownloads: String { "Library/Containers/com.apple.mail/Data/Library/Mail Downloads" }
    private var mailApp: AppTerminator.App { .init(pid: 1, name: "Mail", bundleID: "com.apple.mail", bundleURL: nil) }

    private func date(_ url: URL, created: Date, modified: Date? = nil) throws {
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.modificationDate: modified ?? created], ofItemAtPath: url.path)
    }

    /// The folder Mail writes for one opened attachment: the copy and its folder, born together `days` ago.
    @discardableResult
    private func opened(_ folder: String, days: Double = 60, edited: Bool = false, beside: String? = nil) throws -> URL {
        let born = Date().addingTimeInterval(-days * 86_400)
        let file = try write("\(mailDownloads)/\(folder)/report.pdf", 10_000)
        try date(file, created: born, modified: edited ? born.addingTimeInterval(3600) : born)
        if let beside { _ = try write("\(mailDownloads)/\(folder)/\(beside)", 100) }
        try date(file.deletingLastPathComponent(), created: born)
        return file
    }

    private func offeredAttachments(running: [AppTerminator.App]? = []) -> [ResultItem] {
        CleanupEngine.mailAttachments(library: tmp.appendingPathComponent("Library"), running: running, now: Date()).items
    }

    func testUntouchedMailCopyIsPreselectedOnlyWithMailClosed() throws {
        try opened("A")
        let item = try XCTUnwrap(offeredAttachments().first)
        XCTAssertEqual(item.title, "report.pdf", "named after the file, not its folder")
        XCTAssertEqual(item.url?.lastPathComponent, "A")
        XCTAssertTrue(item.selectedByDefault)
        XCTAssertNil(item.badge)
        guard case .trash = item.action else { return XCTFail("must go to the Trash") }
        XCTAssertEqual(offeredAttachments(running: [mailApp]).map(\.selectedByDefault), [false])
        XCTAssertEqual(offeredAttachments(running: nil).map(\.selectedByDefault), [false], "unknown is not closed")
        XCTAssertFalse(CleanupEngine.unattended.contains("mail"))
    }

    func testAnExtensionInsideMailDoesNotMakeItOpen() throws {
        try opened("A")
        let mail = URL(fileURLWithPath: "/System/Applications/Mail.app")
        let appex = mail.appendingPathComponent("Contents/PlugIns/MailCacheDelete.appex")
        let helper = [AppTerminator.App(pid: 7, name: "MailCacheDelete", bundleID: "com.apple.mail.CacheDelete", bundleURL: appex),
                      AppTerminator.App(pid: 7, name: "Mail", bundleID: "com.apple.mail", bundleURL: mail)]
        XCTAssertEqual(offeredAttachments(running: helper).map(\.selectedByDefault), [true])
        let open = AppTerminator.App(pid: 8, name: "Mail", bundleID: "com.apple.mail", bundleURL: mail)
        XCTAssertEqual(offeredAttachments(running: helper + [open]).map(\.selectedByDefault), [false])
    }

    func testEditedMailCopyIsNeverPreselected() throws {
        try opened("A", edited: true)
        let items = offeredAttachments()
        XCTAssertEqual(items.map(\.selectedByDefault), [false])
        XCTAssertEqual(items.first?.badge, "Modified")
    }

    func testFileSavedBesideAMailCopyKeepsIt() throws {
        try opened("A", beside: "~$report.docx")
        try opened("B", beside: ".hidden")
        let items = offeredAttachments()
        XCTAssertEqual(items.map(\.selectedByDefault), [false, false])
        XCTAssertEqual(items.map(\.badge), ["Modified", "Modified"])
    }

    func testMailFolderChangedLaterKeepsItsCopy() throws {
        let file = try opened("A")
        // A file saved beside it and removed again still moves the folder's own date.
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(offeredAttachments().map(\.selectedByDefault), [false])
    }

    func testRecentMailCopyIsNotPreselected() throws {
        try opened("A", days: 5)
        let items = offeredAttachments()
        XCTAssertEqual(items.map(\.selectedByDefault), [false])
        XCTAssertNil(items.first?.badge)
    }

    func testLinkedMailFolderIsNotPreselected() throws {
        let file = try opened("A")
        let outside = tmp.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: file.deletingLastPathComponent(), to: outside)
        try FileManager.default.createSymbolicLink(at: tmp.appendingPathComponent("\(mailDownloads)/A"), withDestinationURL: outside)
        XCTAssertFalse(offeredAttachments().contains(where: \.selectedByDefault))
    }

    func testHardLinkedMailCopyIsNotPreselected() throws {
        let file = try opened("A")
        try FileManager.default.linkItem(at: file, to: tmp.appendingPathComponent("kept.pdf"))
        XCTAssertEqual(offeredAttachments().map(\.selectedByDefault), [false])
    }

    // MARK: XProtect

    private func fakeXProtect(_ name: String, key: String, version: String) throws {
        let info = try write("XProtect/\(name)/Contents/Info.plist", 0)
        try (NSDictionary(dictionary: [key: version])).write(to: info)
    }

    func testXProtectVersionsAreReadFromItsBundles() throws {
        try fakeXProtect("XProtect.app", key: "CFBundleShortVersionString", version: "171")
        try fakeXProtect("XProtect.bundle", key: "CFBundleVersion", version: "5377")
        let found = ProtectionEngine.xprotect(root: tmp.appendingPathComponent("XProtect"))
        XCTAssertEqual(found, .init(engine: "171", definitions: "5377"))
        XCTAssertEqual(ProtectionEngine.xprotectItem(found).badge, "On")
        XCTAssertTrue(ProtectionEngine.xprotectItem(found).isInformation)
        XCTAssertTrue(ProtectionEngine.securityGroup(results: allProtectionsOn, xprotect: found).isEmpty)
    }

    func testMissingXProtectNeedsAttention() {
        let missing = ProtectionEngine.xprotect(root: tmp.appendingPathComponent("XProtect"))
        XCTAssertFalse(missing.isInstalled)
        let items = ProtectionEngine.securityGroup(results: allProtectionsOn, xprotect: missing).items
        XCTAssertEqual(items.map(\.id), ["security:xprotect"])
        XCTAssertEqual(items.first?.badge, "Unknown")
        XCTAssertEqual(items.first?.isInformation, false)
        XCTAssertEqual(items.first?.selectedByDefault, false)
    }

    private var allProtectionsOn: [String: Shell.Result] {
        ["gatekeeper": "assessments enabled", "filevault": "FileVault is On.", "firewall": "Firewall is enabled. (State = 1)",
         "sip": "System Integrity Protection status: enabled."].mapValues { Shell.Result(status: 0, output: $0) }
    }
}
