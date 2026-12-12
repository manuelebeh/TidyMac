import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Safe or check first

    private func levels(_ group: ResultGroup) -> [String: SafetyLevel] {
        Dictionary(uniqueKeysWithValues: group.items.map { ($0.title, $0.level) })
    }

    func testAPermanentDeletionIsNeverSafe() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let command = Command("/usr/bin/true")
        let forGood: [ItemAction] = [
            .delete(url), .adminDelete(url), .deleteSnapshot(uuid: "u", name: "n"),
            .homebrewUninstall(app: url, cask: HomebrewCask(token: "x", prefix: url)), .prune(command, tool: "uv", root: url),
        ]
        for action in forGood {
            XCTAssertEqual(ResultItem(title: "x", action: action, costsNothing: true).level, .review, "\(action)")
        }
        // A command with a size removes what it was measured on.
        XCTAssertEqual(ResultItem(title: "x", size: 5, action: .run(command, admin: false), costsNothing: true).level, .review)
        // Nothing puts a root plist back.
        XCTAssertEqual(ResultItem(title: "x", action: .removeLaunchItem(url, admin: true), costsNothing: true).level, .review)
        XCTAssertEqual(ResultItem(title: "x", action: .trash(url), costsNothing: true).level, .safe)
    }

    func testNothingIsSafeUnlessAnEngineSaysSo() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        for action: ItemAction in [.trash(url), .run(Command("/usr/bin/true"), admin: false), .removeLoginItem(name: "x"), .open(url)] {
            XCTAssertEqual(ResultItem(title: "x", action: action).level, .review, "\(action)")
        }
    }

    func testCachesAreSafeOnlyWhenRebuiltAndClosed() throws {
        for name in ["com.acme.app", "com.open.app", "Homebrew"] { _ = try write("Library/Caches/\(name)/blob", 5_000) }
        let running = [AppTerminator.App(pid: 1, name: "Open", bundleID: "com.open.app", bundleURL: nil)]
        let group = CleanupEngine.userCache(library: tmp.appendingPathComponent("Library"), running: running)
        XCTAssertEqual(levels(group), ["com.acme.app": .safe, "com.open.app": .review, "Homebrew": .review])
    }

    func testXcodeKeepsWhatCostsARebuildOfItsOwn() throws {
        _ = try write("Library/Developer/Xcode/DerivedData/App-abc/blob", 5_000)
        _ = try write("Library/Developer/Xcode/Archives/2026-01-01/blob", 5_000)
        let id = "11111111-2222-3333-4444-555555555555"
        _ = try write("Library/Developer/CoreSimulator/Devices/\(id)/data/a", 5_000)
        let unavailable = Data(#"{"devices": {"x": [{"udid": "\#(id)", "isAvailable": false}]}}"#.utf8)
        let group = CleanupEngine.xcodeJunk(library: tmp.appendingPathComponent("Library"), running: [], unavailableSimulators: unavailable)
        let levels = levels(group)
        XCTAssertEqual(levels["App-abc"], .safe)
        XCTAssertEqual(levels["2026-01-01"], .review)
        // `simctl delete unavailable` deletes for good, and says no size.
        XCTAssertEqual(group.items.first { $0.id == "simctl-unavailable" }?.level, .review)
    }

    func testAnItemFoundTwiceIsCheckedIfEitherListSaysSo() {
        let url = tmp.appendingPathComponent("a")
        let safe = ResultItem(title: "a", url: url, action: .trash(url), costsNothing: true)
        let review = ResultItem(title: "a", url: url, action: .trash(url))
        for groups in [[safe, review], [review, safe]] {
            let once = ResultGroup.claimOnce(groups.enumerated().map {
                ResultGroup(id: "g\($0.offset)", title: "", description: "", symbol: "", items: [$0.element])
            })
            XCTAssertEqual(once.flatMap(\.items).map(\.level), [.review])
        }
        // A list to look through judges nothing.
        let once = ResultGroup.claimOnce([ResultGroup(id: "user-cache", title: "", description: "", symbol: "", items: [safe]),
                                          ResultGroup(id: "large-old", title: "", description: "", symbol: "", items: [review])])
        XCTAssertEqual(once.flatMap(\.items).map(\.level), [.safe])
    }

    func testFullScanOnlyTicksWhatIsSafe() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let items = SmartCareEngine.oneClick([
            ResultItem(id: "cache", title: "cache", action: .trash(url), costsNothing: true),
            ResultItem(id: "trash", title: "trash", action: .delete(url)),
            ResultItem(id: "copy", title: "copy", action: .trashDuplicate(url, keeping: url, digest: "")),
        ])
        XCTAssertEqual(items.map(\.id), ["cache", "trash", "copy"])
        XCTAssertEqual(items.filter(\.selectedByDefault).map(\.id), ["cache"])
    }

    func testARuleWithNobodyWatchingOnlyCleansWhatIsSafe() {
        let url = URL(fileURLWithPath: "/nowhere/x")
        let safe = ResultItem(id: "a", title: "a", action: .trash(url), costsNothing: true)
        let command = ResultItem(id: "b", title: "b", action: .run(Command("/usr/bin/true"), admin: false))
        let auto = Automations.Rule(name: "A", trigger: .driveConnected, categories: ["xcode"], mode: .auto)
        XCTAssertEqual(Automations.decide(auto, items: [safe, command], announced: nil), .clean([safe]))
        XCTAssertEqual(Automations.decide(auto, items: [command], announced: nil), .nothing)
        // Someone who saw the list and clicked Clean gets what it announced.
        var ask = auto
        ask.mode = .ask
        XCTAssertEqual(Automations.decide(ask, items: [safe, command], announced: nil), .ask(["a", "b"]))
        XCTAssertEqual(Automations.decide(ask, items: [safe, command], announced: ["a", "b"]), .clean([safe, command]))
    }
}
