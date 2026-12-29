import SwiftUI
import XCTest
@testable import TidyCore
@testable import TidyMac

/// What the details of the menu bar panel do while a reading has not come yet.
@MainActor
final class TrayDetailTests: XCTestCase {
    override func setUp() async throws { _ = NSApplication.shared }

    private func height(_ card: TrayView.Card, _ monitor: MonitorModel) -> CGFloat {
        let app = AppState(demo: true)
        return NSHostingView(rootView: TrayDetail(card: card, app: app, monitor: monitor, open: { _ in })).fittingSize.height
    }

    /// The first time after a launch, the details can open before the apps that use the most are read. The panel grew when
    /// they came, in the middle of the slide.
    func testThePanelKeepsItsHeightWhenTheAppsThatUseTheMostCome() {
        let monitor = MonitorModel(demo: true), read = monitor.consumers
        XCTAssertGreaterThanOrEqual(read.count, 5)
        for card in [TrayView.Card.memory, .cpu] {
            monitor.consumers = []
            let waiting = height(card, monitor)
            monitor.consumers = read
            XCTAssertEqual(waiting, height(card, monitor), accuracy: 0.5, "\(card)")
        }
    }

    /// Readings come out of a dictionary, in another order each time. The rows keep one of their own, equal ones included.
    func testTheOrderOfTheRowsIsNotThatOfTheReading() {
        let read = ["Forge", "Relais", "Atlas", "Boussole", "Partition", "Vigie"].map { SystemMonitor.Consumer(name: $0, pid: nil, memory: $0 == "Vigie" ? 9 : 5, cpu: 0) }
        for order in [read, read.reversed(), read.shuffled()] {
            XCTAssertEqual(TrayDetail.most(order, by: \.memory).map(\.name), ["Vigie", "Atlas", "Boussole", "Forge", "Partition"])
            XCTAssertEqual(TrayDetail.most(order, by: \.cpu).map(\.name), ["Atlas", "Boussole", "Forge", "Partition", "Relais"])
        }
    }

    /// A reading that only comes in another order, with other values, is drawn at once. Animated, the old values and the new
    /// ones are drawn over each other.
    func testNewValuesAreDrawnAtOnceWhenNoRowMoves() throws {
        try XCTSkipIf(Motion.reduced, "nothing is animated on this Mac")
        let monitor = MonitorModel(demo: true), read = monitor.consumers
        let host = NSHostingView(rootView: TrayDetail(card: .memory, app: AppState(demo: true), monitor: monitor, open: { _ in }))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func drawn(after seconds: TimeInterval) throws -> Data {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.tiffRepresentation)
        }
        let before = try drawn(after: 0.5)
        monitor.consumers = read.reversed().map { SystemMonitor.Consumer(name: $0.name, pid: $0.pid, memory: $0.memory + 100_000_000, cpu: $0.cpu) }
        let first = try drawn(after: 0.05), last = try drawn(after: 1)
        XCTAssertNotEqual(before, last)
        XCTAssertEqual(first, last)
    }

    /// Before the first reading, the panel said the Trash could not be read and asked for Full Disk Access.
    func testATrashNotReadYetIsNotCalledUnreadable() {
        let monitor = MonitorModel(demo: true)
        XCTAssertFalse(monitor.trashIsUnreadable)
        monitor.trash = nil
        XCTAssertTrue(monitor.trashIsUnreadable)
        monitor.health = nil
        XCTAssertFalse(monitor.trashIsUnreadable, "nothing was read yet")
    }

    /// Quit and Force Quit go by the number of a process, which another app can have taken since the list was read.
    func testAnotherAppUnderTheSameNumberIsNotTheOneInTheList() {
        let forge = SystemMonitor.Consumer(name: "Forge 2.1", pid: 501, memory: 5, cpu: 0)
        XCTAssertTrue(forge.isApp(at: URL(fileURLWithPath: "/Applications/Forge 2.1.app")))
        XCTAssertFalse(forge.isApp(at: URL(fileURLWithPath: "/Applications/Atlas.app")))
        XCTAssertFalse(forge.isApp(at: URL(fileURLWithPath: "/usr/local/bin/Forge 2.1")))
        XCTAssertFalse(forge.isApp(at: nil))
    }

    func testQuitOnlyFindsTheAppOfItsRow() throws {
        let running = try XCTUnwrap(NSWorkspace.shared.runningApplications.first { $0.bundleURL?.pathExtension == "app" }, "the Finder at least")
        let name = try XCTUnwrap(running.bundleURL).deletingPathExtension().lastPathComponent, pid = running.processIdentifier
        XCTAssertEqual(MonitorModel.app(of: .init(name: name, pid: pid, memory: 0, cpu: 0))?.processIdentifier, pid)
        XCTAssertNil(MonitorModel.app(of: .init(name: "Forge", pid: pid, memory: 0, cpu: 0)))
        XCTAssertNil(MonitorModel.app(of: .init(name: name, pid: nil, memory: 0, cpu: 0)))
    }
}
