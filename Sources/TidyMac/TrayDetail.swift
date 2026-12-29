import SwiftUI
import TidyCore

/// The details of one line of the menu bar panel, in the place of the list.
struct TrayDetail: View {
    let card: TrayView.Card
    @ObservedObject var app: AppState
    @ObservedObject var monitor: MonitorModel
    let open: (Module?) -> Void
    var back: () -> Void = {}
    @State private var asksToEmpty = false
    @State private var showsAllDevices = false
    /// Devices listed before "Show more".
    private static let visibleDevices = 5
    private static let visibleConsumers = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                TrayIconButton(symbol: "chevron.left", label: String(localized: "Back"), action: back).keyboardShortcut(.leftArrow, modifiers: .command)
                Text(title).font(DS.Text.section).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if card == .cpu { Text(Self.chip).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1) }
            }
            .padding(.trailing, 6).padding(.bottom, 10)
            switch card {
            case .storage: storage
            case .memory: memory
            case .battery: battery
            case .cpu: cpu
            case .network: network
            case .drives: drives
            case .devices: devices
            case .trash: trash
            case .security: security
            }
        }
        .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 14)
        .frame(width: TrayView.width, alignment: .leading)
        .font(DS.Text.body).foregroundStyle(DS.ink)
    }

    private var title: String {
        switch card {
        case .storage: monitor.storage.name
        case .memory: String(localized: "Memory")
        case .battery: String(localized: "Battery")
        case .cpu: String(localized: "Processor")
        case .network: String(localized: "Network")
        case .drives: String(localized: "External Drives")
        case .devices: String(localized: "Connected Devices")
        case .trash: String(localized: "Trash")
        case .security: Module.protection.name
        }
    }

    /// "Apple M4 Pro".
    private static let chip: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(nulTerminated: buffer)
    }()

    // MARK: Disk

    @ViewBuilder private var storage: some View {
        let s = monitor.storage, low = s.total > 0 && s.available < s.total / 50 || monitor.issues.contains { $0.kind == .lowDiskSpace }
        VStack(alignment: .leading, spacing: 0) {
            TrayFigure(value: formatSize(s.available), line: String(localized: "free of \(formatSize(s.total))"), warns: low)
            MiniBar(parts: [(max(s.total - s.available, 0), .color(DS.s1))], total: s.total, height: 22, radius: 7).padding(.top, 11).padding(.bottom, 10)
            TrayLegend(color: DS.s1, title: String(localized: "Used"), value: formatSize(max(s.total - s.available, 0)))
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        TrayBox {
            if let health = monitor.driveHealth { let metric = Metric.driveHealth(health); TrayFact(title: String(localized: "Health"), value: Self.word(health), line: metric.detail, severity: metric.severity) }
            TrayFact(title: String(localized: "Capacity"), value: formatSize(s.total), line: String(localized: "The total size of your startup disk."))
        }
        wide(String(localized: "Open Storage Map")) { open(.spaceLens) }
    }

    private static func word(_ h: SystemMonitor.DriveHealth) -> String {
        switch h {
        case .good: String(localized: "Good")
        case .failing: String(localized: "Failing")
        case .unknown: String(localized: "Unknown")
        }
    }

    // MARK: Memory

    @ViewBuilder private var memory: some View {
        let m = monitor.memory
        let parts: [(title: String, bytes: Int64, color: Color, help: String)] = [
            (String(localized: "Used by your apps"), m.active, DS.s1, String(localized: "The amount of RAM that’s being actively used")),
            (String(localized: "Reserved by macOS"), m.wired, DS.s3, String(localized: "Memory that’s used by the system, so it must stay in RAM and can’t be borrowed by other apps")),
            (String(localized: "Compressed"), m.compressed, DS.s4, String(localized: "The amount of memory that was compressed to make more RAM available for active apps")),
        ]
        VStack(alignment: .leading, spacing: 0) {
            TrayFigure(value: formatSize(m.available), line: String(localized: "available of \(formatWhole(m.total))"))
            MiniBar(parts: parts.map { ($0.bytes, .color($0.color)) }, total: m.total, height: 22, radius: 7).padding(.top, 11).padding(.bottom, 10)
                .animation(Motion.animation(Motion.gauge), value: m.available)
            ForEach(parts, id: \.title) { TrayLegend(color: $0.color, title: $0.title, value: formatSize($0.bytes)).help($0.help) }
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        let pressure = Metric.memoryPressure(m), swap = Metric.swap(m)
        TrayBox {
            TrayFact(title: pressure.title, value: pressure.value, line: pressure.detail, severity: pressure.severity)
            TrayFact(title: swap.title, value: swap.value, line: swap.detail, severity: swap.severity)
        }
        consumers(\.memory, heavy: { $0.memory > 2_000_000_000 && monitor.memory.pressureLevel >= 2 }) { formatSize($0.memory) }
    }

    /// The five apps that use the most, with a way to quit those that are apps.
    @ViewBuilder private func consumers<Key: Comparable>(_ key: KeyPath<SystemMonitor.Consumer, Key>, heavy: @escaping (SystemMonitor.Consumer) -> Bool, value: @escaping (SystemMonitor.Consumer) -> String) -> some View {
        let most = Self.most(monitor.consumers, by: key)
        heading(String(localized: "Using the most"))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(most) { consumer in
                TrayConsumer(consumer: consumer, value: value(consumer), warns: heavy(consumer), canQuit: consumer.pid != nil || app.demo) { force in monitor.quit(consumer, force: force) }
            }
        }
        // Their place is kept until they are read, or the panel would grow in the middle of the slide.
        .frame(minHeight: monitor.consumers.isEmpty ? TrayConsumer.height * CGFloat(Self.visibleConsumers) : 0, alignment: .top)
        .animation(Motion.animation(Motion.fold), value: most.map(\.id))
    }

    /// A reading comes in no order. Equal ones go by name, so the rows only move when one really passes another.
    static func most<Key: Comparable>(_ consumers: [SystemMonitor.Consumer], by key: KeyPath<SystemMonitor.Consumer, Key>) -> [SystemMonitor.Consumer] {
        Array(consumers.sorted { $0[keyPath: key] == $1[keyPath: key] ? $0.name < $1.name : $0[keyPath: key] > $1[keyPath: key] }.prefix(visibleConsumers))
    }

    // MARK: Battery

    @ViewBuilder private var battery: some View {
        if let b = monitor.battery {
            let low = b.percent <= 20 && !b.isPluggedIn, status = b.chartStatus
            VStack(alignment: .leading, spacing: 0) {
                TrayFigure(value: "\(b.percent) %", line: status.detail.map { "\(status.title). \($0)." } ?? "\(status.title).", warns: low)
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.s3, lineWidth: 1.5).frame(height: 38)
                        .overlay {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(low ? DS.cautionMark : DS.s1).frame(width: max((geo.size.width - 8) * Double(b.percent) / 100, 8)).padding(4)
                            }
                        }
                    UnevenCorners(left: 0, right: 3).fill(DS.s3).frame(width: 4, height: 14)
                }
                .padding(.top, 12).accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.bottom, 14)
            let health = Metric.batteryHealth(b.healthPercent)
            TrayBox {
                TrayFact(title: health.title, value: b.healthPercent.map { "\($0) %" } ?? String(localized: "Unknown"), line: health.detail, severity: health.severity)
                if let cycles = b.cycleCount { TrayFact(title: String(localized: "Charge cycles"), value: "\(cycles)", line: String(localized: "Made to keep 80% of its capacity up to 1,000 cycles.")) }
                if let t = b.temperature { let metric = Metric.batteryTemperature(t); TrayFact(title: metric.title, value: metric.value, line: metric.severity == .normal ? "" : metric.detail, severity: metric.severity) }
            }
        } else { note(String(localized: "This Mac has no battery.")) }
    }

    // MARK: Processor

    @ViewBuilder private var cpu: some View {
        let p = monitor.cpu, top = max((monitor.cpuHistory.max() ?? 0) * 1.2, 0.3)
        VStack(alignment: .leading, spacing: 0) {
            TrayFigure(value: "\(Int((p.load * 100).rounded())) %", line: String(localized: "used, over the last two minutes"), warns: p.load > 0.8)
            ZStack {
                DS.fill
                VStack(spacing: 0) { Spacer(); Hairline(); Spacer(); Hairline(); Spacer() }
                Sparkline(values: monitor.cpuHistory, color: DS.s1, capacity: MonitorModel.historyLength, maxValue: top)
                Sparkline(values: monitor.cpuSystemHistory, color: DS.s3, capacity: MonitorModel.historyLength, maxValue: top, fills: false)
            }
            .frame(height: 92).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(.top, 10).padding(.bottom, 8).accessibilityHidden(true)
            HStack(spacing: 16) {
                share(DS.s1, String(localized: "Your apps"), p.user); share(DS.s3, "macOS", p.system)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 12)
        let uptime = Metric.uptime(p.uptime)
        TrayBox {
            TrayFact(title: String(localized: "On for"), value: uptime.value, line: uptime.detail, severity: uptime.severity)
            TrayFact(title: String(localized: "Load"), value: p.load > 0.8 ? String(localized: "High") : String(localized: "Normal"), line: p.load > 0.8 ? String(localized: "Your Mac is working hard right now. The apps below use the most.") : "",
                     severity: p.load > 0.8 ? .warning : .normal)
        }
        consumers(\.cpu, heavy: { $0.cpu > 80 }) { "\($0.cpu.formatted(.number.precision(.fractionLength(1)))) %" }
    }

    private func share(_ color: Color, _ title: String, _ value: Double) -> some View {
        HStack(spacing: 6) { Swatch(kind: .color(color), size: 9); Text(title).font(DS.Text.small); Text("\(Int((value * 100).rounded())) %").font(DS.Text.figureSmall) }
    }

    // MARK: Network

    @ViewBuilder private var network: some View {
        let n = monitor.network, info = monitor.networkInfo
        if !n.connected {
            note(String(localized: "No network connection. Check router and network cables and try reconnecting to Wi-Fi."), warns: true)
        } else {
            let security = info.flatMap(Metric.networkSecurity)
            TrayBox {
                HStack(spacing: 11) {
                    Image(systemName: info?.kind == .wired ? "cable.connector" : "wifi").font(.system(size: 17, weight: .medium)).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info?.name ?? info?.kind.title ?? String(localized: "Network")).font(DS.Text.strong).lineLimit(1)
                        Text(connection(info)).font(DS.Text.small).foregroundStyle((security?.severity ?? .normal) == .normal ? DS.sub : DS.caution).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 13).padding(.vertical, 7).help(security?.detail ?? "")
            }
            HStack(spacing: 8) {
                traffic(String(localized: "Download"), n.download, n.received, monitor.downloadHistory)
                traffic(String(localized: "Upload"), n.upload, n.sent, monitor.uploadHistory)
            }
            .padding(.horizontal, 6).padding(.top, 8)
        }
        heading(String(localized: "Speed of your connection"))
        speedTest
    }

    /// "Wi-Fi secured with WPA3 Personal, strong protection".
    private func connection(_ info: SystemMonitor.NetworkInfo?) -> String {
        guard let info else { return String(localized: "Connected") }
        if info.kind == .wired { return String(localized: "Wired connection") }
        guard let security = info.security else { return info.kind == .wifi ? String(localized: "Wi-Fi connection") : info.kind.title }
        switch security.rating {
        case .open: return String(localized: "Open Wi-Fi, without a password. Anyone near can read what is not encrypted.")
        case .weak, .basic: return String(localized: "Wi-Fi with \(security.name), an old protection. Consider a safer setup.")
        case .good, .strong: return String(localized: "Wi-Fi secured with \(security.name), good protection")
        }
    }

    private func traffic(_ title: String, _ speed: Double, _ total: Int64, _ history: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Text.small).foregroundStyle(DS.sub)
                Text(TrayView.speed(speed)).font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit()).lineLimit(1).rolls(speed)
                Text("\(formatSize(total)) in all").font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
            }
            .padding(.horizontal, 13).padding(.top, 11).padding(.bottom, 2)
            Sparkline(values: history, color: DS.s1, capacity: MonitorModel.historyLength, maxValue: max(history.max() ?? 0, 1) * 1.15).frame(height: 40).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.fill).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .help(String(localized: "Since the network interface came up"))
        .accessibilityElement(children: .combine)
    }

    private var speedTest: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = monitor.speedTest {
                let good = SystemMonitor.goodFor(download: s.download, upload: s.upload)
                HStack(alignment: .top, spacing: 26) { rate(String(localized: "Download"), s.download); rate(String(localized: "Upload"), s.upload) }
                if good.isEmpty {
                    Text("Internet connection speed is very low. Try reconnecting to Wi-Fi or contact your service provider.").font(DS.Text.small).foregroundStyle(DS.caution).fixedSize(horizontal: false, vertical: true).padding(.top, 11)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 5) {
                        ForEach(good, id: \.self) { item in
                            HStack(spacing: 7) { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.safe); Text(item).font(DS.Text.small).lineLimit(1); Spacer(minLength: 0) }
                        }
                    }
                    .padding(.top, 11)
                }
            } else if monitor.testingSpeed {
                // networkQuality says nothing before its end: no figure is made up meanwhile.
                HStack(spacing: 8) { Spinner(); Text("Measuring… about 20 seconds.") }
            } else {
                Text(monitor.speedTestFailed ? String(localized: "The measure failed. Check your connection and try again.") : String(localized: "TidyMac measures your download and upload with macOS’s networkQuality. About 20 seconds."))
                    .font(DS.Text.small).foregroundStyle(monitor.speedTestFailed ? DS.caution : DS.sub).fixedSize(horizontal: false, vertical: true)
            }
            Button(monitor.speedTest == nil ? String(localized: "Measure the Speed") : String(localized: "Measure Again")) { monitor.runSpeedTest() }
                .buttonStyle(PillButton(kind: .secondary, wide: true)).disabled(monitor.testingSpeed).padding(.top, 12)
        }
        .padding(13).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.fill)).padding(.horizontal, 6)
    }

    private func rate(_ title: String, _ bytesPerSecond: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DS.Text.small).foregroundStyle(DS.sub)
            Text("\(Int((bytesPerSecond * 8 / 1_000_000).rounded())) Mbit/s").font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Drives and devices

    @ViewBuilder private var drives: some View {
        if monitor.drives.isEmpty, monitor.ejectMessage == nil { note(String(localized: "When connected, external storage devices will appear here.")) }
        ForEach(monitor.drives) { d in
            VStack(spacing: 11) {
                HStack(spacing: 11) {
                    Image(systemName: d.isDiskImage ? "opticaldiscdrive" : "externaldrive").font(.system(size: 14, weight: .medium)).foregroundStyle(DS.sub).frame(width: 17)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(DS.Text.strong).lineLimit(1)
                        Text(line(d)).font(DS.Text.small).foregroundStyle(d.almostFull ? DS.caution : DS.sub).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if monitor.ejecting.contains(d.id) { Spinner() } else { Button("Eject") { monitor.eject([d]) }.buttonStyle(.small) }
                }
                Meter(fraction: d.total > 0 ? Double(d.total - d.available) / Double(d.total) : 0, color: d.almostFull ? DS.cautionMark : DS.s1, height: 8)
            }
            .padding(.horizontal, 13).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.fill)).padding(.horizontal, 6).padding(.bottom, 8)
            .contextMenu { Button("Show in Finder") { app.actions.reveal(d.url) } }
        }
        if let message = monitor.ejectMessage { note(message, warns: monitor.ejectFailed) }
        if monitor.drives.count > 1 { wide(String(localized: "Eject All"), disabled: !monitor.ejecting.isEmpty) { monitor.eject(monitor.drives) }.padding(.top, -6) }
    }

    private func line(_ d: SystemMonitor.Drive) -> String {
        if d.almostFull { return String(localized: "Almost full, \(formatWhole(d.available)) free") }
        let kind = d.isDiskImage ? String(localized: "Disk Image") : d.format
        return kind.map { String(localized: "\($0), \(formatWhole(d.available)) free of \(formatWhole(d.total))") } ?? String(localized: "\(formatWhole(d.available)) free of \(formatWhole(d.total))")
    }

    @ViewBuilder private var devices: some View {
        let all = monitor.bluetooth
        if all.isEmpty { note(String(localized: "Connect wireless devices to your Mac, and they will appear here.")) } else {
            VStack(spacing: 0) {
                ForEach(Array((showsAllDevices ? all : Array(all.prefix(Self.visibleDevices))).enumerated()), id: \.element.id) { i, d in
                    if i > 0 { Hairline() }
                    device(d)
                }
            }
            .padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.fill)).padding(.horizontal, 6)
        }
        if all.count > Self.visibleDevices {
            Button(showsAllDevices ? String(localized: "Show less") : String(localized: "Show \(all.count - Self.visibleDevices) more")) { animate(Motion.fold) { showsAllDevices.toggle() } }
                .buttonStyle(LinkButton(small: true)).padding(.horizontal, 12).padding(.top, 8)
        }
    }

    private func device(_ d: SystemMonitor.BluetoothDevice) -> some View {
        let lowest = d.lowest, low = (lowest ?? 100) <= HealthAlerts.bluetoothLowLevel
        // AirPods report left, right and case separately.
        let parts = d.batteries.filter { !$0.label.isEmpty }.map { "\($0.title) \($0.percent) %" }.joined(separator: ", ")
        return HStack(spacing: 12) {
            Image(systemName: Self.symbol(d.kind)).font(.system(size: 14, weight: .medium)).foregroundStyle(DS.sub).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name).font(DS.Text.medium).lineLimit(1)
                Text(lowest == nil ? String(localized: "Does not report its charge") : low ? String(localized: "To charge soon") : parts.isEmpty ? "Bluetooth" : parts)
                    .font(DS.Text.small).foregroundStyle(low ? DS.caution : DS.sub).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let lowest {
                Meter(fraction: Double(lowest) / 100, color: low ? DS.cautionMark : DS.s1, height: 5).frame(width: 44)
                Text("\(lowest) %").font(DS.Text.figure).foregroundStyle(low ? DS.caution : DS.ink).frame(minWidth: 36, alignment: .trailing)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 6).frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private static func symbol(_ kind: String?) -> String {
        switch kind?.lowercased() ?? "" {
        case let k where k.contains("mouse"): "computermouse"
        case let k where k.contains("keyboard"): "keyboard"
        case let k where k.contains("trackpad"): "rectangle.and.hand.point.up.left"
        case let k where k.contains("head") || k.contains("ear"): "headphones"
        case let k where k.contains("speaker"): "hifispeaker"
        case let k where k.contains("game"): "gamecontroller"
        default: "dot.radiowaves.left.and.right"
        }
    }

    // MARK: Trash and security

    @ViewBuilder private var trash: some View {
        let limit = HealthAlerts.Settings.load(Defaults.store(demo: app.demo)).trashLimit
        VStack(alignment: .leading, spacing: 0) {
            if let t = monitor.trash {
                TrayFigure(value: t.size == 0 ? String(localized: "Empty") : formatSize(t.size), line: String(localized: "TidyMac warns you from \(formatWhole(limit))."), warns: t.size > limit)
                Meter(fraction: Double(t.size) / Double(max(limit, 1)), color: t.size > limit ? DS.cautionMark : DS.s1, height: 8).padding(.vertical, 12)
                if asksToEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Empty the Trash?").font(DS.Text.strong)
                        Text("Items in the Trash are deleted permanently. This cannot be undone.").font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 7) {
                            Spacer()
                            Button("Cancel") { animate(Motion.push) { asksToEmpty = false } }.buttonStyle(.small)
                            Button("Empty") { asksToEmpty = false; monitor.emptyTrash() }.buttonStyle(PillButton(kind: .danger, small: true))
                        }
                        .padding(.top, 10)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.cautionWash))
                } else if t.size > 0 {
                    Button(monitor.emptyingTrash ? String(localized: "Emptying…") : String(localized: "Empty the Trash...")) { animate(Motion.push) { asksToEmpty = true } }
                        .buttonStyle(PillButton(kind: .secondary, wide: true)).disabled(monitor.emptyingTrash)
                }
            } else if monitor.trashIsUnreadable {
                Text("Allow Full Disk Access to analyze Trash contents.").foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true)
                Button("Allow Access") { app.actions.open(Permissions.fullDiskAccessSettings) }.buttonStyle(PillButton(kind: .secondary, wide: true)).padding(.top, 12)
            } else {
                Text("Calculating...").foregroundStyle(DS.sub)
            }
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder private var security: some View {
        let protection = app.controller(.protection), groups = protection.wholeGroups, summary = SecuritySummary(app: app, protection: protection)
        let off = groups?.first { $0.id == "security-settings" }?.items.filter { !$0.isInformation } ?? []
        TrayBox {
            if groups == nil { TrayFact(title: String(localized: "Protections of macOS"), value: String(localized: "Not checked"), line: String(localized: "Scan the page to know if they are on.")) }
            else if off.isEmpty { TrayFact(title: String(localized: "Protections of macOS"), value: String(localized: "On"), line: "Gatekeeper, FileVault, XProtect") }
            ForEach(off) { TrayFact(title: $0.title, value: $0.badge ?? "", line: $0.subtitle ?? "", severity: .warning) }
            if let check = summary.lastCheck {
                let threats = check.threats ?? 0
                TrayFact(title: String(localized: "Background Items"), value: threats == 0 ? String(localized: "Nothing suspicious") : String(localized: "\(threats) to check"),
                         line: String(localized: "\(check.scanned ?? 0) checked \(relative(check.date))."), severity: threats == 0 ? .normal : .warning)
            } else {
                TrayFact(title: String(localized: "Background Items"), value: String(localized: "Never checked"), line: "")
            }
        }
        wide(String(localized: "Open Privacy & Security")) { open(.protection) }
    }

    // MARK: Pieces

    private func heading(_ text: String) -> some View { Text(text).font(DS.Text.smallStrong).foregroundStyle(DS.sub).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 5).accessibilityAddTraits(.isHeader) }

    private func note(_ text: String, warns: Bool = false) -> some View {
        Text(text).foregroundStyle(warns ? DS.caution : DS.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func wide(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(PillButton(kind: .secondary, wide: true)).disabled(disabled).padding(.horizontal, 6).padding(.top, 8)
    }
}

/// The large figure of a detail, and what it is.
private struct TrayFigure: View {
    let value: String, line: String
    var warns = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(DS.Text.trayHero).kerning(-0.4).foregroundStyle(warns ? DS.caution : DS.ink).rolls(value)
            Text(line).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TrayLegend: View {
    let color: Color, title: String, value: String
    var body: some View {
        HStack(spacing: 9) { Swatch(kind: .color(color), size: 9); Text(title); Spacer(); Text(value).font(DS.Text.figureMedium) }.frame(height: 24).accessibilityElement(children: .combine)
    }
}

/// A group of facts on a grey ground.
private struct TrayBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.fill)).padding(.horizontal, 6)
    }
}

private struct TrayFact: View {
    let title: String, value: String, line: String
    var severity = Metric.Severity.normal
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !line.isEmpty { Text(line).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            Text(value).font(DS.Text.figure).foregroundStyle(severity == .normal ? DS.ink : severity == .warning ? DS.caution : DS.dangerText).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}

/// An app that uses a lot. Quit shows under the pointer; Force Quit is a right click away.
private struct TrayConsumer: View {
    let consumer: SystemMonitor.Consumer
    let value: String
    let warns: Bool, canQuit: Bool
    let quit: (Bool) -> Void
    static let height: CGFloat = 34
    @State private var hover = false

    var body: some View {
        HStack(spacing: 11) {
            ConsumerRow(consumer: consumer, value: "", size: 22)
            Text(value).font(DS.Text.figureMedium).foregroundStyle(warns ? DS.caution : DS.ink)
            if canQuit, hover { Button("Quit") { quit(false) }.buttonStyle(.small).transition(.opacity) }
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: Self.height).hoverRow(9)
        .onHover { hover = $0 }
        .animation(Motion.animation(Motion.hover), value: hover)
        .contextMenu { if canQuit { Button("Quit") { quit(false) }; Button("Force Quit") { quit(true) } } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Quit")) { if canQuit { quit(false) } }
    }
}

/// A live line chart; new samples come in from the right until the history is full.
struct Sparkline: View {
    let values: [Double]
    let color: Color
    let capacity: Int
    let maxValue: Double
    var fills = true

    var body: some View {
        GeometryReader { g in
            let points = points(g.size)
            if let first = points.first, let last = points.last {
                if fills {
                    Path { p in
                        p.move(to: CGPoint(x: first.x, y: g.size.height)); points.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: last.x, y: g.size.height)); p.closeSubpath()
                    }
                    .fill(color.opacity(0.25))
                }
                Path { $0.addLines(points) }.stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func points(_ size: CGSize) -> [CGPoint] {
        let step = size.width / CGFloat(max(capacity - 1, 1)), start = CGFloat(capacity - values.count) * step
        return values.enumerated().map { (i, v) -> CGPoint in
            let share: Double = min(max(v / maxValue, 0), 1)
            let fall: CGFloat = (size.height - 6) * CGFloat(1 - share)
            return CGPoint(x: start + CGFloat(i) * step, y: 3 + fall)
        }
    }
}
