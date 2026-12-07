import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Automations with nobody watching

    private func rule(_ categories: [String], _ mode: Automations.Mode = .auto) -> Automations.Rule {
        Automations.Rule(name: "A", trigger: .driveConnected, categories: categories, mode: mode)
    }

    private func item(_ name: String, delete: Bool = false) -> ResultItem {
        let url = URL(fileURLWithPath: "/tmp/\(name)")
        return ResultItem(title: name, url: url, action: delete ? .delete(url) : .trash(url), costsNothing: true)
    }

    func testARuleNeverDeletesForGoodByItself() {
        XCTAssertTrue(CleanupEngine.permanent.contains("trash"))
        XCTAssertTrue(CleanupEngine.permanent.isSubset(of: CleanupEngine.unattended))
        XCTAssertTrue(Automations.asksFirst(rule(["user-logs", "trash"])))
        XCTAssertFalse(Automations.asksFirst(rule(["user-logs"])))
        XCTAssertTrue(Automations.asksFirst(rule(["user-logs"], .ask)))

        let logs = [item("a"), item("b")]
        XCTAssertEqual(Automations.decide(rule(["user-logs"]), items: logs, announced: nil), .clean(logs))
        XCTAssertEqual(Automations.decide(rule(["trash"]), items: logs, announced: nil), .ask(Set(logs.map(\.id))))
        // Whatever its category says, a permanent deletion waits.
        let mixed = [item("a"), item("c", delete: true)]
        XCTAssertEqual(Automations.decide(rule(["user-logs"]), items: mixed, announced: nil), .ask(Set(mixed.map(\.id))))
        XCTAssertEqual(Automations.decide(rule(["trash"]), items: [], announced: nil), .nothing)
    }

    func testCleanOnlyRemovesWhatWasAnnounced() {
        let old = item("old", delete: true), late = item("late", delete: true)
        let trash = rule(["trash"], .ask)
        XCTAssertEqual(Automations.decide(trash, items: [old, late], announced: [old.id]), .clean([old]))
        XCTAssertEqual(Automations.decide(trash, items: [late], announced: [old.id]), .nothing)
        XCTAssertEqual(Automations.decide(trash, items: [late], announced: []), .nothing)
    }

    func testAnotherFileAtAnAnnouncedPathStays() throws {
        let url = try write("Trash/report.pdf", 100)
        let found = ResultItem.file(url, action: .delete(url))
        guard case .ask(let announced) = Automations.decide(rule(["trash"]), items: [found], announced: nil) else { return XCTFail("must ask") }
        XCTAssertEqual(Automations.decide(rule(["trash"]), items: [found], announced: announced), .clean([found]))
        // The Trash was emptied and another file of the same name arrived. Written first, so it cannot reuse the file number.
        let other = try write("other.pdf", 100)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: other, to: url)
        XCTAssertEqual(Automations.decide(rule(["trash"]), items: [found], announced: announced), .nothing)
    }

    func testSavedRulesAreBroughtInLine() {
        let suite = UUID().uuidString
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        Automations.save([rule(["mail", "trash"]), rule(["mail", "user-logs"])], d)
        let loaded = Automations.load(d)
        XCTAssertEqual(loaded.map(\.categories), [["trash"], ["user-logs"]])
        XCTAssertEqual(loaded.map(\.mode), [.ask, .auto])
    }

    func testLooseMailFilesAreNeitherPreselectedNorUnattended() throws {
        XCTAssertFalse(CleanupEngine.unattended.contains("mail"))
        _ = try write("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/report.pdf", 10_000)
        let items = CleanupEngine.mailAttachments(library: tmp.appendingPathComponent("Library"), running: [], now: .distantFuture).items
        XCTAssertEqual(items.map(\.title), ["report.pdf"])
        XCTAssertTrue(items.allSatisfy { !$0.selectedByDefault })
        guard case .trash = items.first?.action else { return XCTFail("must go to the Trash") }
    }
}
