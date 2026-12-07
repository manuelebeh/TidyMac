import XCTest
@testable import TidyCore

final class FiguresTests: XCTestCase {
    func testBatteryHealthIsTheCapacityTheSystemReports() {
        let report = Data(#"{"SPPowerDataType":[{},{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"92%"}}]}"#.utf8)
        XCTAssertEqual(SystemMonitor.maximumCapacity(report), 92)
        XCTAssertNil(SystemMonitor.maximumCapacity(Data(#"{"SPPowerDataType":[{}]}"#.utf8)))
        XCTAssertNil(SystemMonitor.maximumCapacity(Data()))
    }

    func testMenuAndHealthWarnAtTheChosenLimits() {
        var limits = HealthAlerts.Settings()
        limits.trashLimit = 5_000_000_000
        func kinds(_ trash: Int64) -> [SystemMonitor.Issue.Kind] {
            SystemMonitor.issues(storage: SystemMonitor.storage(), memory: SystemMonitor.memory(), trashSize: trash,
                                 trashedApps: 0, limits: limits).map(\.kind)
        }
        XCTAssertFalse(kinds(4_000_000_000).contains(.trashSize))
        XCTAssertTrue(kinds(6_000_000_000).contains(.trashSize))
        let health = MacHealth.current(entries: [], hasFullDiskAccess: true, screenCleaningDue: false, uptime: 0, apps: nil,
                                       trash: .init(size: 4_000_000_000, apps: 0), limits: limits)
        XCTAssertFalse(health.recommendations.contains { $0.id == "trash" })
    }

    func testOpeningSomethingIsNotCountedAsDone() {
        let opened = ResultItem(title: "App", action: .open(URL(fileURLWithPath: "/Applications/App.app")))
        let removed = ResultItem(title: "File", action: .trash(URL(fileURLWithPath: "/tmp/file")))
        XCTAssertEqual(History.counted([opened, removed]).map(\.title), ["File"])
    }
}
