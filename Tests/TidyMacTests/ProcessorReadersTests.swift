import TidyCore
import XCTest
@testable import TidyMac

/// The menu bar panel and the Overview, open at once.
@MainActor
final class ProcessorReadersTests: XCTestCase {
    func testThePanelAndTheOverviewShowTheSameLoad() async throws {
        let panel = MonitorModel(background: false), overview = HealthModel(demo: false)
        for _ in 0..<3 {
            panel.refreshFast()
            XCTAssertEqual([overview.cpu.user, overview.cpu.system], [panel.cpu.user, panel.cpu.system])
            try await Task.sleep(for: .milliseconds(700))
        }
        XCTAssertGreaterThan(panel.cpu.load, 0)
    }
}
