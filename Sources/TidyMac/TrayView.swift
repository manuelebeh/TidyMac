import Combine
import SwiftUI
import TidyCore

/// Readings behind the menu bar. It lives as long as the app: a light check every minute keeps the menu bar badge
/// current while the menu is closed, and the cheap readings refresh every 2 s while it is open.
@MainActor
final class MonitorModel: ObservableObject {
    let actions: SystemActions
    private var demo: Bool { actions.isDemo }
    /// Samples kept for the CPU and network charts (2 minutes at one reading every 2 s).
    static let historyLength = 60

    @Published var storage = SystemMonitor.storage()
    @Published var memory = SystemMonitor.memory()
    @Published var cpu = ProcessorLoad.shared.cpu
    @Published var battery = SystemMonitor.battery(waits: false)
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
    /// Without a size, whether the Trash cannot be read or was not yet: the first pass brings `health` with it.
    var trashIsUnreadable: Bool { trash == nil && health != nil }
    @Published var hungApps: [NSRunningApplication] = []
    /// The apps named in the pending "Force Quit" confirmation.
    @Published var confirmingForceQuit: [ForceQuit.Target]?
    @Published var issues: [SystemMonitor.Issue] = []
    @Published var ignored = SystemMonitor.IgnoredIssues.load()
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
    @Published private(set) var ejectFailed = false
    /// Top Consumers are only kept up to date while the Memory or CPU details are open.
    var wantsConsumers = false
    private var fastTimer: Timer?
    private var following: AnyCancellable?
    private var ticks = 0

    init(background: Bool = true, demo: Bool = false) {
        actions = SystemActions(demo: demo)
        guard !demo else { loadDemo(); return }
        ProcessorLoad.shared.$cpu.assign(to: &$cpu)
        if background { startBackground() }
    }

    /// The readings of a made-up Mac. Nothing refreshes them.
    func loadDemo(lowMouse: Bool = false, hung: Bool = false) {
        storage = Demo.storage; memory = Demo.memory(); cpu = Demo.cpu(); battery = Demo.battery()
        network = Demo.network; networkInfo = Demo.networkInfo; machine = "MacBook Pro"
        func wave(_ base: Double, _ swing: Double, _ shift: Double) -> [Double] {
            let beat = Int(shift) % 11
            return (0..<Self.historyLength).map { (i: Int) -> Double in
                let t = Double(i)
                let slow: Double = sin(t * 0.55 + shift) * 0.5
                let fast: Double = sin(t * 1.7 + shift * 2) * 0.3
                let peak: Double = i % 11 == beat ? 0.7 : 0
                return max(0.01, base + swing * (slow + fast + peak))
            }
        }
        cpuUserHistory = wave(0.13, 0.1, 3); cpuSystemHistory = wave(0.08, 0.03, 5); cpuHistory = zip(cpuUserHistory, cpuSystemHistory).map(+)
        downloadHistory = wave(1_800_000, 1_600_000, 2); uploadHistory = wave(200_000, 160_000, 7)
        trash = Demo.trash; health = Demo.health(facts: false); drives = Demo.drives; bluetooth = Demo.bluetooth(low: lowMouse); driveHealth = .good; consumers = Demo.consumers
        demoHung = hung ? ["Forge"] : []
        updateIssues()
    }
    /// The app the demo shows as not responding: it has no process.
    @Published private(set) var demoHung: [String] = []

    var visibleIssues: [SystemMonitor.Issue] { ignored.visible(issues) }
    /// The Screen Cleaning reminder is a suggestion, not something that needs attention.
    var needsAttention: Bool { visibleIssues.contains { $0.kind != .screenCleaning } }

    /// The expensive readings are `HealthMonitor`'s, once a minute whoever is looking: the menu follows its last pass
    /// instead of reading the same things on a timer of its own.
    func startBackground() {
        following = HealthMonitor.shared.$latest.compactMap { $0 }.sink { [weak self] pass in self?.apply(pass) }
    }

    func start() {
        guard !demo else { return }
        if machine == "Mac" { Task { if let name = await readInBackground({ SystemMonitor.machineName() }) { machine = name } } }
        refreshFast()
        refreshSlow()
        // Ready for the first time the Memory or CPU details are opened. Later on, the last ones are shown meanwhile.
        if consumers.isEmpty { readConsumers() }
        fastTimer?.invalidate()
        fastTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in Task { @MainActor in self.refreshFast() } }
        fastTimer?.tolerance = 0.4
    }

    func stop() { fastTimer?.invalidate(); fastTimer = nil; confirmingForceQuit = nil; wantsConsumers = false }

    /// Cheap readings, every 2 s while the menu is open. Drives, Bluetooth and the connection info follow every 10 s,
    /// off the main thread: `system_profiler` and CoreWLAN take tens to hundreds of milliseconds.
    func refreshFast() {
        memory = SystemMonitor.memory()
        ProcessorLoad.shared.refresh()
        battery = SystemMonitor.battery(waits: false)
        network = SystemMonitor.network()
        if cpu.isRecent {
            Self.append(cpu.load, to: &cpuHistory)
            Self.append(cpu.user, to: &cpuUserHistory)
            Self.append(cpu.system, to: &cpuSystemHistory)
        }
        Self.append(network.download, to: &downloadHistory)
        Self.append(network.upload, to: &uploadHistory)
        let wantsConsumers = wantsConsumers, every10s = ticks % 5 == 0
        ticks += 1
        updateIssues()
        // The free space is macOS's own estimate, which takes longer than a frame to come.
        Task { if let read = await readInBackground({ SystemMonitor.storage() }) { storage = read; updateIssues() } }
        guard wantsConsumers || every10s else { return }
        Task {
            let r = await readInBackground {
                (wantsConsumers ? SystemMonitor.consumers() : nil, every10s ? SystemMonitor.externalDrives() : nil,
                 every10s ? SystemMonitor.bluetoothDevices() : nil, every10s ? SystemMonitor.networkInfo() : nil)
            }
            guard let r else { return }
            if let c = r.0 { consumers = c }
            if let d = r.1 { drives = d }
            if let b = r.2 { bluetooth = b }
            if every10s { networkInfo = r.3 }
            updateIssues()
        }
    }

    /// Asks for a pass of the expensive readings: Trash size, drives, Bluetooth, drive health, frozen apps and Mac Health.
    /// One under way, or one less than half a minute old, is the answer.
    /// After something changed (a Trash emptied, an app quit) the answer has to be a new one: `fresh`.
    func refreshSlow(fresh: Bool = false) {
        guard !demo else { return }
        Task { await HealthMonitor.shared.refresh(maxAge: fresh ? 0 : 30) }
    }

    private func apply(_ pass: HealthMonitor.Pass) {
        hungApps = pass.hungApps
        if hungApps.isEmpty { confirmingForceQuit = nil }
        trash = pass.trash; drives = pass.alerts.externalDrives; bluetooth = pass.alerts.bluetooth
        driveHealth = pass.driveHealth; health = pass.health
        if fastTimer == nil { storage = pass.alerts.storage; memory = pass.alerts.memory }
        updateIssues()
    }

    func updateIssues() {
        guard !demo else {
            // The full drive is said in its own row; the demo shows one alert at a time.
            issues = SystemMonitor.issues(storage: storage, memory: memory, trashSize: nil, trashedApps: 0, hungApps: demoHung, bluetooth: demoHung.isEmpty ? bluetooth : [])
            return
        }
        issues = SystemMonitor.issues(storage: storage, memory: memory, trashSize: trash?.size, trashedApps: trash?.apps ?? 0,
                                      screenCleaningDue: ScreenCleaningSession.reminderDue,
                                      limits: HealthAlerts.Settings.load(),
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
        hungApps = HungApps.current(); machine = SystemMonitor.machineName(); storage = SystemMonitor.storage(); battery = SystemMonitor.battery()
        health = MacHealth.current(hasFullDiskAccess: Permissions.hasFullDiskAccess, screenCleaningDue: ScreenCleaningSession.reminderDue,
                                   driveHealth: driveHealth, trash: trash)
        updateIssues()
    }

    func ignore(_ kind: SystemMonitor.Issue.Kind, _ option: SystemMonitor.IgnoreOption) {
        ignored.ignore(kind, option)
        if !demo { ignored.save() }
    }

    func loadConsumers() {
        guard !demo else { return }
        wantsConsumers = true
        readConsumers()
    }

    private func readConsumers() {
        Task { if let found = await readInBackground({ SystemMonitor.consumers() }) { consumers = found } }
    }

    /// The app of a row, or nil when it has quit, even if another one has its number now.
    static func app(of c: SystemMonitor.Consumer) -> NSRunningApplication? {
        guard let pid = c.pid, let app = NSRunningApplication(processIdentifier: pid), c.isApp(at: app.bundleURL) else { return nil }
        return app
    }

    /// Quit and Force Quit are offered for apps; plain processes are left alone.
    func quit(_ c: SystemMonitor.Consumer, force: Bool) {
        guard !demo else { consumers.removeAll { $0.id == c.id }; return }
        guard let app = Self.app(of: c) else { return readConsumers() }
        actions.quit(app, force: force)
        // Not once the details were left: nothing would stop the readings.
        Task { try? await Task.sleep(for: .seconds(1.5)); if wantsConsumers { readConsumers() } }
    }

    /// "Force Quit All" on the Non-responsive applications issue. `hungApps` can be a minute old, so it is read again
    /// and the apps still hung are named for confirmation.
    func askToForceQuitHungApps() {
        guard !demo else { confirmingForceQuit = demoHung.map { ForceQuit.Target(pid: 0, name: $0, bundleID: nil, launched: nil) }; return }
        hungApps = HungApps.current()
        let targets = hungApps.compactMap(ForceQuit.Target.init)
        confirmingForceQuit = targets.isEmpty ? nil : targets
        updateIssues()
    }

    func forceQuitConfirmed() {
        guard let confirmed = confirmingForceQuit else { return }
        confirmingForceQuit = nil
        guard !demo else { demoHung = []; updateIssues(); return }
        actions.forceQuit(confirmed)
        Task { try? await Task.sleep(for: .seconds(1.5)); refreshSlow(fresh: true) }
    }

    func eject(_ list: [SystemMonitor.Drive]) {
        ejectMessage = nil; ejectFailed = false
        ejecting.formUnion(list.map(\.id))
        let clean = !demo && GeneralSettings.cleansOnEject()
        Task {
            var failed: [String] = []
            var cleaned: Int64 = 0
            for d in list {
                // "Clean a drive before ejecting it": the drive's own Trash, which would otherwise stay on it.
                if clean, !d.isDiskImage {
                    let junk = await readInBackground { SystemMonitor.driveTrash(d) } ?? []
                    if !junk.isEmpty { cleaned += await actions.run(junk, measure: false).deleted }
                }
                if !(await actions.eject(d)) { failed.append(d.name) } else if demo { drives.removeAll { $0.id == d.id } }
                ejecting.remove(d.id)
            }
            ejectFailed = !failed.isEmpty
            var message = failed.isEmpty ? (list.count > 1 ? String(localized: "Drives ejected. You can unplug them.") : String(localized: "Drive ejected. You can unplug it.")) : String(localized: "\(failed.joined(separator: ", ")) could not be ejected.")
            if cleaned > 0 { message += String(localized: " \(FileSize.format(cleaned)) deleted from the drive’s Trash.") }
            ejectMessage = message
            if !demo, let mounted = await readInBackground({ SystemMonitor.externalDrives() }) { drives = mounted }
            updateIssues()
        }
    }

    /// Same rule as Cleanup's Trash Bins: what is already in the Trash is deleted for good.
    func emptyTrash() {
        emptyingTrash = true
        Task {
            _ = await actions.emptyTrash()
            emptyingTrash = false
            if demo { trash = TrashSize.Reading(size: 0, apps: 0) }
            refreshSlow(fresh: true)
        }
    }

    func runSpeedTest() {
        guard !testingSpeed else { return }
        testingSpeed = true; speedTest = nil; speedTestFailed = false
        Task {
            if demo { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            speedTest = await actions.speedTest()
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

/// The panel under the menu bar item: free space, what can be cleaned, one alert at most, and a line for each reading.
/// A line pushes its details in place of the list, with a way back.
struct TrayView: View {
    @ObservedObject var app: AppState
    @ObservedObject var monitor: MonitorModel
    @ObservedObject private var cleanup: ModuleController
    @ObservedObject private var overview: ModuleController
    @ObservedObject private var protection: ModuleController
    @State private var detail: Card?
    @State private var contentHeight: CGFloat = 0
    @State private var window: NSWindow?
    static let width: CGFloat = 352

    /// ImageRenderer (`--snapshot-tray`) cannot draw scroll views or windows.
    var scrolls = true

    @MainActor init(app: AppState, monitor: MonitorModel, detail: Card? = nil, scrolls: Bool = true) {
        self.app = app; self.monitor = monitor; self.scrolls = scrolls
        _detail = State(initialValue: detail)
        _cleanup = ObservedObject(wrappedValue: app.cleanup)
        _overview = ObservedObject(wrappedValue: app.overview)
        _protection = ObservedObject(wrappedValue: app.controller(.protection))
    }

    enum Card: String { case storage, memory, battery, cpu, network, drives, devices, trash, security }

    private struct ContentHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
    /// Screen height minus the menu bar and the margins.
    private static var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) - 40 }

    var body: some View {
        Group {
            if scrolls {
                ScrollView(showsIndicators: false) { pages.background(GeometryReader { Color.clear.preference(key: ContentHeight.self, value: $0.size.height) }) }
                    .frame(height: contentHeight > 0 ? min(contentHeight, Self.maxHeight) : nil)
                    .onPreferenceChange(ContentHeight.self) { height in Task { @MainActor in contentHeight = height } }
            } else { pages }
        }
        .frame(width: Self.width)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(DS.line, lineWidth: 0.5))
        .background { if scrolls { WindowReader { window = $0; fitWindow() } } }
        .font(DS.Text.body).foregroundStyle(DS.ink)
        .environment(\.demo, app.demo)
        .onAppear { monitor.start(); Task { await app.checkTrash() } }
        .onDisappear { monitor.stop(); detail = nil }
        .task(id: detail) {
            monitor.wantsConsumers = false
            guard detail == .memory || detail == .cpu else { return }
            // Once the slide is over: a reading that came during it drew the old and the new values over each other.
            guard (try? await Task.sleep(for: .seconds(Motion.pushTime))) != nil else { return }
            monitor.loadConsumers()
        }
        .onChange(of: contentHeight) { _ in fitWindow() }
    }

    @ViewBuilder private var pages: some View {
        ZStack(alignment: .top) {
            if let detail {
                TrayDetail(card: detail, app: app, monitor: monitor, open: open, back: { go(nil) }).transition(Motion.reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                main.transition(Motion.reduced ? .identity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
    }

    private func go(_ card: Card?) { animate(Motion.push) { detail = card } }

    /// Fits the panel to the content as it grows or shrinks, keeping its top under the menu bar.
    func fitWindow() {
        DispatchQueue.main.async {
            guard let window, let size = window.contentView?.fittingSize, size.height > 0,
                  abs(window.frame.height - size.height) > 0.5 else { return }
            window.setFrame(NSRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: window.frame.width, height: size.height),
                            display: true)
        }
    }

    // MARK: The list

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            top.padding(.horizontal, 10)
            // One at a time: the list below says the rest.
            if let issue = monitor.visibleIssues.first { AlertBox(issue: issue, monitor: monitor) { fix($0) }.padding(.horizontal, 6).padding(.top, 12).transition(.opacity) }
            Hairline().padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
            ForEach(lines) { line in
                TrayRow(symbol: line.symbol, title: line.title, value: line.value, warns: line.warns) { go(line.id) }
            }
            Hairline().padding(.horizontal, 10).padding(.vertical, 6)
            footer
        }
        .padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 8)
        .animation(Motion.animation(Motion.push), value: monitor.visibleIssues.map(\.id))
    }

    private var safeSize: Int64 { app.safe.size }
    private var foundSize: Int64 { (cleanup.wholeGroups ?? []).reduce(0) { $0 + $1.totalSize } }

    private var top: some View {
        let s = monitor.storage, waiting = overview.phase == .done ? overview.report?.trashed ?? 0 : 0
        let gauge = DiskLayout.gauge(total: s.total, free: s.available, found: foundSize, safe: safeSize, chosen: nil, trash: waiting)
        return VStack(alignment: .leading, spacing: 0) {
            Button { go(.storage) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(waiting > 0 ? String(localized: "\(formatSize(waiting)) in the Trash") : String(localized: "\(formatSize(s.available)) free")).font(DS.Text.trayHero).kerning(-0.4).rolls(s.available)
                    Text(status).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
                    MiniBar(parts: [(gauge.used, .color(DS.s1)), (gauge.chosen, .solid), (gauge.review, .stripes), (gauge.trash, .trash)], total: gauge.total, height: 22, radius: 7).padding(.top, 11).padding(.bottom, 12)
                }
            }
            .buttonStyle(RowButton()).help(String(localized: "What fills the disk, and how it is doing"))
            .accessibilityElement(children: .combine).accessibilityHint(Text("Shows the details of the disk"))
            mainButton
        }
    }

    private var status: String {
        let hung = monitor.issues.contains { $0.kind == .hungApps }
        let good = monitor.health?.state.isGood ?? true
        let health = hung ? String(localized: "Mac Health: an app is not responding.") : good ? String(localized: "Mac Health: good.") : String(localized: "Mac Health: to watch.")
        guard !hung, let date = cleanup.wholeGroups == nil ? nil : cleanup.scannedAt else { return health }
        return health + " " + String(localized: "Scanned \(relative(date)).")
    }

    /// Cleaning is asked for here and confirmed in the window: the panel never removes anything on its own.
    @ViewBuilder private var mainButton: some View {
        if overview.phase == .scanning {
            Button { open(.smartCare) } label: { Text("Scanning, \(Int(app.scanProgress * 100)) %") }.buttonStyle(PillButton(kind: .secondary, wide: true))
        } else if overview.phase == .done, (overview.report?.trashed ?? 0) > 0 {
            Button("Empty the Trash...") { open(.smartCare); app.askToEmptyTrash() }.buttonStyle(PillButton(kind: .secondary, wide: true))
        } else if safeSize > 0 {
            Button { open(.smartCare); app.askToCleanSafeItems() } label: { Text("Clean \(formatSize(safeSize)) of safe items") }.buttonStyle(PillButton(kind: .primary, wide: true)).disabled(cleanup.isBusy)
        } else {
            Button(cleanup.wholeGroups == nil ? String(localized: "Run a Full Scan") : String(localized: "Scan Again")) { open(.smartCare); app.scanEverything() }.buttonStyle(PillButton(kind: cleanup.wholeGroups == nil ? .primary : .secondary, wide: true))
        }
    }

    private struct Line: Identifiable { let id: Card; let symbol: String; let title: String; let value: String; var warns = false }

    private var lines: [Line] {
        let memory = monitor.memory
        var out = [
            Line(id: .memory, symbol: "memorychip", title: String(localized: "Memory"), value: "\(Int((Double(memory.used) / Double(max(memory.total, 1)) * 100).rounded())) %", warns: Metric.memoryPressure(memory).severity > .normal),
            Line(id: .cpu, symbol: "cpu", title: String(localized: "Processor"), value: "\(Int((monitor.cpu.load * 100).rounded())) %", warns: monitor.cpu.load > 0.8),
        ]
        if let b = monitor.battery {
            out.append(Line(id: .battery, symbol: b.isCharging ? "battery.100.bolt" : "battery.75", title: String(localized: "Battery"), value: "\(b.percent) %", warns: (b.percent <= 20 && !b.isPluggedIn) || (b.healthPercent ?? 100) < 70))
        }
        let n = monitor.network
        out.append(Line(id: .network, symbol: monitor.networkInfo?.kind == .wired ? "cable.connector" : n.connected ? "wifi" : "wifi.slash", title: String(localized: "Network"), value: n.connected ? Self.speed(n.download) : String(localized: "Offline"), warns: !n.connected))
        let devices = monitor.bluetooth, low = devices.first { ($0.lowest ?? 100) <= HealthAlerts.bluetoothLowLevel }
        out.append(Line(id: .devices, symbol: "computermouse", title: String(localized: "Connected Devices"), value: low.map { "\($0.name) \($0.lowest ?? 0) %" } ?? (devices.isEmpty ? String(localized: "None") : "\(devices.count)"), warns: low != nil))
        let drives = monitor.drives, full = drives.filter(\.almostFull).count
        out.append(Line(id: .drives, symbol: "externaldrive", title: String(localized: "External Drives"),
                        value: drives.isEmpty ? String(localized: "None") : full > 0 ? String(localized: "\(drives.count), \(full) almost full") : "\(drives.count)"))
        let trash = monitor.trash
        out.append(Line(id: .trash, symbol: "trash", title: String(localized: "Trash"), value: trash.map { $0.size == 0 ? String(localized: "Empty") : formatSize($0.size) } ?? (monitor.trashIsUnreadable ? String(localized: "Not readable") : "")))
        let security = SecuritySummary(app: app, protection: protection)
        out.append(Line(id: .security, symbol: "shield.lefthalf.filled", title: Module.protection.name, value: security.word, warns: security.warns))
        return out
    }

    // MARK: Actions

    private func fix(_ issue: SystemMonitor.Issue) {
        switch issue.kind {
        case .lowDiskSpace: open(.cleanup)
        case .trashSize: go(.trash)
        case .trashedApps: open(.applications); app.openApplications(.updates)
        case .heavyMemory: go(.memory)
        case .hungApps: monitor.askToForceQuitHungApps()
        case .bluetoothLow: go(.devices)
        case .externalFull: go(.drives)
        case .screenCleaning: TrayController.shared?.close(); app.startScreenCleaning()
        }
    }

    private var footer: some View {
        HStack(spacing: 2) {
            Button { open(nil) } label: { Text("Open TidyMac").font(DS.Text.strong).padding(.horizontal, 6).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(RowButton())
            TrayIconButton(symbol: "display", label: String(localized: "Clean the Screen")) { TrayController.shared?.close(); app.startScreenCleaning() }
            TrayIconButton(symbol: "gearshape", label: String(localized: "Settings")) { TrayController.shared?.close(); app.openSettings() }
            if scrolls {
                Menu {
                    Button("About TidyMac") { NSApp.orderFrontStandardAboutPanel(nil); NSApp.activate(ignoringOtherApps: true) }
                    Button("Provide Feedback...") { app.actions.open(SelfUpdate.issuesPage) }
                    Divider()
                    Button("Quit TidyMac") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { TrayIconButton.face("ellipsis", hover: false) }
                    .menuStyle(.button).buttonStyle(RowButton()).menuIndicator(.hidden).fixedSize().accessibilityLabel(Text("More")).help(String(localized: "More"))
            } else { TrayIconButton.face("ellipsis", hover: false) }
        }
        .padding(.horizontal, 4)
    }

    func open(_ module: Module?) {
        if let module { app.go(module) }
        TrayController.shared?.close()
        if let openMain = app.openMain {
            openMain()
        } else if !app.demo, let url = URL(string: "tidymac://open/\(app.module.rawValue)") {
            NSWorkspace.shared.open(url)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1_000 ? String(localized: "0 KB/s") : String(localized: "\(formatSize(Int64(bytesPerSecond)))/s")
    }
}

/// What the last checks said about protections and background items, in one word for the list.
@MainActor
struct SecuritySummary {
    let problem: String?
    let lastCheck: History.Entry?
    /// Nil when nothing was ever checked.
    let word: String
    let warns: Bool

    init(app: AppState, protection: ModuleController) {
        problem = protection.wholeGroups.flatMap(Security.problem)
        lastCheck = app.demo ? HistoryDemo.page().entries.last { $0.scanned != nil } : History.entries.last { $0.scanned != nil }
        let threats = lastCheck?.threats ?? 0
        warns = problem != nil || threats > 0
        word = warns ? String(localized: "To check") : protection.wholeGroups != nil ? String(localized: "Good")
            // The protections themselves were not looked at since TidyMac started.
            : lastCheck == nil ? String(localized: "Never checked") : String(localized: "Nothing suspicious")
    }
}

/// One reading of the list.
struct TrayRow: View {
    let symbol: String, title: String, value: String
    var warns = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(DS.sub).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                Text(value).font(DS.Text.figure).foregroundStyle(warns ? DS.caution : DS.ink).lineLimit(1).rolls(value)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.ter).frame(width: 11)
            }
            .padding(.horizontal, 10).frame(height: 36).hoverRow(9)
        }
        .buttonStyle(RowButton(radius: 9))
        .accessibilityElement(children: .combine)
    }
}

struct TrayIconButton: View {
    let symbol: String, label: String
    let action: () -> Void
    @State private var hover = false

    static func face(_ symbol: String, hover: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(DS.sub).frame(width: 30, height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover ? DS.fill : .clear)).contentShape(Rectangle())
    }

    var body: some View {
        Button(action: action) { Self.face(symbol, hover: hover) }.buttonStyle(RowButton()).onHover { hover = $0 }.accessibilityLabel(Text(verbatim: label)).help(label)
    }
}

/// What needs attention now, with a way to deal with it or to hear about it later.
struct AlertBox: View {
    let issue: SystemMonitor.Issue
    @ObservedObject var monitor: MonitorModel
    let fix: (SystemMonitor.Issue) -> Void
    @Environment(\.demo) private var demo

    /// The symbol and the button of each alert.
    static func look(_ kind: SystemMonitor.Issue.Kind) -> (symbol: String, action: String) {
        switch kind {
        case .lowDiskSpace: ("internaldrive", String(localized: "Free Up Space"))
        case .trashSize: ("trash", String(localized: "View the Trash"))
        case .trashedApps: ("puzzlepiece.extension", String(localized: "View the Leftovers"))
        case .heavyMemory: ("memorychip", String(localized: "View the Apps"))
        case .hungApps: ("exclamationmark.triangle", String(localized: "Force Quit..."))
        case .bluetoothLow: ("computermouse", String(localized: "View the Devices"))
        case .externalFull: ("externaldrive", String(localized: "View the Drives"))
        case .screenCleaning: ("display", String(localized: "Clean the Screen"))
        }
    }

    var body: some View {
        let look = Self.look(issue.kind), asking = issue.kind == .hungApps ? monitor.confirmingForceQuit : nil
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: look.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(DS.caution).frame(width: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text(asking.map(question) ?? issue.title).font(DS.Text.strong)
                    Text(asking.map { $0.count == 1 ? String(localized: "What is not saved in it will be lost.") : String(localized: "What is not saved in them will be lost.") } ?? issue.detail).font(DS.Text.small).foregroundStyle(DS.sub)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 7) {
                Spacer()
                // Asked inside the card: an alert would take the focus and close the menu.
                if asking != nil {
                    Button("Cancel") { monitor.confirmingForceQuit = nil }.buttonStyle(.small)
                    Button("Force Quit") { monitor.forceQuitConfirmed() }.buttonStyle(PillButton(kind: .danger, small: true))
                } else {
                    ignore
                    Button(look.action) { fix(issue) }.buttonStyle(.small)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.cautionWash))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var ignore: some View {
        let title = issue.kind == .hungApps ? String(localized: "Wait") : String(localized: "Ignore")
        if demo { Button(title) {}.buttonStyle(.small) } else {
            MenuPill(title: title) {
                ForEach(SystemMonitor.IgnoreOption.allCases, id: \.self) { option in Button(option.title) { monitor.ignore(issue.kind, option) } }
            }
        }
    }

    private func question(_ targets: [ForceQuit.Target]) -> String { String(localized: "Force \(targets.map(\.name).joined(separator: ", ")) to quit?") }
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
