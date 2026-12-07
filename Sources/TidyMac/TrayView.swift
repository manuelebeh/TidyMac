import SwiftUI
import TidyCore

/// Readings behind the menu bar. It lives as long as the app: a light check every minute keeps the menu bar badge
/// current while the menu is closed, and the cheap readings refresh every 2 s while it is open.
@MainActor
final class MonitorModel: ObservableObject {
    /// Samples kept for the CPU and network charts (2 minutes at one reading every 2 s).
    static let historyLength = 60

    @Published var storage = SystemMonitor.storage()
    @Published var memory = SystemMonitor.memory()
    @Published var cpu = SystemMonitor.cpu()
    @Published var battery = SystemMonitor.battery()
    @Published var network = SystemMonitor.network()
    @Published var networkInfo: SystemMonitor.NetworkInfo?
    @Published var cpuHistory: [Double] = []
    @Published var cpuUserHistory: [Double] = []
    @Published var cpuSystemHistory: [Double] = []
    /// Marketing name such as "MacBook Pro", read once (system_profiler is slow).
    @Published var machine = "Mac"
    @Published var downloadHistory: [Double] = []
    @Published var uploadHistory: [Double] = []
    @Published var trash: TrashSize.Reading?
    @Published var health: MacHealth?
    @Published var hungApps: [NSRunningApplication] = []
    /// The apps named in the pending "Force Quit" confirmation.
    @Published var confirmingForceQuit: [ForceQuit.Target]?
    @Published var issues: [SystemMonitor.Issue] = []
    @Published var ignored = SystemMonitor.IgnoredIssues.load()
    @Published var freeingMemory = false
    @Published var emptyingTrash = false
    @Published var speedTest: (download: Double, upload: Double)?
    @Published var testingSpeed = false
    @Published var speedTestFailed = false
    @Published var consumers: [SystemMonitor.Consumer] = []
    @Published var drives: [SystemMonitor.Drive] = []
    @Published var bluetooth: [SystemMonitor.BluetoothDevice] = []
    @Published var driveHealth: SystemMonitor.DriveHealth?
    @Published var ejecting: Set<String> = []
    @Published var ejectMessage: String?
    /// Top Consumers are only read while the Memory or CPU details are open.
    var wantsConsumers = false
    private var fastTimer: Timer?
    private var slowTimer: Timer?
    private var slowRunning = false
    private var ticks = 0

    init(background: Bool = true) {
        if background { startBackground() }
    }

    var visibleIssues: [SystemMonitor.Issue] { ignored.visible(issues) }
    /// The Screen Cleaning reminder is a suggestion, not something that needs attention.
    var needsAttention: Bool { visibleIssues.contains { $0.kind != .screenCleaning } }

    func startBackground() {
        slowTimer?.invalidate()
        slowTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in Task { @MainActor in self.refreshSlow() } }
        slowTimer?.tolerance = 30
        Task { try? await Task.sleep(for: .seconds(3)); refreshSlow() }
    }

    func start() {
        if machine == "Mac" { Task { machine = await Task.detached { SystemMonitor.machineName() }.value } }
        refreshFast()
        refreshSlow()
        fastTimer?.invalidate()
        fastTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Task { @MainActor in self.refreshFast() } }
        fastTimer?.tolerance = 0.4
    }

    func stop() { fastTimer?.invalidate(); fastTimer = nil; confirmingForceQuit = nil }

    /// Cheap readings, every 2 s while the menu is open. Drives, Bluetooth and the connection info follow every 10 s,
    /// off the main thread: `system_profiler` and CoreWLAN take tens to hundreds of milliseconds.
    func refreshFast() {
        storage = SystemMonitor.storage()
        memory = SystemMonitor.memory()
        cpu = SystemMonitor.cpu()
        battery = SystemMonitor.battery()
        network = SystemMonitor.network()
        Self.append(cpu.load, to: &cpuHistory)
        Self.append(cpu.user, to: &cpuUserHistory)
        Self.append(cpu.system, to: &cpuSystemHistory)
        Self.append(network.download, to: &downloadHistory)
        Self.append(network.upload, to: &uploadHistory)
        let wantsConsumers = wantsConsumers, every10s = ticks % 5 == 0
        ticks += 1
        updateIssues()
        guard wantsConsumers || every10s else { return }
        Task {
            let r = await Task.detached {
                (wantsConsumers ? SystemMonitor.consumers() : nil, every10s ? SystemMonitor.externalDrives() : nil,
                 every10s ? SystemMonitor.bluetoothDevices() : nil, every10s ? SystemMonitor.networkInfo() : nil)
            }.value
            if let c = r.0 { consumers = c }
            if let d = r.1 { drives = d }
            if let b = r.2 { bluetooth = b }
            if every10s { networkInfo = r.3 }
            updateIssues()
        }
    }

    /// The expensive readings, every two minutes even while the menu is closed: Trash size, drives, Bluetooth, drive health, frozen apps and Mac Health.
    func refreshSlow() {
        guard !slowRunning else { return }
        slowRunning = true
        hungApps = HungApps.current()
        if hungApps.isEmpty { confirmingForceQuit = nil }
        let known = driveHealth
        let fda = Permissions.hasFullDiskAccess, screenDue = ScreenCleaningSession.reminderDue
        Task {
            let r = await Task.detached {
                let drive = known ?? SystemMonitor.driveHealth()
                let trash = TrashSize.shared.read()
                return (trash, SystemMonitor.externalDrives(), SystemMonitor.bluetoothDevices(), drive,
                        MacHealth.current(hasFullDiskAccess: fda, screenCleaningDue: screenDue, driveHealth: drive, trash: trash))
            }.value
            trash = r.0; drives = r.1; bluetooth = r.2; driveHealth = r.3; health = r.4
            if fastTimer == nil { storage = SystemMonitor.storage(); memory = SystemMonitor.memory() }
            slowRunning = false
            updateIssues()
        }
    }

    func updateIssues() {
        issues = SystemMonitor.issues(storage: storage, memory: memory, trashSize: trash?.size, trashedApps: trash?.apps ?? 0,
                                      screenCleaningDue: ScreenCleaningSession.reminderDue,
                                      trashLimit: HealthAlerts.Settings.load().trashLimit,
                                      hungApps: hungApps.compactMap(\.localizedName), bluetooth: bluetooth, drives: drives)
    }

    static func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }

    /// Everything at once, synchronously; for `--snapshot-tray`, which renders a single frame.
    func loadAllNow() {
        for _ in 0..<12 { refreshFast(); usleep(150_000) }
        consumers = SystemMonitor.consumers(); bluetooth = SystemMonitor.bluetoothDevices(); driveHealth = SystemMonitor.driveHealth()
        drives = SystemMonitor.externalDrives(); networkInfo = SystemMonitor.networkInfo(); trash = TrashSize.shared.read()
        hungApps = HungApps.current(); machine = SystemMonitor.machineName()
        health = MacHealth.current(hasFullDiskAccess: Permissions.hasFullDiskAccess, screenCleaningDue: ScreenCleaningSession.reminderDue,
                                   driveHealth: driveHealth, trash: trash)
        updateIssues()
    }

    func ignore(_ kind: SystemMonitor.Issue.Kind, _ option: SystemMonitor.IgnoreOption) {
        ignored.ignore(kind, option)
        ignored.save()
    }

    func loadConsumers() {
        wantsConsumers = true
        Task { consumers = await Task.detached { SystemMonitor.consumers() }.value }
    }

    /// Quit and Force Quit are offered for apps; plain processes are left alone.
    func quit(_ c: SystemMonitor.Consumer, force: Bool) {
        guard let pid = c.pid, let app = NSRunningApplication(processIdentifier: pid) else { return }
        _ = force ? app.forceTerminate() : app.terminate()
        Task { try? await Task.sleep(for: .seconds(1.5)); loadConsumers() }
    }

    /// "Force Quit All" on the Non-responsive applications issue. `hungApps` can be a minute old, so it is read again
    /// and the apps still hung are named for confirmation.
    func askToForceQuitHungApps() {
        hungApps = HungApps.current()
        let targets = hungApps.compactMap(ForceQuit.Target.init)
        confirmingForceQuit = targets.isEmpty ? nil : targets
        updateIssues()
    }

    func forceQuitConfirmed() {
        guard let confirmed = confirmingForceQuit else { return }
        confirmingForceQuit = nil
        HungApps.forceQuit(confirmed)
        Task { try? await Task.sleep(for: .seconds(1.5)); refreshSlow() }
    }

    func eject(_ list: [SystemMonitor.Drive]) {
        ejectMessage = nil
        ejecting.formUnion(list.map(\.id))
        let clean = GeneralSettings.cleansOnEject()
        Task {
            var failed: [String] = []
            var cleaned: Int64 = 0
            for d in list {
                // "Clean up junk automatically on ejection": the drive's own Trash, which would otherwise stay on it.
                if clean, !d.isDiskImage {
                    let junk = await Task.detached { SystemMonitor.driveTrash(d) }.value
                    if !junk.isEmpty { cleaned += await Task.detached { await Executor.run(junk, measure: false) }.value.deleted }
                }
                let ok = await Task.detached { (try? NSWorkspace.shared.unmountAndEjectDevice(at: d.url)) != nil }.value
                if !ok { failed.append(d.name) }
                ejecting.remove(d.id)
            }
            ejectMessage = failed.isEmpty ? String(localized: "Successfully ejected!") : String(localized: "\(failed.joined(separator: ", ")) could not be ejected.")
            if cleaned > 0 { ejectMessage! += String(localized: " \(FileSize.format(cleaned)) deleted from the drive’s Trash.") }
            drives = await Task.detached { SystemMonitor.externalDrives() }.value
            updateIssues()
        }
    }

    /// `purge` needs root, so TidyMac asks for the password; there is no privileged helper.
    func freeUpMemory() {
        freeingMemory = true
        Task {
            var item = ResultItem(title: String(localized: "Free Up RAM"), action: .run(Command("/usr/sbin/purge"), admin: true))
            item.category = "maintenance"
            _ = await Task.detached { [item] in await Executor.run([item]) }.value
            freeingMemory = false
            refreshFast()
        }
    }

    /// The Trash component's Free Up. Same rule as Cleanup's Trash Bins: what is already in the Trash is deleted for good.
    func emptyTrash() {
        emptyingTrash = true
        Task {
            _ = await Task.detached {
                let items = Paths.children(Paths.home(".Trash"), hidden: true).map { url -> ResultItem in
                    var i = ResultItem.file(url, subtitle: String(localized: "Trash"), action: .delete(url)); i.category = "trash"; return i
                }
                return await Executor.run(items)
            }.value
            emptyingTrash = false
            refreshSlow()
        }
    }

    func runSpeedTest() {
        testingSpeed = true; speedTest = nil; speedTestFailed = false
        Task {
            speedTest = await Task.detached { SystemMonitor.speedTest() }.value
            speedTestFailed = speedTest == nil
            testingSpeed = false
        }
    }
}

/// Apps the window server marks as not responding (the spinning cursor), through SkyLight's `CGSEventIsAppUnresponsive`.
/// Private API: when a symbol is missing, nothing is reported.
enum HungApps {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias IsUnresponsive = @convention(c) (Int32, UnsafePointer<ProcessSerialNumber>) -> Bool
    private typealias ProcessForPID = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

    private static let api: (MainConnection, IsUnresponsive, ProcessForPID)? = {
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(sky, "CGSMainConnectionID"), let check = dlsym(sky, "CGSEventIsAppUnresponsive"),
              let psn = dlsym(dlopen(nil, RTLD_LAZY), "GetProcessForPID") else { return nil }
        return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(check, to: IsUnresponsive.self),
                unsafeBitCast(psn, to: ProcessForPID.self))
    }()

    @MainActor static func current() -> [NSRunningApplication] {
        guard let (main, check, processForPID) = api else { return [] }
        let connection = main()
        return NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, !app.isTerminated else { return false }
            var psn = ProcessSerialNumber()
            return processForPID(app.processIdentifier, &psn) == noErr && check(connection, &psn)
        }
    }

    /// Force quits those of `confirmed` that are still not responding.
    @MainActor static func forceQuit(_ confirmed: [ForceQuit.Target]) {
        let hung = current()
        let pids = Set(ForceQuit.stillHung(confirmed: confirmed, now: hung.compactMap(ForceQuit.Target.init)).map(\.pid))
        for app in hung where pids.contains(app.processIdentifier) { app.forceTerminate() }
    }
}

extension ForceQuit.Target {
    /// Nil for an app with no name: it could not be named to the user.
    init?(_ app: NSRunningApplication) {
        guard let name = app.localizedName else { return nil }
        self.init(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier, launched: app.launchDate)
    }
}

/// The menu bar icon, with a dot when an issue needs attention.
/// It stays a template image so macOS tints it for light and dark menu bars.
enum MenuBarIcon {
    /// The app icon's "T" with a dot cut out of the stem, drawn in one colour for the menu bar to tint.
    private static func glyph() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1.5, y: 11, width: 15, height: 4.6), xRadius: 2.2, yRadius: 2.2).fill()
            NSBezierPath(roundedRect: NSRect(x: 6.5, y: 1.8, width: 5, height: 12.5), xRadius: 2.2, yRadius: 2.2).fill()
            // A round dot, cut out of the stem.
            let star = NSBezierPath(ovalIn: NSRect(x: 9 - 1.8, y: 4.4 - 1.8, width: 3.6, height: 3.6))
            NSGraphicsContext.current?.compositingOperation = .clear
            star.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.accessibilityDescription = "TidyMac"
        return image
    }

    static func image(attention: Bool) -> NSImage {
        let base = glyph()
        guard attention else { base.isTemplate = true; return base }
        let d: CGFloat = 6
        let image = NSImage(size: NSSize(width: base.size.width + 2, height: base.size.height), flipped: false) { rect in
            base.draw(in: NSRect(origin: .zero, size: base.size))
            let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)
            // A transparent ring keeps the dot readable over the symbol.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "TidyMac, needs attention")
        return image
    }
}

struct TrayView: View {
    @ObservedObject var app: AppState
    @ObservedObject var monitor: MonitorModel
    @State private var detail: Card?
    @State private var contentHeight: CGFloat = 560
    @State private var window: NSWindow?
    @StateObject private var panel = TrayDetailPanel()
    /// Screen height minus the menu bar, header, footer and padding.
    static var maxScrollHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) - 150 }
    struct ContentHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
    static let width: CGFloat = 420

    /// ImageRenderer (`--snapshot-tray`) cannot draw scroll views or windows.
    var scrolls = true

    @MainActor init(app: AppState, monitor: MonitorModel, detail: Card? = nil, scrolls: Bool = true) {
        self.app = app; self.monitor = monitor; self.scrolls = scrolls
        _detail = State(initialValue: detail)
    }
    @Environment(\.colorScheme) private var scheme

    enum Card: String { case storage, memory, battery, cpu, network, drives, devices }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
            // Scrolls only when the cards and recommendations no longer fit on screen.
            Group {
                if scrolls {
                    ScrollView(showsIndicators: false) {
                        content.background(GeometryReader { Color.clear.preference(key: ContentHeight.self, value: $0.size.height) })
                    }
                    .frame(height: min(contentHeight, Self.maxScrollHeight))
                    .onPreferenceChange(ContentHeight.self) { contentHeight = $0 }
                } else {
                    content
                }
            }
            footer
        }
        .frame(width: Self.width)
        .background(TrayBackground())
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.border))
        .background(WindowReader { window = $0; fitWindow() })
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop(); detail = nil; panel.hide() }
        .onChange(of: detail) { _ in updatePanel() }
        .onChange(of: contentHeight) { _ in fitWindow() }
    }

    /// Fits the panel to the content as it grows or shrinks, keeping its top under the menu bar.
    func fitWindow() {
        DispatchQueue.main.async {
            guard let window, let size = window.contentView?.fittingSize, size.height > 0,
                  abs(window.frame.height - size.height) > 0.5 else { return }
            window.setFrame(NSRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: window.frame.width, height: size.height),
                            display: true)
        }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: DS.Space.item) {
            protectionCard
            LazyVGrid(columns: [GridItem(.flexible(), spacing: DS.Space.item, alignment: .top), GridItem(.flexible(), spacing: DS.Space.item, alignment: .top)],
                      alignment: .leading, spacing: DS.Space.item) {
                storageCard
                memoryCard
                if let b = monitor.battery { batteryCard(b) }
                cpuCard
                networkCard
                devicesCard
                if !monitor.drives.isEmpty { drivesCard }
            }
            if !monitor.visibleIssues.isEmpty { recommendations.transition(.opacity.combined(with: .offset(y: 8))) }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, DS.Space.item)
    }

    // MARK: Header

    /// Mac Health with the Mac on a glow in the colour of its state; a click opens Full Scan.
    var header: some View {
        let state = monitor.health?.state
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("Mac Health:")
                    Text(state?.title ?? "...").foregroundStyle(state?.color(scheme) ?? .secondary)
                }
                .font(.system(size: 18, weight: .semibold))
                Text(monitor.machine).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            HealthGlow(color: state?.color(scheme) ?? .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { open(.smartCare) }
        .help((monitor.health?.description ?? "") + String(localized: "\nClick to open Full Scan."))
    }

    // MARK: Cards

    /// TidyMac watches for no malware in real time; the card shows the last on-demand check of background items.
    var protectionCard: some View {
        let last = History.entries.last { $0.scanned != nil }
        let threats = last?.threats ?? 0
        let shield: Color = last == nil ? .secondary : threats > 0 ? TrayStyle.warning : DS.safe
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                IconChip(symbol: threats > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill", tint: last == nil ? Module.protection.tint : shield, size: 26)
                Text("Protection").font(.system(size: 15, weight: .semibold))
                Spacer()
                if last == nil {
                    Button("Scan") { open(.protection) }.buttonStyle(TrayLinkStyle())
                } else {
                    Label(threats > 0 ? String(localized: "\(threats) to review") : String(localized: "Nothing suspicious"), systemImage: threats > 0 ? "exclamationmark.triangle" : "checkmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(threats > 0 ? TrayStyle.warning : .primary)
                }
            }
            Text("On-demand check of background items").font(.system(size: 13, weight: .medium)).padding(.top, 16)
            Text(last.map { String(localized: "Last scan: \(RelativeDateTimeFormatter().localizedString(for: $0.date, relativeTo: Date()))") } ?? String(localized: "No scan yet"))
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
        }
        .padding(DS.Space.rowH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .trayCard(radius: 12)
        .contentShape(Rectangle())
        .onTapGesture { open(.protection) }
        .help("Open Protection")
    }

    var storageCard: some View {
        let s = monitor.storage
        let low = monitor.issues.contains { $0.kind == .lowDiskSpace } || (s.total > 0 && s.available < s.total / 50)
        return TrayTile(title: s.name, symbol: "internaldrive.fill", subtitle: String(localized: "Available: \(formatSize(s.available))"),
                        subtitleColor: low ? TrayStyle.warning : .secondary, selected: detail == .storage, hint: String(localized: "Click for Storage details"),
                        action: (String(localized: "Free Up"), false, { open(.cleanup) })) { toggle(.storage) }
    }

    var memoryCard: some View {
        let m = monitor.memory
        let tight = Metric.memoryPressure(m).severity > .normal
        return TrayTile(title: String(localized: "Memory"), symbol: "memorychip", subtitle: String(localized: "Pressure: \(m.pressure)"),
                        subtitleColor: tight ? TrayStyle.warning : .secondary, selected: detail == .memory, hint: String(localized: "Click for Memory details"),
                        action: (monitor.freeingMemory ? String(localized: "Freeing Up...") : String(localized: "Free Up"), monitor.freeingMemory, { monitor.freeUpMemory() })) { toggle(.memory) }
    }

    func batteryCard(_ b: SystemMonitor.Battery) -> some View {
        TrayTile(title: String(localized: "Battery"), symbol: b.isCharging ? "battery.100percent.bolt" : "battery.50percent", trailing: "\(b.percent)%",
                 trailingColor: b.percent <= 20 && !b.isPluggedIn ? TrayStyle.warning : .primary,
                 subtitle: Self.batteryLine(b), selected: detail == .battery, hint: String(localized: "Click for Battery details")) { toggle(.battery) }
    }

    /// "4h 3m remaining", like the menu's other durations.
    static func batteryLine(_ b: SystemMonitor.Battery) -> String {
        guard !b.isCharging, !b.isPluggedIn, let m = b.minutesRemaining else { return b.status }
        return String(localized: "\(m / 60)h \(m % 60)m remaining")
    }

    var cpuCard: some View {
        TrayTile(title: "CPU", symbol: "cpu", subtitle: String(localized: "Load: \(Int(monitor.cpu.load * 100))%"),
                 subtitleColor: monitor.cpu.load > 0.8 ? TrayStyle.warning : .secondary,
                 selected: detail == .cpu, hint: String(localized: "Click for CPU details")) { toggle(.cpu) }
    }

    var networkCard: some View {
        let n = monitor.network
        let wired = monitor.networkInfo?.kind == .wired
        return TrayTile(title: n.connected ? monitor.networkInfo?.name ?? String(localized: "Network") : String(localized: "Network"), symbol: wired ? "cable.connector" : "wifi",
                        subtitle: n.connected ? nil : String(localized: "Internet connection is missing"), subtitleColor: TrayStyle.warning,
                        selected: detail == .network, hint: String(localized: "Click for Network details"),
                        action: (monitor.testingSpeed ? "Testing..." : String(localized: "Test Speed"), monitor.testingSpeed, { monitor.runSpeedTest(); detail = .network })) {
            toggle(.network)
        } extra: {
            if n.connected {
                VStack(alignment: .leading, spacing: 8) {
                    Label(Self.speed(n.upload), systemImage: "arrow.up")
                    Label(Self.speed(n.download), systemImage: "arrow.down")
                }
                .font(.system(size: 11).monospacedDigit())
                .labelStyle(TrayStyle.TightLabel())
                .padding(.top, 8)
            }
        }
    }

    var devicesCard: some View {
        let b = monitor.bluetooth
        let value = b.isEmpty ? String(localized: "No devices connected")
            : b.count == 1 ? "\(b[0].name)\(b[0].lowest.map { " · \($0)%" } ?? "")" : String(localized: "\(b.count) connected")
        let low = b.contains { ($0.lowest ?? 100) <= HealthAlerts.bluetoothLowLevel }
        return TrayTile(title: String(localized: "Connected Devices"), symbol: "headphones", subtitle: value, subtitleColor: low ? TrayStyle.warning : .secondary,
                        selected: detail == .devices, hint: String(localized: "Click for Connected Devices details")) { toggle(.devices) }
    }

    var drivesCard: some View {
        let d = monitor.drives
        return TrayTile(title: String(localized: "External Drives"), symbol: "externaldrive.fill",
                        subtitle: d.count == 1 ? String(localized: "\(d[0].name) · \(formatSize(d[0].available)) free") : String(localized: "\(d.count) connected"),
                        subtitleColor: d.contains(where: \.almostFull) ? TrayStyle.warning : .secondary,
                        selected: detail == .drives, hint: String(localized: "Click for External Drives details"),
                        action: (monitor.ejecting.isEmpty ? String(localized: "Eject All") : "Ejecting...", !monitor.ejecting.isEmpty, { monitor.eject(d) })) { toggle(.drives) }
    }

    func toggle(_ c: Card) { detail = detail == c ? nil : c }

    /// Details open in their own panel on the left of the menu.
    func updatePanel() {
        monitor.wantsConsumers = detail == .memory || detail == .cpu
        if monitor.wantsConsumers { monitor.loadConsumers() }
        guard scrolls, let window else { return }
        if let detail {
            panel.show(AnyView(TrayDetail(card: detail, app: app, monitor: monitor, open: open).environment(\.colorScheme, scheme)), beside: window)
        } else {
            panel.hide()
        }
    }

    // MARK: Recommendations & footer

    var recommendations: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Today's Recommendation").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary.opacity(0.85))
                .padding(.leading, 11).padding(.top, 8)
            ForEach(monitor.visibleIssues) { issue in
                let look = Self.look(issue.kind)
                HStack(alignment: .top, spacing: 14) {
                    IconChip(symbol: look.symbol, tint: look.module.tint, size: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.title).font(.system(size: 13, weight: .semibold))
                        Text(issue.detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if issue.kind == .hungApps, let targets = monitor.confirmingForceQuit {
                            forceQuitConfirmation(targets)
                        } else {
                            HStack(spacing: 14) {
                                Spacer()
                                Menu(String(localized: "Ignore")) {
                                    ForEach(SystemMonitor.IgnoreOption.allCases, id: \.self) { o in
                                        Button(o.title) { monitor.ignore(issue.kind, o) }
                                    }
                                }
                                .menuStyle(.borderlessButton).fixedSize().font(.system(size: 12))
                                Button(look.action) { fix(issue) }.buttonStyle(TrayButtonStyle())
                            }
                            .padding(.top, 8)
                        }
                    }
                }
                .padding(16)
                .trayCard(radius: 12)
            }
        }
    }

    /// Asked inside the card: an alert would take the focus and close the menu.
    @ViewBuilder
    func forceQuitConfirmation(_ targets: [ForceQuit.Target]) -> some View {
        let names = targets.map(\.name).joined(separator: ", ")
        Text(targets.count == 1
             ? String(localized: "Force quit \(names)? Unsaved changes in it will be lost.")
             : String(localized: "Force quit \(names)? Unsaved changes in them will be lost."))
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(TrayStyle.warning)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        HStack(spacing: 14) {
            Spacer()
            Button("Cancel", role: .cancel) { monitor.confirmingForceQuit = nil }.buttonStyle(TrayButtonStyle())
            Button("Force Quit", role: .destructive) { monitor.forceQuitConfirmed() }.buttonStyle(TrayButtonStyle())
        }
        .padding(.top, 8)
    }

    /// Icon, module colour and button for each issue.
    static func look(_ kind: SystemMonitor.Issue.Kind) -> (symbol: String, module: Module, action: String) {
        switch kind {
        case .lowDiskSpace: ("internaldrive.fill", .cleanup, String(localized: "Free Up"))
        case .trashSize: ("trash.fill", .cleanup, String(localized: "Review Trash"))
        case .trashedApps: ("app.badge.checkmark", .applications, String(localized: "Uninstall..."))
        case .heavyMemory: ("memorychip.fill", .performance, String(localized: "Free Up"))
        case .hungApps: ("hourglass", .performance, String(localized: "Force Quit All"))
        case .bluetoothLow: ("battery.25", .myTools, String(localized: "See All Devices"))
        case .externalFull: ("externaldrive.fill", .spaceLens, String(localized: "Free Up"))
        case .screenCleaning: ("sparkles.tv", .protection, String(localized: "Try Screen Cleaning Mode"))
        }
    }

    func fix(_ issue: SystemMonitor.Issue) {
        switch issue.kind {
        case .lowDiskSpace: open(.cleanup)
        case .trashSize: detail = .storage
        case .trashedApps: open(.applications)
        case .heavyMemory: monitor.freeUpMemory()
        case .hungApps: monitor.askToForceQuitHungApps()
        case .bluetoothLow: detail = .devices
        case .externalFull: open(.spaceLens)
        case .screenCleaning: TrayController.shared?.close(); app.screenCleaning.start()
        }
    }

    var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(DS.border).frame(height: 1)
            ZStack {
                Button("Show TidyMac") { open(nil) }.buttonStyle(TrayTextStyle())
                HStack(spacing: 6) {
                    Button { TrayController.shared?.close(); app.screenCleaning.start() } label: { Image(systemName: "sparkles.tv") }
                        .buttonStyle(TraySquareStyle()).help("Screen Cleaning Mode")
                    Spacer()
                    Button { TrayController.openSettings() } label: { Image(systemName: "gearshape.fill") }
                        .buttonStyle(TraySquareStyle()).help("Settings")
                    Menu {
                        Button("About TidyMac") { NSApp.orderFrontStandardAboutPanel(nil); NSApp.activate(ignoringOtherApps: true) }
                        Button("Provide Feedback...") { NSWorkspace.shared.open(URL(string: "https://github.com/manuelebeh/TidyMac/issues")!) }
                        Divider()
                        Button("Quit") { NSApp.terminate(nil) }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.selection))
                        .help("More")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
        }
    }

    func open(_ module: Module?) {
        if let module { app.module = module }
        TrayController.shared?.close()
        if let openMain = app.openMain {
            openMain()
        } else if let url = URL(string: "tidymac://open/\(app.module.rawValue)") {
            NSWorkspace.shared.open(url)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1_000 ? String(localized: "0 KB/sec") : String(localized: "\(formatSize(Int64(bytesPerSecond)))/sec")
    }
}

/// Colours and small pieces shared by the menu and its detail panel.
enum TrayStyle {
    static let link = DS.accent
    static let selected = DS.accent
    static let warning = DS.caution

    static func color(_ s: Metric.Severity) -> Color {
        switch s {
        case .normal: .primary
        case .warning: warning
        case .critical: Color(hex: 0xFF6B6B)
        }
    }

    /// Badge colour of a monitor tile, as the icons in System Settings: one hue per kind of reading.
    static func tint(for symbol: String) -> Color {
        switch symbol {
        case "internaldrive.fill": Module.smartCare.tint
        case "memorychip": Module.spaceLens.tint
        case "cpu": Module.performance.tint
        case "wifi", "cable.connector": Module.applications.tint
        case "headphones": Module.clutter.tint
        case let s where s.hasPrefix("battery"): Module.cleanup.tint
        default: DS.glyph
        }
    }

    /// Icon and text closer together than the system label.
    struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) { configuration.icon.fontWeight(.semibold); configuration.title }
        }
    }
}

/// Card surface of the menu: same neutral card as the main window, an accent edge when selected.
struct TrayCard: ViewModifier {
    var radius: CGFloat = 10
    var selected = false
    var hover = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(hover ? DS.cardHover : DS.card))
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? TrayStyle.selected : DS.border, lineWidth: selected ? 2 : 1))
    }
}

extension View {
    func trayCard(radius: CGFloat = 10, selected: Bool = false, hover: Bool = false) -> some View {
        modifier(TrayCard(radius: radius, selected: selected, hover: hover))
    }
}

/// One monitor tile: glyph, title with an optional value on the right, a status line and a link at the bottom right.
struct TrayTile<Extra: View>: View {
    let title: String
    let symbol: String?
    var trailing: String? = nil
    var trailingColor: Color = .primary
    var subtitle: String? = nil
    var subtitleColor: Color = .secondary
    let selected: Bool
    let hint: String
    var action: (title: String, busy: Bool, run: () -> Void)? = nil
    let onTap: () -> Void
    @ViewBuilder var extra: Extra
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let symbol {
                IconChip(symbol: symbol, tint: TrayStyle.tint(for: symbol), size: 26)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let trailing {
                        Text(trailing).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(trailingColor)
                    }
                }
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(subtitleColor).lineLimit(1).minimumScaleFactor(0.85)
                }
                extra
                if let action {
                    HStack {
                        Spacer()
                        Button(action.title, action: action.run).buttonStyle(TrayLinkStyle()).disabled(action.busy)
                    }
                    .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, DS.Space.rowH).padding(.vertical, DS.Space.item)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .trayCard(selected: selected, hover: hover)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hover = $0 }
        .animation(Motion.animation(.easeOut(duration: 0.15)), value: hover)
        .animation(Motion.animation(.easeInOut(duration: 0.2)), value: selected)
        .help(hint)
    }
}

extension TrayTile where Extra == EmptyView {
    init(title: String, symbol: String?, trailing: String? = nil, trailingColor: Color = .primary, subtitle: String? = nil,
         subtitleColor: Color = .secondary, selected: Bool, hint: String, action: (title: String, busy: Bool, run: () -> Void)? = nil,
         onTap: @escaping () -> Void) {
        self.init(title: title, symbol: symbol, trailing: trailing, trailingColor: trailingColor, subtitle: subtitle, subtitleColor: subtitleColor,
                  selected: selected, hint: hint, action: action, onTap: onTap) { EmptyView() }
    }
}

/// Blue text links: "Free Up", "Test Speed", "Quit".
struct TrayLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Link(label: configuration.label, pressed: configuration.isPressed) }

    private struct Link<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TrayStyle.link.opacity(!enabled ? 0.5 : pressed ? 0.6 : hover ? 0.8 : 1))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The bordered button of a recommendation.
struct TrayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, pressed: configuration.isPressed) }

    private struct Body<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hover = false
        var body: some View {
            label
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(pressed ? DS.selection : hover ? DS.cardHover : DS.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.border))
                .onHover { hover = $0 }
                .animation(Motion.animation(.easeOut(duration: 0.12)), value: hover)
        }
    }
}

/// Square footer buttons.
struct TraySquareStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Square(label: configuration.label, pressed: configuration.isPressed) }

    private struct Square<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hover = false
        var body: some View {
            label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pressed ? DS.border : hover ? DS.selection : DS.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.border))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .animation(Motion.animation(.easeOut(duration: 0.12)), value: hover)
        }
    }
}

/// "Show TidyMac": plain text that brightens under the pointer.
struct TrayTextStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, pressed: configuration.isPressed) }

    private struct Body<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hover = false
        var body: some View {
            label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary.opacity(pressed ? 0.6 : hover ? 1 : 0.88))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The same calm surface as the main window.
struct TrayBackground: View {
    var body: some View { DS.window.ignoresSafeArea() }
}

/// The Mac in the menu header, on a chip tinted by its Mac Health state.
struct HealthGlow: View {
    let color: Color

    var body: some View {
        IconChip(symbol: "laptopcomputer", tint: color, size: 46)
            .animation(Motion.animation(.easeInOut(duration: 0.4)), value: color)
    }
}

/// Hands back the window a view is in (the menu bar panel), once it is in one.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { Probe(found: found) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        let found: (NSWindow?) -> Void
        init(found: @escaping (NSWindow?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            DispatchQueue.main.async { self.found(window) }
        }
    }
}
