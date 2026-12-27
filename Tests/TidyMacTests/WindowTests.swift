import SwiftUI
import TidyCore
import XCTest
@testable import TidyMac

/// The rules of the window that no drawing shows: what the demo may touch, and that every name it uses exists.
@MainActor
final class WindowTests: XCTestCase {
    override func setUp() async throws { _ = NSApplication.shared }

    private static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardized

    private func source(_ folder: String) throws -> [(name: String, text: String)] {
        let files = try FileManager.default.contentsOfDirectory(at: Self.sources.appendingPathComponent(folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 10)
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    // MARK: The demo

    func testTheDemoDoesNothingToTheMac() async throws {
        let actions = SystemActions(demo: true), before = SystemActions.reached
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("kept.txt")
        try Data("kept".utf8).write(to: file)

        let report = await actions.run([ResultItem(title: "kept", size: 4, url: file, action: .trash(file)), ResultItem(title: "gone", size: 4, url: file, action: .delete(file))])
        XCTAssertEqual(report.succeeded.count, 2, "the demo answers as if it had")
        _ = await actions.putBack(report.moved)
        _ = await actions.uninstall(Demo.installedApps()[0], leftovers: [], cask: nil)
        _ = await actions.emptyTrash()
        actions.quit(.current); actions.quit(.current, force: true); actions.forceQuit([])
        actions.restart(); actions.open(file); actions.reveal(file)
        _ = await actions.speedTest()
        XCTAssertTrue(actions.openApps(holding: [file]).isEmpty)

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(SystemActions.reached, before)
    }

    /// The whole way through, as someone trying the demo goes: scan, clean, empty the Trash.
    func testTheDemoGoesFromAScanToAnEmptyTrashWithoutTouchingAnything() async throws {
        func wait(_ what: String, until done: () -> Bool) async throws {
            for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertTrue(done(), what)
        }
        let app = AppState(demo: true), before = SystemActions.reached, free = app.disk.storage.available
        app.scanEverything()
        XCTAssertTrue(app.isScanning)
        try await wait("the scan ends") { !app.isScanning }
        XCTAssertFalse(app.safeItems.isEmpty)

        app.askToCleanSafeItems()
        let clean = try XCTUnwrap(app.confirmation, "nothing is cleaned without a question")
        XCTAssertNil(app.overview.report)
        clean.go()
        try await wait("the cleanup ends") { app.overview.phase == .done }
        XCTAssertGreaterThan(app.overview.report?.trashed ?? 0, 0)
        XCTAssertEqual(app.disk.storage.available, free, "what is in the Trash still takes up space")

        app.askToEmptyTrash()
        try XCTUnwrap(app.confirmation).go()
        try await wait("the Trash is emptied") { app.gain != nil }
        XCTAssertGreaterThan(app.disk.storage.available, free)
        XCTAssertEqual(SystemActions.reached, before)
    }

    /// The one place that acts on the Mac also knows the demo, so nothing in the window may go around it. Rules that run on
    /// their own have no window, and no demo.
    func testNoViewRemovesOrQuitsByItself() throws {
        let acts = #"Executor\.run|PutBack\.run|Uninstaller\.uninstall\(|unmountAndEject|\.terminate\(\)|osascript|trashItem|removeItem\(|evictUbiquitousItem"#
        // Moving the app itself, quitting it, and the button of a notification are not the demo's.
        let allowed = ["SystemActions.swift", "AutomationRunner.swift", "Integrations.swift", "App.swift", "HealthMonitor.swift"]
        for file in try source("TidyMac") where !allowed.contains(file.name) {
            for line in file.text.split(separator: "\n") where line.range(of: acts, options: .regularExpression) != nil {
                XCTAssertTrue(line.contains("NSApp.terminate"), "\(file.name): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
    }

    /// The demo shows no name of a real product among its apps, and nothing it lists exists.
    func testNothingTheDemoShowsExists() {
        for app in Demo.apps { XCTAssertFalse(FileManager.default.fileExists(atPath: app.url.path), app.name) }
        for item in (Demo.cleanup() + Demo.clutter()).flatMap(\.items) {
            guard let url = item.url else { continue }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), item.title)
        }
    }

    // MARK: States

    /// Each state the pictures are made of, in the smallest window: it draws, and no two are the same.
    func testEveryStateOfTheDemoIsDrawn() throws {
        var seen: [Data: String] = [:]
        for state in Snapshots.states {
            let app = AppState(demo: true)
            app.stillRender = true
            state.set(app)
            let renderer = ImageRenderer(content: RootView(app: app).frame(width: 980, height: 640).environment(\.colorScheme, .light))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage, state.name)
            XCTAssertEqual(image.width, 980, "\(state.name) does not fit in the window")
            let pixels = try XCTUnwrap(image.dataProvider?.data as Data?, state.name)
            XCTAssertNil(seen[pixels], "\(state.name) looks like \(seen[pixels] ?? "")")
            seen[pixels] = state.name
        }
        XCTAssertGreaterThan(seen.count, 50)
    }

    // MARK: Names

    /// A symbol macOS does not have draws nothing and says nothing.
    func testEverySymbolExistsSinceMacOS13() throws {
        let list = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")
        guard let data = try? Data(contentsOf: list), let names = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let years = names["symbols"] as? [String: String], let releases = names["year_to_release"] as? [String: [String: String]] else { throw XCTSkip("macOS keeps the names of its symbols somewhere else") }
        func isOld(_ name: String) -> Bool {
            guard let year = years[name], let version = releases[year]?["macOS"].flatMap(Double.init) else { return false }
            return version < 13.05
        }
        let named = try NSRegularExpression(pattern: #"(?:systemName|systemImage|symbol): "([a-z0-9.]+)""#)
        let quoted = try NSRegularExpression(pattern: #""([a-z0-9]+(?:\.[a-z0-9]+)*)""#)
        var checked = 0
        for file in try source("TidyMac") + source("TidyCore") {
            let whole = NSRange(file.text.startIndex..., in: file.text)
            for match in named.matches(in: file.text, range: whole) {
                let name = String(file.text[Range(match.range(at: 1), in: file.text)!])
                XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(file.name): no symbol is called \(name)")
                checked += 1
            }
            // Those chosen in a `switch` or a table: any quoted word that is a symbol must be an old enough one.
            for match in quoted.matches(in: file.text, range: whole) {
                let name = String(file.text[Range(match.range(at: 1), in: file.text)!])
                if name.contains("."), years[name] != nil { XCTAssertTrue(isOld(name), "\(file.name): \(name) is newer than macOS 13") }
            }
        }
        XCTAssertGreaterThan(checked, 50)
    }

    func testEveryLogoIsReadWhole() throws {
        for logo in BrandLogo.allCases {
            let box = try XCTUnwrap(SVGPath.parse(logo.path), logo.rawValue).boundingRect
            XCTAssertTrue(CGRect(x: -0.1, y: -0.1, width: 24.2, height: 24.2).contains(box), "\(logo.rawValue): \(box)")
            XCTAssertGreaterThan(max(box.width, box.height), 18, logo.rawValue)
        }
        XCTAssertNil(SVGPath.parse("M0 0 X1 1"), "half a drawing is worse than none")
    }

    func testALogoIsOnlyForItsOwnTool() {
        XCTAssertEqual(BrandLogo.of(title: "npm", path: nil), .npm)
        XCTAssertEqual(BrandLogo.of(title: "Models", path: "/Users/a/.ollama/models"), .ollama)
        XCTAssertNil(BrandLogo.of(title: "Pipeline", path: "/Users/a/Library/Caches/com.pipeline.app"))
    }

    // MARK: Applications

    func testAppsAreSortedAndFiltered() throws {
        let apps = Demo.installedApps()
        let size: (InstalledApp) -> Int64 = { $0.size }
        XCTAssertEqual(UninstallerSort.size.sorted(apps, size: size).map(\.size), apps.map(\.size).sorted(by: >))
        let names = UninstallerSort.name.sorted(apps, size: size).map(\.name)
        XCTAssertEqual(names, names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        let opened = UninstallerSort.lastOpened.sorted(apps, size: size).map { $0.lastUsed ?? .distantPast }
        XCTAssertEqual(opened, opened.sorted(by: >))
        XCTAssertEqual(apps.filter(UninstallerFilter.unused.includes).count, 3)
        XCTAssertEqual(apps.filter(UninstallerFilter.all.includes).count, apps.filter { $0.kind == .app }.count)
        XCTAssertTrue(apps.filter(UninstallerFilter.audioPlugins.includes).allSatisfy { $0.kind == .audioPlugin })
    }

    // MARK: Figures

    func testSizesAreShort() {
        func plain(_ text: String) -> String { text.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." } }
        XCTAssertEqual(plain(formatSize(12_440_000_000)), "12.4")
        XCTAssertEqual(plain(formatSize(900_000_000)), "900")
        XCTAssertEqual(plain(formatWhole(24_000_000_000)), "24")
        XCTAssertEqual(plain(formatWhole(24_400_000_000)), "24.4")
        XCTAssertFalse(formatSize(12_440_000_000).contains("\u{202F}"))
    }
}
