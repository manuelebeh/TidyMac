import SwiftUI
import TidyCore

/// The Uninstaller's list filters.
enum UninstallerFilter: Hashable {
    case all, unused, store(InstalledApp.Store), vendor(Vendor), audioPlugins

    var title: String {
        switch self {
        case .all: String(localized: "All Applications")
        case .unused: String(localized: "Unused")
        case .store(let s): s.title
        case .vendor(let v): v.title
        case .audioPlugins: String(localized: "Audio Plugins")
        }
    }

    func includes(_ a: InstalledApp) -> Bool {
        switch self {
        case .audioPlugins: return a.kind == .audioPlugin
        case _ where a.kind == .audioPlugin: return false
        case .all: return true
        case .unused: return a.isUnused()
        case .store(let s): return a.store == s
        case .vendor(let v): return a.vendor == v
        }
    }
}

enum AppsLayout: String, Hashable { case grid, list }

enum UninstallerSort: String, CaseIterable {
    case name = "Name", size = "Size", lastOpened = "Last Opened"

    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .size: String(localized: "Size")
        case .lastOpened: String(localized: "Last Opened")
        }
    }
}

/// The list of installed apps and what each one leaves behind. Shown as the Applications page, or as a sheet
/// (Finder's "Uninstall with TidyMac", Settings, the "unused apps" recommendation).
struct UninstallerSheet: View {
    let module: Module
    /// Part of the Applications page: the page header names it, and there is no sheet to close.
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var apps: [InstalledApp] = []
    @State private var selected: InstalledApp?
    @State private var leftovers: [Leftover] = []
    /// Leftovers left on the Mac: unticked by the user, or not preselected. The rest is removed with the app.
    @State private var kept: Set<URL> = []
    @State private var loadingLeftovers = false
    @State private var leftoverSearch: Task<Void, Never>?
    /// The Homebrew cask that installed the selected app.
    @State private var cask: HomebrewCask?
    @State private var search = ""
    @State private var filter: UninstallerFilter = .all
    @State private var sort: UninstallerSort = .name
    @State private var message: String?
    @AppStorage("appsLayout") private var layout: AppsLayout = .grid
    @Namespace private var layoutNS
    /// What the last uninstall moved to the Trash, and what putting it back said.
    @State private var moved: [TrashMove] = []
    @State private var putBackResult: PutBackReport?
    /// The app waiting to be uninstalled and the running apps to quit first.
    @State private var pending: (app: InstalledApp, cask: HomebrewCask?, running: [NSRunningApplication])?

    /// The app whose removal is being confirmed.
    @State private var confirming: (app: InstalledApp, cask: HomebrewCask?)?
    /// macOS refused to move the app itself.
    @State private var blocked = false

    /// The app to open on, from Finder's "Uninstall with TidyMac" or a `tidymac://uninstall` link.
    private let target: URL?

    /// History's "Uninstall unused apps" opens the list already filtered.
    init(module: Module, filter: UninstallerFilter = .all, select target: URL? = nil, embedded: Bool = false) {
        self.module = module
        self.embedded = embedded
        self.target = target
        _filter = State(initialValue: filter)
    }

    private var shown: [InstalledApp] {
        let list = apps.filter { filter.includes($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        switch sort {
        case .name: return list
        case .size: return list.sorted { $0.size > $1.size }
        case .lastOpened: return list.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    private var filters: [[UninstallerFilter]] {
        [[.all, .unused],
         InstalledApp.Store.allCases.map { .store($0) },
         Vendor.allCases.map { .vendor($0) },
         [.audioPlugins]]
    }

    private var margin: CGFloat { embedded ? DS.Space.page : 16 }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                // In its own window the title and Done get a line of their own: the toolbar needs the full width.
                if !embedded {
                    HStack {
                        Text("Uninstaller").font(.title2.weight(.semibold))
                        Spacer()
                        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButtonStyle())
                    }
                    .padding(.horizontal, margin).padding(.top, 16).padding(.bottom, 12)
                }
                toolbar.padding(.horizontal, margin).padding(.bottom, 14)
                // On its own line: beside the filters there is no room for it.
                if let message {
                    Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, margin).padding(.bottom, 10)
                }
                if blocked {
                    HStack {
                        Button("Open App Management Settings") { NSWorkspace.shared.open(Permissions.appManagementSettings) }
                            .buttonStyle(SecondaryButtonStyle())
                        Spacer()
                    }
                    .padding(.horizontal, margin).padding(.bottom, 10)
                }
                if !moved.isEmpty || putBackResult != nil {
                    HStack(spacing: 12) {
                        if !moved.isEmpty { Button("Put Back") { putBack() }.buttonStyle(SecondaryButtonStyle()) }
                        if let putBackResult { PutBackSummary(result: putBackResult) }
                        Spacer()
                    }
                    .padding(.horizontal, margin).padding(.bottom, 10)
                }
                appsArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if selected != nil {
                detail
                    .frame(width: embedded ? 380 : 330)
                    .frame(maxHeight: .infinity)
                    .padding(.trailing, margin).padding(.bottom, embedded ? DS.Space.pageBottom : 16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(Motion.animation(.spring(response: 0.45, dampingFraction: 0.85)), value: selected?.id)
        .animation(Motion.animation(.easeInOut(duration: 0.2)), value: layout)
        .frame(width: embedded ? nil : 960, height: embedded ? nil : 600)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
        .sheet(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let p = pending {
                QuitAppsSheet(apps: p.running, onContinue: { pending = nil; remove(p.app, cask: p.cask) }, onCancel: { pending = nil })
            }
        }
        .alert(confirming.map { String(localized: "Uninstall \($0.app.name)?") } ?? "",
               isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { c in
            Button("Uninstall", role: .destructive) { uninstall(c.app, cask: c.cask) }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            let count = 1 + leftovers.filter { !kept.contains($0.url) }.count
            // Where it is, so that a link from elsewhere cannot pass a folder off as another app.
            Text(verbatim: (c.app.url.path as NSString).abbreviatingWithTildeInPath + "\n")
                + Text(c.cask == nil
                       ? String(localized: "Items to remove: \(count) (\(formatSize(chosenSize(c.app)))).")
                       : String(localized: "Items to remove: \(count) (\(formatSize(chosenSize(c.app)))). Homebrew deletes the app for good."))
        }
        // A search with nobody left to read it is stopped, and its app is not left selected with a list that never comes.
        .onDisappear { if loadingLeftovers { select(nil) } }
        .task {
            guard let installed = await readInBackground({ Uninstaller.installedApps() }) else { return }
            apps = installed
            if let target {
                // An app outside the usual folders (Downloads, a second drive) is added to the list for this session.
                let path = target.standardizedFileURL.path
                let app = apps.first { $0.url.standardizedFileURL.path == path } ?? Uninstaller.app(at: target)
                if let app {
                    if !apps.contains(where: { $0.id == app.id }) { apps.insert(app, at: 0) }
                    select(app)
                } else {
                    message = String(localized: "\(target.lastPathComponent) is not an application TidyMac can uninstall.")
                }
            }
            await loadSizes()
        }
    }

    private func loadSizes() async {
        // Iterate over a snapshot: `apps` shrinks when an app is uninstalled while sizes are still loading.
        for app in apps {
            // Nil once the screen is left: the other apps are not measured for nobody.
            guard let s = await readInBackground({ Uninstaller.size(of: app) }) else { return }
            if let i = apps.firstIndex(where: { $0.id == app.id }) { apps[i].size = s }
        }
    }

    /// The size of an app opened by a link is not measured yet when it is selected: the list has the current one.
    private func current(_ a: InstalledApp) -> InstalledApp { apps.first { $0.id == a.id } ?? a }

    private func chosenSize(_ a: InstalledApp) -> Int64 {
        current(a).size + leftovers.filter { !kept.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    // MARK: Toolbar

    /// A rounded pill that holds a menu's current choice.
    private func pill(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).frame(height: 32)
        .background(Capsule().fill(DS.card))
        .overlay(Capsule().strokeBorder(DS.border, lineWidth: 1))
        .contentShape(Capsule())
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextField("Search apps", text: $search).textFieldStyle(.plain).font(.system(size: 13))
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).frame(height: 32).frame(minWidth: 120, maxWidth: 250)
            .background(Capsule().fill(DS.card))
            .overlay(Capsule().strokeBorder(DS.border, lineWidth: 1))

            Menu {
                ForEach(Array(filters.enumerated()), id: \.offset) { _, section in
                    Section {
                        ForEach(section, id: \.self) { f in
                            Button { filter = f } label: {
                                if f == filter { Label("\(f.title) (\(apps.filter(f.includes).count))", systemImage: "checkmark") }
                                else { Text("\(f.title) (\(apps.filter(f.includes).count))") }
                            }
                        }
                    }
                }
            } label: { pill("\(filter.title) · \(apps.filter(filter.includes).count)", symbol: "line.3.horizontal.decrease") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()

            Menu {
                ForEach(UninstallerSort.allCases, id: \.self) { o in
                    Button { sort = o } label: { if o == sort { Label(o.title, systemImage: "checkmark") } else { Text(o.title) } }
                }
            } label: { pill(sort.title, symbol: "arrow.up.arrow.down") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()

            Spacer(minLength: 8)
            layoutSwitch
        }
    }

    /// Grid or list, with a highlight that slides between the two.
    private var layoutSwitch: some View {
        HStack(spacing: 2) {
            ForEach([AppsLayout.grid, .list], id: \.self) { l in
                Button { layout = l } label: {
                    Image(systemName: l == .grid ? "square.grid.2x2.fill" : "list.bullet")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(layout == l ? .primary : .secondary)
                        .frame(width: 32, height: 26)
                        .background {
                            if layout == l {
                                Capsule().fill(DS.card).overlay(Capsule().strokeBorder(DS.border, lineWidth: 0.8))
                                    .matchedGeometryEffect(id: "layout", in: layoutNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(l == .grid ? String(localized: "Grid") : String(localized: "List"))
            }
        }
        .padding(3).background(Capsule().fill(DS.track))
    }

    // MARK: Apps

    @ViewBuilder private var appsArea: some View {
        if apps.isEmpty {
            VStack(spacing: 12) { ProgressView().controlSize(.regular); Text("Looking at your apps...").foregroundStyle(.secondary) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.isEmpty {
            Text(emptyText).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                Group {
                    if layout == .grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 14)], spacing: 14) {
                            ForEach(shown) { a in
                                AppCard(app: a, selected: selected?.id == a.id) { toggleSelection(a) }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(shown) { a in
                                AppListRow(app: a, caption: caption(a), selected: selected?.id == a.id) { toggleSelection(a) }
                            }
                        }
                    }
                }
                .padding(.horizontal, margin).padding(.bottom, embedded ? DS.Space.pageBottom : 16).padding(.top, 4)
            }
        }
    }

    private func toggleSelection(_ a: InstalledApp) { select(selected?.id == a.id ? nil : a) }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let a = selected.map(current) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 14) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.url.path)).resizable().interpolation(.high).frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(a.name).font(.system(size: 18, weight: .semibold)).lineLimit(2)
                        Text([a.bundleID ?? String(localized: "no bundle id"), a.store == .other ? nil : a.store.title,
                              cask.map { "Homebrew: \($0.token)" }].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    Button { select(nil) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 24).background(Circle().fill(DS.track))
                    }
                    .buttonStyle(.plain).help(String(localized: "Close"))
                }
                .padding(.bottom, 16)

                HStack {
                    Text("Files to remove").font(.system(size: 13, weight: .semibold))
                    if loadingLeftovers { ProgressView().controlSize(.small) }
                    Spacer()
                    Text(formatSize(chosenSize(a))).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        fileSection(a.kind == .audioPlugin ? String(localized: "Plugins") : String(localized: "Applications")) {
                            fileRow(a.removalURL, size: a.size, toggle: nil)
                        }
                        ForEach(Leftover.Kind.allCases, id: \.self) { kind in
                            let files = leftovers.filter { $0.kind == kind }
                            if !files.isEmpty {
                                fileSection(kind.title) {
                                    ForEach(files) { l in
                                        fileRow(l.url, size: l.size, note: l.note, toggle: Binding(get: { !kept.contains(l.url) },
                                                                                     set: { if $0 { kept.remove(l.url) } else { kept.insert(l.url) } }))
                                        if l.id != files.last?.id { Divider().padding(.leading, 38) }
                                    }
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if let cask {
                        HStack {
                            Button("Uninstall with Homebrew") { confirming = (a, cask) }.buttonStyle(PrimaryButtonStyle()).fixedSize()
                            Button("Move to Trash") { confirming = (a, nil) }.buttonStyle(SecondaryButtonStyle())
                        }
                        .disabled(loadingLeftovers)
                        Text("Homebrew deletes the app for good: it cannot be put back. Its other files still go to the Trash.")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button("Uninstall") { confirming = (a, nil) }.buttonStyle(PrimaryButtonStyle()).disabled(loadingLeftovers)
                    }
                }
                .padding(.top, 14)
            }
            .padding(DS.Space.card)
            .card(radius: 20)
        }
    }

    private func fileSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.selection.opacity(0.5)))
        }
    }

    private func fileRow(_ url: URL, size: Int64, note: String? = nil, toggle: Binding<Bool>?) -> some View {
        HStack(spacing: 10) {
            if let toggle { CheckBox(state: toggle.wrappedValue, label: url.lastPathComponent) { toggle.wrappedValue.toggle() } }
            else { CheckBox(state: true, label: url.lastPathComponent) {}.disabled(true).opacity(0.5) }
            VStack(alignment: .leading, spacing: 1) {
                Text(Paths.abbreviate(url)).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 6)
            if size > 0 { Text(formatSize(size)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .contextMenu { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    }

    private var emptyText: String {
        switch filter {
        case .unused: String(localized: "There are no applications you haven’t used in over six months.")
        case .audioPlugins: String(localized: "Third party audio plugins will appear here.")
        default: String(localized: "No applications match.")
        }
    }

    private func caption(_ a: InstalledApp) -> String? {
        guard let d = a.lastUsed else { return a.kind == .audioPlugin ? String(localized: "Audio plugin") : nil }
        return String(localized: "Opened \(RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date()))")
    }

    /// Leftover search reads many folders and sizes them, so it runs off the main thread.
    private func select(_ a: InstalledApp?) {
        leftoverSearch?.cancel()
        selected = a; leftovers = []; kept = []; cask = nil; blocked = false
        loadingLeftovers = a != nil
        guard let a else { return }
        let installed = apps
        leftoverSearch = Task {
            let answer = await readInBackground {
                (Uninstaller.leftovers(for: a, installed: installed), HomebrewCask.owner(of: a.url))
            }
            guard let (found, owner) = answer, selected?.id == a.id else { return }
            cask = owner
            leftovers = found; kept = Set(found.filter { !$0.selected }.map(\.url)); loadingLeftovers = false
        }
    }

    private func putBack() {
        let moves = moved
        Task {
            let result = await Task.detached { PutBack.run(moves) }.value
            moved = []; message = nil; putBackResult = result
            if let installed = await readInBackground({ Uninstaller.installedApps() }) { apps = installed }
            await loadSizes()
        }
    }

    /// Asks to quit the app (and anything holding its files) first.
    func uninstall(_ a: InstalledApp, cask: HomebrewCask? = nil) {
        let apps = RunningApps.related(to: [a.url, a.removalURL] + leftovers.map(\.url))
        if apps.isEmpty { remove(a, cask: cask) } else { pending = (a, cask, apps) }
    }

    func remove(_ a: InstalledApp, cask: HomebrewCask?) {
        let a = current(a)
        let owner = self.cask
        let isSelf = a.url.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        let chosen = leftovers.filter { !kept.contains($0.url) }
        Task {
            let result = await Task.detached { await Uninstaller.uninstall(a, leftovers: chosen, cask: cask) }.value
            let r = result.report
            moved = r.moved; putBackResult = nil
            blocked = !result.parentRemoved && r.needsAccess.contains { $0.url == a.removalURL }
            // The app is still there: the selection stays, to try again.
            guard result.parentRemoved else {
                let reason = r.failed.first { $0.0.url == a.removalURL }?.1 ?? ""
                message = blocked
                    ? String(localized: "macOS did not let TidyMac move \(a.name), so nothing was touched. Allow TidyMac under App Management, or drag the app to the Trash in Finder.")
                    : String(localized: "\(a.name) is still installed, so its files were not touched. \(reason)")
                return
            }
            let done = r.summary.isEmpty ? String(localized: "\(a.name) removed") : String(localized: "\(a.name) removed: \(r.summary)")
            message = r.failed.isEmpty ? done : String(localized: "\(r.failed.count) items could not be removed")
            if cask == nil, let owner {
                message = [message, String(localized: "Homebrew still lists it. To clear that: brew uninstall --cask --force \(owner.token)")]
                    .compactMap { $0 }.joined(separator: "\n")
            }
            // A game's folder may have held more than one app.
            apps.removeAll { $0.id == a.id || $0.url.path.hasPrefix(a.removalURL.path + "/") }; select(nil)
            // TidyMac removed itself: nothing is left to keep running.
            if isSelf {
                // Otherwise its entry stays in System Settings › Login Items.
                try? HealthMonitor.setOpensAtLogin(false)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                NSApp.terminate(nil)
            }
        }
    }
}

/// One installed app as a card: big icon, name, size. A round box in the corner shows when it is the one being looked at.
struct AppCard: View {
    let app: InstalledApp
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().interpolation(.high)
                    .frame(width: 58, height: 58)
                Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                Text(app.size > 0 ? formatSize(app.size) : "…").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.vertical, 18).padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .card(radius: 18, hovering: hover || selected)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.accent, lineWidth: selected ? 2 : 0))
            .overlay(alignment: .topLeading) {
                ZStack {
                    Circle().strokeBorder(Color.secondary.opacity(0.45), lineWidth: 1.2).opacity(selected ? 0 : 1)
                    Circle().fill(DS.accent).opacity(selected ? 1 : 0)
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(.white).opacity(selected ? 1 : 0)
                }
                .frame(width: 18, height: 18).padding(10)
                .opacity(hover || selected ? 1 : 0)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .transaction { $0.animation = nil }
        .help(app.name)
    }
}

/// The same app as a row, for the list layout.
struct AppListRow: View {
    let app: InstalledApp
    let caption: String?
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().interpolation(.high).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    if let caption { Text(caption).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                Text(app.size > 0 ? formatSize(app.size) : "…").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? DS.accent.opacity(0.14) : hover ? DS.card : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? DS.accent : hover ? DS.border : Color.clear, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .transaction { $0.animation = nil }
    }
}
