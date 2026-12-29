import Combine
import SwiftUI
import TidyCore

/// The three pages about the disk itself: the Overview, System Data and Cleanup. They share one header and one bar, which
/// looks closer when going from one to the other.
struct DiskPages: View {
    enum Page { case home, system, cleanup }

    @ObservedObject var app: AppState
    @ObservedObject private var disk: DiskModel
    @ObservedObject private var overview: ModuleController
    @ObservedObject private var cleanup: ModuleController
    @StateObject private var system: SystemDataModel
    @State private var hovered: String?
    @State private var focus: ResultsList.Focus?
    @AppStorage("TidyMac.resultsByName") private var byName = false

    init(app: AppState) {
        self.app = app
        _disk = ObservedObject(wrappedValue: app.disk)
        _overview = ObservedObject(wrappedValue: app.overview)
        _cleanup = ObservedObject(wrappedValue: app.cleanup)
        _system = StateObject(wrappedValue: SystemDataModel(demo: app.demo))
    }

    private var page: Page { app.module == .cleanup ? .cleanup : app.showsSystemData ? .system : .home }

    /// What Cleanup found, as the bar draws it: the tool's own results while it shows one.
    private var found: [ResultGroup] { page == .cleanup ? (cleanup.hasResults ? cleanup.groups : []) : cleanup.wholeGroups ?? (scanning && app.demo ? Self.demoGroups : []) }
    private static let demoGroups = Demo.cleanup()
    private var foundItems: [ResultItem] { found.flatMap(\.items) }
    private var foundSize: Int64 { found.reduce(0) { $0 + $1.totalSize } }
    private var scanning: Bool { overview.phase == .scanning }
    private var wasScanned: Bool { overview.phase == .results || overview.phase == .done || cleanup.wholeGroups != nil }
    private var showsBar: Bool { page != .cleanup || (foundSize > 0 && cleanup.hasResults) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsBar {
                VStack(spacing: 0) {
                    hero
                    bar.padding(.top, 8).zIndex(1)
                    underBar.frame(height: 34)
                }
                .padding(.horizontal, DS.Size.margin).padding(.top, 10)
                .zIndex(1)
                .transition(Motion.reduced ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
            Group {
                switch page {
                case .home: OverviewBody(app: app, disk: disk, overview: overview, hovered: $hovered)
                case .system: SystemDataList(app: app, model: system, rows: systemRows, hovered: $hovered)
                case .cleanup: ResultsPage(app: app, controller: cleanup, byName: byName, focus: $focus, hovered: $hovered, hasOwnHeader: false)
                }
            }
            .id(page).arrives()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: page) { _ in hovered = nil }
        .animation(Motion.animation(Motion.zoom), value: page)
        .task(id: page) { if page == .system, !app.stillRender { await system.measure() } }
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        switch page {
        case .home: homeHeader
        case .system:
            PageHeader(title: String(localized: "System Data"), subtitle: String(localized: "What macOS files under this name, without what can be recovered."),
                       back: { animate(Motion.zoom) { app.showsSystemData = false } }, backLabel: String(localized: "Back to the Overview")) { EmptyView() }
        case .cleanup: ResultsHeader(app: app, controller: cleanup)
        }
    }

    private var homeSubtitle: String {
        if scanning { return app.scanPlace }
        if overview.phase == .done || app.gain != nil { return String(localized: "Last cleanup \(relative(cleanedAt))") }
        if let date = cleanup.wholeGroups == nil ? (app.demo ? nil : ScanMemory.last(.smartCare)?.date) : cleanup.scannedAt { return String(localized: "Scanned \(relative(date))") }
        return String(localized: "Never scanned")
    }
    /// The state only lasts until the next scan, so the page being drawn is close enough to the moment it began.
    private var cleanedAt: Date { overview.cleanedAt ?? Date() }

    private var homeHeader: some View {
        PageHeader(title: Module.smartCare.name, subtitle: homeSubtitle, working: scanning) {
            if scanning {
                Button { app.stopScanning() } label: { Label("Stop", systemImage: "stop.fill") }.buttonStyle(.secondary)
                Button {} label: { Label("Clean Safe Items", systemImage: "trash") }.buttonStyle(.primary).disabled(true)
            } else if overview.phase == .done, let report = overview.report, report.trashed > 0 {
                Button { app.putCleanupBack() } label: { Label("Put Everything Back", systemImage: "arrow.uturn.backward") }.buttonStyle(.secondary).disabled(report.moved.isEmpty)
                Button { app.askToEmptyTrash() } label: { Label("Empty the Trash", systemImage: "trash") }.buttonStyle(.primary)
            } else if !wasScanned {
                Button { app.scanEverything() } label: { Label("Run a Full Scan", systemImage: "viewfinder") }.buttonStyle(.primary)
            } else {
                Button { app.scanEverything() } label: { Label("Scan Everything", systemImage: "viewfinder") }.buttonStyle(.secondary)
                Button { app.askToCleanSafeItems() } label: { Label("Clean Safe Items", systemImage: "trash") }.buttonStyle(.primary)
                    .disabled(app.safe.ids.isEmpty || cleanup.isBusy)
            }
        }
    }

    // MARK: Hero

    @ViewBuilder private var hero: some View {
        let free = formatSize(disk.storage.available), total = String(localized: "of \(formatSize(disk.storage.total))")
        switch page {
        case .home:
            if scanning {
                // The pages report what they found once they are done with it.
                Hero(figure: formatSize(foundWhileScanning), detail: String(localized: "recoverable found so far"), trailing: "\(Int(app.scanProgress * 100)) %")
            } else if overview.phase == .done, let report = overview.report {
                if report.trashed > 0 {
                    Hero(figure: String(localized: "\(formatSize(report.trashed)) in the Trash"), detail: String(localized: "The space comes back when you empty it."), trailing: String(localized: "\(free) free"))
                } else {
                    Hero(figure: String(localized: "\(free) free"), detail: report.summary, trailing: total)
                }
            } else if let gain = app.gain {
                Hero(figure: String(localized: "\(free) free"), detail: gain > 0 ? String(localized: "\(formatSize(gain)) more than before the cleanup") : app.leftInTrash > 0 ? String(localized: "\(app.leftInTrash) items could not be removed") : String(localized: "The Trash is empty."), trailing: total)
            } else if !wasScanned || cleanup.wholeGroups == nil {
                Hero(figure: String(localized: "\(free) free"), detail: String(localized: "Run a scan to see what TidyMac can give back."), trailing: total)
            } else {
                let safe = app.safe.size
                Hero(figure: String(localized: "\(free) free"), detail: safe > 0 ? String(localized: "TidyMac can give back \(formatSize(safe)) right away.") : String(localized: "Nothing left to clean without checking."), trailing: total)
            }
        case .system:
            Hero(figure: formatSize(systemSize), detail: String(localized: "used by the system and what your apps keep there"),
                 trailing: String(localized: "\(Int((Double(systemSize) / Double(max(disk.storage.total, 1)) * 100).rounded())) % of the disk"))
        case .cleanup:
            let left = max(foundSize - cleanup.selectedSize, 0)
            Hero(figure: String(localized: "\(formatSize(cleanup.selectedSize)) selected"), detail: left > 0 ? String(localized: "\(formatSize(left)) stay on your Mac") : "")
        }
    }

    private var foundWhileScanning: Int64 { app.demo ? Int64(Double(Demo.gigabytes(47.8)) * app.scanProgress) : foundSize }

    // MARK: Bar

    /// What the shares of the disk are worked out from.
    private struct SharesKey: Equatable {
        let total, available, trash: Int64
        let parts: [StorageBreakdown.Kind: Int64]
        let results: Int
        let page: Page, scanning: Bool
    }
    @State private var knownShares = Memo<SharesKey, DiskLayout.Shares>()

    /// Asked for several times in each redraw, and the pointer over the bar redraws the page.
    private var shares: DiskLayout.Shares {
        let trash = overview.phase == .done ? overview.report?.trashed ?? 0 : 0
        let key = SharesKey(total: disk.storage.total, available: disk.storage.available, trash: trash,
                            parts: Dictionary(disk.parts.map { ($0.kind, $0.bytes) }, uniquingKeysWith: { _, last in last }), results: cleanup.foundVersion, page: page, scanning: scanning)
        return knownShares(key) {
            DiskLayout.shares(storage: disk.storage, parts: disk.parts, recoverable: foundItems, trash: trash, home: app.demo ? SpaceLensDemo.home : Paths.home)
        }
    }
    private var systemSize: Int64 { shares.system }

    /// The blue blocks: safe categories first, then the rest, the largest first. A category with both is cut in two on
    /// Cleanup, as its rows are.
    private var recoverable: [(id: String, group: ResultGroup)] {
        [SafetyLevel.safe, .review].flatMap { level in
            found.compactMap { ListOrder.part(of: $0, level: level) }.sorted { $0.totalSize > $1.totalSize }.map { (ResultsList.key($0.id, level), $0) }
        }
        .filter { $0.group.totalSize > 0 }
    }

    private var blocks: [DiskBar.Block] {
        let shares = shares, safe = app.safe.ids
        let pages: [StorageBreakdown.Kind: Module] = [.applications: .applications, .documents: .spaceLens, .media: .clutter, .photos: .spaceLens]
        let looks: [StorageBreakdown.Kind: DiskBar.Block.Look] = [
            .applications: .plain(DS.s1, text: .white), .documents: .plain(DS.s2, text: .white), .media: .plain(DS.s3, text: DS.onLight), .photos: .plain(DS.s4, text: DS.onLight),
        ]
        var out = [StorageBreakdown.Kind.applications, .documents, .media, .photos].map { kind in
            DiskBar.Block(id: kind.rawValue, title: kind.title, bytes: shares.groups[kind] ?? 0, look: looks[kind]!, action: { if !scanning { app.go(pages[kind]!) } })
        }
        let restTitle: String = switch disk.rest {
        case .systemData: String(localized: "System Data")
        case .notMeasured: String(localized: "System and not measured")
        case .measuring: String(localized: "Measuring…")
        }
        out.append(.init(id: "system", title: app.stage.limitedAccess ? String(localized: "System and not measured") : restTitle, bytes: shares.system, look: .plain(DS.s5, text: .white),
                         action: { if !scanning { animate(Motion.zoom) { app.showsSystemData = true } } }))
        for (key, group) in recoverable {
            let size = max(group.totalSize, 1)
            let chosen = page == .cleanup ? ResultItem.jointSize(group.items.filter { cleanup.selected.contains($0.id) })
                : group.items.filter { safe.contains($0.id) || $0.level == .safe }.reduce(0) { $0 + ($1.size ?? 0) }
            out.append(.init(id: key, title: CategoryLook.of(group).short ?? group.title, bytes: group.totalSize, look: .recoverable(chosen: Double(chosen) / Double(size)),
                             action: { open(key) }))
        }
        out.append(.init(id: "trash", title: String(localized: "Trash"), bytes: shares.trash, look: .trash, action: nil))
        out.append(.init(id: "free", title: String(localized: "Free"), bytes: shares.free, look: .free, action: nil,
                         note: disk.purgeable.flatMap { $0 > 0 && !app.stage.limitedAccess ? String(localized: "\(formatSize($0)) of it purgeable") : nil }))
        return out
    }

    /// On the Overview, leads to Cleanup; there, opens the category in the list and brings it into view.
    private func open(_ key: String) {
        guard !scanning else { return }
        if page == .cleanup { focus = .init(key: key) } else { app.go(.cleanup) }
    }

    private var bar: some View {
        let keys = recoverable.map(\.id)
        let range: (String?, String?) = switch page {
        case .home: (nil, nil)
        case .system: ("system", "system")
        case .cleanup: (keys.first, keys.last)
        }
        return DiskBar(blocks: blocks, from: range.0, to: range.1, joinsRecoverable: page != .cleanup, hovered: $hovered,
                       isLit: { block in Self.lights(hovered, block) }, sweep: scanning ? app.scanProgress : nil, showsBubble: page != .system)
            .overlay {
                if page == .system {
                    SystemDataBar(rows: systemRows, hovered: $hovered)
                        .transition(Motion.reduced ? .identity : .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.35).delay(0.4)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
            }
    }

    /// A row of the Overview stands for several blocks, and the other way round.
    static func lights(_ hovered: String?, _ block: DiskBar.Block) -> Bool {
        hovered == block.id || (hovered == "cleanup" && block.isRecoverable) || (hovered == "clutter" && ["media", "documents"].contains(block.id))
    }

    private var systemRows: [SystemDataModel.Row] { system.rows(total: systemSize, found: foundItems, app: app) }

    @ViewBuilder private var underBar: some View {
        ZStack(alignment: .topLeading) {
            if page == .home, !scanning, wasScanned, overview.phase != .done, foundSize > 0, hovered == nil || !blocks.contains(where: { $0.id == hovered }) {
                let used = blocks.prefix { !$0.isRecoverable }.reduce(0) { $0 + $1.bytes }, total = Double(max(blocks.reduce(0) { $0 + $1.bytes }, 1))
                RecoverableBracket(start: Double(used) / total, width: Double(foundSize) / total, size: foundSize).transition(.opacity)
            }
            if page == .cleanup, hovered == nil {
                HStack(spacing: 14) {
                    legend(.solid, String(localized: "Will go"))
                    legend(.stripes, String(localized: "Stays on your Mac"))
                    Spacer()
                    Text("Sort by").foregroundStyle(DS.sub)
                    SortPick(byName: $byName).padding(.leading, -6)
                }
                .font(DS.Text.small).padding(.top, 3).frame(height: 31).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(Motion.animation(Motion.fade), value: hovered)
    }

    private func legend(_ kind: Swatch.Kind, _ text: String) -> some View {
        HStack(spacing: 6) { Swatch(kind: kind); Text(text).foregroundStyle(DS.sub) }
    }
}

/// Size or name, for a list of results.
struct SortPick: View {
    @Binding var byName: Bool
    var body: some View {
        PickButton(label: String(localized: "Sort by"), value: byName ? String(localized: "Name") : String(localized: "Size")) {
            Choices(values: [false, true], title: { $0 ? String(localized: "Name") : String(localized: "Size") }, selection: $byName)
        }
    }
}

// MARK: - The Overview under its bar

/// The five areas, what could not be done, what to do next, and how the Mac is.
struct OverviewBody: View {
    @ObservedObject var app: AppState
    @ObservedObject var disk: DiskModel
    @ObservedObject var overview: ModuleController
    @ObservedObject private var cleanup: ModuleController
    @ObservedObject private var clutter: ModuleController
    @ObservedObject private var applications: ModuleController
    @ObservedObject private var performance: ModuleController
    @ObservedObject private var protection: ModuleController
    @Binding var hovered: String?
    @StateObject private var health: HealthModel
    @AppStorage(GeneralSettings.assistantKey) private var showsRecommendations = true

    init(app: AppState, disk: DiskModel, overview: ModuleController, hovered: Binding<String?>) {
        self.app = app; self.disk = disk; self.overview = overview
        _hovered = hovered
        _cleanup = ObservedObject(wrappedValue: app.controller(.cleanup))
        _clutter = ObservedObject(wrappedValue: app.controller(.clutter))
        _applications = ObservedObject(wrappedValue: app.controller(.applications))
        _performance = ObservedObject(wrappedValue: app.controller(.performance))
        _protection = ObservedObject(wrappedValue: app.controller(.protection))
        _health = StateObject(wrappedValue: HealthModel(demo: app.demo, strained: app.stage.strained, calm: app.stage.nothingToRecommend))
    }

    private var failures: ActionReport? {
        guard overview.phase == .done, let report = overview.report, !report.failed.isEmpty || !report.busy.isEmpty || !report.notStarted.isEmpty else { return nil }
        return report
    }

    var body: some View {
        Scroller {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) {
                    if let failures { FailureCard(report: failures, controller: cleanup, app: app) { overview.report?.clearFailures(); cleanup.forgetFailures(); if overview.report?.trashed == 0 { overview.phase = .results } } }
                    areas
                    // One thing at a time: not while scanning, nor under what just failed.
                    if showsRecommendations, overview.phase != .scanning, overview.phase != .intro || health.hasLoaded, failures == nil {
                        RecommendationsCard(app: app, model: health)
                    }
                }
                HealthCard(model: health).frame(width: DS.Size.side)
            }
            .pageMargins(bottom: 24)
        }
        .task { if !app.stillRender { await health.follow() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { health.windowChanged($0.object as? NSWindow) }
        .task { await app.checkTrash() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await app.checkTrash() } }
    }

    private struct Area { let module: Module; let color: Color; let line: String; var value: String?; var tag: String?; var working = false }

    private var areas: some View {
        let list = [cleanupArea, clutterArea, applicationsArea, performanceArea, protectionArea]
        return VStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, area in
                if i > 0 { Hairline(leading: 56) }
                row(area)
            }
        }
        .card()
    }

    private func row(_ area: Area) -> some View {
        let id = area.module.rawValue
        // Hovering a block of the bar lights the area it belongs to.
        let lit = hovered == nil || hovered == id || (area.module == .cleanup && hovered?.contains("#") == true) || (area.module == .clutter && ["media", "documents"].contains(hovered))
            || (area.module == .applications && hovered == "applications")
        return Button { if overview.phase != .scanning { app.go(area.module) } } label: {
            HStack(spacing: 12) {
                AreaTile(symbol: area.module.symbol, color: area.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(area.module.name).font(DS.Text.strong)
                    Text(area.line).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1).shimmers(area.working)
                }
                Spacer(minLength: 8)
                if let tag = area.tag { StatusTag(text: tag, kind: .caution) }
                if let value = area.value { Text(value).font(DS.Text.figureLarge).rolls(value) }
            }
            .padding(.horizontal, 14).frame(height: 55)
            .hoverRow()
        }
        .buttonStyle(RowButton(radius: 0))
        .opacity(lit ? 1 : 0.4).grayscale(lit ? 0 : 1)
        .onHover { inside in if overview.phase != .scanning { hovered = inside ? id : (hovered == id ? nil : hovered) } }
        .animation(Motion.animation(Motion.fade), value: hovered)
        .accessibilityElement(children: .combine)
    }

    /// What to say of a page while it is being scanned, or before.
    private func waiting(_ c: ModuleController) -> (line: String, working: Bool)? {
        if c.phase == .scanning { return (String(localized: "Scanning…"), true) }
        return c.wholeGroups == nil ? (overview.phase == .scanning ? String(localized: "Not part of this scan") : c.module.tagline, false) : nil
    }

    private var cleanupArea: Area {
        var area = Area(module: .cleanup, color: Color(hex: 0x2A72EA), line: Module.cleanup.tagline)
        if let wait = waiting(cleanup) { area = Area(module: .cleanup, color: area.color, line: wait.line, working: wait.working) } else {
            let items = (cleanup.wholeGroups ?? []).flatMap(\.items)
            let safe = items.filter { $0.level == .safe }.reduce(0) { $0 + ($1.size ?? 0) }, all = items.reduce(0) { $0 + ($1.size ?? 0) }
            let line = all == 0 ? String(localized: "Nothing to clean") : safe == 0 ? String(localized: "\(formatSize(all)) to check")
                : all == safe ? String(localized: "\(formatSize(safe)) safe") : String(localized: "\(formatSize(safe)) safe, \(formatSize(all - safe)) to check")
            area = Area(module: .cleanup, color: area.color, line: line, value: all > 0 ? formatSize(all) : nil)
        }
        return area
    }

    private var clutterArea: Area {
        let color = Color(hex: 0x7B8492), line = String(localized: "Large files, duplicates and similar photos")
        if clutter.phase == .scanning { return Area(module: .clutter, color: color, line: String(localized: "Scanning…"), working: true) }
        let size = (clutter.wholeGroups ?? []).reduce(0) { $0 + $1.totalSize }
        return Area(module: .clutter, color: color, line: line, value: size > 0 ? formatSize(size) : nil)
    }

    private var applicationsArea: Area {
        let color = Color(hex: 0x565E6B), size = disk.parts.first { $0.kind == .applications }?.bytes ?? 0
        let line = switch health.apps {
        case let apps? where apps.unused > 0: String(localized: "\(apps.count) apps, \(apps.unused) unused for more than six months")
        case let apps?: String(localized: "\(apps.count) apps")
        case nil: String(localized: "Uninstall, update, leftovers")
        }
        return Area(module: .applications, color: color, line: line, value: size > 0 ? formatSize(size) : nil)
    }

    private var performanceArea: Area {
        let color = Color(hex: 0x3F4652)
        if let wait = waiting(performance) { return Area(module: .performance, color: color, line: wait.line, working: wait.working) }
        let groups = performance.wholeGroups ?? []
        func count(_ id: String) -> Int { groups.first { $0.id == id }?.items.count ?? 0 }
        // Login items are only known once their category was opened.
        let line = performance.loginItems == .read ? String(localized: "\(count("login-items") + count("background-items")) items open with your Mac") : String(localized: "\(count("background-items")) background items")
        return Area(module: .performance, color: color, line: line)
    }

    private var protectionArea: Area {
        let color = Color(hex: 0x3F4652)
        if let wait = waiting(protection) { return Area(module: .protection, color: color, line: wait.line, working: wait.working) }
        let groups = protection.wholeGroups ?? [], suspects = groups.first { $0.id == "malware" }?.items.count ?? 0
        return Area(module: .protection, color: color, line: suspects == 0 ? String(localized: "Nothing suspicious found") : String(localized: "\(suspects) suspicious items to check"),
                    tag: Security.problem(in: groups.filter { $0.id != "malware" }))
    }
}

/// What Privacy & Security found that is a problem of its own.
enum Security {
    /// "Firewall is off", "2 protections are off", or nil when all is well.
    static func problem(in groups: [ResultGroup]) -> String? {
        let off = groups.first { $0.id == "security-settings" }?.items.filter { !$0.isInformation } ?? []
        if off.count == 1 { return off[0].id == "security:firewall" && !off[0].isUnread ? String(localized: "Firewall is off") : String(localized: "\(off[0].title) to check") }
        if off.count > 1 { return String(localized: "\(off.count) protections to check") }
        let suspects = groups.first { $0.id == "malware" }?.items.count ?? 0
        return suspects > 0 ? String(localized: "\(suspects) suspicious items to check") : nil
    }
}

/// What a run could not do, one row for each item, with its reason and the way forward.
struct FailureCard: View {
    let report: ActionReport
    /// The page the run was made on: it tries again, and the list is its own.
    @ObservedObject var controller: ModuleController
    @ObservedObject var app: AppState
    let dismiss: () -> Void

    private struct Entry: Identifiable { let id: String; let item: ResultItem; let reason: String }

    private var entries: [Entry] {
        let waiting = report.notStarted.map { ($0, String(localized: "Another cleanup was running. Try again.")) }
        return (report.failed + report.busy + waiting).enumerated().map { Entry(id: "\($0.offset):\($0.element.0.id)", item: $0.element.0, reason: $0.element.1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13, weight: .medium))
                Text("\(entries.count) items were not processed").font(DS.Text.strong)
                Spacer(minLength: 8)
                Button("Ignore", action: dismiss).buttonStyle(LinkButton(color: DS.caution, small: true))
            }
            .foregroundStyle(DS.caution).padding(.horizontal, 14).frame(height: 40).background(DS.cautionWash)
            ForEach(entries.prefix(8)) { entry in
                Hairline()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.item.title).font(DS.Text.strong).lineLimit(1).truncationMode(.middle)
                        Text(entry.reason).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let size = entry.item.size, size > 0 { Text(formatSize(size)).font(DS.Text.figureMedium).foregroundStyle(DS.sub) }
                    button(entry.item)
                }
                .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 54)
            }
            if !report.needsAccess.isEmpty {
                Hairline()
                Text("Once access is allowed, TidyMac removes what macOS blocked without asking again. Ignore cancels that.").font(DS.Text.small).foregroundStyle(DS.sub)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9)
            }
            if entries.count > 8 {
                Hairline()
                Text("And \(entries.count - 8) more").font(DS.Text.small).foregroundStyle(DS.sub).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9)
            }
        }
        .card()
    }

    @ViewBuilder private func button(_ item: ResultItem) -> some View {
        if report.needsAccess.contains(where: { $0.id == item.id }) {
            Button("Allow Access") { app.actions.open(Permissions.fullDiskAccessSettings) }.buttonStyle(.small)
        } else if holdsIt(item) {
            Button("Quit and Retry") { controller.retry(item) }.buttonStyle(.small)
        } else if let url = item.url, !item.id.hasPrefix("task:") {
            Button("Show in Finder") { app.actions.reveal(url) }.buttonStyle(.small)
        } else {
            Button("Try Again") { controller.retry(item) }.buttonStyle(.small)
        }
    }

    /// An app that is open uses this item.
    private func holdsIt(_ item: ResultItem) -> Bool {
        app.demo ? item.id == "demo:c2" : !app.actions.openApps(holding: AppTerminator.removedURLs([item])).isEmpty
    }
}
