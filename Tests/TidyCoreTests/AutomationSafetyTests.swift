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

    /// What deletes for good is whatever `removal` says, not only `.delete`: a measured command, a pruned cache, a
    /// snapshot and an administrator deletion all leave nothing in the Trash.
    func testEveryPermanentActionMakesARuleAsk() {
        let url = URL(fileURLWithPath: "/tmp/tidymac-test-permanent")
        let actions: [ItemAction] = [
            .adminDelete(url), .deleteSnapshot(uuid: "A", name: "snapshot"),
            .prune(Command("/usr/bin/env", "tool", "prune"), tool: "tool", root: url),
        ]
        for action in actions {
            let found = ResultItem(title: "permanent", url: url, action: action, costsNothing: true)
            XCTAssertEqual(found.removal, .delete)
            XCTAssertEqual(Automations.decide(rule(["user-logs"]), items: [found], announced: nil), .ask([found.id]), "\(action)")
        }
        let measured = ResultItem(title: "runtime", size: 1_000_000, action: .run(Command("/usr/bin/env", "tool", "delete"), admin: false), costsNothing: true)
        XCTAssertEqual(measured.removal, .delete)
        XCTAssertEqual(Automations.decide(rule(["user-logs"]), items: [measured], announced: nil), .ask([measured.id]))
    }

    /// A category that an automation can run, or that deletes for good, has to be one a scan still makes. Renaming one
    /// would otherwise leave a rule, or the "asks first" list, naming nothing.
    func testEveryUnattendedAndPermanentCategoryExists() {
        let known = Set(CleanupEngine.categories.map(\.id))
        XCTAssertTrue(CleanupEngine.unattended.isSubset(of: known), "\(CleanupEngine.unattended.subtracting(known))")
        XCTAssertTrue(CleanupEngine.permanent.isSubset(of: known), "\(CleanupEngine.permanent.subtracting(known))")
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
