import SwiftUI
import TidyCore
import UserNotifications

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, scanning, applications, notifications, automations
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .scanning: String(localized: "Scanning")
        case .applications: String(localized: "Applications")
        case .notifications: String(localized: "Notifications")
        case .automations: String(localized: "Automations")
        }
    }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .scanning: "viewfinder"
        case .applications: "macwindow"
        case .notifications: "bell"
        case .automations: "clock"
        }
    }
}

/// The Settings page inside the main window: five tabs at the top, and the one picked, as wide as the other pages.
struct SettingsPage: View {
    @ObservedObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: String(localized: "Settings")) { EmptyView() }
            SegmentedPills(label: String(localized: "Sections of the settings"), choices: SettingsTab.allCases.map { .init(value: $0, title: $0.title, symbol: $0.symbol) },
                           selection: Binding(get: { app.settingsTab }, set: { tab in animate(Motion.page) { app.settingsTab = tab } }), width: 134, height: 28, fades: true)
                .padding(.horizontal, DS.Size.margin).padding(.top, 4).padding(.bottom, 14)
            Group {
                switch app.settingsTab {
                case .general: GeneralSettingsView(app: app)
                case .scanning: ScanSettingsView()
                case .applications: ApplicationSettingsView()
                case .notifications: NotificationSettingsView(isOff: app.stage.notificationsOff)
                case .automations: AutomationSettingsView(stage: app.demo ? app.stage : nil)
                }
            }
            .id(app.settingsTab).arrives()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - General

/// Settings › General.
struct GeneralSettingsView: View {
    @ObservedObject var app: AppState
    @AppStorage(GeneralSettings.soundsKey) private var sounds = true
    @AppStorage(GeneralSettings.reduceMotionKey) private var reduceMotion = GeneralSettings.ReduceMotion.system.rawValue
    @AppStorage(GeneralSettings.keepInDockKey) private var keepInDock = true
    @AppStorage(GeneralSettings.showInMenuBarKey) private var showInMenuBar = true
    @AppStorage(GeneralSettings.assistantKey) private var assistant = true
    @AppStorage(GeneralSettings.appearanceKey) private var appearance = GeneralSettings.Appearance.system.rawValue
    @AppStorage(GeneralSettings.cleanOnEjectKey) private var cleanOnEject = false
    @State private var openAtLogin = HealthMonitor.opensAtLogin
    @State private var loginError: String?
    @State private var fullDiskAccess = Permissions.hasFullDiskAccess

    private var hasAccess: Bool { app.demo ? !app.stage.limitedAccess : fullDiskAccess }

    var body: some View {
        SettingsForm {
            SettingsGroup(title: String(localized: "Appearance")) {
                HStack(spacing: 18) {
                    ForEach(GeneralSettings.Appearance.allCases, id: \.self) { mode in
                        AppearanceTile(mode: mode, selected: appearance == mode.rawValue) {
                            appearance = mode.rawValue
                            AppDelegate.applyAppearance(GeneralSettings.appearance(app.defaults))
                        }
                    }
                    Spacer()
                }
                .padding(16)
            }
            SettingsGroup(title: String(localized: "Window")) {
                SwitchRow(title: String(localized: "Show recommendations"), first: true, isOn: $assistant)
                SettingsRow(title: String(localized: "Reduce Motion")) {
                    let all = GeneralSettings.ReduceMotion.allCases
                    PickButton(label: String(localized: "Reduce Motion"), value: (GeneralSettings.ReduceMotion(rawValue: reduceMotion) ?? .system).title) {
                        Choices(values: all.map(\.rawValue), title: { raw in all.first { $0.rawValue == raw }?.title ?? raw }, selection: $reduceMotion)
                    }
                }
                SwitchRow(title: String(localized: "Play sounds for main TidyMac actions"), isOn: $sounds)
            }
            SettingsGroup(title: String(localized: "Menu and Dock")) {
                SettingsRow(title: String(localized: "Open at Login"), detail: String(localized: "Keeps the menu and its alerts running after a restart."), problem: loginError, first: true) {
                    Switch(label: String(localized: "Open at Login"), isOn: Binding(get: { openAtLogin }, set: { on in
                        guard !app.demo else { openAtLogin = on; return }
                        do { try HealthMonitor.setOpensAtLogin(on); loginError = nil } catch { loginError = error.localizedDescription }
                        openAtLogin = HealthMonitor.opensAtLogin
                    }))
                }
                SwitchRow(title: String(localized: "Show TidyMac in the menu bar"), isOn: $showInMenuBar)
                    .onChange(of: showInMenuBar) { _ in if !app.demo { TrayController.updateVisibility(); AppDelegate.updateDockIcon() } }
                SwitchRow(title: String(localized: "Keep icon in Dock when TidyMac is not open"), isOn: $keepInDock)
                    .onChange(of: keepInDock) { _ in if !app.demo { AppDelegate.updateDockIcon() } }
                SwitchRow(title: String(localized: "Clean a drive before ejecting it"), detail: String(localized: "First empties that drive's Trash. Those files are deleted for good."), isOn: $cleanOnEject)
            }
            SettingsGroup(title: String(localized: "Full Disk Access")) {
                SettingsRow(title: hasAccess ? String(localized: "Full Disk Access is on") : String(localized: "Full Disk Access is off"),
                            detail: hasAccess ? String(localized: "TidyMac can read the folders macOS protects.") : String(localized: "TidyMac skips the folders macOS protects."),
                            symbol: hasAccess ? "checkmark" : "exclamationmark.triangle", tint: hasAccess ? DS.safe : DS.caution, first: true) {
                    if !hasAccess { Button("Turn On") { app.actions.open(Permissions.fullDiskAccessSettings) }.buttonStyle(.small) }
                }
            }
            UpdateSettingsView()
            if Bundle.main.bundleIdentifier != nil {
                SettingsGroup {
                    SettingsRow(title: String(localized: "Uninstall TidyMac"), detail: String(localized: "Removes the app and the files it keeps, such as its settings and caches."), first: true) {
                        Button("Uninstall...") { if !app.demo { app.uninstallTarget = Bundle.main.bundleURL; app.openApplications(.apps) } }.buttonStyle(.small)
                    }
                }
            }
        }
        // Picks up access granted in System Settings while this window was open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in fullDiskAccess = Permissions.hasFullDiskAccess }
    }
}

/// A small preview of the window in one appearance, with its name under it.
struct AppearanceTile: View {
    let mode: GeneralSettings.Appearance
    let selected: Bool
    let action: () -> Void

    private func preview(dark: Bool) -> some View {
        let back = dark ? Color(hex: 0x1A1C1F) : .white, side = dark ? Color(hex: 0x2A2D32) : Color(hex: 0xECEEF2)
        let line = dark ? Color(hex: 0x3A3F47) : Color(hex: 0xE3E6EC), used = dark ? Color(hex: 0x7B8492) : Color(hex: 0x6B7381)
        return ZStack(alignment: .topLeading) {
            back
            side.frame(width: 27)
            HStack(spacing: 1) { used.frame(width: 36); Rectangle().fill(DS.solid).frame(width: 10); line }.frame(width: 71, height: 13).clipShape(RoundedRectangle(cornerRadius: 4)).offset(x: 36, y: 14)
            RoundedRectangle(cornerRadius: 3).fill(line).frame(width: 71, height: 5).offset(x: 36, y: 35)
            RoundedRectangle(cornerRadius: 3).fill(line).frame(width: 56, height: 5).offset(x: 36, y: 46)
        }
        .frame(width: 116, height: 74)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Group {
                    if mode == .system {
                        preview(dark: false).overlay(preview(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 58) })
                    } else {
                        preview(dark: mode == .dark)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.line, lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.accent, lineWidth: 3).padding(-3).opacity(selected ? 1 : 0))
                .animation(Motion.animation(Motion.toggle), value: selected)
                Text(mode == .system ? String(localized: "Same as macOS") : mode.title).font(selected ? DS.Text.smallStrong : DS.Text.small)
            }
        }
        .buttonStyle(RowButton(radius: 9))
        .accessibilityLabel(mode.title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The Updates and Advanced parts of Settings › General. Asks GitHub only when requested, or once a day if that is turned on.
struct UpdateSettingsView: View {
    private enum Status: Equatable { case idle, checking, failed, finished(SelfUpdate.Outcome) }

    @AppStorage(GeneralSettings.checkUpdatesKey) private var checksDaily = false
    @AppStorage(GeneralSettings.installUpdatesKey) private var installsAutomatically = false
    @State private var status = Status.idle
    @State private var installing = false
    @State private var installError: String?
    @State private var copied = false
    /// Unknown until the check ran; false for a copy signed without a developer, which cannot replace itself.
    @State private var canInstall: Bool?
    @Environment(\.demo) private var demo

    private var actions: SystemActions { SystemActions(demo: demo) }

    private var versionLabel: String {
        if demo { return "TidyMac 7.7.7" }
        guard let version = SelfUpdate.currentVersion else { return String(localized: "Development build") }
        return SelfUpdate.currentBuild.map { "TidyMac \(version) (\($0))" } ?? "TidyMac \(version)"
    }

    private var statusLine: String {
        switch status {
        case .idle: demo ? String(localized: "TidyMac is up to date.") : String(localized: "Not checked yet")
        case .checking: String(localized: "Checking…")
        case .failed: String(localized: "Could not reach GitHub. Try again later.")
        case .finished(.upToDate): String(localized: "TidyMac is up to date.")
        case .finished(.available(let release)): String(localized: "TidyMac \(release.version) is available.")
        }
    }

    var body: some View {
        Group {
            SettingsGroup(title: String(localized: "Updates"),
                          note: String(localized: "A check asks GitHub for the latest release and sends nothing about your Mac. An automatic install checks that the release was made by the same developer before it takes its place.")) {
                SettingsRow(title: versionLabel, detail: statusLine, problem: installError, first: true) {
                    HStack(spacing: 8) {
                        if status == .checking || installing { Spinner() }
                        if case .finished(.available(let release)) = status {
                            Button("Download...") { actions.open(release.page) }.buttonStyle(.small)
                            if release.archive != nil, canInstall == true { Button("Install and Restart") { Task { await install(release) } }.buttonStyle(.small).disabled(installing) }
                        } else {
                            Button("Check") { Task { await check() } }.buttonStyle(.small).disabled(status == .checking)
                        }
                    }
                }
                SwitchRow(title: String(localized: "Check for new versions once a day"), isOn: $checksDaily)
                // A copy that cannot install shows the switch off, whatever was saved: it would do nothing.
                SwitchRow(title: String(localized: "Install new versions automatically"),
                          detail: canInstall == false ? String(localized: "This copy of TidyMac cannot replace itself: it is not signed by a developer account, or its folder is read-only. Download new versions from the project page.")
                              : String(localized: "When you quit TidyMac."),
                          isOn: Binding(get: { installsAutomatically && canInstall != false }, set: { installsAutomatically = $0 }))
                    .disabled(!demo && (!checksDaily || canInstall != true))
            }
            SettingsGroup(title: String(localized: "Advanced")) {
                CommandLineSettings()
                SettingsRow(title: String(localized: "Diagnostic info"), detail: String(localized: "Version, macOS, Mac model, permissions and settings, for a bug report. No file, app or user names."), first: CommandLineSettings.isHidden) {
                    Button(copied ? String(localized: "Copied") : String(localized: "Copy")) { Task { await copyDiagnostics() } }.buttonStyle(.small)
                }
                SettingsRow(title: String(localized: "Project page"), detail: String(localized: "Source code, versions and known problems on GitHub.")) {
                    HStack(spacing: 8) {
                        Button("Report a problem") { actions.open(SelfUpdate.issuesPage) }.buttonStyle(.small)
                        Button("Open") { actions.open(SelfUpdate.projectPage) }.buttonStyle(.small)
                    }
                }
                SettingsRow(title: String(localized: "Support TidyMac"), detail: String(localized: "TidyMac is free. If it helps you, you can buy its author a coffee on Ko-fi.")) {
                    Button("Open") { actions.open(SelfUpdate.supportPage) }.buttonStyle(.small)
                }
            }
        }
        .task { if !demo, let can = await readInBackground({ UpdateInstaller.canInstall() }) { canInstall = can } }
    }

    /// Puts the report on the pasteboard. The user pastes it where they choose: nothing is sent.
    private func copyDiagnostics() async {
        if !demo {
            var notifications: String?
            if Bundle.main.bundleIdentifier != nil {
                let names: [UNAuthorizationStatus: String] = [.notDetermined: "not asked yet", .denied: "denied", .authorized: "allowed", .provisional: "provisional"]
                let status = await notificationAuthorization()
                notifications = names[status] ?? "unknown"
            }
            let opensAtLogin = HealthMonitor.opensAtLogin
            // It runs `diskutil`, which would hold the window.
            guard let text = await readInBackground({ [notifications] in
                DiagnosticInfo.current(notifications: notifications, opensAtLogin: opensAtLogin).text
            }) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        copied = true
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        copied = false
    }

    private func install(_ release: SelfUpdate.Release) async {
        installing = true; installError = nil
        defer { installing = false }
        installError = await installAndRestart(release)
    }

    private func check() async {
        guard !demo else { status = .finished(.upToDate); return }
        status = .checking
        // Asking again brings back a version put off with "Later".
        UserDefaults.standard.removeObject(forKey: SelfUpdate.skippedKey)
        if let outcome = try? await SelfUpdate.check() { status = .finished(outcome) } else { status = .failed }
    }
}

/// Offers to put `tidymac` on the PATH. Not shown by a copy that has no tool to link to.
struct CommandLineSettings: View {
    @State private var state = CommandLineLink.state()
    @State private var failure: String?
    @Environment(\.demo) private var demo
    static var isHidden: Bool { CommandLineLink.state() == .unavailable }

    var body: some View {
        if state != .unavailable {
            SettingsRow(title: String(localized: "Command line tool"), detail: detail, problem: failure, first: true) {
                if state == .absent || state == .elsewhere {
                    Button(state == .absent ? String(localized: "Install") : String(localized: "Update Link")) {
                        guard !demo else { return }
                        do { try CommandLineLink.install(); failure = nil } catch { failure = error.localizedDescription }
                        state = CommandLineLink.state()
                    }
                    .buttonStyle(.small)
                }
            }
            // Picks up a link made or removed in a terminal while this window was open.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                state = CommandLineLink.state()
                failure = nil
            }
        }
    }

    private var detail: String {
        let path = Paths.abbreviate(CommandLineLink.location)
        return switch state {
        case .installed: String(localized: "Installed at \(path). If your terminal does not find tidymac, add ~/.local/bin to your PATH.")
        case .elsewhere: String(localized: "\(path) points to another copy of TidyMac.")
        case .occupied: String(localized: "\(path) is already used by something else.")
        case .absent, .unavailable: String(localized: "Adds the tidymac command at \(path), to scan your Mac from a terminal. No password is needed.")
        }
    }
}

// MARK: - Scanning

/// Settings › Scanning: pages for the Full Scan, categories for Cleanup, and the Ignore List.
struct ScanSettingsView: View {
    @State private var settings = ScanSettings.load()
    @State private var started = false
    @Environment(\.demo) private var demo

    var body: some View {
        SettingsForm {
            SettingsGroup(title: String(localized: "Full Scan")) {
                SwitchGrid(entries: entries(ScanSettings.smartCareModules, off: settings.disabledSmartCare)) { settings.disabledSmartCare.formSymmetricDifference([$0]) }
            }
            SettingsGroup(title: String(localized: "Categories of Cleanup"), note: String(localized: "The Full Scan uses them too. All Tools always runs the tool you pick.")) {
                SwitchGrid(entries: entries(CleanupEngine.categories.map { ($0.id, $0.title) }, off: settings.disabledCleanup)) { settings.disabledCleanup.formSymmetricDifference([$0]) }
            }
            IgnoreListSettingsView()
        }
        .onAppear { if demo, !started { settings = ScanSettings.load(defaults: Defaults.demo) }; started = true }
        .onChange(of: settings) { $0.save(defaults: Defaults.store(demo: demo)) }
    }

    /// The last page or category that is still on cannot be turned off: a scan of nothing would look like a clean Mac.
    private func entries(_ all: [(id: String, title: String)], off: Set<String>) -> [SwitchGrid.Entry] {
        let last = all.filter { !off.contains($0.id) }.count == 1
        return all.map { .init(id: $0.id, title: $0.title, isOn: !off.contains($0.id), isLocked: last && !off.contains($0.id)) }
    }
}

/// What scans leave out, by category, with a way to bring it back.
struct IgnoreListSettingsView: View {
    @State private var entries: [IgnoreList.Entry] = []
    @State private var asksToClear = false
    @Environment(\.demo) private var demo

    private var sorted: [IgnoreList.Entry] { entries.sorted { ($0.section.title, $1.date) < ($1.section.title, $0.date) } }

    var body: some View {
        SettingsGroup(title: String(localized: "Ignore List"), note: String(localized: "All changes take effect after a new scan.")) {
            if entries.isEmpty {
                EmptyState(art: .rows, symbol: "eye.slash", title: String(localized: "Nothing is ignored"),
                           message: String(localized: "In the results of a scan, right-click an item and choose Add to Ignore List."))
                    .padding(.vertical, 24)
            }
            ForEach(Array(sorted.enumerated()), id: \.element.id) { i, entry in
                SettingsRow(title: entry.title, detail: [entry.section.title, entry.subtitle].compactMap { $0 }.joined(separator: " · "), first: i == 0) {
                    RoundButton(symbol: "xmark", label: String(localized: "Remove \(entry.title) from the Ignore List"), filled: false) { remove([entry.id]) }
                }
            }
            if entries.count > 1 {
                SettingsRow(title: String(localized: "Empty the list"), detail: String(localized: "These items will show up in the next results.")) {
                    if asksToClear {
                        HStack(spacing: 8) {
                            Button("Cancel") { asksToClear = false }.buttonStyle(.small)
                            Button("Remove All") { remove(Set(entries.map(\.id))); asksToClear = false }.buttonStyle(PillButton(kind: .danger, small: true))
                        }
                    } else {
                        MenuPill(title: String(localized: "Remove...")) {
                            ForEach(sections) { section in Button(section.title) { remove(Set(entries.filter { $0.section == section }.map(\.id))) } }
                            Divider()
                            Button("Remove All...") { asksToClear = true }
                        }
                    }
                }
            }
        }
        .onAppear { if !demo { entries = IgnoreList.entries() } }
    }

    private var sections: [IgnoreList.Section] {
        let used = Set(entries.map(\.section))
        return IgnoreList.Section.allCases.filter(used.contains)
    }

    private func remove(_ ids: Set<String>) {
        if !demo { IgnoreList.remove(ids) }
        animate(Motion.fold) { entries.removeAll { ids.contains($0.id) } }
    }
}

// MARK: - Applications

/// Settings › Applications: how the Uninstaller finds apps and what happens when one is deleted by hand.
struct ApplicationSettingsView: View {
    private static let trashedKey = "\(HealthAlerts.Settings.defaultsKey).trashedApps"
    @AppStorage(trashedKey) private var reviewLeftovers = HealthAlerts.Settings().trashedApps
    @State private var folders = Uninstaller.extraFolders().map(\.path)
    @State private var refused = false
    @Environment(\.demo) private var demo

    private var shown: [String] { demo && folders.isEmpty ? ["/Users/demo/Applications/Studio"] : folders }

    var body: some View {
        SettingsForm {
            SettingsGroup(title: String(localized: "Where TidyMac looks for apps"), note: String(localized: "Drives you plug in are included automatically.")) {
                SettingsRow(title: String(localized: "Applications"), detail: "/Applications", symbol: "folder", first: true) { EmptyView() }
                SettingsRow(title: "~/Applications", detail: String(localized: "In your home folder"), symbol: "folder") { EmptyView() }
                ForEach(shown, id: \.self) { path in
                    SettingsRow(title: demo ? "~/Applications/Studio" : Paths.abbreviate(URL(fileURLWithPath: path)), detail: String(localized: "Added by you"), symbol: "folder") {
                        RoundButton(symbol: "xmark", label: String(localized: "Stop looking here"), filled: false) { folders.removeAll { $0 == path }; save() }
                    }
                }
                SettingsRow(title: String(localized: "Another folder"), detail: String(localized: "In your home folder or on a drive."), problem: refused ? String(localized: "TidyMac only looks in your home folder and on drives.") : nil) {
                    Button("Add Folder...") { addFolder() }.buttonStyle(.small)
                }
            }
            SettingsGroup(title: String(localized: "When an app is deleted"),
                          note: reviewLeftovers && !demo && SystemMonitor.trashedApps() == nil ? String(localized: "Allow Full Disk Access so TidyMac can see apps in the Trash.") : "") {
                SwitchRow(title: String(localized: "Check for leftovers"), detail: String(localized: "TidyMac offers to remove the files left by an app put in the Trash."), first: true, isOn: $reviewLeftovers)
            }
            SettingsGroup(title: "Finder", note: String(localized: "If Uninstall with TidyMac is not there, open Keyboard Shortcuts, choose Services, then Files and Folders, and tick it.")) {
                SettingsRow(title: String(localized: "Uninstall from a right click"), detail: String(localized: "In Quick Actions or Services, at the bottom of the menu."), first: true) {
                    Button("Open Settings") { SystemActions(demo: demo).open(SettingsPane.keyboard) }.buttonStyle(.small)
                }
            }
        }
    }

    private func addFolder() {
        guard !demo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        guard panel.runModal() == .OK else { return }
        refused = false
        for url in panel.urls {
            if Uninstaller.canSearch(url) { if !folders.contains(url.standardizedFileURL.path) { folders.append(url.standardizedFileURL.path) } }
            else { refused = true }
        }
        save()
    }

    private func save() { if !demo { UserDefaults.standard.set(folders, forKey: Uninstaller.extraFoldersKey) } }
}

// MARK: - Notifications

/// Settings › Notifications: what TidyMac warns about while it, or its menu, is running.
struct NotificationSettingsView: View {
    private static let k = HealthAlerts.Settings.defaultsKey
    private static let d = HealthAlerts.Settings()
    @AppStorage("\(k).lowDisk") private var lowDisk = d.lowDisk
    @AppStorage("\(k).freeSpaceLimit") private var freeSpaceLimit = Int(d.freeSpaceLimit)
    @AppStorage("\(k).trashSize") private var trashSize = d.trashSize
    @AppStorage("\(k).trashLimit") private var trashLimit = Int(d.trashLimit)
    @AppStorage("\(k).memory") private var memory = d.memory
    @AppStorage("\(k).battery") private var battery = d.battery
    @AppStorage("\(k).threats") private var threats = d.threats
    @AppStorage("\(k).externalDrives") private var externalDrives = d.externalDrives
    @AppStorage("\(k).driveConnected") private var driveConnected = d.driveConnected
    @AppStorage("\(k).bluetooth") private var bluetooth = d.bluetooth
    @AppStorage("\(k).hungApps") private var hungApps = d.hungApps
    @AppStorage("\(k).heavyChrome") private var heavyChrome = d.heavyChrome

    /// Shown as macOS refusing them, for a picture of the demo.
    var isOff = false
    @State private var authorization: UNAuthorizationStatus?
    @Environment(\.demo) private var demo

    private let freeSpaceOptions = [5, 10, 20, 50].map { $0 * 1_000_000_000 }
    private let trashOptions = [500_000_000, 1_000_000_000, 2_000_000_000, 5_000_000_000, 10_000_000_000]

    var body: some View {
        SettingsForm {
            if authorization == .denied || isOff {
                SettingsGroup {
                    SettingsRow(title: String(localized: "Notifications are turned off for TidyMac."), detail: String(localized: "macOS blocks them: none of the alerts below will reach you."), symbol: "exclamationmark.triangle", tint: DS.caution, first: true) {
                        Button("Open System Settings") { SystemActions(demo: demo).open(SettingsPane.notifications) }.buttonStyle(.small)
                    }
                }
            }
            SettingsGroup(title: String(localized: "Disk Space"), note: trashSize && !demo && !TrashSize.shared.isReadable ? String(localized: "Allow Full Disk Access to analyze Trash contents.") : "") {
                limitRow(String(localized: "Warn when free space is less than"), isOn: $lowDisk, limit: $freeSpaceLimit, options: freeSpaceOptions, first: true)
                limitRow(String(localized: "Notify if Trash size exceeds"), isOn: $trashSize, limit: $trashLimit, options: trashOptions)
                SwitchRow(title: String(localized: "Suggest to clean up overfilled external drives"), isOn: $externalDrives)
                SwitchRow(title: String(localized: "Notify when a drive is connected to the Mac"), isOn: $driveConnected)
            }
            SettingsGroup(title: String(localized: "Mac Health")) {
                SwitchRow(title: String(localized: "Notify when too low on free RAM"), first: true, isOn: $memory)
                SwitchRow(title: String(localized: "Warn about critical battery health"), isOn: $battery)
                SwitchRow(title: String(localized: "Warn when connected device batteries are running low"), isOn: $bluetooth)
            }
            SettingsGroup(title: String(localized: "Applications")) {
                SwitchRow(title: String(localized: "Notify about hung applications"), detail: String(localized: "You can force quit them from the notification."), first: true, isOn: $hungApps)
                SwitchRow(title: String(localized: "Notify when Chrome uses too much memory"), isOn: $heavyChrome)
            }
            SettingsGroup(title: String(localized: "Privacy & Security")) {
                SwitchRow(title: String(localized: "Notify about suspicious background items"), detail: String(localized: "Agents and daemons are checked every 15 minutes while TidyMac or its menu is running."), first: true, isOn: $threats)
            }
        }
        .task {
            guard !demo, Bundle.main.bundleIdentifier != nil else { return }
            authorization = await notificationAuthorization()
        }
    }

    private func limitRow(_ title: String, isOn: Binding<Bool>, limit: Binding<Int>, options: [Int], first: Bool = false) -> some View {
        SettingsRow(title: title, first: first) {
            HStack(spacing: 14) {
                PickButton(label: title, value: FileSize.format(Int64(limit.wrappedValue))) { Choices(values: options, title: { FileSize.format(Int64($0)) }, selection: limit) }.disabled(!isOn.wrappedValue)
                Switch(label: title, isOn: isOn)
            }
        }
    }
}
