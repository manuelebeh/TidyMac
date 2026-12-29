import Combine
import SwiftUI
import TidyCore

/// The live readings of the Overview, and what Mac Health recommends.
@MainActor
final class HealthModel: ObservableObject {
    private let demo: Bool, strained: Bool
    @Published private(set) var memory: SystemMonitor.Memory
    @Published private(set) var cpu: SystemMonitor.CPU
    @Published private(set) var battery: SystemMonitor.Battery?
    @Published private(set) var consumers: [SystemMonitor.Consumer] = []
    @Published private(set) var health: MacHealth?
    @Published private(set) var machine = "Mac"
    /// How many apps there are, and how many were not opened for six months.
    @Published private(set) var apps: (count: Int, unused: Int)?
    private var following: AnyCancellable?
    var hasLoaded: Bool { health != nil }

    init(demo: Bool, strained: Bool = false, calm: Bool = false) {
        self.demo = demo; self.strained = strained
        memory = demo ? Demo.memory(strained: strained) : SystemMonitor.memory()
        cpu = demo ? Demo.cpu(strained: strained) : ProcessorLoad.shared.cpu
        battery = demo ? Demo.battery(strained: strained) : SystemMonitor.battery(waits: false)
        guard demo else {
            following = ProcessorLoad.shared.$cpu.dropFirst().sink { [weak self] cpu in animate(Motion.gauge) { self?.cpu = cpu } }
            return
        }
        consumers = Array(Demo.consumers.prefix(4)); machine = "MacBook Pro"
        apps = (Demo.apps.count, Demo.installedApps().filter { $0.isUnused() }.count)
        health = calm ? MacHealth(recommendations: []) : Demo.health(strained: strained)
    }

    /// Whether a titled window of the app is on screen, not minimized, hidden or fully covered.
    private static var windowIsSeen: Bool {
        NSApp.windows.contains { $0.styleMask.contains(.titled) && $0.isVisible && $0.occlusionState.contains(.visible) }
    }

    /// Reads for as long as the page is on screen and someone can see it.
    func follow() async {
        guard !demo else { return }
        async let slow: Void = loadOnce()
        // The page is appearing, even if its window does not count as seen yet.
        ProcessorLoad.shared.refresh()
        while !Task.isCancelled {
            if Self.windowIsSeen {
                ProcessorLoad.shared.refresh()
                animate(Motion.gauge) { memory = SystemMonitor.memory(); battery = SystemMonitor.battery(waits: false) }
                if let found = await readInBackground({ SystemMonitor.consumers() }) { consumers = Array(found.sorted { $0.memory > $1.memory }.prefix(4)) }
                _ = await readInBackground { TrashSize.shared.read() }
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        await slow
    }

    /// The window comes back from the Dock or from behind another one: the load is read now, not at the next turn of `follow`.
    /// Told of it by the Dock, the window is still on its way: it does not count as visible yet, and nothing more is said
    /// once it has arrived.
    func windowChanged(_ window: NSWindow?) {
        guard !demo, let window, window.styleMask.contains(.titled), window.occlusionState.contains(.visible) else { return }
        ProcessorLoad.shared.refresh()
    }

    private func loadOnce() async {
        await loadHealth()
        if let name = await readInBackground({ SystemMonitor.machineName() }) { machine = name }
        if let found = await readInBackground({ () -> (Int, Int) in
            let apps = Uninstaller.installedApps().filter { $0.kind == .app }
            return (apps.count, apps.filter { $0.isUnused() }.count)
        }) { apps = found }
        // Left in the meantime: the check would be stopped as soon as it starts.
        guard !Task.isCancelled else { return }
        // The update check behind "Install application updates" runs once a day, or again if it was left before its end.
        await AppFacts.refreshIfStale()
        await loadHealth()
    }

    private func loadHealth() async {
        let due = ScreenCleaningSession.reminderDue, access = Permissions.hasFullDiskAccess
        let found = await readInBackground {
            MacHealth.current(hasFullDiskAccess: access, screenCleaningDue: due, driveHealth: SystemMonitor.driveHealth())
        }
        if let found { health = found }
    }

    /// "Tomorrow" and "Hide All": gone until tomorrow, and no longer counted in Mac Health.
    func skip(_ ids: [String]) {
        if !demo {
            var skipped = SkippedRecommendations.load()
            skipped.skip(ids)
            skipped.save()
        }
        animate(Motion.fold) { health = MacHealth(recommendations: (health?.recommendations ?? []).filter { !ids.contains($0.id) }) }
    }

    /// For the pictures of the demo.
    func skipAll() { skip((health?.recommendations ?? []).map(\.id)) }
}

/// How the Mac is, in one card: a word, three gauges, and the apps that use the most memory.
struct HealthCard: View {
    @ObservedObject var model: HealthModel

    private var good: Bool { (model.health?.state.isGood ?? true) && model.memory.pressureLevel < 2 }

    private struct Gauge: Identifiable { let id: String; let title: String; let figure: String; let unit: String; let fraction: Double; let warns: Bool }

    private var gauges: [Gauge] {
        let memory = model.memory, load = model.cpu.load
        var out = [
            Gauge(id: "memory", title: String(localized: "Memory"), figure: Self.gigabytes(memory.used), unit: String(localized: "of \(formatWhole(memory.total))"),
                  fraction: Double(memory.used) / Double(max(memory.total, 1)), warns: memory.pressureLevel >= 2),
            Gauge(id: "cpu", title: String(localized: "Processor"), figure: "\(Int((load * 100).rounded()))", unit: "%", fraction: load, warns: load > 0.8),
        ]
        if let battery = model.battery {
            if let health = battery.healthPercent, health < 70 {
                out.append(Gauge(id: "battery", title: String(localized: "Battery"), figure: "\(health)", unit: String(localized: "% of its capacity"), fraction: Double(health) / 100, warns: true))
            } else {
                let source = battery.isCharging ? String(localized: "%, charging") : battery.isPluggedIn ? String(localized: "%, plugged in") : String(localized: "%, on battery")
                out.append(Gauge(id: "battery", title: String(localized: "Battery"), figure: "\(battery.percent)", unit: source, fraction: Double(battery.percent) / 100,
                                 warns: !battery.isPluggedIn && battery.percent <= 20))
            }
        }
        return out
    }

    /// "18.4": the unit is written once, after the total.
    private static func gigabytes(_ bytes: Int64) -> String { (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(1))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(good ? DS.safeMark : DS.cautionMark).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(good ? String(localized: "Mac Health: good") : String(localized: "Mac Health: to watch")).font(DS.Text.strong)
            }
            Text(about).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true).padding(.leading, 15).padding(.top, 1).padding(.bottom, 10)
            ForEach(gauges) { gauge in
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(gauge.title)
                        Spacer(minLength: 4)
                        Text(gauge.figure).font(DS.Text.figure).foregroundStyle(gauge.warns ? DS.caution : DS.ink).rolls(gauge.figure)
                        Text(gauge.unit).font(DS.Text.figureMedium).foregroundStyle(DS.sub)
                    }
                    .lineLimit(1)
                    Meter(fraction: gauge.fraction, color: gauge.warns ? DS.cautionMark : DS.s2)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
            if !model.consumers.isEmpty {
                Hairline().padding(.top, 6)
                Text("Using the most memory").font(DS.Text.smallStrong).foregroundStyle(DS.sub).padding(.top, 12).padding(.bottom, 4)
                ForEach(model.consumers) { ConsumerRow(consumer: $0, value: formatSize($0.memory)).frame(height: 30) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var about: String {
        let days = Int(model.cpu.uptime / 86_400)
        return days < 1 ? String(localized: "\(model.machine), started today") : String(localized: "\(model.machine), on for \(days) days")
    }
}

/// An app or a process and what it uses.
struct ConsumerRow: View {
    let consumer: SystemMonitor.Consumer
    let value: String
    var size: CGFloat = 20

    var body: some View {
        HStack(spacing: 9) {
            if let app = Demo.apps.first(where: { $0.name == consumer.name }), consumer.pid == nil {
                AppIcon(url: app.url, size: size)
            } else if let pid = consumer.pid, let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
            } else {
                Image(systemName: "gearshape").font(.system(size: size * 0.6, weight: .medium)).foregroundStyle(DS.sub).frame(width: size, height: size).accessibilityHidden(true)
            }
            Text(consumer.name).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(DS.Text.figureMedium).foregroundStyle(DS.sub)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What to do next: three things at most, the pressing ones first, each done now or put off until tomorrow.
struct RecommendationsCard: View {
    @ObservedObject var app: AppState
    @ObservedObject var model: HealthModel

    private var shown: [MacHealth.Recommendation] {
        let all = model.health?.recommendations ?? []
        return Array((all.filter(\.severe) + all.filter { !$0.severe }).prefix(3))
    }

    var body: some View {
        let list = shown
        if model.health != nil {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Recommendations").font(DS.Text.smallStrong).foregroundStyle(DS.sub).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !list.isEmpty {
                        Button("Hide All") { model.skipAll() }.buttonStyle(LinkButton(small: true)).help(String(localized: "Hide every recommendation until tomorrow"))
                    }
                }
                .padding(.horizontal, 4)
                VStack(spacing: 0) {
                    if list.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.safe).frame(width: 28)
                            Text("Nothing to recommend today.").foregroundStyle(DS.sub)
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: 48)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Hairline() }
                        row(r).transition(.opacity)
                    }
                }
                .card()
            }
        }
    }

    private func row(_ r: MacHealth.Recommendation) -> some View {
        let look = Self.look(r)
        return HStack(spacing: 12) {
            Image(systemName: look.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(r.severe ? DS.cautionMark : DS.sub).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(DS.Text.strong)
                Text(look.line ?? r.detail).font(DS.Text.small).foregroundStyle(DS.sub)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Tomorrow") { model.skip([r.id]) }.buttonStyle(PillButton(kind: .quiet, small: true)).help(String(localized: "Ask again tomorrow"))
            Button(look.action) { go(r) }.buttonStyle(.small)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 56)
        .accessibilityElement(children: .contain)
    }

    /// The symbol and the button of each recommendation.
    static func look(_ r: MacHealth.Recommendation) -> (symbol: String, action: String, line: String?) {
        switch r.id {
        case "updates": ("arrow.up.circle", String(localized: "View"), String(localized: "Latest features and security fixes."))
        case "restart": ("arrow.clockwise", String(localized: "Restart..."), nil)
        case "memory": ("memorychip", String(localized: "View"), nil)
        case "battery": ("battery.75", String(localized: "Learn More"), nil)
        case "drive": ("internaldrive", String(localized: "Back Up..."), nil)
        case "space": ("internaldrive", String(localized: "Free Up Space"), nil)
        case "fda": ("key", String(localized: "Allow"), nil)
        case "smartcare-first": ("viewfinder", String(localized: "Scan"), nil)
        case "malware": ("shield.lefthalf.filled", String(localized: "Check"), nil)
        case "trash": ("trash", String(localized: "View"), nil)
        case "unused-apps": ("macwindow", String(localized: "View"), nil)
        case "screen": ("display", String(localized: "Clean the Screen"), nil)
        default: ("info.circle", String(localized: "View"), nil)
        }
    }

    private func go(_ r: MacHealth.Recommendation) {
        if r.id == "battery" { app.actions.open(SettingsPane.battery); return }
        switch r.target {
        case .fullDiskAccess: app.actions.open(Permissions.fullDiskAccessSettings)
        case .screenCleaning: app.startScreenCleaning()
        case .smartCare: app.scanEverything()
        case .cleanup: app.go(.cleanup)
        case .protection: app.go(.protection)
        case .performance: app.say(String(localized: "The apps that use the most memory are listed on the right."))
        case .applications: app.openApplications(.updates)
        case .uninstaller: app.openApplications(.apps, unused: true)
        case .clutter: app.go(.clutter)
        case .restart: app.sheet = .restart
        case .backup: app.actions.open(SettingsPane.timeMachine)
        }
    }
}
