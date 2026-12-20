import XCTest
@testable import TidyCLI
@testable import TidyCore

final class ScanReportTests: XCTestCase {
    /// `timedOut` is given: by default the report reads a count the whole test process shares.
    private func report(_ items: [ResultItem], fullDiskAccess: Bool = true, timedOut: Bool = false) -> ScanReport {
        let group = ResultGroup(id: "g", title: "Group", description: "About", symbol: "trash", items: items)
        return ScanReport(module: "cleanup", groups: [group], fullDiskAccess: fullDiskAccess, duration: 1.24, version: nil, timedOut: timedOut)
    }

    /// Scripts read this: a change here is a change of `schema_version`.
    func testJSONShape() throws {
        let item = ResultItem(id: "a", title: "Cache", size: 5, url: URL(fileURLWithPath: "/nowhere/Cache"),
                              action: .trash(URL(fileURLWithPath: "/nowhere/Cache")))
        XCTAssertEqual(try Output.json(report([item])), """
        {
          "command" : "scan",
          "duration_seconds" : 1.2,
          "full_disk_access" : true,
          "groups" : [
            {
              "description" : "About",
              "id" : "g",
              "items" : [
                {
                  "action" : "trash",
                  "admin" : false,
                  "badge" : null,
                  "id" : "a",
                  "keeping" : null,
                  "level" : "review",
                  "path" : "/nowhere/Cache",
                  "paths" : [
                    "/nowhere/Cache"
                  ],
                  "preselected" : true,
                  "removal" : "trash",
                  "size_bytes" : 5,
                  "subtitle" : null,
                  "title" : "Cache"
                }
              ],
              "title" : "Group",
              "total_bytes" : 5
            }
          ],
          "module" : "cleanup",
          "preselected_bytes" : 5,
          "safe_bytes" : 0,
          "scan_status" : "complete",
          "schema_version" : 1,
          "total_bytes" : 5,
          "version" : null
        }
        """)
    }

    func testEveryActionSaysWhatItDoes() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let command = Command("/usr/bin/true")
        let cases: [(ItemAction, name: String, removal: String, admin: Bool)] = [
            (.trash(url), "trash", "trash", false),
            (.trashFiles([url]), "trash_files", "trash", false),
            (.trashDuplicate(url, keeping: url, digest: ""), "trash_duplicate", "trash", false),
            (.delete(url), "delete", "delete", false),
            (.adminDelete(url), "admin_delete", "delete", true),
            (.homebrewUninstall(app: url, cask: HomebrewCask(token: "x", prefix: url)), "homebrew_uninstall", "delete", false),
            (.deleteSnapshot(uuid: "u", name: "n"), "delete_snapshot", "delete", false),
            (.prune(command, tool: "uv", root: url), "prune", "delete", false),
            (.run(command, admin: true), "run", "none", true),
            (.removeLaunchItem(url, admin: false), "remove_launch_item", "trash", false),
            (.removeLoginItem(name: "x", path: "/x"), "remove_login_item", "none", false),
            (.open(url), "open", "none", false),
        ]
        for expected in cases {
            let item = report([ResultItem(title: "x", action: expected.0)]).groups[0].items[0]
            XCTAssertEqual(item.action, expected.name)
            XCTAssertEqual(item.removal, expected.removal, expected.name)
            XCTAssertEqual(item.admin, expected.admin, expected.name)
        }
    }

    func testOnlyPreselectedBytesAreCountedAsSuch() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let report = report([ResultItem(id: "a", title: "a", size: 5, action: .trash(url)),
                             ResultItem(id: "b", title: "b", size: 7, action: .trash(url), selectedByDefault: false)])
        XCTAssertEqual(report.totalBytes, 12)
        XCTAssertEqual(report.preselectedBytes, 5)
    }

    func testEachItemSaysItsLevel() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let report = report([ResultItem(id: "a", title: "a", size: 5, action: .trash(url), selectedByDefault: false, costsNothing: true),
                             ResultItem(id: "b", title: "b", size: 7, action: .delete(url), costsNothing: true)])
        XCTAssertEqual(report.groups[0].items.map(\.level), ["safe", "review"])
        XCTAssertEqual(report.safeBytes, 5)
        XCTAssertTrue(report.text.contains("safe · to the Trash"))
        XCTAssertTrue(report.text.contains("review · deleted for good"))
    }

    func testAScanThatLeftSomethingOutIsPartial() {
        let report = report([], timedOut: true)
        XCTAssertEqual(report.scanStatus, "partial")
        XCTAssertTrue(report.text.contains("part of it took too long"))
    }

    func testScanWithoutFullDiskAccessIsPartial() {
        let report = report([], fullDiskAccess: false)
        XCTAssertEqual(report.scanStatus, "partial")
        XCTAssertTrue(report.text.contains("Partial scan"))
    }

    func testTextDropsControlCharactersFromNames() {
        let item = ResultItem(title: "evil\u{1b}[2J\nname", action: .open(URL(fileURLWithPath: "/nowhere")))
        let text = report([item]).text
        XCTAssertFalse(text.contains("\u{1b}"))
        XCTAssertTrue(text.contains("evil?[2J?name"))
    }
}
