import SwiftUI
import TidyCore

/// The Uninstaller's list filters.
enum UninstallerFilter: Hashable {
    case all, unused, store(InstalledApp.Store), homebrew, vendor(Vendor), audioPlugins

    var title: String {
        switch self {
        case .all: String(localized: "All Sources")
        case .unused: String(localized: "Unused")
        case .store(.other): String(localized: "Developer")
        case .store(let s): s.title
        case .homebrew: "Homebrew"
        case .vendor(let v): v.title
        case .audioPlugins: String(localized: "Audio Plugins")
        }
    }

    func includes(_ a: InstalledApp) -> Bool {
        switch self {
        case .audioPlugins: return a.kind == .audioPlugin
        case _ where a.kind == .audioPlugin: return false
        case .all, .homebrew: return true
        case .unused: return a.isUnused()
        case .store(let s): return a.store == s
        case .vendor(let v): return a.vendor == v
        }
    }
}

enum AppsLayout: String, Hashable { case grid, list }

enum UninstallerSort: String, CaseIterable {
    case size = "Size", name = "Name", lastOpened = "Last Opened"

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .size: String(localized: "Size")
        case .lastOpened: String(localized: "Last Opened")
        }
    }

    /// Pure, so that the order can be tested.
    func sorted(_ apps: [InstalledApp], size: (InstalledApp) -> Int64) -> [InstalledApp] {
        switch self {
        case .name: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: apps.enumerated().sorted { (size($0.element), $1.offset) > (size($1.element), $0.offset) }.map(\.element)
        // The most recent first; an app never seen opened comes last.
        case .lastOpened: apps.enumerated().sorted { ($0.element.lastUsed ?? .distantPast, $1.offset) > ($1.element.lastUsed ?? .distantPast, $0.offset) }.map(\.element)
        }
    }
}

/// The installed apps and what each one leaves behind: a list, and beside it everything the chosen app keeps on the Mac.
struct UninstallerSheet: View {
    let module: Module
    /// The page of the window; alone, it only draws the same list in a frame of its own.
    var embedded = false
    var app: AppState?
    @State private var apps: [InstalledApp] = []
    @State private var loaded = false
    /// The apps whose size is known.
    @State private var measured: Set<URL> = []
    @State private var selected: InstalledApp?
    @State private var leftovers: [Leftover] = []
    /// Leftovers left on the Mac: unticked by the person, or not preselected. The rest is removed with the app.
    @State private var kept: Set<URL> = []
    @State private var loadingLeftovers = false
    @State private var leftoverSearch: Task<Void, Never>?
    /// The Homebrew cask that installed the selected app.
    @State private var cask: HomebrewCask?
    /// Whether Homebrew uninstalls it, or it goes to the Trash.
    @State private var usesHomebrew = true
    /// The apps Homebrew installed, for the filter; read once.
    @State private var casks: Set<URL>?
    @State private var search = ""
    @State private var unusedOnly = false
    @State private var source: UninstallerFilter = .all
    @State private var sort: UninstallerSort = .size
    @AppStorage("appsLayout") private var layout: AppsLayout = .list
    /// The question over the panel.
    @State private var confirming = false
    /// The app waiting to be uninstalled and the running apps to quit first.
    @State private var pending: (app: InstalledApp, cask: HomebrewCask?, running: [NSRunningApplication])?
    /// macOS refused to move the app itself.
    @State private var blocked = false
    /// Why the app is still there.
    @State private var problem: String?
    @Environment(\.still) private var still

    /// The app to open on, from Finder's "Uninstall with TidyMac" or a `tidymac://uninstall` link.
    private let target: URL?
    private var actions: SystemActions { app?.actions ?? SystemActions(demo: false) }
    private var demo: Bool { app?.demo ?? false }

    init(module: Module, filter: UninstallerFilter = .all, select target: URL? = nil, embedded: Bool = false, app: AppState? = nil) {
        self.module = module
        self.embedded = embedded
        self.app = app
        self.target = target
        _unusedOnly = State(initialValue: filter == .unused)
        _source = State(initialValue: filter == .unused ? .all : filter)
        guard let app, app.demo else { return }
        // The demo is there from the first frame, so that a still picture has it.
        let stage = app.stage, all = Demo.installedApps()
        _search = State(initialValue: stage.appsSearch)
        guard !stage.appsLoading else { return }
        _apps = State(initialValue: all); _loaded = State(initialValue: true); _measured = State(initialValue: Set(all.map(\.url)))
        if let one = all.first(where: { $0.name == stage.app }) {
            let files = Demo.leftovers(of: one)
            _selected = State(initialValue: one); _leftovers = State(initialValue: files)
            _kept = State(initialValue: Set(files.filter { !$0.selected }.map(\.url)))
            _cask = State(initialValue: Demo.cask(of: one)); _blocked = State(initialValue: stage.appBlocked)
        }
    }


    private var shown: [InstalledApp] {
        let list = apps.filter { a in
            source.includes(a) && (source != .homebrew || isFromHomebrew(a)) && (!unusedOnly || a.isUnused())
                && (search.isEmpty || Search.rank(search, name: a.name).map { $0 <= 2 } ?? false)
        }
        return sort.sorted(list, size: { totalSize($0) })
    }

    private func isFromHomebrew(_ a: InstalledApp) -> Bool { demo ? Demo.cask(of: a) != nil : casks?.contains(a.url) ?? false }

    /// With the files it keeps where they are known: the demo's apps are measured with theirs.
    private func totalSize(_ a: InstalledApp) -> Int64 { demo ? a.size + Demo.leftovers(of: a).reduce(0) { $0 + $1.size } : a.size }

    var body: some View {
        Group {
            if embedded { page } else {
                page.frame(width: 960, height: 600).background(DS.window)
            }
        }
        .overlay { layers }
        .onChange(of: chosenBytes) { app?.chosen = $0 }
        .onAppear { app?.chosen = chosenBytes }
        // A search with nobody left to read it is stopped, and its app is not left selected with a list that never comes.
        .onDisappear { if loadingLeftovers { select(nil) } }
        .task { await load() }
    }

    private var page: some View {
        VStack(spacing: 0) {
            PageHeader(title: Module.applications.name, subtitle: subtitle, working: !loaded || waitsForSizes) {
                Button { app?.openApplications(.updates) } label: { Label("Updates and Leftovers", systemImage: "arrow.up.circle") }.buttonStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    toolbar.padding(.bottom, 12)
                    list
                }
                .padding(.leading, DS.Size.margin).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.trailing, selected == nil ? DS.Size.margin : 20)
                if let a = selected.map(current) {
                    panel(a).frame(width: 280).padding(.trailing, DS.Size.margin).padding(.top, 4).padding(.bottom, 24)
                        .transition(Motion.reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(Motion.animation(Motion.gauge), value: selected?.id)
    }

    private var subtitle: String {
        guard loaded, !waitsForSizes else { return String(localized: "Reading your apps…") }
        let list = apps.filter { $0.kind == .app }, size = list.reduce(0) { $0 + totalSize($1) }
        return demo ? String(localized: "\(list.count) apps, \(formatSize(size)) with their files") : String(localized: "\(list.count) apps, \(formatSize(size))")
    }

    // MARK: Controls

    /// On one line, or on two beside the panel of an app in a narrow window.
    private var toolbar: some View {
        let narrow = selected != nil
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                searchField(narrow).frame(width: narrow ? 121 : 200)
                usePicker
                Spacer(minLength: 0)
                sourcePicker(narrow); sortPicker(narrow); layoutPicker
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) { searchField(narrow); layoutPicker }
                HStack(spacing: 8) { usePicker; Spacer(minLength: 0); sourcePicker(true); sortPicker(true) }
            }
        }
    }

    private func searchField(_ narrow: Bool) -> some View {
        SearchField(prompt: narrow ? String(localized: "Search") : String(localized: "Search for an app"), text: $search)
    }

    private var usePicker: some View {
        let all = apps.filter { $0.kind == .app }
        return SegmentedPills(label: String(localized: "Filter"), choices: [
            .init(value: false, title: String(localized: "All Apps"), count: loaded || demo ? (demo && !loaded ? Demo.apps.count : all.count) : nil),
            .init(value: true, title: String(localized: "Unused"), count: loaded ? all.filter { $0.isUnused() }.count : nil),
        ], selection: $unusedOnly).fixedSize()
    }

    private func sourcePicker(_ narrow: Bool) -> some View {
        PickButton(label: String(localized: "Source"), value: narrow && source == .all ? String(localized: "Sources") : source.title) {
            Choices(values: [.all], title: \.title, selection: $source)
            Section { Choices(values: InstalledApp.Store.allCases.map { .store($0) } + [.homebrew], title: \.title, selection: $source) }
            Section("Publisher") { Choices(values: Vendor.allCases.map { .vendor($0) }, title: \.title, selection: $source) }
            Section { Choices(values: [.audioPlugins], title: \.title, selection: $source) }
        }
        .fixedSize()
    }

    private func sortPicker(_ narrow: Bool) -> some View {
        PickButton(label: String(localized: "Sort by"), value: narrow && sort == .lastOpened ? String(localized: "Opened") : sort.title) {
            Choices(values: UninstallerSort.allCases, title: \.title, selection: $sort)
        }
        .fixedSize()
    }

    private var layoutPicker: some View {
        SegmentedPills(label: String(localized: "Layout"), choices: [
            .init(value: AppsLayout.list, symbol: "list.bullet", label: String(localized: "List")), .init(value: AppsLayout.grid, symbol: "square.grid.2x2", label: String(localized: "Grid")),
        ], selection: Binding(get: { layout }, set: { new in animate(Motion.page) { layout = new } }), width: 34).fixedSize()
    }

    // MARK: Apps

    @ViewBuilder private var list: some View {
        let shown = shown
        if !loaded || waitsForSizes { skeleton } else if shown.isEmpty { empty } else {
            let largest = shown.map(totalSize).max() ?? 1
            GeometryReader { geo in Scroller {
                Group {
                    if layout == .list {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                                if i > 0 { Hairline() }
                                AppListRow(app: a, size: measured.contains(a.url) ? totalSize(a) : nil, largest: largest, meter: selected == nil ? nil : geo.size.width < 420 ? 36 : 90, selected: selected?.id == a.id) { toggle(a) }
                            }
                        }
                        .card()
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 4)], spacing: 6) {
                            ForEach(shown) { a in AppCard(app: a, size: measured.contains(a.url) ? totalSize(a) : nil, selected: selected?.id == a.id) { toggle(a) } }
                        }
                    }
                }
                .padding(.bottom, 24)
            } }
        }
    }

    /// The largest first means nothing before the sizes are known, and rows would keep changing places. Any other order,
    /// or a search, has its rows at once.
    private var waitsForSizes: Bool { sort == .size && search.isEmpty && apps.contains { !measured.contains($0.url) } }

    /// As many rows, or tiles, as the page has room for.
    private var skeleton: some View {
        GeometryReader { geo in
            if layout == .list {
                skeletonRows(max(Int((geo.size.height - 24) / 48), 1))
            } else {
                let across: CGFloat = (geo.size.width + 4) / 132, down: CGFloat = (geo.size.height - 24) / 124
                let columns = max(Int(across), 1), lines = max(Int(down), 1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 6) {
                    ForEach(0..<columns * lines, id: \.self) { i in
                        VStack(spacing: 8) { Skeleton(width: 52, height: 52, radius: 13); Skeleton(width: CGFloat(62 + (i * 37) % 40), height: 10); Skeleton(width: 40, height: 8) }
                            .frame(maxWidth: .infinity).frame(height: 118)
                    }
                }
            }
        }
        .accessibilityElement().accessibilityLabel(Text("Reading your apps…"))
    }

    private func skeletonRows(_ count: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                let name = CGFloat(76 + (i * 41) % 67), detail = CGFloat(62 + (i * 37) % 48)
                if i > 0 { Hairline() }
                HStack(spacing: 12) {
                    Skeleton(width: 30, height: 30, radius: 8)
                    VStack(alignment: .leading, spacing: 6) { Skeleton(width: name, height: 10); Skeleton(width: detail, height: 8) }
                    Spacer()
                    Skeleton(width: 46, height: 10)
                }
                .padding(.horizontal, 16).frame(height: 47)
            }
        }
        .card()
    }

    private var empty: some View {
        let term = search.trimmingCharacters(in: .whitespaces)
        return Group {
            if !term.isEmpty {
                EmptyState(art: .rows, symbol: "magnifyingglass", title: String(localized: "No app matches “\(term)”"),
                           message: unusedOnly ? String(localized: "The search only covers unused apps.") : String(localized: "Check the spelling, or look for its leftovers if it is no longer installed."),
                           actionTitle: unusedOnly ? String(localized: "Search All Apps") : String(localized: "Clear the Search")) { if unusedOnly { unusedOnly = false } else { search = "" } }
            } else if source != .all {
                EmptyState(art: .rows, symbol: "macwindow", title: source == .audioPlugins ? String(localized: "No audio plugin") : String(localized: "No app from this source"),
                           message: unusedOnly ? String(localized: "No unused app comes from \(source.title).") : nil, actionTitle: String(localized: "See All Apps")) { source = .all; unusedOnly = false }
            } else {
                EmptyState(art: .rows, symbol: "checkmark", tint: DS.safe, title: String(localized: "No unused app"), message: String(localized: "You opened all your apps in the last six months."),
                           actionTitle: String(localized: "See All Apps")) { unusedOnly = false }
            }
        }
        .padding(.bottom, 28).frame(maxHeight: .infinity)
    }

    private func toggle(_ a: InstalledApp) { select(selected?.id == a.id ? nil : a) }

    // MARK: The chosen app

    /// The size of an app opened by a link is not measured yet when it is selected: the list has the current one.
    private func current(_ a: InstalledApp) -> InstalledApp { apps.first { $0.id == a.id } ?? a }
    private var chosenFiles: [Leftover] { leftovers.filter { !kept.contains($0.url) } }
    private var chosenBytes: Int64 { selected.map { current($0).size + chosenFiles.reduce(0) { $0 + $1.size } } ?? 0 }

    private func panel(_ a: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                AppIcon(url: a.url, size: 46)
                VStack(alignment: .leading, spacing: 0) {
                    Text(a.name).font(DS.Text.section).lineLimit(1)
                    if let version = version(a) { Text("Version \(version)").font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1) }
                    Text(AppListRow.opened(a)).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
                RoundButton(symbol: "xmark", label: String(localized: "Close")) { select(nil) }
            }
            HStack(spacing: 6) {
                StatusTag(text: a.kind == .audioPlugin ? String(localized: "Audio plugin") : cask != nil ? "Homebrew" : UninstallerFilter.store(a.store).title)
                Text(a.bundleID ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.sub).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            .padding(.top, 10)
            if blocked { blockedNote.padding(.top, 12) } else if let problem { NoteBox(text: problem, caution: true).padding(.top, 12) }
            HStack(spacing: 8) {
                Text("Everything it keeps on your Mac").font(DS.Text.smallStrong).foregroundStyle(DS.sub)
                if loadingLeftovers { Spinner(size: 10) }
            }
            .padding(.top, 14).padding(.bottom, 6)
            Scroller {
                VStack(spacing: 0) {
                    FileRow(title: a.kind == .audioPlugin ? String(localized: "Plugins") : String(localized: "Application"), line: shortPath(a.removalURL.deletingLastPathComponent()), size: measured.contains(a.url) ? a.size : nil, on: true, reveal: { actions.reveal(a.removalURL) })
                    ForEach(Leftover.Kind.allCases, id: \.self) { kind in
                        LeftoverRows(kind: kind, files: leftovers.filter { $0.kind == kind }, kept: $kept) { actions.reveal($0) }
                    }
                }
            }
            .padding(.horizontal, -8)
            Button(String(localized: "Uninstall (\(formatSize(chosenBytes)))")) { animate(Motion.popover) { confirming = true } }
                .buttonStyle(PillButton(kind: .primary, wide: true)).disabled(loadingLeftovers).padding(.top, 12)
        }
        .padding(16).frame(maxHeight: .infinity, alignment: .top)
        .card()
    }

    private func version(_ a: InstalledApp) -> String? {
        if demo { return Demo.apps.first { $0.url == a.url }?.version }
        return Bundle(url: a.url)?.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    private var blockedNote: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("macOS blocked the removal").font(DS.Text.smallStrong)
            Text("Allow TidyMac under App Management, then try again.").fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") { actions.open(Permissions.appManagementSettings) }.buttonStyle(LinkButton(color: DS.caution, small: true, underlined: true)).padding(.top, 3)
        }
        .font(DS.Text.small).foregroundStyle(DS.caution)
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.cautionWash))
    }

    // MARK: The question, and the apps to quit

    @ViewBuilder private var layers: some View {
        ZStack(alignment: .bottomTrailing) {
            if confirming || (still && app?.stage.confirmsApp == true), let a = selected.map(current) {
                Color.black.opacity(0.001).onTapGesture { stopAsking() }.accessibilityHidden(true)
                UninstallQuestion(app: a, files: chosenFiles, cask: cask, usesHomebrew: $usesHomebrew, demo: demo, isOpen: isOpen(a), isClosed: actions.openApps(holding: [a.url, a.removalURL] + chosenFiles.map(\.url)).isEmpty, cancel: stopAsking) {
                    stopAsking()
                    uninstall(a, cask: usesHomebrew ? cask : nil)
                }
                .padding(.trailing, DS.Size.margin).padding(.bottom, 92).pops(.bottomTrailing)
            }
            if let p = pending {
                SheetBackdrop { QuitAppsSheet(apps: p.running, onContinue: { pending = nil; remove(p.app, cask: p.cask) }, onCancel: { pending = nil }) }
            }
        }
        .animation(Motion.animation(Motion.popover), value: confirming)
        .animation(Motion.animation(Motion.popover), value: pending != nil)
    }

    private func stopAsking() { animate(Motion.popover) { confirming = false } }

    private func isOpen(_ a: InstalledApp) -> Bool { !demo && NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == a.url.standardizedFileURL } }

    // MARK: Reading

    private func load() async {
        // Asked for once: coming back to the page starts from the list.
        let target = target
        app?.uninstallTarget = nil
        guard !demo else {
            if !loaded, app?.stage.appsLoading != true { apps = Demo.installedApps(); measured = Set(apps.map(\.url)); loaded = true }
            if let target, let found = apps.first(where: { $0.url == target }), selected == nil { select(found) }
            return
        }
        guard let installed = await readInBackground({ Uninstaller.installedApps() }) else { return }
        let known = app?.appSizes ?? [:]
        apps = installed.map { a in var a = a; a.size = known[a.url] ?? 0; return a }
        measured = Set(installed.map(\.url).filter { known[$0] != nil }); loaded = true
        if let target {
            // An app outside the usual folders (Downloads, a second drive) is added to the list for this session.
            let path = target.standardizedFileURL.path
            if let found = apps.first(where: { $0.url.standardizedFileURL.path == path }) ?? Uninstaller.app(at: target) {
                if !apps.contains(where: { $0.id == found.id }) { apps.insert(found, at: 0) }
                select(found)
            } else {
                app?.say(String(localized: "\(target.lastPathComponent) is not an application TidyMac can uninstall."), caution: true)
            }
        }
        await loadSizes()
        let urls = apps.map(\.url)
        if let found = await readInBackground({ Set(urls.filter { HomebrewCask.owner(of: $0) != nil }) }) { casks = found }
    }

    /// Half the processors at most: measuring an app reads every file in it, and the rest of the Mac has work to do too.
    static func measuredAtOnce(processors: Int) -> Int { min(max(processors / 2, 1), 4) }

    private func loadSizes() async {
        // Iterate over a snapshot: `apps` shrinks when an app is uninstalled while sizes are still loading.
        var left = apps.makeIterator()
        await withTaskGroup(of: (URL, Int64?).self) { group in
            func measureNext() {
                guard let a = left.next() else { return }
                group.addTask { (a.url, await readInBackground { Uninstaller.size(of: a) }) }
            }
            for _ in 0..<Self.measuredAtOnce(processors: ProcessInfo.processInfo.activeProcessorCount) { measureNext() }
            for await (url, size) in group {
                // Nil once the screen is left: the other apps are not measured for nobody.
                guard let size else { continue }
                app?.appSizes[url] = size
                measured.insert(url)
                if let i = apps.firstIndex(where: { $0.url == url }), apps[i].size != size { apps[i].size = size }
                measureNext()
            }
        }
    }

    /// Leftover search reads many folders and sizes them, so it runs off the main thread.
    private func select(_ a: InstalledApp?) {
        leftoverSearch?.cancel()
        selected = a; leftovers = []; kept = []; cask = nil; blocked = false; problem = nil; usesHomebrew = true; confirming = false
        loadingLeftovers = a != nil
        guard let a else { return }
        let installed = apps, demo = demo
        leftoverSearch = Task {
            let answer = await readInBackground {
                demo ? (Demo.leftovers(of: a), Demo.cask(of: a)) : (Uninstaller.leftovers(for: a, installed: installed), HomebrewCask.owner(of: a.url))
            }
            guard let (found, owner) = answer, selected?.id == a.id else { return }
            cask = owner
            leftovers = found; kept = Set(found.filter { !$0.selected }.map(\.url)); loadingLeftovers = false
        }
    }

    // MARK: Uninstalling

    /// Asks to quit the app (and anything holding its files) first.
    func uninstall(_ a: InstalledApp, cask: HomebrewCask? = nil) {
        let open = actions.openApps(holding: [a.url, a.removalURL] + leftovers.map(\.url))
        if open.isEmpty { remove(a, cask: cask) } else { pending = (a, cask, open) }
    }

    func remove(_ a: InstalledApp, cask: HomebrewCask?) {
        let a = current(a), owner = self.cask, chosen = chosenFiles
        let isSelf = !demo && a.url.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        Task {
            let result = await actions.uninstall(a, leftovers: chosen, cask: cask)
            let report = result.report
            blocked = !result.parentRemoved && report.needsAccess.contains { $0.url == a.removalURL }
            // The app is still there: the selection stays, to try again.
            guard result.parentRemoved else {
                let reason = report.failed.first { $0.0.url == a.removalURL }?.1 ?? ""
                problem = blocked ? nil : String(localized: "\(a.name) is still installed, so its files were not touched. \(reason)")
                return
            }
            let before = apps
            // A game's folder may have held more than one app.
            animate(Motion.fold) { apps.removeAll { $0.id == a.id || $0.url.path.hasPrefix(a.removalURL.path + "/") } }
            select(nil)
            app?.disk.refresh()
            announce(a, report, before: before, homebrewKeeps: cask == nil ? owner : nil)
            // TidyMac removed itself: nothing is left to keep running.
            if isSelf {
                // Otherwise its entry stays in System Settings › Login Items.
                try? HealthMonitor.setOpensAtLogin(false)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                NSApp.terminate(nil)
            }
        }
    }

    private func announce(_ a: InstalledApp, _ report: ActionReport, before: [InstalledApp], homebrewKeeps owner: HomebrewCask?) {
        let moves = report.moved
        let undo: @MainActor () -> Void = {
            Task {
                app?.say(await actions.putBack(moves))
                if demo { apps = before } else if let installed = await readInBackground({ Uninstaller.installedApps() }) { apps = installed; measured = []; await loadSizes() }
            }
        }
        var text = report.failed.isEmpty ? (report.deleted > 0 ? String(localized: "\(a.name) uninstalled") : String(localized: "\(a.name) is in the Trash")) : String(localized: "\(a.name) removed, but \(report.failed.count) items stayed")
        if let owner { text += "\n" + String(localized: "Homebrew still lists it. To clear that: brew uninstall --cask --force \(owner.token)") }
        app?.canUndo(moves.isEmpty ? nil : undo)
        app?.say(text, caution: !report.failed.isEmpty, undo: moves.isEmpty ? nil : undo)
    }
}

/// What uninstalling asks: what goes, where to, and for a Homebrew app who does it.
struct UninstallQuestion: View {
    let app: InstalledApp
    let files: [Leftover]
    let cask: HomebrewCask?
    @Binding var usesHomebrew: Bool
    let demo: Bool
    let isOpen: Bool
    /// Nothing else that is open holds its files either.
    let isClosed: Bool
    let cancel: () -> Void
    let go: () -> Void

    private struct Row: Identifiable { let id: String; let title: String; let size: Int64 }

    /// What needs the administrator password is deleted, not moved. The demo's apps are not on the disk to be asked.
    private var forGood: [String] {
        guard !demo else { return [] }
        let bundle = !(cask != nil && usesHomebrew) && Uninstaller.removalAction(for: app).canBePutBack == false
        return (bundle ? [app.name] : []) + files.filter { $0.action.canBePutBack == false }.map(\.url.lastPathComponent)
    }

    private var rows: [Row] {
        [Row(id: "app", title: String(localized: "Application"), size: app.size)] + Leftover.Kind.allCases.compactMap { kind in
            let these = files.filter { $0.kind == kind }
            return these.isEmpty ? nil : Row(id: kind.rawValue, title: kind.title, size: these.reduce(0) { $0 + $1.size })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Uninstall \(app.name)?").font(DS.Text.section).accessibilityAddTraits(.isHeader)
            Text(cask == nil ? (forGood.isEmpty ? String(localized: "The app and the ticked files go to the Trash. You can put everything back.") : String(localized: "What goes to the Trash can be put back from the History. The rest cannot.")) : String(localized: "This app was installed by Homebrew."))
                .foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 12)
            if cask != nil {
                VStack(spacing: 0) {
                    choice(true, String(localized: "Uninstall with Homebrew"), String(localized: "Recommended. Homebrew will know the app is gone."))
                    choice(false, String(localized: "Move to Trash"), String(localized: "Homebrew will think it is installed, and may bring it back with its next update."))
                }
                .padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.fill)).padding(.bottom, 10)
            }
            ForEach(rows) { row in
                HStack(spacing: 9) {
                    if row.id == "app" { AppIcon(url: app.url, size: 16) } else { Image(systemName: "folder").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.sub).frame(width: 16) }
                    Text(row.title)
                    Spacer(minLength: 8)
                    Text(formatSize(row.size)).font(DS.Text.figure).foregroundStyle(DS.sub)
                }
                .frame(height: 30)
            }
            // Where it is, so that a link from elsewhere cannot pass a folder off as another app.
            Text(shortPath(app.url)).font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.sub).lineLimit(1).truncationMode(.middle).padding(.top, 4)
            if cask != nil, usesHomebrew {
                NoteBox(text: forGood.isEmpty ? String(localized: "Homebrew deletes the app for good. Its files go to the Trash.") : String(localized: "Homebrew deletes the app for good."), caution: true).padding(.top, 8)
            }
            if !forGood.isEmpty {
                NoteBox(text: String(localized: "Deleted for good: \(forGood.prefix(4).joined(separator: ", ") + (forGood.count > 4 ? "…" : ""))."), caution: true).padding(.top, 8)
            }
            if isOpen {
                NoteBox(text: String(localized: "\(app.name) is open. TidyMac will ask it to quit first: save your work.")).padding(.top, 8)
            } else if cask == nil, isClosed {
                NoteBox(text: String(localized: "\(app.name) is closed, nothing to quit.")).padding(.top, 8)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button("Uninstall", action: go).buttonStyle(PillButton(kind: forGood.isEmpty ? .primary : .danger)).keyboardShortcut(forGood.isEmpty ? .defaultAction : nil)
            }
            .padding(.top, 16)
        }
        .padding(18).frame(width: 404).floating()
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }

    private func choice(_ value: Bool, _ title: String, _ line: String) -> some View {
        Button { usesHomebrew = value } label: {
            HStack(alignment: .top, spacing: 11) {
                Circle().strokeBorder(usesHomebrew == value ? DS.accent : DS.ter, lineWidth: usesHomebrew == value ? 5 : 1.4).frame(width: 16, height: 16).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.Text.strong)
                    Text(line).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .buttonStyle(RowButton())
        .accessibilityElement(children: .combine).accessibilityAddTraits(usesHomebrew == value ? .isSelected : [])
    }
}

/// The files of one kind: one line when there is one, or a line that opens on them.
private struct LeftoverRows: View {
    let kind: Leftover.Kind
    let files: [Leftover]
    @Binding var kept: Set<URL>
    let reveal: (URL) -> Void
    @State private var open = false

    var body: some View {
        if files.count == 1, let file = files.first {
            FileRow(title: kind.title, line: file.note ?? shortPath(file.url.deletingLastPathComponent()), warns: file.note != nil, size: file.size, on: !kept.contains(file.url), toggle: { flip(file.url) }, reveal: { reveal(file.url) })
        } else if !files.isEmpty {
            let on = files.filter { !kept.contains($0.url) }.count
            HStack(spacing: 0) {
                FileRow(title: kind.title, line: String(localized: "\(files.count) items"), warns: false, size: files.reduce(0) { $0 + $1.size }, on: on == 0 ? false : on == files.count ? true : nil,
                        toggle: { if on == files.count { kept.formUnion(files.map(\.url)) } else { kept.subtract(files.map(\.url)) } }, reveal: nil)
                Button { animate(Motion.fold) { open.toggle() } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.ter).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 18, height: 30)
                }
                .buttonStyle(RowButton(radius: 4)).accessibilityLabel(open ? Text("Fold") : Text("Show the files"))
            }
            if open {
                ForEach(files) { file in
                    FileRow(title: file.url.lastPathComponent, line: file.note ?? shortPath(file.url.deletingLastPathComponent()), warns: file.note != nil, size: file.size, on: !kept.contains(file.url), toggle: { flip(file.url) }, reveal: { reveal(file.url) })
                        .padding(.leading, 18)
                }
            }
        }
    }

    private func flip(_ url: URL) { if kept.contains(url) { kept.remove(url) } else { kept.insert(url) } }
}

private struct FileRow: View {
    let title: String, line: String
    var warns = false
    /// Nil while it is being measured.
    let size: Int64?
    let on: Bool?
    /// Nil for the app itself, which always goes.
    var toggle: (() -> Void)?
    var reveal: (() -> Void)?

    var body: some View {
        Button { animate(Motion.toggle) { toggle?() } } label: {
            HStack(spacing: 10) {
                CheckMark(state: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.Text.medium).lineLimit(1).truncationMode(.middle)
                    Text(line).font(DS.Text.small).foregroundStyle(warns ? DS.caution : DS.sub).lineLimit(warns ? 3 : 1).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let size { Text(formatSize(size)).font(DS.Text.figureMedium) } else { Skeleton(width: 46, height: 10) }
            }
            .padding(.horizontal, 8).padding(.vertical, 7).hoverRow(8)
        }
        .buttonStyle(RowButton())
        .contextMenu { if let reveal { Button("Show in Finder", action: reveal) } }
        .accessibilityElement(children: .combine).accessibilityValue(on == true ? Text("Selected") : on == false ? Text("Not selected") : Text("Partly selected"))
    }
}

/// An app as a row: its icon, when it was last opened, and how much it weighs next to the heaviest.
struct AppListRow: View {
    let app: InstalledApp
    /// Nil while it is being measured.
    let size: Int64?
    let largest: Int64
    /// The length of the bar, the same on every row; nil when there is room for a long one.
    let meter: CGFloat?
    let selected: Bool
    let action: () -> Void

    static func opened(_ a: InstalledApp) -> String {
        if a.kind == .audioPlugin { return String(localized: "Audio plugin") }
        guard let date = a.lastUsed else { return String(localized: "Never seen opened") }
        if Calendar.current.isDateInToday(date) { return String(localized: "Opened today") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "Opened yesterday") }
        return String(localized: "Opened \(relative(date))")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AppIcon(url: app.url, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(DS.Text.strong).lineLimit(1)
                    Text(Self.opened(app)).font(DS.Text.small).foregroundStyle(app.isUnused() ? DS.caution : DS.sub).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                if let size {
                    Meter(fraction: Double(size) / Double(max(largest, 1)), height: 5).frame(minWidth: meter ?? 40, maxWidth: meter ?? 240)
                    Text(formatSize(size)).font(DS.Text.figure).frame(width: 62, alignment: .trailing)
                } else {
                    Skeleton(width: 46, height: 10)
                }
            }
            .padding(.horizontal, 16).frame(height: 47)
            .background(selected ? DS.accentWash : .clear)
            .hoverRow()
        }
        .buttonStyle(RowButton(radius: 0))
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The same app in the grid.
struct AppCard: View {
    let app: InstalledApp
    let size: Int64?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                AppIcon(url: app.url, size: 52).padding(.bottom, 8)
                Text(app.name).font(DS.Text.strong).lineLimit(1)
                if let size { Text(formatSize(size)).font(DS.Text.smallMedium).monospacedDigit().foregroundStyle(DS.sub) } else { Skeleton(width: 40, height: 8).padding(.vertical, 4) }
            }
            .padding(.top, 14).padding(.bottom, 11).padding(.horizontal, 4).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? DS.accentWash : .clear))
            .hoverRow(12)
        }
        .buttonStyle(RowButton(radius: 12))
        .help(app.name)
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
