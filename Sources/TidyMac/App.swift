import ServiceManagement
import SwiftUI
import TidyCore
import UserNotifications

@main
struct TidyMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private var app: AppState { delegate.app }

    init() { BundleMigration.run() }

    var body: some Scene {
        // A single-instance `Window`, not a `WindowGroup`: openWindow(id:) from the menu bar panel or ⌘, would
        // otherwise add another main window every time instead of bringing the existing one forward.
        Window("TidyMac", id: "main") {
            RootView(app: app)
                .frame(minWidth: 980, idealWidth: 1180, minHeight: 640, idealHeight: 760)
                // A notification opens tidymac://open/<module>; reuse the open window instead of adding one.
                .handlesExternalEvents(preferring: ["open", "uninstall"], allowing: ["*"])
                .onOpenURL { url in
                    if url.host == "open", let m = Module(rawValue: url.lastPathComponent) { app.go(m) }
                    if url.host == "open", url.lastPathComponent == "settings" { app.openSettings() }
                    if let target = Uninstaller.appURL(fromUninstallURL: url) { app.uninstallTarget = target; app.openApplications(.apps) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: ["open", "uninstall"])

        .commands {
            // ⌘, shows the Settings page of the main window.
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") { app.openSettings() }.keyboardShortcut(",")
            }
            // Every page, for the keyboard and for who looks for it in the menus.
            CommandMenu("Go") {
                ForEach(Array(Sidebar.pages.enumerated()), id: \.element) { i, module in
                    Button(module.name) { app.show(module) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
                Divider()
                Button("Search") { app.openMain?(); animate(Motion.popover) { app.showsPalette.toggle() } }.keyboardShortcut("k")
                Button("Scan This Page") { app.scanPage() }.keyboardShortcut("r")
                Button("Scan Everything") { app.scanEverything(); app.openMain?() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") { app.openSettings(.general); Task { await app.checkForUpdate() } }
            }
            // ⌘Z puts back what was removed last, unless a text is being typed.
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { if !Self.sendsToText("undo:") { app.undo() } }.keyboardShortcut("z")
                Button("Redo") { _ = Self.sendsToText("redo:") }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }
    }

    /// Hands an editing command to the text field being typed in; false when there is none.
    @MainActor private static func sendsToText(_ action: String) -> Bool {
        guard NSApp.keyWindow?.firstResponder is NSText else { return false }
        return NSApp.sendAction(Selector((action)), to: nil, from: nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor lazy var app = AppState()
    /// The menu bar item (`TrayController`), which keeps running after the main window closes.
    @MainActor private var tray: TrayController?

    /// Light or dark for every window and the menu bar panel; System follows macOS.
    @MainActor static func applyAppearance(_ appearance: GeneralSettings.Appearance = GeneralSettings.appearance()) {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MoveOffer.inProgress ? .terminateCancel : .terminateNow
    }

    /// An update that was downloaded in the background is swapped in once TidyMac has quit.
    func applicationWillTerminate(_ notification: Notification) {
        if !ProcessInfo.processInfo.arguments.contains("--demo"), GeneralSettings.installsUpdates() { UpdateInstaller.apply(relaunch: false) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { Self.applyAppearance() }
        let args = ProcessInfo.processInfo.arguments
        MainActor.assumeIsolated { Snapshots.runIfAsked(args) }
        // `--screen-clean <seconds>` runs a short Screen Cleaning session and quits (for checks).
        if let i = args.firstIndex(of: "--screen-clean"), i + 1 < args.count, let seconds = Int(args[i + 1]) {
            MainActor.assumeIsolated {
                NSApp.setActivationPolicy(.regular)
                let session = ScreenCleaningSession()
                session.start(duration: seconds)
                Timer.scheduledTimer(withTimeInterval: Double(seconds) + 0.5, repeats: false) { _ in
                    print("screen cleaning ended, success shown: \(MainActor.assumeIsolated { session.showSuccess })")
                    exit(0)
                }
            }
            return
        }
        // `--diagnostics` prints what Settings › General › Copy Diagnostic Info would put on the pasteboard.
        if args.contains("--diagnostics") {
            Task.detached {
                var notifications: String?
                if Bundle.main.bundleIdentifier != nil {
                    let names: [UNAuthorizationStatus: String] = [.notDetermined: "not asked yet", .denied: "denied", .authorized: "allowed", .provisional: "provisional"]
                    let status = await notificationAuthorization()
                    notifications = names[status] ?? "unknown"
                }
                print(DiagnosticInfo.current(notifications: notifications, opensAtLogin: SMAppService.mainApp.status == .enabled).text)
                exit(0)
            }
            return
        }
        // `--check-update` prints what Settings › General › Check Now would say. Installs nothing.
        if args.contains("--check-update") {
            Task.detached {
                do { print("version \(SelfUpdate.currentVersion ?? "unknown"): \(try await SelfUpdate.check())"); exit(0) }
                catch { print("check failed: \(error)"); exit(1) }
            }
            return
        }
        // `--health-check` prints what the background monitor sees now and which alerts are active. Posts nothing.
        if args.contains("--health-check") {
            Task.detached {
                let memory = SystemMonitor.memory()
                let r = HealthAlerts.Readings(storage: SystemMonitor.storage(), memory: memory, trashSize: TrashSize.shared.read()?.size,
                                              batteryHealth: SystemMonitor.battery()?.healthPercent, threats: HealthAlerts.currentThreats(),
                                              topConsumer: HealthAlerts.topMemoryConsumer())
                print("free: \(FileSize.format(r.storage.available)), memory pressure: \(memory.pressureLevel), trash: \(r.trashSize.map(FileSize.format) ?? "no access"), battery health: \(r.batteryHealth.map { "\($0)%" } ?? "n/a"), threats: \(r.threats?.count ?? 0), top: \(r.topConsumer.map { "\($0.name) \(FileSize.format($0.bytes))" } ?? "-")")
                print("drive health: \(SystemMonitor.driveHealth().text)")
                print("top consumers: " + SystemMonitor.consumers().sorted { $0.memory > $1.memory }.prefix(3)
                    .map { "\($0.name) \(FileSize.format($0.memory)) \(String(format: "%.0f", $0.cpu))% CPU\($0.pid == nil ? "" : " [quittable]")" }.joined(separator: ", "))
                for d in SystemMonitor.externalDrives() { print("external: \(d.name) \(d.isDiskImage ? "(disk image)" : d.format ?? "") \(FileSize.format(d.available)) free of \(FileSize.format(d.total))") }
                for b in SystemMonitor.bluetoothDevices() { print("bluetooth: \(b.name) \(b.batteries.map { "\($0.label)\($0.percent)%" })") }
                var state = HealthAlerts.State()
                for a in HealthAlerts.conditions(r, settings: .load(), state: &state) { print("  [\(a.kind.rawValue)] \(a.title) - \(a.body)") }
                if Bundle.main.bundleIdentifier != nil {
                    let status = await notificationAuthorization()
                    let names: [UNAuthorizationStatus: String] = [.notDetermined: "not asked yet", .denied: "denied", .authorized: "allowed", .provisional: "provisional"]
                    print("notifications: \(names[status] ?? "\(status.rawValue)")")
                }
                exit(0)
            }
            return
        }
        // Running from `swift run` has no bundle; make it a regular foreground app anyway.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated {
            // The demo watches nothing: its menu bar panel shows a made-up Mac too.
            if !app.demo { HealthMonitor.shared.start() }
            tray = TrayController(app: app, monitor: MonitorModel(demo: app.demo))
        }
        // `--open-tray` opens the menu bar panel at launch (for checks; other apps may cover the menu bar).
        if args.contains("--open-tray") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self.tray?.open() } }
        }
        // Finder › right-click an app › Services (or Quick Actions) › Uninstall with TidyMac.
        NSApp.servicesProvider = FinderService.shared
        NSUpdateDynamicServices()
        DispatchQueue.main.async { MainActor.assumeIsolated { if !self.app.demo { MoveOffer.offerIfNeeded(self.app) } } }
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { Self.updateDockIcon(closing: closing) }
        }
    }

    /// "Keep icon in Dock when TidyMac is not open". Without it, closing the main window leaves only the menu bar item.
    @MainActor static func updateDockIcon(closing: NSWindow? = nil) {
        let mainOpen = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
        // Without the menu bar item and the Dock icon there would be no way back in.
        let reachable = GeneralSettings.keepsDockIcon() || !GeneralSettings.showsMenuBarItem()
        let policy: NSApplication.ActivationPolicy = mainOpen || reachable ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// The main window is opening: the Dock icon comes back, and an app without one has to be activated to show it in front.
    @MainActor static func mainWindowOpened() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    /// A right click on the Dock icon. Cleaning only opens its question: nothing is removed from here.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; item.isEnabled = enabled
            menu.addItem(item)
        }
        add(String(localized: "Scan Everything"), #selector(dockScan), enabled: !app.isScanning)
        add(String(localized: "Clean Safe Items"), #selector(dockClean), enabled: !app.safeItems.isEmpty && !app.isScanning)
        add(String(localized: "Open Storage Map"), #selector(dockMap))
        return menu
    }
    @MainActor @objc private func dockScan() { app.show(.smartCare); app.scanEverything() }
    @MainActor @objc private func dockClean() { app.show(.smartCare); app.askToCleanSafeItems() }
    @MainActor @objc private func dockMap() { app.show(.spaceLens) }

    // The menu bar item keeps running after the main window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

