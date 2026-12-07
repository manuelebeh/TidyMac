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
    /// The Homebrew cask that installed the selected app.
    @State private var cask: HomebrewCask?
    @State private var search = ""
    @State private var filter: UninstallerFilter = .all
    @State private var sort: UninstallerSort = .name
    @State private var message: String?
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if !embedded { Text("Uninstaller").font(.title2.weight(.semibold)) }
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
                Picker("Show", selection: $filter) {
                    ForEach(filters, id: \.self) { section in
                        ForEach(section, id: \.self) { f in Text("\(f.title) (\(apps.filter(f.includes).count))").tag(f) }
                        Divider()
                    }
                }
                .fixedSize()
                Picker("Sort by", selection: $sort) {
                    ForEach(UninstallerSort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Spacer()
                if !embedded { Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
            }
            .padding(.horizontal, embedded ? DS.Space.page : 16).padding(.vertical, embedded ? 8 : 16)
            // On its own line: beside the filters there is no room for it.
            if let message {
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, embedded ? DS.Space.page : 16).padding(.bottom, 8)
            }
            if blocked {
                HStack {
                    Button("Open App Management Settings") { NSWorkspace.shared.open(Permissions.appManagementSettings) }
                    Spacer()
                }
                .padding(.horizontal, embedded ? DS.Space.page : 16).padding(.bottom, 8)
            }
            if !moved.isEmpty || putBackResult != nil {
                HStack(spacing: 12) {
                    if !moved.isEmpty { Button("Put Back") { putBack() } }
                    if let putBackResult { PutBackSummary(result: putBackResult) }
                    Spacer()
                }
                .padding(.horizontal, embedded ? DS.Space.page : 16).padding(.bottom, 8)
            }
            Divider()
            HSplitView {
                List(shown, selection: Binding(get: { selected?.id }, set: { id in select(apps.first { $0.id == id }) })) { a in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: a.url.path)).resizable().frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.name)
                            if let caption = caption(a) { Text(caption).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(a.size > 0 ? formatSize(a.size) : "...").foregroundStyle(.secondary)
                    }.tag(a.id)
                }
                .overlay { if shown.isEmpty && !apps.isEmpty { Text(emptyText).foregroundStyle(.secondary).padding() } }
                .frame(minWidth: 320, maxHeight: .infinity)
                detail
                    .padding()
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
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
            Text(c.cask == nil
                 ? String(localized: "Items to remove: \(count) (\(formatSize(chosenSize(c.app)))).")
                 : String(localized: "Items to remove: \(count) (\(formatSize(chosenSize(c.app)))). Homebrew deletes the app for good."))
        }
        .task {
            apps = await Task.detached { Uninstaller.installedApps() }.value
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
            let s = await Task.detached { Uninstaller.size(of: app) }.value
            if let i = apps.firstIndex(where: { $0.id == app.id }) { apps[i].size = s }
        }
    }

    /// The size of an app opened by a link is not measured yet when it is selected: the list has the current one.
    private func current(_ a: InstalledApp) -> InstalledApp { apps.first { $0.id == a.id } ?? a }

    private func chosenSize(_ a: InstalledApp) -> Int64 {
        current(a).size + leftovers.filter { !kept.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    @ViewBuilder private var detail: some View {
        if let a = selected.map(current) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.url.path)).resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading) {
                        Text(a.name).font(.title2.bold())
                        Text([a.bundleID ?? String(localized: "no bundle id"), a.store == .other ? nil : a.store.title,
                              cask.map { "Homebrew: \($0.token)" }].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("Files to remove").font(.headline)
                    if loadingLeftovers { ProgressView().controlSize(.small) }
                    Spacer()
                    Text(formatSize(chosenSize(a))).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
                List {
                    Section(a.kind == .audioPlugin ? String(localized: "Plugins") : String(localized: "Applications")) {
                        fileRow(a.url, size: a.size, toggle: nil)
                    }
                    ForEach(Leftover.Kind.allCases, id: \.self) { kind in
                        let files = leftovers.filter { $0.kind == kind }
                        if !files.isEmpty {
                            Section(kind.title) {
                                ForEach(files) { l in
                                    fileRow(l.url, size: l.size, note: l.note, toggle: Binding(get: { !kept.contains(l.url) },
                                                                                 set: { if $0 { kept.remove(l.url) } else { kept.insert(l.url) } }))
                                }
                            }
                        }
                    }
                }
                if let cask {
                    HStack {
                        Button("Uninstall with Homebrew") { confirming = (a, cask) }.buttonStyle(.borderedProminent)
                        Button("Move to Trash") { confirming = (a, nil) }
                    }
                    .disabled(loadingLeftovers)
                    Text("Homebrew deletes the app for good: it cannot be put back. Its other files still go to the Trash.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Button("Uninstall \(a.name)") { confirming = (a, nil) }.buttonStyle(.borderedProminent).disabled(loadingLeftovers)
                }
            }
        } else {
            Text("Select an app to see everything it leaves on your Mac.").foregroundStyle(.secondary)
        }
    }

    private func fileRow(_ url: URL, size: Int64, note: String? = nil, toggle: Binding<Bool>?) -> some View {
        HStack {
            if let toggle { Toggle(url.lastPathComponent, isOn: toggle).labelsHidden() } else { Toggle(url.lastPathComponent, isOn: .constant(true)).labelsHidden().disabled(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(Paths.abbreviate(url)).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if size > 0 { Text(formatSize(size)).monospacedDigit().foregroundStyle(.secondary) }
        }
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
        selected = a; leftovers = []; kept = []; cask = nil; blocked = false
        guard let a else { return }
        loadingLeftovers = true
        let installed = apps
        Task {
            let (found, owner) = await Task.detached {
                (Uninstaller.leftovers(for: a, installed: installed), HomebrewCask.owner(of: a.url))
            }.value
            guard selected?.id == a.id else { return }
            cask = owner
            leftovers = found; kept = Set(found.filter { !$0.selected }.map(\.url)); loadingLeftovers = false
        }
    }

    private func putBack() {
        let moves = moved
        Task {
            let result = await Task.detached { PutBack.run(moves) }.value
            moved = []; message = nil; putBackResult = result
            apps = await Task.detached { Uninstaller.installedApps() }.value
            await loadSizes()
        }
    }

    /// Asks to quit the app (and anything holding its files) first.
    func uninstall(_ a: InstalledApp, cask: HomebrewCask? = nil) {
        let apps = RunningApps.related(to: [a.url] + leftovers.map(\.url))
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
            blocked = !result.parentRemoved && r.needsAccess.contains { $0.url == a.url }
            // The app is still there: the selection stays, to try again.
            guard result.parentRemoved else {
                let reason = r.failed.first { $0.0.url == a.url }?.1 ?? ""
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
            apps.removeAll { $0.id == a.id }; select(nil)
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
