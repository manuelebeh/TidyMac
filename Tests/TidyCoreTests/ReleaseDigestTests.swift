import XCTest
@testable import TidyCore

final class ReleaseDigestTests: XCTestCase {
    func testTheDigestOfTheArchiveIsReadAndChecked() throws {
        let link = "https://github.com/manuelebeh/TidyMac/releases/download/v2/TidyMac-2.zip"
        let json = """
        {"tag_name":"v2","html_url":"https://github.com/manuelebeh/TidyMac/releases/tag/v2",
         "assets":[{"name":"TidyMac-2.zip","browser_download_url":"\(link)",
         "digest":"sha256:2CF24DBA5FB0A30E26E83B2AC5B9E29E1B161E5C1FA7425E73043362938B9824"}]}
        """
        let release = try XCTUnwrap(SelfUpdate.parse(Data(json.utf8)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("hello".utf8).write(to: file)
        XCTAssertTrue(UpdateInstaller.matches(file, digest: release.digest))
        XCTAssertFalse(UpdateInstaller.matches(file, digest: "00"))
        XCTAssertTrue(UpdateInstaller.matches(file, digest: nil))
    }
}
