import XCTest
@testable import TidyCore

final class UninstallerSystemAppTests: XCTestCase {
    func testAnAppLinkedFromTheSealedVolumeIsNotOffered() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let applications = tmp.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: applications.appendingPathComponent("Own.app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let linked = applications.appendingPathComponent("Calculator.app")
        try FileManager.default.createSymbolicLink(atPath: linked.path, withDestinationPath: "/System/Applications/Calculator.app")

        let apps = Uninstaller.installedApps(home: tmp.appendingPathComponent("home"), system: tmp, extraFolders: [], drives: [])
        XCTAssertEqual(apps.map(\.name), ["Own"])
        XCTAssertNil(Uninstaller.app(at: linked))
    }
}
