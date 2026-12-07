import XCTest
@testable import TidyCore

final class StorageCacheTests: XCTestCase {
    func testWithoutFullDiskAccessOnlyApplicationsAreMeasured() {
        XCTAssertEqual(StorageBreakdown.kinds(fullDiskAccess: false), [.applications])
        XCTAssertEqual(StorageBreakdown.kinds(fullDiskAccess: true), StorageBreakdown.Kind.allCases)
    }

    func testARecentMeasureIsReused() throws {
        let name = "TidyMacTests.storage.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        StorageBreakdown.keep([.init(kind: .applications, bytes: 7)], now: now, defaults)
        XCTAssertEqual(StorageBreakdown.cached([.applications], now: now.addingTimeInterval(60), defaults)?.map(\.bytes), [7])
        XCTAssertNil(StorageBreakdown.cached([.applications], now: now.addingTimeInterval(7_200), defaults))
        XCTAssertNil(StorageBreakdown.cached([.applications, .photos], now: now, defaults), "photos was never measured")
    }
}
