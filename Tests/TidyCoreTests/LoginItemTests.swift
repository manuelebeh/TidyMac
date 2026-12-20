import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Login items

    func testTwoLoginItemsOfOneNameAreToldApartByTheirPath() {
        let rows = PerformanceEngine.loginRows("Helper\t/Applications/One/Helper.app\nHelper\t/Applications/Two/Helper.app\nDock\t\n")
        XCTAssertEqual(rows.map(\.action), [
            .removeLoginItem(name: "Helper", path: "/Applications/One/Helper.app"),
            .removeLoginItem(name: "Helper", path: "/Applications/Two/Helper.app"),
            .removeLoginItem(name: "Dock", path: ""),
        ])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        XCTAssertEqual(rows.last?.id, "login:Dock", "what was ignored by name stays ignored")
        XCTAssertTrue(rows[1].subtitle?.hasSuffix("/Applications/Two") == false && rows[1].subtitle?.contains("Two/Helper.app") == true)
        XCTAssertEqual(ResultItem.distinct(rows).count, 3)
    }

    /// Compiled only: nothing is run and System Events is not asked for anything.
    func testLoginItemScriptsCompileWhateverTheNameHolds() throws {
        let odd = #"A "quoted", back\slash" & (do shell script "false")"#
        for script in [PerformanceEngine.loginItemsScript, PerformanceEngine.removalScript(name: odd, path: "/Applications/\(odd).app")] {
            let out = tmp.appendingPathComponent(UUID().uuidString + ".scpt")
            let result = Shell.run("/usr/bin/osacompile", ["-o", out.path, "-e", script])
            XCTAssertEqual(result.status, 0, result.output)
        }
    }
}

extension TidyCoreTests {
    /// Reading the source rather than running the scan: running it would ask System Events.
    func testOnlyTheLoginItemsToolAsksSystemEvents() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/TidyCore").standardized
        let performance = try String(contentsOf: root.appendingPathComponent("PerformanceEngine.swift"), encoding: .utf8)
        XCTAssertEqual(performance.components(separatedBy: "Shell.osascript(Self.loginItemsScript)").count - 1, 1)
        XCTAssertTrue(performance.contains("if parts.contains(.loginItems) {\n            progress(String(localized: \"Login items\"))"))
        XCTAssertFalse(PerformanceEngine().parts.contains(.loginItems))
        XCTAssertEqual(PerformanceEngine(parts: [.tasks]).parts, [.tasks])
        let smart = try String(contentsOf: root.appendingPathComponent("SmartCareEngine.swift"), encoding: .utf8)
        XCTAssertTrue(smart.contains("PerformanceEngine(parts: [.tasks])"))
    }

    func testEachToolReadsOnlyItsOwnPart() async {
        for tool in Toolbox.tools where ["backgroundItems", "maintenanceTasks", "timeMachineSnapshot"].contains(tool.id) {
            guard case .scan(let build) = tool.kind else { return XCTFail(tool.id) }
            let ids = Set(await build().map(\.id))
            XCTAssertFalse(ids.contains("login-items"), tool.id)
        }
    }
}
