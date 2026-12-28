import SwiftUI
import TidyCore

/// The window: the sidebar, the page, and what opens over them. Everything that floats is drawn here, so a page never
/// covers another one's question.
struct RootView: View {
    @ObservedObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // macOS asks for the smallest size of what is in the window at every change. The scene fixes it, and a geometry reader
        // answers without asking the pages: measured for that size, the sidebar made all its rows again each time.
        GeometryReader { _ in content }
        .font(DS.Text.body).foregroundStyle(DS.ink).tint(DS.accent)
        .environment(\.still, app.stillRender).environment(\.demo, app.demo)
        .defaultAppStorage(app.defaults)
        .onAppear {
            AppDelegate.mainWindowOpened()
            // The menu bar panel lives outside SwiftUI's scenes and reopens the main window through this.
            app.openMain = { [openWindow] in openWindow(id: "main") }
        }
        .task { if !app.stillRender { await app.disk.measure() } }
    }

    private var content: some View {
        HStack(spacing: 0) {
            Sidebar(app: app, disk: app.disk).frame(width: DS.Size.sidebar)
            Rectangle().fill(DS.line).frame(width: 1)
            ZStack {
                DS.window
                page.id(pageID).arrives()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .overlay(alignment: .bottomTrailing) { UpdateCard(app: app) }
            .overlay(alignment: .bottom) { if let toast = app.toast { Toast(toast: toast).padding(.bottom, 20).transition(.opacity) } }
        }
        .background(DS.window)
        .ignoresSafeArea()
        .overlay { Overlays(app: app) }
        .animation(Motion.animation(Motion.page), value: pageID)
    }

    /// The Overview, System Data and Cleanup are one page to SwiftUI, so that the disk bar they share can zoom from one to
    /// the other instead of being drawn again.
    private var pageID: String { app.showSettings ? "settings" : app.module == .smartCare || app.module == .cleanup ? "disk" : app.module.rawValue }

    @ViewBuilder private var page: some View {
        if app.showSettings {
            SettingsPage(app: app)
        } else {
            switch app.module {
            case .smartCare, .cleanup: DiskPages(app: app)
            case .spaceLens: SpaceLensScreen(app: app)
            case .activity: ActivityScreen(app: app)
            case .myTools: MyToolsScreen(app: app)
            case .applications: ApplicationsScreen(app: app, controller: app.controller(.applications))
            case .clutter, .performance, .protection: ModuleScreen(app: app, controller: app.controller(app.module))
            }
        }
    }
}

// MARK: - Sidebar

/// Every page in three groups, the state of Full Disk Access, and the disk at the bottom.
struct Sidebar: View {
    @ObservedObject var app: AppState
    @ObservedObject var disk: DiskModel
    @ObservedObject private var access = FullDiskAccessWatcher.shared
    @ObservedObject private var overview: ModuleController
    @ObservedObject private var cleanup: ModuleController
    @ObservedObject private var clutter: ModuleController
    @ObservedObject private var protection: ModuleController
    @Environment(\.still) private var still
    @Namespace private var pill

    init(app: AppState, disk: DiskModel) {
        self.app = app; self.disk = disk
        _overview = ObservedObject(wrappedValue: app.overview)
        _cleanup = ObservedObject(wrappedValue: app.cleanup)
        _clutter = ObservedObject(wrappedValue: app.controller(.clutter))
        _protection = ObservedObject(wrappedValue: app.controller(.protection))
    }

    /// Sorted by what people come for.
    static let sections: [(title: String?, modules: [Module])] = [
        (nil, [.smartCare]),
        (String(localized: "Free Up Space"), [.cleanup, .clutter, .spaceLens]),
        (String(localized: "Look After Your Mac"), [.applications, .performance, .protection]),
        (String(localized: "Tools and Settings"), [.myTools, .activity]),
    ]
    /// Every page from top to bottom, as in the Go menu.
    static let pages: [Module] = sections.flatMap(\.modules)

    private var isLimited: Bool { app.demo ? app.stage.limitedAccess : !access.granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 26, height: 26).accessibilityHidden(true)
                Text("TidyMac").font(DS.Text.section)
            }
            .padding(.leading, 7).padding(.top, 50).padding(.bottom, 14)
            searchButton.padding(.bottom, 10)
            // In a short window the disk loses its legend first; only then does the list scroll.
            ViewThatFits(in: .vertical) {
                lower(scrolls: false, legend: true)
                lower(scrolls: false, legend: false)
                lower(scrolls: true, legend: false)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { SidebarMaterial().ignoresSafeArea() }
        .animation(Motion.animation(Motion.gauge), value: showsGauge)
        .onChange(of: access.granted) { granted in
            guard granted, !app.demo else { return }
            app.accessJustGranted = true
            // The Applications page measures documents and photos only with access.
            Task { await disk.measure() }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(Text("Navigation"))
    }

    private func lower(scrolls: Bool, legend: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if scrolls { Scroller { rows } } else { rows; Spacer(minLength: 8) }
            notice
            if showsGauge { gauge(legend: legend).transition(.opacity.combined(with: .offset(y: 14))) }
        }
    }

    private var searchButton: some View {
        Button { animate(Motion.popover) { app.showsPalette = true } } label: {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.ter)
                Text("Search").foregroundStyle(DS.sub)
                Spacer(minLength: 0)
                Text(verbatim: "⌘K").font(DS.Text.small).foregroundStyle(DS.sub)
            }
            .padding(.horizontal, 10).frame(height: DS.Size.button)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill))
        }
        .buttonStyle(RowButton())
        .accessibilityLabel(Text("Search")).help(String(localized: "Find a page, a tool or an app"))
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(Self.sections.enumerated()), id: \.offset) { i, section in
                if let title = section.title {
                    Text(title).font(DS.Text.smallStrong).foregroundStyle(DS.sub).lineLimit(1)
                        .padding(.leading, 8).padding(.top, 8).padding(.bottom, 7)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(section.modules) { module in
                    SidebarRow(symbol: module.symbol, title: module.name, badge: badge(module), mark: mark(module),
                               selected: app.module == module && !app.showSettings, pill: pill) { app.go(module) }
                        .help(module.tagline)
                }
                if i == Self.sections.count - 1 {
                    SidebarRow(symbol: "gearshape", title: String(localized: "Settings"), selected: app.showSettings, pill: pill) { app.openSettings() }
                }
            }
        }
    }

    /// Only what can be freed carries a size.
    private func badge(_ module: Module) -> String? {
        let size: Int64 = switch module {
        case .cleanup: cleanup.phase == .scanning ? 0 : (cleanup.wholeGroups ?? []).reduce(0) { $0 + $1.totalSize }
        case .clutter: clutter.phase == .scanning ? 0 : (clutter.wholeGroups ?? []).reduce(0) { $0 + $1.totalSize }
        case .smartCare, .protection, .performance, .applications, .spaceLens, .myTools, .activity: 0
        }
        return size > 0 ? formatSize(size) : nil
    }

    /// Orange only for a real problem, and gone once it is dealt with.
    private func mark(_ module: Module) -> String? {
        guard module == .protection, protection.phase != .scanning, let groups = protection.wholeGroups else { return nil }
        return Security.problem(in: groups)
    }

    // MARK: Full Disk Access

    @ViewBuilder private var notice: some View {
        if isLimited {
            accessNotice(title: String(localized: "Limited scan"), link: String(localized: "Allow full access"), text: DS.caution, wash: DS.cautionWash) {
                app.actions.open(Permissions.fullDiskAccessSettings)
            }
        } else if app.accessJustGranted {
            accessNotice(title: String(localized: "Full access allowed"), link: String(localized: "Scan Again"), text: DS.safe, wash: DS.safeWash) { app.scanEverything() }
        }
    }

    private func accessNotice(title: String, link: String, text: Color, wash: Color, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DS.Text.smallStrong)
            Button(link, action: action).buttonStyle(.plain).font(DS.Text.small).underline()
        }
        .foregroundStyle(text).lineLimit(1)
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(wash))
        .padding(.bottom, 8)
        .transition(.opacity)
    }

    // MARK: The disk

    /// The Overview shows the disk itself.
    private var showsGauge: Bool { app.showSettings || app.module != .smartCare }

    private func gauge(legend: Bool) -> some View {
        let groups = cleanup.wholeGroups, known = groups != nil && !overviewIsScanning
        let found = known ? (groups ?? []).reduce(0) { $0 + $1.totalSize } : 0
        let safe = known ? (groups ?? []).flatMap(\.items).filter { $0.level == .safe }.reduce(0) { $0 + ($1.size ?? 0) } : 0
        let chosen = chosenHere
        let state: DiskLayout.Gauge = {
            guard app.module == .cleanup, !app.showSettings, let chosen else {
                return DiskLayout.gauge(total: disk.storage.total, free: disk.storage.available, found: found, safe: safe, chosen: chosen, trash: overview.report?.trashed ?? 0)
            }
            // On Cleanup, what is ticked is part of what was found.
            return DiskLayout.gauge(total: disk.storage.total, free: disk.storage.available, found: max(found - chosen, 0), safe: 0, chosen: chosen, trash: overview.report?.trashed ?? 0)
        }()
        return DiskGauge(gauge: state, chosenIsSelection: chosen != nil,
                         note: overviewIsScanning ? String(localized: "Scanning, \(Int(app.scanProgress * 100)) %") : isLimited ? String(localized: "Incomplete scan") : groups == nil ? String(localized: "Not scanned yet") : nil,
                         working: overviewIsScanning, showsLegend: legend) { app.go(.smartCare) }
    }

    private var overviewIsScanning: Bool { overview.phase == .scanning }

    /// The size ticked on the page on screen, when it has such a thing.
    private var chosenHere: Int64? {
        guard !app.showSettings else { return nil }
        switch app.module {
        case .cleanup: return cleanup.phase == .results || cleanup.phase == .done ? cleanup.selectedSize : nil
        case .clutter: return clutter.hasResults && clutter.selectedSize > 0 ? clutter.selectedSize : nil
        case .spaceLens, .applications: return app.chosen > 0 ? app.chosen : nil
        case .smartCare, .protection, .performance, .myTools, .activity: return nil
        }
    }
}

struct SidebarRow: View {
    let symbol: String, title: String
    var badge: String?
    /// What the orange mark is about.
    var mark: String?
    let selected: Bool
    let pill: Namespace.ID
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 16)
                Text(title).font(selected ? DS.Text.strong : DS.Text.medium).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 2)
                if let badge { Text(badge).font(DS.Text.badge).foregroundStyle(DS.sub).lineLimit(1).fixedSize() }
                if let mark {
                    RoundedRectangle(cornerRadius: 2.5).fill(DS.cautionMark).frame(width: 8, height: 8).help(mark)
                }
            }
            .foregroundStyle(selected ? DS.ink : DS.sub)
            .padding(.horizontal, 8).frame(height: DS.Size.button)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill2).matchedGeometryEffect(id: "page", in: pill)
                } else if hover {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill)
                }
            }
        }
        .buttonStyle(RowButton())
        .onHover { hover = $0 }
        .accessibilityLabel(Text(verbatim: [title, badge, mark].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - What opens over the page

/// The confirmation under a button, the sheets, the search and the notes, above everything else.
struct Overlays: View {
    @ObservedObject var app: AppState
    @ObservedObject private var screen: ScreenCleaningSession

    init(app: AppState) {
        self.app = app
        _screen = ObservedObject(wrappedValue: app.screenCleaning)
    }

    var body: some View {
        ZStack {
            if let confirmation = app.confirmation {
                // A click elsewhere means no.
                Color.black.opacity(0.001).onTapGesture { cancel() }.accessibilityHidden(true)
                ConfirmationBubble(confirmation: confirmation, cancel: cancel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(confirmation.place))
                    .padding(.top, confirmation.place == .header ? 62 : 0)
                    .padding(.bottom, confirmation.place == .panel ? 92 : 0)
                    .padding(.trailing, confirmation.place == .center ? 0 : DS.Size.margin)
                    .pops(UnitPoint(x: 0.86, y: 0))
            }
            QuitLayer(app: app)
            if let sheet = app.sheet {
                SheetBackdrop { content(of: sheet) }
            }
            if screen.showSuccess { SheetBackdrop { ScreenCleaningSuccess(session: screen) } }
            if app.showsPalette { Palette(app: app) }
        }
        .ignoresSafeArea()
        .animation(Motion.animation(Motion.popover), value: app.confirmation?.id)
        .animation(Motion.animation(Motion.popover), value: app.sheet?.id)
        .animation(Motion.animation(Motion.popover), value: screen.showSuccess)
        .animation(Motion.animation(Motion.popover), value: app.showsPalette)
    }

    private func cancel() { animate(Motion.popover) { app.confirmation = nil } }

    private func alignment(_ place: Confirmation.Place) -> Alignment {
        switch place {
        case .header: .topTrailing
        case .panel: .bottomTrailing
        case .center: .center
        }
    }

    @ViewBuilder private func content(of sheet: WindowSheet) -> some View {
        let close = { animate(Motion.popover) { app.sheet = nil } }
        switch sheet {
        case .restart:
            SheetCard(symbol: "arrow.clockwise", title: String(localized: "Restart your Mac now?"),
                      message: String(localized: "macOS will ask each open app to save your work before it quits."), width: 420) {
                Button("Cancel", action: close).buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button("Restart") { close(); app.actions.restart() }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
            }
        case .move: MoveSheet(close: close)
        case .news(let release): NewsSheet(release: release, app: app, close: close)
        case .removalLog: RemovalLogSheet(close: close, app: app)
        case .ignoreList: EmptyView()
        case .custom(_, let view): view
        }
    }
}

/// The quit sheet of whichever page asked for it.
private struct QuitLayer: View {
    @ObservedObject var app: AppState
    var body: some View {
        ZStack { ForEach(Module.allCases) { One(controller: app.controller($0)) } }
    }

    private struct One: View {
        @ObservedObject var controller: ModuleController
        var body: some View {
            if !controller.appsToQuit.isEmpty {
                SheetBackdrop {
                    QuitAppsSheet(apps: controller.appsToQuit, onContinue: controller.continueAfterQuitting, onCancel: { controller.appsToQuit = [] })
                }
            }
        }
    }
}

/// Dims the window behind a sheet.
struct SheetBackdrop<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            DS.dim.contentShape(Rectangle()).onTapGesture {}.transition(.opacity).accessibilityHidden(true)
            content.pops()
        }
        .accessibilityAddTraits(.isModal)
    }
}

struct SheetLink { let title: String; let action: () -> Void }

/// A sheet: a symbol, a title, a sentence, whatever it is about, and its buttons.
struct SheetCard<Content: View, Buttons: View>: View {
    var symbol: String?
    var tint = DS.sub
    /// TidyMac's own icon in place of the symbol.
    var logo = false
    let title: String
    var message: String?
    var width: CGFloat = 480
    /// Blue text on the left of the buttons.
    var link: SheetLink?
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                if logo {
                    Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 46, height: 46).accessibilityHidden(true)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint)
                        .frame(width: 42, height: 42).background(Circle().fill(DS.fill)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(DS.Text.sheet).foregroundStyle(DS.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if let message { Text(message).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            }
            content
            HStack(spacing: 8) {
                if let link { Button(link.title, action: link.action).buttonStyle(LinkButton()) }
                Spacer(minLength: 8)
                buttons
            }
            .padding(.top, 18)
        }
        .font(DS.Text.body)
        .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 18)
        .frame(width: width)
        .floating(radius: 18)
    }
}

extension SheetCard where Content == EmptyView {
    init(symbol: String? = nil, tint: Color = DS.sub, logo: Bool = false, title: String, message: String? = nil, width: CGFloat = 480,
         link: SheetLink? = nil, @ViewBuilder buttons: () -> Buttons) {
        self.init(symbol: symbol, tint: tint, logo: logo, title: title, message: message, width: width, link: link,
                  content: { EmptyView() }, buttons: buttons)
    }
}

/// The question under the main button.
struct ConfirmationBubble: View {
    let confirmation: Confirmation
    let cancel: () -> Void
    /// Whether answering closes the question itself. Whoever closes it on its own says no.
    var closesFirst = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(confirmation.title).font(DS.Text.section).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(confirmation.message).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 12)
            if confirmation.rows.count > 9 {
                Scroller { rows }.frame(height: 270)
            } else {
                rows
            }
            ForEach(confirmation.notes) { NoteBox(text: $0.text, caution: $0.caution).padding(.top, 8) }
            HStack(spacing: 8) {
                if let review = confirmation.review { Button("Review First") { cancel(); review() }.buttonStyle(LinkButton()) }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button(confirmation.action) { if closesFirst { cancel() }; confirmation.go() }
                    .buttonStyle(PillButton(kind: confirmation.destructive ? .danger : .primary)).keyboardShortcut(confirmation.destructive ? nil : .defaultAction)
            }
            .padding(.top, 16)
        }
        .font(DS.Text.body).foregroundStyle(DS.ink)
        .padding(18).frame(width: 412)
        .floating()
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(confirmation.rows) { row in
                HStack(spacing: 9) {
                    Image(systemName: row.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(DS.sub).frame(width: 16).accessibilityHidden(true)
                    Text(row.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(row.value).font(DS.Text.figure).foregroundStyle(DS.sub)
                    if let remove = row.remove {
                        RoundButton(symbol: "xmark", label: String(localized: "Take \(row.title) off the selection"), size: 22, filled: false, action: remove)
                    }
                }
                .frame(height: 30)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct Toast: View {
    let toast: ToastMessage
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: toast.caution ? "exclamationmark.triangle" : "checkmark").font(.system(size: 13, weight: .semibold))
            Text(toast.text).font(DS.Text.strong).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let undo = toast.undo {
                Button(action: undo) {
                    Text("Put Back").font(DS.Text.smallStrong).padding(.horizontal, 11).frame(height: DS.Size.small)
                        .background(Capsule().fill(DS.toastText.opacity(0.22)))
                }
                .buttonStyle(RowButton(radius: 12))
            }
        }
        .foregroundStyle(DS.toastText)
        .padding(.leading, 16).padding(.trailing, toast.undo == nil ? 16 : 8).padding(.vertical, 9)
        .frame(minHeight: 42).frame(maxWidth: 620)
        .background(Capsule().fill(DS.toast).shadow(color: .black.opacity(0.28), radius: 16, y: 8))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
        .onAppear { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: toast.text, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
    }
}

// MARK: - Search

/// ⌘K: every page, tool and app a few letters away.
struct Palette: View {
    @ObservedObject var app: AppState
    @State private var query = ""
    @State private var picked = 0
    @State private var installed: [InstalledApp] = []
    @AppStorage("TidyMac.favoriteTools") private var favorites = ""
    @FocusState private var focused: Bool
    @Environment(\.still) private var still

    struct Entry: Identifiable {
        let id: String, title: String, kind: String, symbol: String
        var app: URL?
        var words: [String] = []
        let open: @MainActor () -> Void
    }

    private var all: [Entry] {
        var pages = Sidebar.pages.map { page in
            Entry(id: "page:\(page.rawValue)", title: page.name, kind: String(localized: "Page"), symbol: page.symbol, words: ToolLook.words(page.rawValue)) { app.show(page) }
        }
        pages.append(Entry(id: "page:settings", title: String(localized: "Settings"), kind: String(localized: "Page"), symbol: "gearshape", words: ToolLook.words("settings")) { app.openSettings() })
        let tools = Toolbox.tools.map { tool in
            Entry(id: "tool:\(tool.id)", title: tool.title, kind: String(localized: "Tool"), symbol: ToolLook.of(tool).symbol,
                  words: tool.keywords + ToolLook.words(tool.id) + [ToolLook.of(tool).line]) { app.openTool(tool.id) }
        }
        let apps = installed.map { a in
            Entry(id: "app:\(a.id.path)", title: a.name, kind: String(localized: "Uninstall"), symbol: "macwindow", app: a.url) {
                app.uninstallTarget = a.url
                app.openApplications(.apps)
            }
        }
        return pages + tools + apps
    }

    private var found: [Entry] {
        let entries = all
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            // Before anything is typed: three pages, the favorites, and two tools people look for by name.
            let stars = (favorites.isEmpty && app.demo ? "aiClutter,uninstaller" : favorites).split(separator: ",").map { "tool:\($0)" }
            let wanted = ["page:smartCare", "page:cleanup", "page:clutter"] + stars + ["tool:duplicateFinder", "tool:screenCleaning"]
            var seen = Set<String>()
            return wanted.filter { seen.insert($0).inserted }.compactMap { id in entries.first { $0.id == id } }.prefix(8).map { $0 }
        }
        return entries.enumerated().compactMap { i, e in Search.rank(query, name: e.title, words: e.words).map { ($0, i, e) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.prefix(30).map(\.2)
    }

    var body: some View {
        let results = found, at = min(picked, max(results.count - 1, 0))
        ZStack(alignment: .top) {
            DS.dim.opacity(0.8).contentShape(Rectangle()).onTapGesture(perform: close).transition(.opacity).accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(DS.ter)
                    if still {
                        Text("A tool, a page, an app").font(.system(size: 17)).foregroundStyle(DS.sub).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextField("Search", text: $query, prompt: Text("A tool, a page, an app").foregroundColor(DS.sub)).textFieldStyle(.plain).font(.system(size: 17))
                            .focused($focused).onSubmit { open(results, at) }
                            .onMoveCommand { move($0, results.count) }
                    }
                }
                .padding(.horizontal, 18).frame(height: 52)
                Hairline()
                if results.isEmpty {
                    Text("No page, tool or app matches. Try “cache”, “duplicates” or “docker”.").foregroundStyle(DS.sub).frame(maxWidth: .infinity, alignment: .leading).padding(18)
                } else {
                    ScrollViewReader { reader in
                        list(results, at).onChange(of: at) { reader.scrollTo(results[min($0, results.count - 1)].id) }
                    }
                }
            }
            .frame(width: 540).floating()
            .padding(.top, 120)
            .pops(.top)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel(Text("Search"))
        }
        .onAppear { focused = true }
        .onChange(of: query) { _ in picked = 0 }
        .onExitCommand(perform: close)
        .task {
            if app.demo { installed = Demo.installedApps() } else if let apps = await readInBackground({ Uninstaller.installedApps() }) { installed = apps }
        }
    }

    @ViewBuilder private func list(_ results: [Entry], _ at: Int) -> some View {
        let rows = VStack(spacing: 0) {
            ForEach(Array(results.enumerated()), id: \.element.id) { i, entry in
                Button { open(results, i) } label: {
                    HStack(spacing: 11) {
                        if let url = entry.app { AppIcon(url: url, size: 18) }
                        else { Image(systemName: entry.symbol).font(.system(size: 13, weight: .medium)).frame(width: 16) }
                        Text(entry.title).font(DS.Text.strong).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(entry.kind).font(DS.Text.small).opacity(0.8)
                    }
                    .foregroundStyle(i == at ? Color.white : DS.ink)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(i == at ? DS.accent : .clear))
                }
                .buttonStyle(RowButton(radius: 9))
                .onHover { if $0 { picked = i } }
                .id(entry.id)
                .accessibilityAddTraits(i == at ? .isSelected : [])
            }
        }
        .padding(6)
        if results.count > 9 { Scroller { rows }.frame(height: 354) } else { rows }
    }

    private func move(_ direction: MoveCommandDirection, _ count: Int) {
        switch direction {
        case .down: picked = min(picked + 1, max(count - 1, 0))
        case .up: picked = max(min(picked, count - 1) - 1, 0)
        default: break
        }
    }

    private func open(_ results: [Entry], _ i: Int) {
        guard results.indices.contains(i) else { return }
        close()
        results[i].open()
    }

    private func close() { animate(Motion.popover) { app.showsPalette = false } }
}
