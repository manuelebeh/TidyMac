import SwiftUI
import TidyCore

/// Still pictures of the window and of the menu bar panel, drawn to files without opening the app:
///
///     TidyMac --snapshot-main out.png [page] [step] [--light] [--demo] [--size 980x640]
///     TidyMac --snapshot-main out.png <state> --demo      one of `states`, such as confirm or map-review
///     TidyMac --snapshot-tray out.png [card] [--light] [--demo]
///     TidyMac --snapshot-all folder [--size 980x640]      every state, light and dark, with the demo
@MainActor
enum Snapshots {
    static func runIfAsked(_ args: [String]) {
        func value(after flag: String) -> String? { args.firstIndex(of: flag).flatMap { args[safe: $0 + 1] } }
        let size: CGSize = value(after: "--size").flatMap { text in
            let parts = text.split(separator: "x").compactMap { Double($0) }
            return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
        } ?? CGSize(width: 1180, height: 760)
        let scheme: ColorScheme = args.contains("--light") ? .light : .dark

        if let folder = value(after: "--snapshot-all") {
            let root = URL(fileURLWithPath: folder)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for scheme in [ColorScheme.light, .dark] {
                let name = scheme == .light ? "light" : "dark"
                for state in states { write(window(state.set, size: size, scheme), to: root.appendingPathComponent("\(state.name)-\(name).png")) }
                for state in trayStates { write(tray(state.set, scheme), to: root.appendingPathComponent("tray-\(state.name)-\(name).png")) }
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--snapshot-main"), let path = args[safe: i + 1] {
            let page = args[safe: i + 2], step = args[safe: i + 3]
            let picture: AnyView
            if let state = states.first(where: { $0.name == page }) { picture = window(state.set, size: size, scheme) } else {
                let app = AppState()
                app.stillRender = true
                if let module = page.flatMap(Module.init(rawValue:)) { app.module = module }
                if let step, let c = app.controllers[app.module] { set(step, on: c, app) }
                picture = AnyView(RootView(app: app).frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
            }
            write(picture, to: URL(fileURLWithPath: path))
            exit(0)
        }
        if let i = args.firstIndex(of: "--snapshot-tray"), let path = args[safe: i + 1] {
            let name = args[safe: i + 2]
            if args.contains("--demo"), let state = trayStates.first(where: { $0.name == name }) ?? trayStates.first {
                write(tray(state.set, scheme), to: URL(fileURLWithPath: path))
            } else {
                let monitor = MonitorModel(background: false), app = AppState()
                monitor.loadAllNow()
                write(AnyView(TrayView(app: app, monitor: monitor, detail: name.flatMap(TrayView.Card.init(rawValue:)), scrolls: false).environment(\.still, true).environment(\.colorScheme, scheme)), to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
        if let path = value(after: "--snapshot-screen-clean") {
            write(AnyView(ScreenCleaningOverlay(session: ScreenCleaningSession(), main: true).frame(width: size.width, height: size.height)), to: URL(fileURLWithPath: path))
            exit(0)
        }
    }

    /// The steps `--snapshot-main <png> <page> <step>` has always known.
    private static func set(_ step: String, on c: ModuleController, _ app: AppState) {
        let item = ResultItem(title: "Caches", size: 2_400_000_000, action: .run(Command("/usr/bin/true"), admin: false))
        switch step {
        case "results":
            c.groups = [ResultGroup(id: "user-cache", title: String(localized: "User Cache Files"), description: "", symbol: "archivebox", items: [item])]
            c.selected = [item.id]; c.phase = .results
        case "scanning": c.current = "~/Library/Caches"; c.phase = .scanning
        case "done": c.report = ActionReport(); c.phase = .done
        case "blocked":
            var report = ActionReport()
            report.failed = [(item, "You don't have permission to access this item.")]
            report.needsAccess = [item]
            c.report = report; c.phase = .done
        default: break
        }
    }

    private static func window(_ set: (AppState) -> Void, size: CGSize, _ scheme: ColorScheme) -> AnyView {
        let app = AppState(demo: true)
        app.stillRender = true
        set(app)
        return AnyView(RootView(app: app).frame(width: size.width, height: size.height).environment(\.colorScheme, scheme))
    }

    private static func tray(_ set: (AppState, MonitorModel) -> TrayView.Card?, _ scheme: ColorScheme) -> AnyView {
        let app = AppState(demo: true), monitor = MonitorModel(background: false, demo: true)
        let card = set(app, monitor)
        return AnyView(TrayView(app: app, monitor: monitor, detail: card, scrolls: false).environment(\.still, true).environment(\.colorScheme, scheme)
            .padding(24).background(scheme == .light ? Color(hex: 0xA9B8CC) : Color(hex: 0x3A4656)))
    }

    private static func write(_ view: AnyView, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        if let tiff = renderer.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }

    // MARK: States

    struct State { let name: String; let set: @MainActor (AppState) -> Void }
    struct TrayState { let name: String; let set: @MainActor (AppState, MonitorModel) -> TrayView.Card? }

    /// Leaves the demo as a Mac that was never scanned.
    private static func unscanned(_ app: AppState) { for c in app.controllers.values { c.groups = []; c.selected = []; c.phase = .intro } }

    /// Every state of the window, by name.
    static let states: [State] = [
        State(name: "home") { _ in },
        State(name: "first") { unscanned($0) },
        State(name: "scan") { app in
            for page in [Module.cleanup, .performance, .protection] { app.controller(page).demoHold(step: 4, at: "") }
            app.overview.phase = .scanning
            app.demoScan(at: 0.64, place: "~/.ollama/models")
        },
        State(name: "confirm") { $0.askToCleanSafeItems() },
        State(name: "done") { app in demoClean(app, failing: false) },
        State(name: "failed") { app in demoClean(app, failing: true) },
        State(name: "health") { $0.stage.strained = true },
        State(name: "norecs") { $0.stage.nothingToRecommend = true },
        State(name: "restart") { $0.sheet = .restart },
        State(name: "granted") { $0.accessJustGranted = true },
        State(name: "sys") { $0.showsSystemData = true },
        State(name: "results") { app in app.stage.openGroups = ["user-cache#safe", "dev-tools#safe"]; app.module = .cleanup },
        State(name: "quit") { app in
            app.stage.openGroups = ["none"]; app.module = .cleanup
            app.sheet = .custom(id: "quit", AnyView(QuitCard(rows: [
                .init(id: "1", name: "Safari", line: Demo.text("2.6 GB of files to remove", "2,6 Go de fichiers à retirer"), state: .open),
                .init(id: "2", name: "Relais", demo: Demo.apps.first { $0.name == "Relais" }?.url, state: .closing),
                .init(id: "3", name: "Boussole", demo: Demo.apps.first { $0.name == "Boussole" }?.url, state: .stuck),
            ], ignore: {}, cancel: {}, quitAll: {})))
        },
        State(name: "clean") { app in app.cleanup.demoLoad([], minutesAgo: 0); app.module = .cleanup },
        State(name: "noaccess") { app in app.stage.limitedAccess = true; app.cleanup.demoLoad([], minutesAgo: 0); app.module = .cleanup },
        State(name: "clutter") { $0.module = .clutter },
        State(name: "ctx") { app in app.stage.rowMenu = "demo:f3"; app.module = .clutter },
        State(name: "notscanned") { app in unscanned(app); app.module = .clutter },
        State(name: "pagescan") { app in app.controller(.protection).demoHold(step: 3, at: "~/Library/Caches"); app.module = .protection },
        State(name: "startup") { $0.module = .performance },
        State(name: "privacy") { $0.module = .protection },
        State(name: "map") { app in app.stage.mapPicked = ".ollama"; app.module = .spaceLens },
        State(name: "folder") { app in app.stage.mapPath = ["Developer"]; app.module = .spaceLens },
        State(name: "map-review") { app in app.stage.mapMarked = ["Movies/wedding-2023.mov", "Developer/shop-web/node_modules", "Downloads/Installer.dmg", "Developer/experiments"]; app.module = .spaceLens; app.chosen = Demo.gigabytes(28.6) },
        State(name: "map-log") { app in app.module = .spaceLens; app.sheet = .removalLog },
        State(name: "map-drive") { app in app.stage.mapDrive = true; app.module = .spaceLens },
        State(name: "map-measure") { app in app.stage.mapMeasuring = true; app.module = .spaceLens },
        State(name: "map-unreadable") { app in app.stage.mapPicked = "Library"; app.module = .spaceLens },
        State(name: "apps") { app in app.stage.app = "Studio Audio"; app.module = .applications; app.chosen = Demo.gigabytes(4.9) },
        State(name: "apps-list") { $0.module = .applications },
        State(name: "uninstall") { app in app.stage.app = "Studio Audio"; app.stage.confirmsApp = true; app.module = .applications; app.chosen = Demo.gigabytes(4.9) },
        State(name: "brew") { app in app.stage.app = "Conteneurs"; app.stage.confirmsApp = true; app.module = .applications },
        State(name: "blocked") { app in app.stage.app = "Planète"; app.stage.appBlocked = true; app.module = .applications },
        State(name: "loading") { app in app.stage.appsLoading = true; app.module = .applications },
        State(name: "noresult") { app in app.stage.appsSearch = "Photoshop"; app.module = .applications },
        State(name: "updates") { app in app.module = .applications; app.applicationsTab = .updates },
        State(name: "uptodate") { app in app.controller(.applications).demoLoad([], minutesAgo: 0); app.module = .applications; app.applicationsTab = .updates },
        State(name: "offline") { app in app.stage.offline = true; app.module = .applications; app.applicationsTab = .updates },
        State(name: "tools") { $0.module = .myTools },
        State(name: "palette") { $0.showsPalette = true },
        State(name: "history") { $0.module = .activity },
        State(name: "nohistory") { app in app.stage.noHistory = true; app.module = .activity },
        State(name: "settings") { $0.showSettings = true },
        State(name: "set-scan") { app in app.settingsTab = .scanning; app.showSettings = true },
        State(name: "set-apps") { app in app.settingsTab = .applications; app.showSettings = true },
        State(name: "set-alerts") { app in app.settingsTab = .notifications; app.showSettings = true },
        State(name: "noalerts") { app in app.stage.notificationsOff = true; app.settingsTab = .notifications; app.showSettings = true },
        State(name: "set-rules") { app in app.stage.editsRule = true; app.settingsTab = .automations; app.showSettings = true },
        State(name: "norules") { app in app.stage.noRules = true; app.settingsTab = .automations; app.showSettings = true },
        State(name: "update") { $0.stage.update = .available },
        State(name: "updating") { $0.stage.update = .downloading(0.46) },
        State(name: "updatefail") { $0.stage.update = .failed(String(localized: "The connection was cut. Nothing has changed.")) },
        State(name: "news") { $0.sheet = .news(NewsSheet.demo) },
        State(name: "move") { $0.sheet = .move },
        State(name: "wiped") { app in app.module = .myTools; app.screenCleaning.showSuccess = true },
    ]

    private static func demoClean(_ app: AppState, failing: Bool) {
        let items = failing ? app.cleanup.groups.flatMap(\.items).filter { $0.level == .safe } : app.safeItems
        let report = failing ? Demo.runWithFailures(items) : Demo.run(items), gone = Set(report.succeeded.map(\.id))
        for i in app.cleanup.groups.indices { app.cleanup.groups[i].items.removeAll { gone.contains($0.id) } }
        app.cleanup.groups.removeAll(where: \.isEmpty)
        app.cleanup.report = report; app.cleanup.phase = .done
        app.overview.report = report; app.overview.phase = .done
    }

    /// Every state of the menu bar panel.
    static let trayStates: [TrayState] = [
        TrayState(name: "main") { _, _ in nil },
        TrayState(name: "low") { _, monitor in monitor.loadDemo(lowMouse: true); return nil },
        TrayState(name: "hung") { _, monitor in monitor.loadDemo(hung: true); return nil },
        TrayState(name: "storage") { _, _ in .storage }, TrayState(name: "memory") { _, _ in .memory }, TrayState(name: "cpu") { _, _ in .cpu },
        TrayState(name: "battery") { _, _ in .battery }, TrayState(name: "network") { _, _ in .network },
        TrayState(name: "speed") { _, monitor in monitor.speedTest = Demo.speed; return .network },
        TrayState(name: "devices") { _, _ in .devices }, TrayState(name: "drives") { _, _ in .drives }, TrayState(name: "trash") { _, _ in .trash }, TrayState(name: "security") { _, _ in .security },
    ]
}
