import AppKit
import ServiceManagement
import TidyCore
import UserNotifications
import os

/// Checks the Mac in the background while TidyMac runs
/// (the menu bar item keeps it alive after the window closes) and posts macOS notifications.
@MainActor
final class HealthMonitor: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = HealthMonitor()

    private var timer: Timer?
    private var lastThreatCheck = Date.distantPast
    /// Notifications need a bundle id; `swift run` has none, so alerts are only printed there.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    static let checkInterval: TimeInterval = 60
    static let threatInterval: TimeInterval = 15 * 60

    func start() {
        guard timer == nil else { return }
        if let center {
            center.delegate = self
            let review = UNNotificationAction(identifier: "review", title: String(localized: "View"), options: [.foreground])
            let ignoreDay = UNNotificationAction(identifier: "ignoreDay", title: String(localized: "Later"))
            let ignore = UNNotificationAction(identifier: "ignore", title: String(localized: "Ignore"))
            center.setNotificationCategories([
                UNNotificationCategory(identifier: "issue", actions: [review, ignoreDay], intentIdentifiers: []),
                UNNotificationCategory(identifier: "threat", actions: [review, ignore], intentIdentifiers: []),
                UNNotificationCategory(identifier: "hung", actions: [UNNotificationAction(identifier: "forceQuit", title: String(localized: "Force Quit")),
                                                                     UNNotificationAction(identifier: "ignoreDay", title: String(localized: "Wait"))], intentIdentifiers: []),
                UNNotificationCategory(identifier: "drive", actions: [UNNotificationAction(identifier: "show", title: String(localized: "Show in Finder"))], intentIdentifiers: []),
                UNNotificationCategory(identifier: "automation", actions: [UNNotificationAction(identifier: "clean", title: String(localized: "Clean")),
                                                                           UNNotificationAction(identifier: "later", title: String(localized: "Later"))], intentIdentifiers: []),
            ])
            center.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
        }
        // "Notify when a drive is connected to the Mac".
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            Task { @MainActor in await self.announceMount(url) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { _ in Task { @MainActor in await self.check() } }
        // Lets macOS group the wake-up with others.
        timer?.tolerance = Self.checkInterval / 6
        // First check shortly after launch, so it does not compete with the window appearing.
        Task {
            // The readings come sooner, for the menu: an alert that arrives while it is open pushes its rows from under the pointer.
            try? await Task.sleep(for: .seconds(1))
            await refresh()
            try? await Task.sleep(for: .seconds(4))
            await check()
        }
    }

    /// What one pass of reading found, for the alerts and for the menu bar, which used to read it all again on its own.
    struct Pass {
        var alerts: HealthAlerts.Readings
        var trash: TrashSize.Reading?
        var driveHealth: SystemMonitor.DriveHealth
        var health: MacHealth
        var hungApps: [NSRunningApplication]
        var date: Date
    }

    /// The last pass. The menu bar's readings follow it.
    @Published private(set) var latest: Pass?
    private var running: (id: Int, task: Task<Pass?, Never>)?
    private var passes = 0
    private var driveHealth: SystemMonitor.DriveHealth?

    /// A pass of readings, or the one already under way, or the last one when it is younger than `maxAge`: opening the
    /// menu, plugging in a drive and the minute's check all ask for the same thing, and it is read once.
    /// Nil only for a pass that was stopped, which nothing does today.
    @discardableResult
    func refresh(maxAge: TimeInterval = 0) async -> Pass? {
        if let running { return await running.task.value }
        if maxAge > 0, let latest, Date().timeIntervalSince(latest.date) < maxAge { return latest }
        passes += 1
        let id = passes
        let task = Task { await self.read() }
        running = (id, task)
        let pass = await task.value
        if running?.id == id { running = nil }
        if let pass { latest = pass }
        return pass
    }

    private func read() async -> Pass? {
        let hung = HungApps.current()
        let names = hung.compactMap(ForceQuit.Target.init).map(\.name)
        let fda = Permissions.hasFullDiskAccess, screenDue = ScreenCleaningSession.reminderDue
        let known = driveHealth
        let pass = await readInBackground { () -> Pass in
            let memory = SystemMonitor.memory(), storage = SystemMonitor.storage(), battery = SystemMonitor.battery()
            let trash = TrashSize.shared.read()
            let drive = known ?? SystemMonitor.driveHealth()
            let alerts = HealthAlerts.Readings(
                storage: storage, memory: memory, trashSize: trash?.size, batteryHealth: battery?.healthPercent,
                externalDrives: SystemMonitor.externalDrives(), bluetooth: SystemMonitor.bluetoothDevices(), hungApps: names,
                // Listed even with the setting off, so turning it on does not announce every app already there.
                trashedApps: SystemMonitor.trashedApps())
            let health = MacHealth.current(hasFullDiskAccess: fda, screenCleaningDue: screenDue, driveHealth: drive, trash: trash,
                                           storage: storage, batteryHealth: .some(battery?.healthPercent), memoryPressure: memory.pressureLevel)
            return Pass(alerts: alerts, trash: trash, driveHealth: drive, health: health, hungApps: hung, date: Date())
        }
        if let pass { driveHealth = pass.driveHealth }
        return pass
    }

    func check(now: Date = Date()) async {
        let settings = HealthAlerts.Settings.load()
        let rules = Automations.load()
        let wantThreats = settings.threats && now.timeIntervalSince(lastThreatCheck) >= Self.threatInterval
        if wantThreats { lastThreatCheck = now }
        guard let pass = await refresh() else { return }
        var readings = pass.alerts
        let hungTargets = settings.hungApps ? pass.hungApps.compactMap(ForceQuit.Target.init) : []
        let pressure = readings.memory.pressureLevel
        let wantsConsumers = pressure >= 2 || settings.heavyChrome
        let more = await readInBackground {
            () -> ([(key: String, name: String)]?, (name: String, bytes: Int64)?, Int64?) in
            // One look at the processes serves both the memory alert and the Chrome one.
            let consumers = wantsConsumers ? SystemMonitor.consumers() : []
            return (wantThreats ? HealthAlerts.currentThreats() : nil,
                    pressure >= 2 ? consumers.max { $0.memory < $1.memory }.map { ($0.name, $0.memory) } : nil,
                    settings.heavyChrome ? HealthAlerts.chromeMemory(consumers) : nil)
        }
        guard let more else { return }
        (readings.threats, readings.topConsumer, readings.chromeMemory) = more

        var state = HealthAlerts.State.load()
        let due = HealthAlerts.evaluate(readings, settings: settings, state: &state, now: now)
        state.save()
        for alert in due { post(alert, hung: hungTargets) }

        // Settings › Automations.
        var runs = Automations.State.load()
        let storage = readings.storage
        let ready = Automations.due(rules, .init(freeSpace: storage.total > 0 ? storage.available : nil, trashSize: readings.trashSize,
                                                 driveAlmostFull: readings.externalDrives.contains(where: \.almostFull)),
                                    state: &runs, now: now)
        runs.save()
        for rule in ready { Task { await AutomationRunner.shared.run(rule) } }

        if SelfUpdate.beginAutomaticCheck(now: now) { Task { await announceUpdate() } }
    }

    /// Settings › Updates, when the daily check is on. A failed check stays silent until the next one.
    private func announceUpdate() async {
        guard case .available(let release)? = try? await SelfUpdate.check() else { return }
        // With automatic installs the update is downloaded and checked now, and lands when TidyMac is next quit.
        var staged = false
        if GeneralSettings.installsUpdates(), release.archive != nil, await readInBackground({ UpdateInstaller.canInstall() }) == true {
            staged = (try? await UpdateInstaller.stage(release)) != nil
        }
        guard SelfUpdate.shouldAnnounce(release) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "TidyMac \(release.version) is available")
        if staged {
            content.body = String(localized: "It will be installed the next time you quit TidyMac.")
        } else {
            content.body = String(localized: "Click to open the download page.")
            content.userInfo = ["open": release.page.absoluteString]
        }
        guard center != nil else { Log.alerts.notice("alert: \(content.title, privacy: .private) - \(content.body, privacy: .private)"); return }
        // Asked for again: Swift 6.1 refuses to send the one held on the main actor.
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update:\(release.version)", content: content, trigger: nil))
    }

    func announceMount(_ url: URL) async {
        guard let drive = await readInBackground({ SystemMonitor.externalDrives() })?.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }),
              !drive.isDiskImage else { return }
        for rule in Automations.onDriveConnected(Automations.load()) { Task { await AutomationRunner.shared.run(rule) } }
        guard HealthAlerts.Settings.load().driveConnected else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(drive.name) is connected")
        content.body = String(localized: "\(FileSize.format(drive.available)) free of \(FileSize.format(drive.total)).")
        content.categoryIdentifier = "drive"
        content.userInfo = ["reveal": drive.url.path]
        guard center != nil else { Log.alerts.notice("alert: \(content.title, privacy: .private) - \(content.body, privacy: .private)"); return }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "mount:\(drive.url.path)", content: content, trigger: nil))
        // Its free space is checked right away rather than at the next minute, in the pass the menu shares.
        Task { await check() }
    }

    /// `hung` are the apps a "not responding" alert names; "Force Quit All" is limited to them.
    func post(_ a: HealthAlerts.Alert, hung: [ForceQuit.Target] = []) {
        guard let center else { Log.alerts.notice("alert: \(a.title, privacy: .private) - \(a.body, privacy: .private)"); return }
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.body
        content.sound = .default
        content.categoryIdentifier = a.kind == .threat ? "threat" : a.kind == .hungApps ? "hung" : "issue"
        content.userInfo = ["key": a.key, "target": a.target]
        if a.kind == .hungApps { content.userInfo["apps"] = hung.map(\.userInfo) }
        center.add(UNNotificationRequest(identifier: a.key, content: content, trigger: nil))
    }

    // Shown even while TidyMac is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let path = info["reveal"] as? String, response.actionIdentifier != UNNotificationDismissActionIdentifier {
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            return
        }
        if let link = info["open"] as? String, let url = URL(string: link) {
            if response.actionIdentifier != UNNotificationDismissActionIdentifier { await MainActor.run { _ = NSWorkspace.shared.open(url) } }
            return
        }
        // An automation that asks before cleaning.
        if let rule = info["rule"] as? String {
            let action = response.actionIdentifier
            await MainActor.run {
                switch action {
                case "clean":
                    guard let r = Automations.load().first(where: { $0.id.uuidString == rule }) else { return }
                    Task { await AutomationRunner.shared.run(r, confirmed: true) }
                case UNNotificationDefaultActionIdentifier: NSWorkspace.shared.open(URL(string: "tidymac://open/cleanup")!)
                default: break
                }
            }
            return
        }
        guard let key = info["key"] as? String else { return }
        let target = info["target"] as? String ?? "smartCare"
        let action = response.actionIdentifier
        let named = (info["apps"] as? [[String: Any]] ?? []).compactMap(ForceQuit.Target.init(userInfo:))
        await MainActor.run {
            switch action {
            case "forceQuit":
                HungApps.forceQuit(named)
            case "ignoreDay", "ignore":
                var state = HealthAlerts.State.load()
                state.ignore(key, for: action == "ignore" ? nil : 86_400)
                state.save()
            case UNNotificationDismissActionIdentifier: break
            default:
                // Opens (or brings back) the main window on the module that can fix the issue; see RootView.onOpenURL.
                NSWorkspace.shared.open(URL(string: "tidymac://open/\(target)")!)
            }
        }
    }

    // MARK: Open at Login

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    static func setOpensAtLogin(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
