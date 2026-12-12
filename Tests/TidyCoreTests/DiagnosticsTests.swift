import XCTest
@testable import TidyCore

final class DiagnosticsTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    private func info(location: DiagnosticInfo.Location = .applications, version: String? = "7.7.7") -> DiagnosticInfo {
        DiagnosticInfo(version: version, build: version == nil ? nil : "42", macOS: "15.1.0", modelIdentifier: "Mac16,8", architecture: "arm64",
                       runsUnderRosetta: false, location: location, installedByHomebrew: true, fullDiskAccess: false,
                       notifications: "allowed", checksDaily: true, installsAutomatically: false, opensAtLogin: true,
                       showsInMenuBar: true, keepsDockIcon: false, language: "fr", commandLineToolLinked: true,
                       storageTotal: 500_000_000_000, storageAvailable: 120_000_000_000, memoryTotal: 16_000_000_000,
                       memoryPressure: "normal", driveHealth: "S.M.A.R.T. verified")
    }

    func testTextHoldsWhatAMaintainerNeeds() {
        let text = info().text
        for expected in ["7.7.7 (42)", "15.1.0", "Mac16,8, arm64", "/Applications", "installed as a cask", "fr",
                         "Full Disk Access   no", "Notifications      allowed", "Open at Login      yes", "120 GB free of 500 GB",
                         "S.M.A.R.T. verified", "pressure normal"] {
            XCTAssertTrue(text.contains(expected), "missing \(expected) in\n\(text)")
        }
    }

    func testADevelopmentBuildSaysSo() {
        XCTAssertTrue(info(location: .development, version: nil).text.contains("development build"))
    }

    func testRosettaAndUnreadValuesAreLeftOutOrNamed() {
        var d = info()
        d.runsUnderRosetta = true; d.notifications = nil; d.opensAtLogin = nil
        let text = d.text
        XCTAssertTrue(text.contains("running under Rosetta"))
        XCTAssertFalse(text.contains("Notifications"))
        XCTAssertFalse(text.contains("Open at Login"))
    }

    func testLocationIsOnlyACategory() {
        let cases: [(String, DiagnosticInfo.Location)] = [
            ("/Applications/TidyMac.app", .applications),
            ("/Users/someone/Applications/TidyMac.app", .userApplications),
            ("/Users/someone/Downloads/TidyMac.app", .otherFolder),
            ("/Volumes/TidyMac 7.7.7/TidyMac.app", .diskImage),
            ("/private/var/folders/xx/AppTranslocation/ABC/d/TidyMac.app", .translocated),
        ]
        for (path, expected) in cases {
            XCTAssertEqual(DiagnosticInfo.location(of: URL(fileURLWithPath: path), hasBundleID: true, home: home), expected, path)
        }
        XCTAssertEqual(DiagnosticInfo.location(of: URL(fileURLWithPath: "/Users/someone/dev/.build/debug"), hasBundleID: false, home: home), .development)
    }

    func testNothingPrivateReachesTheText() {
        // Every category, including the one that comes from a path with a user name in it.
        for place in [DiagnosticInfo.Location.userApplications, .otherFolder, .diskImage, .translocated, .development] {
            let text = info(location: place).text
            XCTAssertFalse(text.contains("someone"))
            XCTAssertFalse(text.contains("/Users"))
            XCTAssertFalse(text.contains("/Volumes"))
        }
    }

    func testReadingThisMacGivesAReport() {
        let text = DiagnosticInfo.current().text
        XCTAssertTrue(text.contains("macOS"))
        XCTAssertFalse(text.contains(NSHomeDirectory()))
    }
}
