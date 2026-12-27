import SwiftUI
import TidyCore

/// Files to Review, Startup & Maintenance and Privacy & Security: a header, then everything the last scan found, in
/// place. The scan, the removal and its result all happen in the list; nothing takes the person to another screen.
struct ModuleScreen: View {
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    @AppStorage("TidyMac.resultsByName") private var byName = false
    @State private var focus: ResultsList.Focus?
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 0) {
            ResultsHeader(app: app, controller: controller)
            ResultsPage(app: app, controller: controller, byName: byName, focus: $focus, hovered: $hovered)
        }
    }
}

// MARK: - Header

/// The name of a page of results, what it found, and its two buttons.
struct ResultsHeader: View {
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    var module: Module { controller.module }

    /// Nothing is left to act on: only another scan is offered.
    private var isEmpty: Bool { controller.groups.allSatisfy(\.isEmpty) }

    var body: some View {
        PageHeader(title: controller.tool?.title ?? module.name, subtitle: subtitle, working: controller.isBusy, back: back, backLabel: String(localized: "Back to \(module.name)")) {
            switch controller.phase {
            case .intro: EmptyView()
            case .scanning: Button { controller.stop() } label: { Label("Stop", systemImage: "stop.fill") }.buttonStyle(.secondary)
            case .results, .done, .running: buttons.disabled(controller.phase == .running)
            }
        }
    }

    /// A tool shown on its own, and the second half of Applications, lead back to the whole page.
    private var back: (() -> Void)? {
        guard controller.phase != .running else { return nil }
        if controller.tool != nil { return { animate(Motion.page) { controller.leaveTool() } } }
        if module == .applications { return { app.openApplications(.apps) } }
        return nil
    }

    @ViewBuilder private var buttons: some View {
        let picks = controller.groups.contains { $0.items.contains { RowKind.of($0, in: module) == .box } }
        if module == .cleanup, !isEmpty {
            Button { animate(Motion.toggle) { controller.selectRecommended() } } label: { Label("Recommended", systemImage: "checkmark") }.buttonStyle(.secondary)
                .help(String(localized: "Tick what a scan ticks by itself"))
        } else if module == .applications {
            Button { app.openApplications(.apps) } label: { Label("Uninstall an App", systemImage: "macwindow") }.buttonStyle(.secondary)
        } else {
            Button { controller.scan() } label: { Label(isEmpty ? "Scan Again" : "Scan", systemImage: "viewfinder") }.buttonStyle(.secondary)
        }
        if picks, !isEmpty {
            Button { ask() } label: { Label(title, systemImage: "trash") }.buttonStyle(.primary).disabled(controller.selected.isEmpty)
        }
    }

    private var title: String {
        let size = controller.selectedSize
        if module == .cleanup { return size > 0 ? String(localized: "Clean (\(formatSize(size)))") : String(localized: "Clean") }
        return size > 0 ? String(localized: "Remove (\(formatSize(size)))") : String(localized: "Remove")
    }

    private func ask() {
        let items = controller.selectedItems
        app.confirmation = .removing(items, in: controller.groups) { controller.run(items) }
    }

    private var subtitle: String {
        switch controller.phase {
        case .intro: return module.tagline
        case .scanning: return controller.current
        case .running: return controller.current.isEmpty ? String(localized: "Moving to the Trash…") : controller.current
        case .results, .done: break
        }
        // One tool says nothing about the rest of the page.
        if controller.tool != nil { return String(localized: "Scanned \(relative(controller.scannedAt ?? Date()))") }
        if isEmpty { return module == .applications ? String(localized: "Checked \(relative(controller.scannedAt ?? Date()))") : String(localized: "Scanned \(relative(controller.scannedAt ?? Date()))") }
        let size = controller.totalSize, groups = controller.groups.filter { !$0.isEmpty }
        switch module {
        case .cleanup: return String(localized: "\(formatSize(size)) found in \(groups.count) categories")
        case .clutter:
            // Build folders of projects left alone for months are ticked: the sentence only holds when nothing is.
            let ticked = Set(groups.filter { $0.items.contains(where: \.selectedByDefault) }.map(\.id))
            return ticked == ["project-artifacts"] ? String(localized: "\(formatSize(size)) to review. Only what a project makes again is ticked.")
                : !ticked.isEmpty ? String(localized: "\(formatSize(size)) to review. Look at what is ticked before you remove it.")
                : String(localized: "\(formatSize(size)) to review. Nothing is ticked in advance here: these are your files.")
        case .performance: return module.tagline
        case .protection:
            let found = groups.first { $0.id == "security-settings" }?.items.filter { !$0.isInformation } ?? []
            let unread = found.filter(\.isUnread).count, off = found.count - unread
            if off == 0, unread > 0 { return String(localized: "\(unread) protections of macOS could not be read.") }
            return off == 0 ? String(localized: "The protections of macOS are on.") : String(localized: "\(off) protections of macOS are off.")
        case .applications: return String(localized: "Updates and leftovers")
        case .smartCare, .spaceLens, .myTools, .activity: return ""
        }
    }
}

// MARK: - The page

/// What is under the header, whatever step the page is at.
struct ResultsPage: View {
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    let byName: Bool
    @Binding var focus: ResultsList.Focus?
    @Binding var hovered: String?
    /// The page has its own line of controls. Cleanup's are under the disk bar.
    var hasOwnHeader = true
    @ObservedObject private var access = FullDiskAccessWatcher.shared
    @AppStorage("TidyMac.resultsByName") private var sortsByName = false

    private var module: Module { controller.module }
    private var isEmpty: Bool { controller.groups.allSatisfy(\.isEmpty) }
    private var limited: Bool { controller.scannedWithoutAccess || app.stage.limitedAccess }

    var body: some View {
        Group {
            switch controller.phase {
            case .intro: notScanned
            case .scanning: ScanProgressList(controller: controller)
            case .results, .running, .done: if isEmpty, module != .performance, controller.report?.failed.isEmpty != false { nothing } else { results }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: access.granted) { if $0 { controller.retryBlockedItems() } }
        .onAppear { if access.granted { controller.retryBlockedItems() } }
    }

    private var results: some View {
        ScrollViewReader { reader in
            Scroller {
                VStack(alignment: .leading, spacing: 18) {
                    if module == .clutter, controller.tool == nil { toolbar.padding(.bottom, -6) }
                    if controller.phase == .done, let report = controller.report, !report.failed.isEmpty || !report.busy.isEmpty || !report.notStarted.isEmpty {
                        FailureCard(report: report, controller: controller, app: app) {
                            animate(Motion.fold) { controller.forgetFailures(); if controller === app.cleanup { app.overview.report?.clearFailures() } }
                        }
                    }
                    if module == .protection, controller.tool == nil || controller.tool?.id == "securitySettings" { ProtectionStrip(app: app, groups: controller.groups) }
                    ResultsList(app: app, controller: controller, byName: hasOwnHeader ? sortsByName : byName, focus: $focus, hovered: $hovered)
                    if limited, module != .performance { limitedNote }
                }
                .pageMargins(top: hasOwnHeader ? 6 : 5, bottom: 60)
            }
            .onChange(of: focus) { target in
                guard let target else { return }
                // Once the others are folded, the category is brought to the top and shown for a moment.
                DispatchQueue.main.async { animate(.easeOut(duration: 0.56)) { reader.scrollTo(target.key, anchor: UnitPoint(x: 0, y: 0.05)) } }
            }
        }
    }

    // MARK: Files to Review: where to look

    private var toolbar: some View {
        HStack(spacing: 8) {
            PickButton(label: String(localized: "Folder looked at"), value: controller.clutterRoot == Paths.home ? String(localized: "Home Folder") : controller.clutterRoot.lastPathComponent, symbol: "folder") {
                Button("Home Folder") { look(in: Paths.home) }
                Button("Choose a Folder...") { chooseFolder() }
            }
            .disabled(controller.isBusy)
            Spacer()
            Text("Sort by").font(DS.Text.small).foregroundStyle(DS.sub)
            SortPick(byName: $sortsByName)
        }
    }

    private func look(in folder: URL) {
        guard folder != controller.clutterRoot else { return }
        controller.clutterRoot = folder
        controller.scanAll()
    }

    private func chooseFolder() {
        guard !app.demo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.directoryURL = controller.clutterRoot
        if panel.runModal() == .OK, let folder = panel.url { look(in: folder) }
    }

    private var limitedNote: some View {
        NoteBox(text: access.granted ? String(localized: "Full Disk Access is on. Scan again to include protected folders.") : String(localized: "Protected folders were skipped. Allow Full Disk Access to include them."), caution: !access.granted) {
            Button(access.granted ? String(localized: "Scan Again") : String(localized: "Open System Settings")) {
                if access.granted { controller.scan() } else { app.actions.open(Permissions.fullDiskAccessSettings) }
            }
            .buttonStyle(LinkButton(color: access.granted ? DS.accentText : DS.caution, small: true, underlined: true))
        }
    }

    // MARK: Nothing to list

    private var notScanned: some View {
        let tools = Toolbox.tools.filter { $0.module == module.rawValue && $0.isScan }
        let message = switch module {
        case .cleanup: String(localized: "Remove caches, logs and other junk to free up space.")
        case .clutter: String(localized: "Large files, duplicates, similar photos and old downloads. You choose what goes.")
        case .performance: String(localized: "Choose what opens with your Mac, and run maintenance when something is wrong.")
        case .protection: String(localized: "Security settings, suspicious background items, traces and permissions of apps.")
        case .applications: String(localized: "Available updates, and what removed apps left behind.")
        case .smartCare, .spaceLens, .myTools, .activity: ""
        }
        return centered {
            EmptyState(art: .waiting, symbol: "viewfinder", title: module == .protection || module == .applications ? String(localized: "Not checked yet") : String(localized: "Not scanned yet"),
                       message: message, actionTitle: String(localized: "Scan"), primary: true, action: { controller.scanAll() }) {
                VStack(spacing: 9) {
                    Text("Or check just one thing").font(DS.Text.small).foregroundStyle(DS.sub)
                    FlowLayout(spacing: 7) {
                        ForEach(tools) { tool in
                            Button { controller.scan(only: tool) } label: { Label(tool.title, systemImage: ToolLook.of(tool).symbol) }.buttonStyle(PillButton(kind: .secondary, small: true))
                        }
                    }
                }
                .padding(.top, 26)
            }
        }
    }

    @ViewBuilder private var nothing: some View {
        centered {
            if limited, module != .applications {
                if access.granted, !app.demo {
                    EmptyState(art: .locked, symbol: "checkmark", tint: DS.safe, title: String(localized: "Nothing found in the folders TidyMac could read"),
                               message: String(localized: "Full Disk Access is on. Scan again to include protected folders."), actionTitle: String(localized: "Scan Again"), primary: true) { controller.scan() }
                } else {
                    EmptyState(art: .locked, symbol: "lock", tint: DS.caution, title: String(localized: "Nothing found in the folders TidyMac could read"),
                               message: String(localized: "Protected folders were skipped. Allow Full Disk Access to include them."), actionTitle: String(localized: "Open System Settings"), primary: true) {
                        app.actions.open(Permissions.fullDiskAccessSettings)
                    }
                }
            } else if let tool = controller.tool {
                EmptyState(art: .rows, symbol: "checkmark", tint: DS.safe, title: String(localized: "Nothing found"), message: tool.title, actionTitle: String(localized: "Scan Again")) { controller.scan() }
            } else {
                switch module {
                case .cleanup:
                    EmptyState(art: .clean, symbol: "checkmark", tint: DS.safe, title: String(localized: "Your Mac is in great shape!"),
                               message: String(localized: "There is nothing to clean. For more room, look at what takes up the most space."), actionTitle: String(localized: "Open Storage Map")) { app.go(.spaceLens) }
                case .clutter:
                    EmptyState(art: .clean, symbol: "checkmark", tint: DS.safe, title: String(localized: "Nothing to review"), message: String(localized: "No large old file, no duplicate and no forgotten installer."))
                case .protection:
                    EmptyState(art: .rows, symbol: "checkmark", tint: DS.safe, title: String(localized: "Nothing to check"), message: String(localized: "No trace, no permission and nothing suspicious."))
                case .applications:
                    EmptyState(art: .rows, symbol: "checkmark", tint: DS.safe, title: String(localized: "All your apps are up to date"),
                               message: String(localized: "And no removed app left files behind."), actionTitle: String(localized: "Check Again")) { controller.scan() }
                case .performance, .smartCare, .spaceLens, .myTools, .activity:
                    EmptyState(art: .rows, symbol: "checkmark", tint: DS.safe, title: String(localized: "Nothing opens with your Mac"))
                }
            }
        }
    }

    private func centered<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, DS.Size.margin).padding(.bottom, 44).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Scanning in place

/// The parts of the page's scan, each with where it is, while the results are not there yet.
struct ScanProgressList: View {
    @ObservedObject var controller: ModuleController

    private struct Line: Identifiable { let id: String; let title: String; let symbol: String; let state: Int }

    private var lines: [Line] {
        if let tool = controller.tool { return [Line(id: tool.id, title: tool.title, symbol: ToolLook.of(tool).symbol, state: 1)] }
        let module = controller.module, running = ScanSteps.running(module, spoken: controller.steps)
        var steps = ScanSteps.of(module)
        if module == .cleanup { let settings = ScanSettings.load(); steps = steps.filter { settings.scansCleanup($0.id) } }
        return steps.enumerated().map { i, step in
            // Cleanup looks at all its categories at once.
            let state = module == .cleanup ? 1 : controller.steps == 0 ? 0 : i < running ? 2 : i == running ? 1 : 0
            return Line(id: step.id, title: step.title, symbol: CategoryLook.of(id: step.id)?.symbol ?? "folder", state: state)
        }
    }

    private var fraction: Double {
        guard controller.tool == nil else { return 0.5 }
        return min(Double(controller.steps) / Double(max(ScanSteps.count(controller.module), 1)), 0.97)
    }

    var body: some View {
        Scroller {
            VStack(spacing: 16) {
                ProgressBar(fraction: fraction)
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                        if i > 0 { Hairline() }
                        HStack(spacing: 12) {
                            Image(systemName: line.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(DS.sub).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.title).font(DS.Text.strong)
                                Text(line.state == 2 ? String(localized: "Checked") : line.state == 1 ? String(localized: "Scanning…") : String(localized: "Waiting"))
                                    .font(DS.Text.small).foregroundStyle(DS.sub).shimmers(line.state == 1)
                            }
                            Spacer()
                            if line.state == 1 { Spinner() }
                            if line.state == 2 { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.safe) }
                        }
                        .padding(.horizontal, 16).frame(height: DS.Size.category)
                        .opacity(line.state == 0 ? 0.5 : 1)
                        .animation(Motion.animation(Motion.fade), value: line.state)
                        .accessibilityElement(children: .combine)
                    }
                }
                .card()
            }
            .pageMargins()
        }
    }
}

// MARK: - The results

/// What a row offers: a box to tick, or a button of its own for what is done one at a time.
enum RowKind: Equatable {
    case box, button(String), information

    static func of(_ item: ResultItem, in module: Module) -> RowKind {
        if item.isInformation { return .information }
        switch item.action {
        case .open: return .button(item.category == "updates" ? String(localized: "Update") : String(localized: "Open"))
        case .removeLoginItem: return .button(String(localized: "Remove..."))
        case .removeLaunchItem: return module == .cleanup || module == .applications ? .box : .button(String(localized: "Remove..."))
        case .deleteSnapshot: return .button(String(localized: "Delete"))
        case .evict: return .button(String(localized: "Remove from This Mac"))
        case .run:
            switch item.category {
            case "maintenance": return .button(String(localized: "Run"))
            case "permissions": return .button(String(localized: "Revoke"))
            case "updates": return .button(String(localized: "Update"))
            default: return .box
            }
        // The demo's tasks remove nothing either way.
        case .trash where item.category == "maintenance": return .button(String(localized: "Run"))
        case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .prune: return .box
        }
    }
}

/// The categories in one or two sections, each opening on its items.
struct ResultsList: View {
    /// A category to open and show, asked for from the disk bar.
    struct Focus: Equatable { let key: String; var asked = Date() }

    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    let byName: Bool
    @Binding var focus: Focus?
    @Binding var hovered: String?
    @State private var open: Set<String> = []
    /// The category just asked for, tinted for a moment.
    @State private var flashed: String?

    static func key(_ group: String, _ level: SafetyLevel?) -> String { level.map { "\(group)#\($0.rawValue)" } ?? group }

    private struct Section: Identifiable {
        let id: String
        var title: String?, line = "", value = ""
        let groups: [(key: String, group: ResultGroup)]
    }

    init(app: AppState, controller: ModuleController, byName: Bool, focus: Binding<Focus?>, hovered: Binding<String?>) {
        self.app = app; self.controller = controller; self.byName = byName
        _focus = focus; _hovered = hovered
        // A page about one thing opens on it. The pictures of the demo choose what is open.
        let alone = controller.groups.count == 1 || controller.tool != nil
        let usual: Set<String> = ["large-old", "similar", "login-items", "maintenance", "privacy", "permissions", "updates", "leftovers"]
        _open = State(initialValue: app.stage.openGroups.union(alone ? Set(controller.groups.flatMap { [$0.id, Self.key($0.id, .safe), Self.key($0.id, .review)] }) : usual))
    }

    private var sections: [Section] {
        let groups = controller.groups.filter { !$0.isEmpty }
        func plain(_ groups: [ResultGroup]) -> [(String, ResultGroup)] { groups.map { ($0.id, $0) } }
        switch controller.module {
        case .cleanup:
            return [SafetyLevel.safe, .review].compactMap { level in
                let parts = groups.compactMap { ListOrder.part(of: $0, level: level) }.sorted { $0.totalSize > $1.totalSize }
                guard !parts.isEmpty else { return nil }
                return Section(id: level.rawValue, title: level == .safe ? String(localized: "Safe") : String(localized: "To check"),
                               line: level == .safe ? String(localized: "Nothing is deleted for good, and what is needed again comes back by itself.")
                                   : String(localized: "Can cost a download, a rebuild or a setting."),
                               value: formatSize(parts.reduce(0) { $0 + $1.totalSize }), groups: parts.map { (Self.key($0.id, level), $0) })
            }
        case .performance:
            let startup = ["login-items", "background-items"], first = groups.filter { startup.contains($0.id) }, rest = groups.filter { !startup.contains($0.id) }
            var top = plain(first)
            // Listing the login items may make macOS ask for a permission, so it waits for someone to want them.
            if controller.loginItems != .read, controller.tool == nil {
                top.insert(("login-items", ResultGroup(id: "login-items", title: String(localized: "Login Items"), description: "", symbol: "", items: [])), at: 0)
            }
            return [Section(id: "startup", groups: top),
                    Section(id: "care", title: String(localized: "Maintenance"), line: String(localized: "For when something is wrong. Nothing is recommended by default."), groups: plain(rest))].filter { !$0.groups.isEmpty }
        case .protection:
            // The strip above says what is off.
            var listed = groups.filter { !["security-settings", "xprotect"].contains($0.id) }
            // That nothing was found is worth saying too, once everything was looked at.
            if controller.tool == nil, !listed.contains(where: { $0.id == "malware" }) {
                listed.append(ResultGroup(id: "malware", title: String(localized: "Suspicious Background Items"), description: "", symbol: "ladybug", items: []))
            }
            return [Section(id: "all", groups: plain(listed))].filter { !$0.groups.isEmpty }
        case .applications:
            let updates = groups.filter { $0.id == "updates" }, rest = groups.filter { $0.id != "updates" }
            return [Section(id: "updates", title: String(localized: "Updates"), line: String(localized: "From the developer, the App Store or Homebrew."), groups: plain(updates)),
                    Section(id: "rest", title: String(localized: "Leftovers"), line: String(localized: "What removed apps left behind."), groups: plain(rest))].filter { !$0.groups.isEmpty }
        case .clutter:
            let order = ["large-old", "project-artifacts", "downloads", "installers", "duplicates", "similar", "icloud-downloads", "git-worktrees"]
            return [Section(id: "all", groups: plain(groups.sorted { (order.firstIndex(of: $0.id) ?? 99) < (order.firstIndex(of: $1.id) ?? 99) }))]
        case .smartCare, .spaceLens, .myTools, .activity: return [Section(id: "all", groups: plain(groups))]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 7) {
                    if let title = section.title { SafetySection(title: title, line: section.line, value: section.value) }
                    VStack(spacing: 0) {
                        ForEach(Array(section.groups.enumerated()), id: \.element.key) { i, entry in
                            if i > 0 { Hairline() }
                            category(entry.key, entry.group).id(entry.key).transition(.opacity)
                        }
                    }
                    .card()
                }
            }
        }
        .onChange(of: focus) { target in
            guard let target else { return }
            animate(Motion.fold) { open = [target.key] }
            flashed = target.key
            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if flashed == target.key { flashed = nil } }
        }
    }

    @ViewBuilder private func category(_ key: String, _ group: ResultGroup) -> some View {
        let isOpen = open.contains(key)
        VStack(spacing: 0) {
            CategoryRow(group: group, controller: controller, isOpen: isOpen, flashed: flashed == key) { toggle(key) }
                .opacity(dims(key) ? 0.45 : 1)
                .onHover { inside in if controller.module == .cleanup { hovered = inside ? key : (hovered == key ? nil : hovered) } }
                .animation(Motion.animation(Motion.fade), value: hovered)
            if isOpen {
                VStack(spacing: 0) {
                    if group.id == "similar", controller.module == .clutter { SimilarImages(group: group, controller: controller) }
                    else if group.id == "login-items", controller.loginItems == .reading {
                        HStack(spacing: 10) { Spinner(); Text("Reading… macOS may ask for your permission.").foregroundStyle(DS.sub); Spacer() }.font(DS.Text.small).padding(.leading, 46).frame(height: DS.Size.item)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(byName ? ListOrder.byName(group.items) : group.items) { item in
                                ItemRow(item: item, app: app, controller: controller)
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
                .transition(Motion.reduced ? .identity : .opacity)
            }
        }
        .clipped()
    }

    private func dims(_ key: String) -> Bool {
        guard controller.module == .cleanup, controller.phase != .running, let hovered, hovered.contains("#") else { return false }
        return hovered != key
    }

    private func toggle(_ key: String) {
        animate(Motion.fold) { if open.contains(key) { open.remove(key) } else { open.insert(key) } }
        if key == "login-items", open.contains(key) { controller.readLoginItems() }
    }
}

/// The title over a card: what its categories have in common, and what they add up to.
struct SafetySection: View {
    let title: String
    var line = ""
    var value = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(DS.Text.strong).accessibilityAddTraits(.isHeader)
            Text(line).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(DS.Text.figure).foregroundStyle(DS.sub).rolls(value)
        }
        .padding(.horizontal, 4)
    }
}

/// A category: its box, what it is, its size, and a chevron that turns when it opens.
struct CategoryRow: View {
    let group: ResultGroup
    @ObservedObject var controller: ModuleController
    let isOpen: Bool
    var flashed = false
    let open: () -> Void

    private var boxes: [ResultItem] { group.items.filter { RowKind.of($0, in: controller.module) == .box } }

    var body: some View {
        let look = CategoryLook.of(group), boxes = boxes
        HStack(spacing: 0) {
            if !boxes.isEmpty {
                CheckBox(state: ResultItem.boxState(boxes, selected: controller.selected), label: group.title) {
                    animate(Motion.toggle) { controller.selected = ResultItem.clickingBox(boxes, selected: controller.selected) }
                }
                .padding(.leading, 14).padding(.trailing, 4)
            }
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: look.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(DS.sub).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(DS.Text.strong)
                        Text(line(look)).font(DS.Text.small).foregroundStyle(DS.sub)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    let picked = boxes.filter { controller.selected.contains($0.id) }.count
                    if picked > 0, picked < boxes.count { StatusTag(text: String(localized: "\(picked) of \(boxes.count)")) }
                    Text(value).font(DS.Text.figure).rolls(value).frame(minWidth: 60, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.ter).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 14).accessibilityHidden(true)
                }
                .padding(.leading, boxes.isEmpty ? (controller.module == .clutter ? 42 : 16) : 8).padding(.trailing, 14)
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(RowButton(radius: 0))
            .onMoveCommand { direction in
                // The arrows open and fold a category, as in the Finder's lists.
                if (direction == .right && !isOpen) || (direction == .left && isOpen) { open() }
            }
            .accessibilityElement(children: .combine).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
        }
        .frame(height: DS.Size.category)
        .hoverRow()
        .background(flashed ? DS.accentWash : .clear)
        .animation(Motion.animation(.easeOut(duration: 0.5)), value: flashed)
    }

    private func line(_ look: CategoryLook) -> String {
        if group.id == "login-items", controller.loginItems == .unread { return String(localized: "Open it to see them. macOS may ask for your permission.") }
        if group.id == "malware", group.isEmpty { return String(localized: "Nothing suspicious found. This is not a virus scan.") }
        return look.line ?? group.description
    }

    private var value: String {
        if group.totalSize > 0 { return formatSize(group.totalSize) }
        return ["login-items", "background-items"].contains(group.id) && !group.isEmpty ? "\(group.items.count)" : ""
    }
}

/// One thing found. A right click, or the button that shows under the pointer, offers the rest.
struct ItemRow: View {
    let item: ResultItem
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    @State private var hover = false
    @Environment(\.still) private var still

    private var kind: RowKind { RowKind.of(item, in: controller.module) }
    private var menuIsOpen: Bool { app.stage.rowMenu == item.id }

    var body: some View {
        HStack(spacing: 0) {
            if kind == .box {
                Button { animate(Motion.toggle) { controller.toggle(item) } } label: {
                    HStack(spacing: 12) { CheckMark(state: controller.selected.contains(item.id)); label }.padding(.leading, 42).frame(maxHeight: .infinity)
                }
                .buttonStyle(RowButton(radius: 0))
                .accessibilityElement(children: .combine)
                .accessibilityValue(controller.selected.contains(item.id) ? Text("Selected") : Text("Not selected"))
            } else {
                label.padding(.leading, 46)
            }
            if let badge = item.badge, item.category != "updates" { StatusTag(text: badge, kind: item.category == "background-items" ? .caution : .neutral).padding(.leading, 10) }
            if let size = item.size, size > 0 { Text(formatSize(size)).font(DS.Text.figureMedium).frame(minWidth: 66, alignment: .trailing) }
            if case .button(let title) = kind { action(title).padding(.leading, 12) }
            more
        }
        .padding(.trailing, 10).frame(minHeight: DS.Size.item)
        .hoverRow(active: menuIsOpen)
        .onHover { hover = $0 }
        .contextMenu { choices }
        .overlay(alignment: .topTrailing) { if menuIsOpen { DrawnMenu() } }
        .zIndex(menuIsOpen ? 2 : 0)
    }

    private var label: some View {
        HStack(spacing: 12) {
            if ItemIcon.source(item, demo: app.demo) != nil { ItemIcon(item: item) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(DS.Text.medium).lineLimit(1).truncationMode(.middle)
                if let line = item.subtitle, !line.isEmpty { Text(line).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(kind == .box ? 1 : 2) }
            }
            .padding(.vertical, 5)
            Spacer(minLength: 8)
        }
        .help(item.url.map { Paths.abbreviate($0) } ?? item.title)
    }

    @ViewBuilder private func action(_ title: String) -> some View {
        if controller.busy.contains(item.id) { Spinner().frame(width: 60) } else {
            Button(title, action: press).buttonStyle(.small).disabled(controller.isBusy)
        }
    }

    /// Opening is done at once. The rest asks first, unless macOS itself will ask for the password.
    private func press() {
        switch item.action {
        case .open(let url): app.actions.open(url)
        case .run where item.category != "permissions": run()
        case .trash where item.category == "maintenance": run()
        case .removeLoginItem, .removeLaunchItem, .deleteSnapshot, .evict, .run, .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .prune:
            app.confirmation = Confirmation(title: question, message: consequence, action: title, destructive: item.removal == .delete, place: .center) { run() }
        }
    }

    private var title: String { if case .button(let title) = kind { title } else { String(localized: "Remove") } }

    private var question: String {
        switch item.action {
        case .removeLoginItem, .removeLaunchItem: String(localized: "Remove \(item.title) from startup?")
        case .deleteSnapshot: String(localized: "Delete the snapshot \(item.title)?")
        case .evict: String(localized: "Remove \(item.title) from this Mac?")
        case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .prune, .run, .open: String(localized: "Revoke the permissions of \(item.title)?")
        }
    }

    private var consequence: String {
        switch item.action {
        case .removeLaunchItem(_, admin: false): String(localized: "It stops now, and its file goes to the Trash. You can put it back from the History.")
        case .removeLaunchItem: String(localized: "It stops now and no longer runs. macOS asks for your administrator password. This cannot be undone from TidyMac.")
        case .removeLoginItem: String(localized: "It no longer opens when you log in. To bring it back, add it again in System Settings.")
        case .deleteSnapshot: String(localized: "It is deleted for good. Your backups are not touched.")
        case .evict: String(localized: "The file stays in iCloud and downloads again when you open it.")
        case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .prune, .run, .open: String(localized: "macOS will ask again the next time this app needs them.")
        }
    }

    private func run() {
        Task {
            guard let report = await controller.runAlone(item) else { return }
            if let failure = report.failed.first ?? report.busy.first { app.say("\(item.title): \(failure.1)", caution: true); return }
            guard !report.succeeded.isEmpty else { app.say(String(localized: "Another cleanup was running. Try again."), caution: true); return }
            switch item.action {
            case .removeLoginItem, .removeLaunchItem:
                let moves = report.moved
                var undo: (@MainActor () -> Void)?
                if !moves.isEmpty { undo = { Task { app.say(await app.actions.putBack(moves)); controller.scan() } } }
                app.say(String(localized: "\(item.title) no longer opens with your Mac"), undo: undo)
            case .deleteSnapshot: app.say(String(localized: "Snapshot deleted"))
            case .evict: app.say(String(localized: "\(formatSize(item.size ?? 0)) kept only in iCloud"))
            case .trash, .trashFiles, .trashDuplicate, .delete, .deleteFiles, .adminDelete, .homebrewUninstall, .prune, .run, .open: app.say(item.category == "permissions" ? String(localized: "Permissions of \(item.title) revoked") : String(localized: "\(item.title): done"))
            }
        }
    }

    // MARK: Other actions

    private var more: some View {
        Group {
            if still {
                dots.opacity(menuIsOpen ? 1 : 0)
            } else {
                Menu { choices } label: { dots }.menuStyle(.button).buttonStyle(RowButton(radius: 8)).menuIndicator(.hidden).fixedSize()
                    .opacity(hover ? 1 : 0.001)
                    .accessibilityLabel(Text("Other actions for \(item.title)"))
            }
        }
        .padding(.leading, 6)
    }

    private var dots: some View {
        Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.sub).frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill.opacity(menuIsOpen ? 1 : 0)))
    }

    @ViewBuilder private var choices: some View {
        if let url = item.url, item.category != "updates" || url.isFileURL { Button { app.actions.reveal(url) } label: { Label("Show in Finder", systemImage: "folder") } }
        Button { controller.ignore(item); app.say(String(localized: "\(item.title) will no longer be listed")) } label: { Label("Add to Ignore List", systemImage: "eye.slash") }
    }

    /// The same menu, for a still picture: a real one is a native view.
    private struct DrawnMenu: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Label("Show in Finder", systemImage: "folder").frame(height: 28)
                Label("Add to Ignore List", systemImage: "eye.slash").frame(height: 28)
            }
            .padding(.horizontal, 15).padding(.vertical, 5).frame(width: 252, alignment: .leading)
            .floating(radius: 11).offset(x: -126, y: 3)
        }
    }
}

/// Similar photos side by side: the one that is kept is circled in green, those ticked in blue.
struct SimilarImages: View {
    let group: ResultGroup
    @ObservedObject var controller: ModuleController
    @Environment(\.demo) private var demo

    private struct Photo: Identifiable { let id: String; let title: String; let url: URL?; let size: Int64; var item: ResultItem? }

    /// Each photo offered comes after the one it looks like, which stays.
    private var photos: [Photo] {
        var out: [Photo] = [], kept = Set<String>()
        for item in group.items {
            if let keep = keptPhoto(item), kept.insert(keep.id).inserted { out.append(keep) }
            out.append(Photo(id: item.id, title: item.title, url: item.url, size: item.size ?? 0, item: item))
        }
        return out
    }

    private func keptPhoto(_ item: ResultItem) -> Photo? {
        if demo { return Photo(id: "kept", title: "IMG_4181", url: nil, size: 9_400_000) }
        guard let keeping = item.kept else { return nil }
        return Photo(id: "kept:" + keeping.path, title: keeping.lastPathComponent, url: keeping, size: 0)
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { i, photo in tile(photo, i) }
        }
        .padding(.leading, 44).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 12)
    }

    @ViewBuilder private func tile(_ photo: Photo, _ i: Int) -> some View {
        let on = photo.item.map { controller.selected.contains($0.id) } ?? false, keeps = photo.item == nil
        Button { if let item = photo.item { animate(Motion.toggle) { controller.toggle(item) } } } label: {
            VStack(spacing: 4) {
                Thumbnail(url: photo.url, index: i).aspectRatio(120 / 84, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).opacity(on ? 0.55 : 1)
                HStack(spacing: 4) {
                    Text(photo.title).font(keeps ? DS.Text.smallStrong : DS.Text.small).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    if photo.size > 0 { Text(formatSize(photo.size)).font(DS.Text.smallMedium).foregroundStyle(DS.sub).fixedSize() }
                }
                .padding(.horizontal, 2).padding(.bottom, 2)
            }
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(keeps ? DS.safe : DS.accent, lineWidth: 2).padding(-2).opacity(keeps || on ? 1 : 0))
        }
        .buttonStyle(RowButton(radius: 9))
        .disabled(keeps)
        .accessibilityLabel(Text(verbatim: photo.title))
        .accessibilityValue(keeps ? Text("Kept") : on ? Text("Selected") : Text("Not selected"))
    }
}

/// A small picture of a file, made off the main thread.
struct Thumbnail: View {
    let url: URL?
    let index: Int
    @State private var image: CGImage?
    @Environment(\.demo) private var demo

    var body: some View {
        ZStack {
            if demo { Landscape(index: index) } else if let image {
                GeometryReader { geo in Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped() }
            } else {
                DS.fill
                Image(systemName: "photo").foregroundStyle(DS.ter)
            }
        }
        .task(id: url) {
            guard !demo, let url else { return }
            image = await readInBackground { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
            } ?? nil
        }
    }

    /// The demo has no photos: a sky, a sun and hills, a little different each time.
    private struct Landscape: View {
        let index: Int
        var body: some View {
            Canvas { context, size in
                let i = index % 6, sx = size.width / 120, sy = size.height / 84
                let sky: [UInt32] = [0x8FB9DD, 0x93BBDC, 0xE3B98F, 0xDCAE88, 0x9AB4CF, 0xA3B6C9]
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }
                func hills(_ points: [CGPoint]) -> Path { var p = Path(); p.addLines(points); p.closeSubpath(); return p }
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: sky[i])))
                let disc: CGFloat = 11 * sx
                let sun = point([84, 82, 80, 78, 86, 88][i], [24, 26, 40, 44, 22, 20][i])
                context.fill(Path(ellipseIn: CGRect(x: sun.x - disc, y: sun.y - disc, width: disc * 2, height: disc * 2)), with: .color(Color(hex: 0xFFF3C9)))
                context.fill(hills([point(0, 60), point(32, 34), point(54, 54), point(74, 40), point(120, 68), point(120, 84), point(0, 84)]), with: .color(Color(hex: 0x3C5B7A)))
                context.fill(hills([point(0, 70), point(40, 67), point(80, 70), point(120, 64), point(120, 84), point(0, 84)]), with: .color(Color(hex: 0x23394F)))
            }
        }
    }
}

// MARK: - Protections

/// The five protections built into macOS, and the way to the one that is off.
struct ProtectionStrip: View {
    @ObservedObject var app: AppState
    let groups: [ResultGroup]

    private struct Guarded: Identifiable { let id: String; let title: String; let on: String; let off: String }

    private var all: [Guarded] {
        [
            Guarded(id: "gatekeeper", title: "Gatekeeper", on: String(localized: "Checks apps before they open"), off: String(localized: "Apps are not checked before they open")),
            Guarded(id: "filevault", title: "FileVault", on: String(localized: "Encrypted disk"), off: String(localized: "The disk is not encrypted")),
            Guarded(id: "firewall", title: String(localized: "Firewall"), on: String(localized: "Incoming connections filtered"), off: String(localized: "Incoming connections not filtered")),
            Guarded(id: "sip", title: String(localized: "System integrity"), on: String(localized: "System files protected"), off: String(localized: "System files not protected")),
            Guarded(id: "xprotect", title: "XProtect", on: String(localized: "Kept up to date by macOS"), off: String(localized: "Not found on this Mac")),
        ]
    }

    /// The settings that are not on, by name of protection. One that could not be read is not said to be off.
    private var problems: [String: ResultItem] {
        let items = groups.filter { $0.id == "security-settings" }.flatMap(\.items).filter { !$0.isInformation }
        return Dictionary(items.map { (String($0.id.dropFirst("security:".count)), $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let problems = problems
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.element.id) { i, guarded in
                if i > 0 { Rectangle().fill(DS.line).frame(width: 1) }
                cell(guarded, problems[guarded.id])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private func cell(_ guarded: Guarded, _ problem: ResultItem?) -> some View {
        let unknown = problem?.isUnread ?? false
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: problem == nil ? "checkmark" : "exclamationmark.triangle").font(.system(size: 12, weight: .semibold))
                Text(problem == nil ? String(localized: "On") : unknown ? String(localized: "Unknown") : String(localized: "Off")).font(DS.Text.strong)
            }
            .foregroundStyle(problem == nil ? DS.safe : DS.caution)
            Text(guarded.title).font(DS.Text.smallStrong).padding(.top, 5)
            Text(problem == nil ? guarded.on : unknown ? String(localized: "TidyMac could not read this setting.") : guarded.off).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true)
            if let problem, case .open(let url) = problem.action {
                ViewThatFits(in: .horizontal) {
                    Button("Open System Settings") { app.actions.open(url) }.buttonStyle(LinkButton(small: true))
                    Button("Open") { app.actions.open(url) }.buttonStyle(LinkButton(small: true)).accessibilityLabel(Text("Open System Settings"))
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }
}

/// Small buttons on as many lines as they need, each line centred.
struct FlowLayout: Layout {
    var spacing: CGFloat = 7
    var alignment = HorizontalAlignment.center

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = lines(subviews, proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = alignment == .leading ? bounds.minX : bounds.midX - line.width / 2
            for i in line.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }

    private func lines(_ subviews: Subviews, _ width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var out: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if let last = out.last, last.width + spacing + size.width <= width {
                out[out.count - 1] = (last.items + [i], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                out.append(([i], size.width, size.height))
            }
        }
        return out
    }
}
