import SwiftUI
import TidyCore
import XCTest
@testable import TidyMac

/// What keeps the window from freezing, and that what it remembers for that never shows something old.
@MainActor
final class SmoothnessTests: XCTestCase {
    override func setUp() async throws { _ = NSApplication.shared }

    private func check(_ app: AppState, _ step: String, line: UInt = #line) {
        let safe = app.safeItems
        XCTAssertEqual(app.safe.ids, Set(safe.map(\.id)), step, line: line)
        XCTAssertEqual(app.safe.size, ResultItem.jointSize(safe), step, line: line)
        for (module, c) in app.controllers { XCTAssertEqual(c.selectedSize, ResultItem.jointSize(c.selectedItems), "\(step), \(module)", line: line) }
    }

    func testWhatIsShownFollowsWhatIsTickedAndFound() throws {
        let app = AppState(demo: true), cleanup = app.cleanup
        check(app, "loaded")
        let item = try XCTUnwrap(app.safeItems.first), size = app.safe.size
        cleanup.toggle(item)
        check(app, "one unticked")
        XCTAssertLessThan(app.safe.size, size)
        cleanup.toggle(item)
        check(app, "ticked again")
        XCTAssertEqual(app.safe.size, size)
        cleanup.selected = []
        check(app, "nothing ticked")
        XCTAssertEqual(app.safe.size, 0)
        cleanup.selectRecommended()
        cleanup.ignore(item)
        check(app, "one ignored")
        XCTAssertFalse(app.safe.ids.contains(item.id))
        cleanup.demoLoad([])
        check(app, "found nothing")
        XCTAssertTrue(app.safe.ids.isEmpty)
    }

    func testWhatIsShownFollowsTheToolOnThePage() throws {
        let app = AppState(demo: true), whole = app.safe.size
        app.cleanup.scan(only: try XCTUnwrap(Toolbox.tools.first { $0.id == "systemJunk" }))
        check(app, "a tool is scanned")
        app.cleanup.leaveTool()
        check(app, "back to the page")
        XCTAssertEqual(app.safe.size, whole)
        app.cleanup.demoHold(step: 1, at: "~")
        check(app, "scanning")
        XCTAssertEqual(app.safe.size, 0)
    }

    func testAMemoWorksOnceForEachKey() {
        let memo = Memo<Int, String>()
        var worked = 0
        func ask(_ key: Int) -> String { memo(key) { worked += 1; return "\(key)" } }
        XCTAssertEqual([ask(1), ask(1), ask(2), ask(2), ask(1)], ["1", "1", "2", "2", "1"])
        XCTAssertEqual(worked, 3)
    }

    /// Asked for its smallest size at every change, the sidebar made all its rows again: a box took a third of a second to tick.
    func testTheWindowIsNotMeasuredByItsPages() {
        for module in [Module.smartCare, .cleanup, .applications] {
            let app = AppState(demo: true)
            app.module = module
            let host = NSHostingView(rootView: RootView(app: app))
            XCTAssertLessThan(host.fittingSize.width, DS.Size.sidebar, "\(module) answers for the window")
        }
    }

    func testALoopIsPlayedByCoreAnimationAndLetsThePointerThrough() throws {
        for loop in [Loop.ring, .letters, .block] {
            let view = LoopView(loop)
            view.frame = NSRect(x: 0, y: 0, width: 40, height: 20)
            view.layoutSubtreeIfNeeded()
            let drawn = try XCTUnwrap(view.layer?.sublayers?.first)
            XCTAssertEqual(view.layer?.sublayers?.count, 1)
            XCTAssertEqual(drawn.bounds.size, view.bounds.size)
            for key in try XCTUnwrap(drawn.animationKeys()) { XCTAssertEqual(drawn.animation(forKey: key)?.repeatCount, .infinity) }
            XCTAssertNil(view.hitTest(NSPoint(x: 20, y: 10)))
            // Once more for a change of appearance: the old one is not left under the new.
            view.viewDidChangeEffectiveAppearance()
            XCTAssertEqual(view.layer?.sublayers?.count, 1)
        }
    }

    /// The waiting one can take seconds: only what runs off the main thread, or draws one picture and quits, may call it.
    func testNoScreenWaitsForTheBattery() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/TidyMac").standardized
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        var calls: [String: Int] = [:]
        for file in files {
            let count = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "SystemMonitor.battery()").count - 1
            if count > 0 { calls[file.lastPathComponent] = count }
        }
        XCTAssertEqual(calls, ["App.swift": 1, "HealthMonitor.swift": 1, "TrayView.swift": 1], "--health-check, the background pass and --snapshot-tray")
    }
}
