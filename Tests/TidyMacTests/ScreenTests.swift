import SwiftUI
import TidyCore
import XCTest
@testable import TidyMac

/// Draws every screen off the display and looks at what came out. It says that a screen can be drawn and is not empty, not
/// that it looks right: for that, look at `--snapshot-main` (see AGENTS.md).
@MainActor
final class ScreenTests: XCTestCase {
    /// The sidebar shows the app's icon, which only exists once there is an application.
    override func setUp() async throws { _ = NSApplication.shared }

    /// The pixels of a view, and how many colors they hold.
    private struct Drawing {
        let width: Int, height: Int, pixels: [UInt32]
        var colors: Int { Set(pixels).count }
        /// The colors right of the sidebar, which is always there and would hide an empty screen.
        var contentColors: Int {
            Set(pixels.indices.lazy.filter { $0 % width > 250 }.map { pixels[$0] }).count
        }
    }

    private func draw(_ view: some View, _ scheme: ColorScheme, width: CGFloat = 1200, height: CGFloat = 720) throws -> Drawing {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height).environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        var pixels = [UInt32](repeating: 0, count: image.width * image.height)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Drawing(width: image.width, height: image.height, pixels: pixels)
    }

    private func state(_ module: Module) -> AppState {
        let state = AppState()
        state.stillRender = true
        state.module = module
        return state
    }

    func testEveryModuleIsDrawnInLightAndDark() throws {
        for module in Module.allCases {
            let light = try draw(RootView(app: state(module)), .light), dark = try draw(RootView(app: state(module)), .dark)
            for (name, drawing) in [("light", light), ("dark", dark)] {
                XCTAssertEqual([drawing.width, drawing.height], [1200, 720], "\(module) \(name)")
                XCTAssertGreaterThan(drawing.contentColors, 50, "\(module) \(name) is empty")
            }
            XCTAssertNotEqual(light.pixels, dark.pixels, "\(module) ignores the appearance")
        }
    }

    func testEveryStepOfAScanIsDrawn() throws {
        // Storage Map, Toolkit and History have no scan of their own.
        for module in [Module.smartCare, .cleanup, .protection, .performance, .applications, .clutter] {
            let state = state(module)
            state.applicationsTab = .updates // the half of Applications that scans
            let controller = try XCTUnwrap(state.controllers[module])
            var seen: [[UInt32]] = [try draw(RootView(app: state), .dark).pixels]
            func check(_ step: String) throws {
                let drawing = try draw(RootView(app: state), .dark)
                XCTAssertGreaterThan(drawing.contentColors, 50, "\(module) \(step) is empty")
                XCTAssertFalse(seen.contains(drawing.pixels), "\(module) \(step) looks like another step")
                seen.append(drawing.pixels)
            }
            controller.current = "~/Library/Caches"; controller.phase = .scanning
            try check("scanning")

            let item = ResultItem(title: "Caches", size: 2_400_000_000, action: .run(Command("/usr/bin/true"), admin: false))
            controller.groups = [ResultGroup(id: "a", title: "System Junk", description: "", symbol: "archivebox.fill", items: [item]),
                                 ResultGroup(id: "b", title: "Trash Bins", description: "", symbol: "trash.fill", items: [])]
            controller.selected = [item.id]; controller.phase = .results
            try check("results")

            var report = ActionReport()
            report.failed = [(item, "You don't have permission to access this item.")]
            report.needsAccess = [item]
            controller.report = report; controller.phase = .done
            try check("done")
        }
    }

    func testSettingsAreDrawn() throws {
        let state = state(.smartCare)
        let before = try draw(RootView(app: state), .light)
        state.showSettings = true
        let settings = try draw(RootView(app: state), .light)
        XCTAssertGreaterThan(settings.contentColors, 50)
        XCTAssertNotEqual(settings.pixels, before.pixels)
    }

    func testTheMenuBarPanelIsDrawn() throws {
        let monitor = MonitorModel(background: false)
        for scheme in [ColorScheme.light, .dark] {
            let panel = try draw(TrayView(app: state(.smartCare), monitor: monitor, detail: nil, scrolls: false), scheme, width: 360, height: 700)
            XCTAssertGreaterThan(panel.colors, 50)
        }
    }
}
