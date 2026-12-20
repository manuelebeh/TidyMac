import SwiftUI
import TidyCore

@MainActor
final class ModuleController: ObservableObject {
    enum Phase { case intro, scanning, results, running, done }

    let module: Module
    /// Set while the module shows one of its tools (System Junk, Login Items...) instead of the whole module.
    /// Back at the intro the module is whole again.
    @Published private(set) var tool: Tool?
    @Published var phase: Phase = .intro { didSet { if phase == .intro { tool = nil } } }
    @Published var current = ""
    @Published var groups: [ResultGroup] = []
    @Published var selected: Set<String> = []
    @Published var report: ActionReport?
    /// What the last Put Back said, shown under the report.
    @Published var putBackResult: PutBackReport?
    /// Running apps that hold files about to be removed; non-empty shows the quit sheet.
    @Published var appsToQuit: [NSRunningApplication] = []
    @Published var clutterRoot = Paths.home
    /// These results were found without Full Disk Access, so protected folders are missing from them.
    @Published var scannedWithoutAccess = false
    private var task: Task<Void, Never>?
    /// When the results on screen were found, for `ScanMemory`.
    private var scannedAt = Date()

    init(module: Module) { self.module = module }

    var progressTitle: String { tool?.scanTitle ?? module.progressTitle }

    var selectedItems: [ResultItem] { ResultItem.distinct(groups.flatMap(\.items).filter { selected.contains($0.id) }) }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + ($1.size ?? 0) } }
    var totalSize: Int64 { groups.reduce(0) { $0 + $1.totalSize } }

    /// Scans the whole module.
    func scanAll() { tool = nil; scan() }

    /// Scans just one of the module's tools, shown under that tool's name.
    func scan(only t: Tool) {
        ToolHistory.markScanned(t.id)
        tool = t
        scan()
    }

    /// Scans again what is on screen: the whole module, or the tool it shows.
    func scan() {
        task?.cancel()
        phase = .scanning; current = ""; report = nil
        scannedWithoutAccess = !Permissions.hasFullDiskAccess
        let root = clutterRoot
        let engine: any ScanEngine = tool.map { ToolEngine($0, root: root) } ?? module.engine(clutterRoot: root)
        task = Task {
            let work = Task.detached(priority: .userInitiated) {
                await engine.scan { p in Task { @MainActor in self.current = p } }
            }
            // Stop (or scanning again) has to reach the scan itself: a detached task is not a child of this one, and went on
            // reading the disk with nobody waiting for it.
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            groups = IgnoreList.apply(result)
            selected = Set(groups.flatMap(\.items).filter(\.selectedByDefault).map(\.id))
            recordMalwareScan(groups)
            scannedAt = Date()
            if tool == nil { ScanMemory.save(module, date: scannedAt, size: totalSize, items: groups.flatMap(\.items).count) }
            phase = .results
            Sounds.scanFinished()
        }
    }

    func stop() { task?.cancel(); phase = .intro }

    /// Protection, Full Scan and the Suspicious Launch Agents tool all check launch items; History counts those checks.
    private func recordMalwareScan(_ result: [ResultGroup]) {
        let checksMalware = (module == .protection && (tool == nil || tool?.id == "malwareFinder")) || module == .smartCare
        guard checksMalware else { return }
        let threats = result.flatMap(\.items).filter { $0.category == "malware" }.count
        History.recordMalwareScan(scanned: LaunchItems.all().filter { !$0.label.hasPrefix("com.apple.") }.count, threats: threats)
    }

    func run() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        let apps = RunningApps.related(to: AppTerminator.removedURLs(items))
        if apps.isEmpty { execute(items) } else { appsToQuit = apps }
    }

    /// Called by the quit sheet once the apps have quit, or when the user continues anyway.
    func continueAfterQuitting() {
        appsToQuit = []
        if phase == .results { execute(selectedItems) }
    }

    private func execute(_ items: [ResultItem]) {
        // The scan's last location must not pass for what is being worked on.
        phase = .running; current = ""
        putBackResult = nil
        Task {
            var r = await Task.detached {
                await Executor.run(items, onMeasure: {
                    Task { @MainActor in self.current = String(localized: "Measuring the space freed...") }
                })
            }.value
            PerformanceEngine.markRun(r.succeeded)
            // With access already there, it cannot be what is missing.
            if Permissions.hasFullDiskAccess { r.needsAccess = [] }
            report = r
            rememberWhatIsLeft(after: r)
            phase = .done
            Sounds.cleanupFinished()
        }
    }

    func putBack() {
        guard phase == .done, let moves = report?.moved, !moves.isEmpty else { return }
        Task {
            let result = await Task.detached { PutBack.run(moves) }.value
            report?.putBack(result.restored)
            putBackResult = result
            if let report { rememberWhatIsLeft(after: report) }
        }
    }

    /// After a run the intro should not still show what has just been removed.
    private func rememberWhatIsLeft(after r: ActionReport) {
        guard tool == nil else { return }
        let count = groups.flatMap(\.items).count
        ScanMemory.save(module, date: scannedAt, size: max(totalSize - r.removed, 0), items: max(count - r.succeeded.count, 0))
    }

    /// Finishes what macOS blocked, once access is granted: the user already confirmed these items.
    /// Whatever still fails is reported, and is not tried again.
    func retryBlockedItems() {
        guard phase == .done, let first = report, !first.needsAccess.isEmpty else { return }
        let items = first.needsAccess
        phase = .running
        Task {
            let r = await Task.detached { await Executor.run(items) }.value
            PerformanceEngine.markRun(r.succeeded)
            report = first.merging(retry: r)
            if let merged = report { rememberWhatIsLeft(after: merged) }
            phase = .done
            Sounds.cleanupFinished()
        }
    }

    func toggle(_ item: ResultItem) {
        guard !item.isInformation else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    /// Adds the item to the Ignore List and hides it from these results.
    func ignore(_ item: ResultItem) {
        IgnoreList.add([item])
        selected.remove(item.id)
        for i in groups.indices { groups[i].items.removeAll { $0.id == item.id } }
    }

    func toggle(_ group: ResultGroup) {
        selected = ResultItem.clickingBox(group.items, selected: selected)
    }

    func selectedSize(of g: ResultGroup) -> Int64 { g.items.filter { selected.contains($0.id) }.reduce(0) { $0 + ($1.size ?? 0) } }
    func selectedCount(of g: ResultGroup) -> Int { g.items.filter { selected.contains($0.id) }.count }
}

struct ModuleScreen: View {
    @ObservedObject var controller: ModuleController
    /// Shown first among the header's buttons (the Applications page puts its tab switch there).
    var accessory: AnyView? = nil
    @ObservedObject private var access = FullDiskAccessWatcher.shared
    var module: Module { controller.module }
    @State private var confirmBack = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Results: the way back to the module's start page (or, for a tool shown on its own, to the whole module)
            // without running anything. The done screen has its own Done button.
            if controller.phase == .results {
                Button(action: back) { Label(backTitle, systemImage: "chevron.left") }
                    .buttonStyle(SecondaryButtonStyle()).padding(.leading, DS.Space.page).padding(.top, DS.Space.headerTop)
            }
            header.headerPadding()
            Group {
                switch controller.phase {
                case .intro: IntroView(controller: controller)
                case .scanning, .running: ProgressScreen(controller: controller)
                case .results: ResultsView(controller: controller)
                case .done: DoneView(controller: controller)
                }
            }
            .id(controller.phase == .running ? .scanning : controller.phase)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(Motion.animation(.easeInOut(duration: 0.2)), value: controller.phase)
        .onChange(of: access.granted) { if $0 { controller.retryBlockedItems() } }
        .onAppear { if access.granted { controller.retryBlockedItems() } }
        .alert(String(localized: "Go back to \(backTitle)?"), isPresented: $confirmBack) {
            Button("Cancel", role: .cancel) {}
            Button("OK") { controller.phase = .intro }
        } message: { Text("Your scan results and selections won’t be saved.") }
        .sheet(isPresented: Binding(get: { !controller.appsToQuit.isEmpty }, set: { if !$0 { controller.appsToQuit = [] } })) {
            QuitAppsSheet(apps: controller.appsToQuit, onContinue: controller.continueAfterQuitting,
                          onCancel: { controller.appsToQuit = [] })
        }
    }

    /// Where the back button leads: Full Scan's start page is the Overview.
    private var backTitle: String { module == .smartCare ? String(localized: "Overview") : module.name }

    private func back() {
        if controller.phase == .results && !controller.groups.allSatisfy(\.isEmpty) { confirmBack = true } else { controller.phase = .intro }
    }

    private var subtitle: String? {
        switch controller.phase {
        case .results:
            let items = controller.groups.flatMap(\.items)
            if items.isEmpty {
                return controller.scannedWithoutAccess ? String(localized: "Protected folders were skipped")
                    : String(localized: "Your Mac is in great shape!")
            }
            return controller.totalSize > 0 ? String(localized: "\(items.count) items · \(formatSize(controller.totalSize)) found") : String(localized: "\(items.count) items found")
        case .scanning: return controller.progressTitle
        case .running: return String(localized: "Working on it...")
        default: return nil
        }
    }

    private var header: some View {
        ScreenHeader(title: controller.tool?.title ?? module.name, subtitle: subtitle) {
            if let accessory { accessory }
            switch controller.phase {
            case .intro: EmptyView()
            case .scanning: Button("Stop") { controller.stop() }.buttonStyle(SecondaryButtonStyle())
            case .running: EmptyView()
            case .results:
                Button("Scan Again") { controller.scan() }.buttonStyle(SecondaryButtonStyle())
            case .done: Button("Done") { controller.phase = .intro }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

/// Before a scan: what the module does and what its last scan found, the scan of everything, and below it
/// each of its tools to run on its own.
struct IntroView: View {
    @ObservedObject var controller: ModuleController
    var module: Module { controller.module }
    private var tools: [Tool] { Toolbox.tools.filter { $0.module == module.rawValue && $0.isScan } }

    var body: some View {
        // Centred like the empty results and the done screen; scrolls when the window is too short for the tools.
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 36) {
                    // The page header already names the module; the hero says what it does.
                    EmptyState(symbol: module.symbol, tint: module.tint, title: nil, message: module.tagline,
                               actionTitle: String(localized: "Scan")) { controller.scanAll() } extra: {
                        VStack(spacing: 14) {
                            if let last = ScanMemory.last(module) {
                                Text(ScanMemory.summary(last)).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            if module == .clutter {
                                Button { pickFolder() } label: {
                                    Label(Paths.abbreviate(controller.clutterRoot), systemImage: "folder.fill")
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                .buttonStyle(SecondaryButtonStyle())
                                .help(String(localized: "The folder Declutter looks in"))
                            }
                        }
                    }
                    if !tools.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Or check just one thing").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: DS.Space.item)], spacing: DS.Space.item) {
                                ForEach(tools) { t in ToolTile(tool: t, tint: module.tint) { controller.scan(only: t) } }
                            }
                        }
                        .frame(maxWidth: 760)
                    }
                }
                .padding(.horizontal, DS.Space.page).padding(.bottom, 40)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.directoryURL = controller.clutterRoot
        if p.runModal() == .OK, let u = p.url { controller.clutterRoot = u }
    }
}

/// One of a module's tools on its intro: what it looks at, run on its own with a click.
struct ToolTile: View {
    let tool: Tool
    let tint: Color
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            HStack(alignment: .center, spacing: 12) {
                IconChip(symbol: tool.symbol, tint: tint, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    Text(tool.description).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .card(hovering: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(String(localized: "Scan only \(tool.title)"))
    }
}

struct ProgressScreen: View {
    @ObservedObject var controller: ModuleController
    var body: some View {
        VStack(spacing: 18) {
            IconChip(symbol: controller.module.symbol, tint: controller.module.tint, size: 56)
            ProgressView().progressViewStyle(.linear).frame(width: 320).tint(DS.accent)
            Text(controller.phase == .running ? String(localized: "Working on it...") : controller.progressTitle)
                .font(.system(size: 15, weight: .medium))
            Text(controller.current).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 520)
                .animation(nil, value: controller.current)
        }
        .padding(.bottom, 60)
    }
}

/// Everything the scan found, in one list: filters with counts on top, one card per group, the action at the bottom.
struct ResultsView: View {
    @ObservedObject var controller: ModuleController
    @ObservedObject private var access = FullDiskAccessWatcher.shared
    @State private var filter: Filter = .all
    @State private var sort: Sort = .size
    var module: Module { controller.module }

    enum Filter { case all, safe, check }
    enum Sort { case size, name }

    private var allItems: [ResultItem] { controller.groups.flatMap(\.items) }
    private var recommended: [ResultItem] { allItems.filter(\.selectedByDefault) }
    private var safe: [ResultItem] { allItems.filter { $0.level == .safe } }
    private var check: [ResultItem] { allItems.filter { $0.level == .review && !$0.isInformation } }

    private func visible(_ group: ResultGroup) -> [ResultItem] {
        var items = group.items.filter {
            switch filter { case .all: true; case .safe: $0.level == .safe; case .check: $0.level == .review && !$0.isInformation }
        }
        switch sort {
        case .size: items.sort { ($0.size ?? 0) > ($1.size ?? 0) }
        case .name: items.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            if allItems.isEmpty {
                emptyState
            } else {
                toolbar.padding(.horizontal, DS.Space.page).padding(.bottom, DS.Space.tight)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Space.section) {
                        if controller.scannedWithoutAccess {
                            if access.granted {
                                FullDiskAccessBanner(message: String(localized: "Full Disk Access is on. Scan again to include protected folders."),
                                                     symbol: "checkmark.shield.fill", actionTitle: String(localized: "Scan Again")) { controller.scan() }
                            } else {
                                FullDiskAccessBanner(message: String(localized: "Protected folders were skipped. Grant Full Disk Access to include them."))
                            }
                        }
                        ForEach(controller.groups) { g in
                            let items = visible(g)
                            if !items.isEmpty { GroupCard(group: g, items: items, controller: controller) }
                        }
                    }
                    .pagePadding()
                }
                footer
            }
        }
    }

    /// Nothing found. Without Full Disk Access that only covers the folders TidyMac could read, so it must not say all is well.
    @ViewBuilder private var emptyState: some View {
        Group {
            if !controller.scannedWithoutAccess {
                EmptyState(symbol: "checkmark.seal.fill", tint: DS.safe, title: String(localized: "Your Mac is in great shape!"),
                           actionTitle: String(localized: "Start Over"), primary: false) { controller.phase = .intro }
            } else if access.granted {
                EmptyState(symbol: "checkmark.shield.fill", tint: DS.safe, title: String(localized: "Nothing found in the folders TidyMac could read"),
                           message: String(localized: "Full Disk Access is on. Scan again to include protected folders."),
                           actionTitle: String(localized: "Scan Again")) { controller.scan() }
            } else {
                EmptyState(symbol: "lock.shield.fill", tint: DS.caution, title: String(localized: "Nothing found in the folders TidyMac could read"),
                           message: String(localized: "Protected folders were skipped. Grant Full Disk Access to include them."),
                           actionTitle: String(localized: "Open Settings")) { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 60)
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            FilterChip(title: String(localized: "All"), count: allItems.count, selected: filter == .all) { filter = .all }
            if !safe.isEmpty {
                FilterChip(title: String(localized: "Safe"), count: safe.count, selected: filter == .safe) { filter = .safe }
            }
            if !check.isEmpty {
                FilterChip(title: String(localized: "Check First"), count: check.count, selected: filter == .check) { filter = .check }
            }
            Spacer()
            Button(String(localized: "Select Recommended")) { controller.selected = Set(recommended.map(\.id)) }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(DS.accent)
                .padding(.trailing, 10)
            Menu {
                Picker("Sort", selection: $sort) {
                    Text("Largest").tag(Sort.size)
                    Text("Name").tag(Sort.name)
                }.pickerStyle(.inline)
            } label: {
                Label(sort == .size ? String(localized: "Largest") : String(localized: "Name"), systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 12.5))
            }
            .menuStyle(.borderlessButton).fixedSize().help(String(localized: "Sort"))
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if controller.selected.isEmpty {
                Text("Nothing selected").foregroundStyle(.secondary)
            } else {
                Text("\(controller.selected.count) selected").fontWeight(.medium)
                if controller.selectedSize > 0 { Text("·").foregroundStyle(.tertiary); Text(formatSize(controller.selectedSize)).monospacedDigit() }
            }
            Spacer()
            Button(controller.selectedItems.onlyOpens ? String(localized: "Open") : module.actionTitle) { controller.run() }
                .buttonStyle(PrimaryButtonStyle()).disabled(controller.selected.isEmpty)
        }
        .font(.system(size: 13))
        .padding(.horizontal, DS.Space.page).padding(.vertical, DS.Space.rowH)
        .background(DS.sidebar.opacity(0.9))
        .overlay(alignment: .top) { Rectangle().fill(DS.border).frame(height: 1) }
    }
}

/// A group of results: header with its select-all box and total, then one row per item.
struct GroupCard: View {
    let group: ResultGroup
    let items: [ResultItem]
    @ObservedObject var controller: ModuleController

    private var state: Bool? { ResultItem.boxState(items, selected: controller.selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if !items.allSatisfy(\.isInformation) {
                    CheckBox(state: state, label: group.title) { controller.selected = ResultItem.clickingBox(items, selected: controller.selected) }
                }
                IconChip(symbol: group.symbol, tint: controller.module.tint, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.title).font(.system(size: 14, weight: .semibold))
                    if !group.description.isEmpty {
                        Text(group.description).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Text(group.totalSize > 0 ? formatSize(items.reduce(0) { $0 + ($1.size ?? 0) }) : "\(items.count)")
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            .padding(DS.Space.rowH)
            Divider()
            ForEach(items) { item in
                ItemRow(item: item, controller: controller)
                if item.id != items.last?.id { Divider().padding(.leading, 48) }
            }
        }
        .card()
    }
}

struct ItemRow: View {
    let item: ResultItem
    @ObservedObject var controller: ModuleController
    @State private var hover = false

    var body: some View {
        let on = controller.selected.contains(item.id)
        HStack(alignment: .center, spacing: 12) {
            if !item.isInformation { CheckBox(state: on, label: item.title) { controller.toggle(item) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if let s = item.subtitle {
                    Text(s).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if let b = item.badge {
                Text(b).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(DS.selection)).fixedSize()
            }
            VStack(alignment: .trailing, spacing: 4) {
                if let size = item.size, size > 0 { Text(formatSize(size)).font(.system(size: 13, weight: .medium)).monospacedDigit() }
                if !item.isInformation { StatusBadge(level: item.level) }
            }
        }
        .padding(.horizontal, DS.Space.rowH).padding(.vertical, DS.Space.rowV)
        .background(hover ? DS.selection.opacity(0.5) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { controller.toggle(item) }
        .onHover { hover = $0 }
        .contextMenu {
            if let u = item.url { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Button("Add to Ignore List") { controller.ignore(item) }
        }
    }
}

struct DoneView: View {
    @ObservedObject var controller: ModuleController
    @ObservedObject private var access = FullDiskAccessWatcher.shared
    var body: some View {
        let r = controller.report ?? ActionReport()
        let ok = r.failed.isEmpty && r.busy.isEmpty
        // Centred like the intro and the empty results; scrolls only when a long list of failures needs the room.
        GeometryReader { geo in
        ScrollView {
            VStack(spacing: DS.Space.item) {
                IconChip(symbol: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", tint: ok ? DS.safe : DS.caution, size: 56)
                    .appear(scale: 0.8)
                Text(ok ? (r.isUndone ? String(localized: "Everything was put back") : String(localized: "Well done!"))
                     : r.failed.isEmpty ? String(localized: "Some items were left for later") : String(localized: "Some items were not processed"))
                    .font(.system(size: 20, weight: .semibold))
                VStack(spacing: 4) {
                    if !r.isUndone { Text(String(localized: "\(r.succeeded.count) items done")) }
                    if !r.summary.isEmpty { Text(r.summary) }
                    if let reclaimed = r.reclaimed { Text("\(formatSize(reclaimed)) of disk space freed") }
                    if r.trashed > 0 { Text("What is in the Trash takes up space until you empty it.").font(.system(size: 12)) }
                }
                .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !r.moved.isEmpty {
                    Button("Put Back") { controller.putBack() }
                        .help("Moves what went to the Trash back to where it was. What was deleted cannot come back.")
                }
                if let result = controller.putBackResult { PutBackSummary(result: result) }
                if !r.needsAccess.isEmpty && !access.granted {
                    FullDiskAccessBanner(message: String(localized: "macOS blocked \(r.needsAccess.count) of these items. Stay on this screen and grant Full Disk Access: they will be removed as soon as you do."))
                        .frame(maxWidth: 640)
                }
                if !ok {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array((r.failed + r.busy).enumerated()), id: \.offset) { _, f in
                            Text("\(f.0.title): \(f.1)").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(DS.Space.rowH).frame(maxWidth: 560, alignment: .leading).card()
                }
            }
            .frame(maxWidth: .infinity, minHeight: geo.size.height).padding(.bottom, 60).padding(.horizontal, DS.Space.page)
        }
        }
    }
}

/// What Put Back did, and what it could not.
struct PutBackSummary: View {
    let result: PutBackReport
    var body: some View {
        VStack(spacing: 4) {
            if !result.restored.isEmpty { Text("\(result.restored.count) items put back") }
            ForEach(result.notLoaded) { Text("\($0.title): back, and loaded again at your next login") }
            ForEach(Array(result.failed.prefix(8).enumerated()), id: \.offset) { _, f in Text("\(f.0.title): \(f.1)") }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
}
