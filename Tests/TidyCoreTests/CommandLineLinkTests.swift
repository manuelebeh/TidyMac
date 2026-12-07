import XCTest
@testable import TidyCore

final class CommandLineLinkTests: XCTestCase {
    private let fm = FileManager.default
    private var tmp: URL!
    private var link: URL!

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        link = tmp.appendingPathComponent(".local/bin/tidymac")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: tmp) }

    /// An app bundle with a tool in it.
    private func bundle(_ folder: String) throws -> URL {
        let bundle = tmp.appendingPathComponent("\(folder)/TidyMac.app")
        let tool = bundle.appendingPathComponent("Contents/Helpers/tidymac")
        try fm.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return bundle
    }

    func testInstallsTheLinkAndItsFolder() throws {
        let tool = try XCTUnwrap(CommandLineLink.tool(in: try bundle("a")))
        XCTAssertEqual(CommandLineLink.state(tool: tool, link: link), .absent)
        try CommandLineLink.install(tool: tool, link: link)
        XCTAssertEqual(CommandLineLink.state(tool: tool, link: link), .installed)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), tool.path)
    }

    func testALinkToAnotherCopyIsReplaced() throws {
        let old = try XCTUnwrap(CommandLineLink.tool(in: try bundle("old")))
        let new = try XCTUnwrap(CommandLineLink.tool(in: try bundle("new")))
        try CommandLineLink.install(tool: old, link: link)
        // Even once that copy is gone.
        try fm.removeItem(at: tmp.appendingPathComponent("old"))
        XCTAssertEqual(CommandLineLink.state(tool: new, link: link), .elsewhere)
        try CommandLineLink.install(tool: new, link: link)
        XCTAssertEqual(CommandLineLink.state(tool: new, link: link), .installed)
    }

    func testWhatIsNotOursStays() throws {
        let tool = try XCTUnwrap(CommandLineLink.tool(in: try bundle("a")))
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: link)
        XCTAssertEqual(CommandLineLink.state(tool: tool, link: link), .occupied)
        XCTAssertThrowsError(try CommandLineLink.install(tool: tool, link: link))
        XCTAssertEqual(try String(contentsOf: link, encoding: .utf8), "mine")

        try fm.removeItem(at: link)
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "/usr/bin/true")
        XCTAssertThrowsError(try CommandLineLink.install(tool: tool, link: link))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), "/usr/bin/true")
    }

    func testACopyWithoutAToolOffersNothing() throws {
        XCTAssertNil(CommandLineLink.tool(in: tmp.appendingPathComponent("TidyMac.app")))
        XCTAssertEqual(CommandLineLink.state(tool: nil, link: link), .unavailable)
    }
}
