import XCTest
@testable import TidyCore

final class ForceQuitTests: XCTestCase {
    private let launched = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)

    private func target(_ pid: Int32, _ name: String = "Pages", id: String? = "com.example.pages",
                        launched: Date? = nil) -> ForceQuit.Target {
        ForceQuit.Target(pid: pid, name: name, bundleID: id, launched: launched ?? self.launched)
    }

    func testKeepsTheConfirmedAppThatIsStillHung() {
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [target(10)], now: [target(10)]), [target(10)])
    }

    func testSparesAnAppThatRespondsAgain() {
        let other = target(11, "Numbers", id: "com.example.numbers")
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [target(10), other], now: [other]), [other])
    }

    func testSparesAnotherProcessWithTheSamePID() {
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [target(10)], now: [target(10, id: "com.example.other")]), [])
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [target(10)], now: [target(10, launched: launched + 60)]), [])
    }

    func testSparesAHungAppThatWasNeverNamed() {
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [], now: [target(10)]), [])
        XCTAssertEqual(ForceQuit.stillHung(confirmed: [target(10)], now: [target(10), target(12)]), [target(10)])
    }

    func testSurvivesTheTripThroughANotification() throws {
        let sent = [target(10), ForceQuit.Target(pid: 11, name: "Tool", bundleID: nil, launched: nil)]
        let data = try PropertyListSerialization.data(fromPropertyList: sent.map(\.userInfo), format: .binary, options: 0)
        let read = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]])
        XCTAssertEqual(read.compactMap(ForceQuit.Target.init(userInfo:)), sent)
    }

    func testIgnoresMalformedEntries() {
        for info: [String: Any] in [[:], ["pid": 10], ["name": "Pages"], ["pid": "10", "name": "Pages"],
                                    ["pid": 0, "name": "Pages"], ["pid": -1, "name": "Pages"], ["pid": Int.max, "name": "Pages"]] {
            XCTAssertNil(ForceQuit.Target(userInfo: info), "\(info)")
        }
    }
}
