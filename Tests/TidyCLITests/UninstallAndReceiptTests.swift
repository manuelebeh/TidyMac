import ArgumentParser
import XCTest
import TidyCore
@testable import TidyCLI

final class UninstallAndReceiptTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/fixture")

    private func leftover(_ name: String, selected: Bool = true, action: ItemAction? = nil, note: String? = nil) -> Leftover {
        let url = home.appendingPathComponent("Library/Application Support/\(name)")
        return Leftover(url: url, size: 10, kind: .supportingFiles, action: action ?? .trash(url), selected: selected, note: note)
    }

    private func path(_ name: String) -> String { home.appendingPathComponent("Library/Application Support/\(name)").path }

    private func reason(_ name: String, in selection: UninstallSelection) -> UninstallSelection.Reason? {
        selection.entries.first { $0.leftover.url.lastPathComponent == name }?.skipped
    }

    func testTickedFilesAreTakenAndTheOthersStay() throws {
        let selection = try UninstallSelection.make([leftover("A"), leftover("B", selected: false, note: "Shared with other apps")],
                                                    keep: [], include: [], home: home)
        XCTAssertEqual(selection.taken.map(\.url.lastPathComponent), ["A"])
        XCTAssertEqual(reason("B", in: selection), .notPreselected)
        XCTAssertEqual(selection.adjusted.last?.note, "Shared with other apps", "its own note is kept")
        XCTAssertFalse(selection.adjusted.last?.selected ?? true)
    }

    func testKeepAndInclude() throws {
        let all = [leftover("A"), leftover("B", selected: false)]
        let selection = try UninstallSelection.make(all, keep: [path("A")], include: [path("B")], home: home)
        XCTAssertEqual(selection.taken.map(\.url.lastPathComponent), ["B"])
        XCTAssertEqual(reason("A", in: selection), .kept)
    }

    func testAPathTheAppDoesNotListIsAnError() {
        XCTAssertThrowsError(try UninstallSelection.make([leftover("A")], keep: ["/etc/hosts"], include: [], home: home)) { XCTAssertTrue($0 is ValidationError) }
        XCTAssertThrowsError(try UninstallSelection.make([leftover("A")], keep: [], include: ["/nowhere"], home: home))
        XCTAssertThrowsError(try UninstallSelection.make([leftover("A")], keep: [path("A")], include: [path("A")], home: home), "both")
    }

    func testWhatNeedsThePasswordIsNeverTakenEvenIfIncluded() throws {
        let root = URL(fileURLWithPath: "/Library/Application Support/Fixture")
        let admin = Leftover(url: root, size: 1, kind: .supportingFiles, action: .adminDelete(root))
        let selection = try UninstallSelection.make([admin], keep: [], include: [root.path], home: home)
        XCTAssertTrue(selection.taken.isEmpty)
        XCTAssertEqual(selection.entries.first?.skipped, .administrator)
    }

    func testTheAppItselfAndWhatTheDiskCannotBeRemovedHere() {
        let app = InstalledApp(url: URL(fileURLWithPath: "/Applications/TidyMac.app"), name: "TidyMac",
                               bundleID: BundleMigration.bundleID, size: 1)
        XCTAssertNotNil(UninstallCommand.refusal(for: app, cask: nil, homebrew: false))
        let other = InstalledApp(url: URL(fileURLWithPath: "/Applications/Other.app"), name: "Other", bundleID: "x.y", size: 1)
        XCTAssertNotNil(UninstallCommand.refusal(for: other, cask: nil, homebrew: true), "no cask owns it")
    }

    func testUninstallExitCodes() {
        var report = ActionReport()
        XCTAssertEqual(UninstallCommand.exitCode(ParentFirstReport(report: report, parentRemoved: true)), 0)
        XCTAssertEqual(UninstallCommand.exitCode(ParentFirstReport(report: report, parentRemoved: false)), 1)
        let item = ResultItem(title: "App", action: .trash(URL(fileURLWithPath: "/Applications/App.app")))
        report.failed = [(item, "blocked")]
        XCTAssertEqual(UninstallCommand.exitCode(ParentFirstReport(report: report, parentRemoved: true)), 1, "a file failed")
        report.needsAccess = [item]
        XCTAssertEqual(UninstallCommand.exitCode(ParentFirstReport(report: report, parentRemoved: false)), 3, "macOS did not let it move")
        report.notStarted = [item]
        XCTAssertEqual(UninstallCommand.exitCode(ParentFirstReport(report: report, parentRemoved: false)), 130)
    }

    // MARK: Receipts

    private func receipt(_ id: String) -> Receipt {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = #"{"id":"\#(id)","date":"2026-12-11T10:00:00Z","moves":[],"deleted":[]}"#
        return try! decoder.decode(Receipt.self, from: Data(json.utf8))
    }

    func testAReceiptIsFoundByTheStartOfItsId() throws {
        let a = receipt("AAAAAAAA-1111-4111-8111-111111111111"), b = receipt("AAAAAAAA-2222-4222-8222-222222222222")
        XCTAssertEqual(try ReceiptCommand.find("aaaaaaaa-1", in: [a, b]).id, a.id)
        XCTAssertEqual(try ReceiptCommand.find(a.id.uuidString, in: [a, b]).id, a.id)
        XCTAssertThrowsError(try ReceiptCommand.find("aaaaaaaa", in: [a, b]), "two start that way")
        XCTAssertThrowsError(try ReceiptCommand.find("bbbbbbbb", in: [a, b]), "none does")
        XCTAssertThrowsError(try ReceiptCommand.find("aaaa", in: [a, b]), "too short to be sure")
    }

    func testPuttingBackOnlyTakesWhatWaits() throws {
        let receipt = receipt("AAAAAAAA-1111-4111-8111-111111111111")
        XCTAssertTrue(try ReceiptCommand.PutBack.chosen(receipt, items: []).isEmpty)
        XCTAssertThrowsError(try ReceiptCommand.PutBack.chosen(receipt, items: ["/not/in/it"]))
    }
}
