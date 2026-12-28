import SwiftUI
import TidyCore

enum ApplicationsTab: Hashable { case apps, updates }

/// What a removal asks before it starts: what goes, what cannot come back, and what to press.
struct Confirmation: Identifiable {
    struct Row: Identifiable {
        let id: String
        let symbol: String, title: String, value: String
        /// Takes the row off what will be removed.
        var remove: (@MainActor () -> Void)?
    }
    struct Note: Identifiable { let text: String; var caution = false; var id: String { text } }
    enum Place { case header, panel, center }

    let id = UUID()
    let title: String, message: String
    var rows: [Row] = []
    var notes: [Note] = []
    let action: String
    /// Something here is deleted for good.
    var destructive = false
    var place = Place.header
    /// "Review First": leads to the page instead.
    var review: (@MainActor () -> Void)?
    let go: @MainActor () -> Void

    /// What removing `items` asks: one row for each category, and what is deleted for good set apart.
    @MainActor static func removing(_ items: [ResultItem], in groups: [ResultGroup], message: String? = nil, review: (@MainActor () -> Void)? = nil,
                                    go: @escaping @MainActor () -> Void) -> Confirmation {
        let chosen = Set(items.map(\.id))
        let rows = groups.compactMap { group -> Row? in
            let these = group.items.filter { chosen.contains($0.id) }
            guard !these.isEmpty else { return nil }
            let size = ResultItem.jointSize(these, among: items)
            return Row(id: group.id, symbol: CategoryLook.of(group).symbol, title: group.title,
                       value: size > 0 ? formatSize(size) : String(localized: "\(these.count) items"))
        }
        let question = RemovalQuestion(items), forGood = question.gone
        let gone = ResultItem.jointSize(forGood, among: items), kept = ResultItem.jointSize(question.moved, among: items)
        let title = switch question.promise {
        case .nothingComesBack: gone > 0 ? String(localized: "Delete \(formatSize(gone)) for good?") : String(localized: "Delete these items for good?")
        case .everythingComesBack, .someComesBack: kept > 0 ? String(localized: "Move \(formatSize(kept)) to the Trash?") : String(localized: "Remove \(items.count) items?")
        }
        // Nobody's own words may promise more than what the items allow.
        let text = switch question.promise {
        case .everythingComesBack: message ?? String(localized: "Nothing disappears: you can put everything back from the History.")
        case .nothingComesBack: String(localized: "These items cannot be put back.")
        case .someComesBack: String(localized: "What goes to the Trash can be put back from the History. The rest cannot.")
        }
        var notes: [Note] = []
        if !forGood.isEmpty, question.promise != .nothingComesBack {
            let names = forGood.prefix(4).map(\.title).joined(separator: ", ") + (forGood.count > 4 ? "…" : "")
            notes.append(Note(text: gone > 0 ? String(localized: "\(formatSize(gone)) deleted for good: \(names).") : String(localized: "Deleted for good: \(names)."), caution: true))
        }
        return Confirmation(title: title, message: text, rows: rows, notes: notes,
                            action: question.promise == .everythingComesBack ? String(localized: "Move to Trash") : String(localized: "Clean"),
                            destructive: !forGood.isEmpty, review: review, go: go)
    }
}

/// A line at the bottom of the window that goes by itself, with a way to undo when there is one.
struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var caution = false
    var undo: (@MainActor () -> Void)?
    static func == (a: ToastMessage, b: ToastMessage) -> Bool { a.id == b.id }
}

/// The sheets of the window that no page owns.
enum WindowSheet: Identifiable {
    case restart, move, news(SelfUpdate.Release), removalLog, ignoreList, custom(id: String, AnyView)
    var id: String {
        switch self {
        case .restart: "restart"
        case .move: "move"
        case .news: "news"
        case .removalLog: "log"
        case .ignoreList: "ignored"
        case .custom(let id, _): id
        }
    }
}

/// How full the disk is and with what. Read once for the Overview's bar, the sidebar's gauge and the menu bar.
@MainActor
final class DiskModel: ObservableObject {
    private let demo: Bool
    @Published var storage: SystemMonitor.Storage
    @Published var parts: [StorageBreakdown.Part]
    /// The groups this Mac lets us measure; known once Full Disk Access has been checked.
    @Published private(set) var expected = StorageBreakdown.Kind.allCases
    @Published private(set) var purgeable: Int64?

    init(demo: Bool) {
        self.demo = demo
        storage = demo ? Demo.storage : SystemMonitor.storage()
        parts = demo ? Demo.parts : []
        purgeable = demo ? Demo.purgeable : nil
    }

    /// What can be said of the space no group accounts for.
    var rest: StorageBreakdown.Rest { StorageBreakdown.split(used: storage.total - storage.available, parts: parts, expected: expected).kind }

    func refresh() { if !demo { storage = SystemMonitor.storage() } }

    /// Space given back in the demo.
    func demoFree(_ bytes: Int64) {
        guard demo else { return }
        storage = .made(name: storage.name, total: storage.total, available: storage.available + bytes)
    }

    func measure() async {
        guard !demo else { return }
        refresh()
        if let space = await readInBackground({ SpaceLens.purgeableSpace() }) { purgeable = space }
        guard let access = await readInBackground({ Permissions.hasFullDiskAccess }) else { return }
        let kinds = StorageBreakdown.kinds(fullDiskAccess: access)
        expected = kinds
        for await measured in StorageBreakdown.measure(kinds: kinds) { animate(Motion.gauge) { parts = measured } }
    }
}

/// The state of the window: the page on screen, what each page found, and what is open over it.
@MainActor
final class AppState: ObservableObject {
    /// Started with `--demo`: everything on screen is made up, and nothing is read, changed or removed.
    let demo: Bool
    let actions: SystemActions
    let disk: DiskModel
    let controllers: [Module: ModuleController]
    let screenCleaning = ScreenCleaningSession()
    let map: StorageMapModel

    @Published var module: Module = .smartCare { didSet { showSettings = false; showsSystemData = false; if module != oldValue { left(oldValue) } } }
    /// The Settings page is showing instead of the selected module.
    @Published var showSettings = false
    @Published var settingsTab = SettingsTab.general
    /// The Overview looks closer at System Data.
    @Published var showsSystemData = false
    /// Set by a `tidymac://uninstall` link; shows the Applications page on that app.
    /// What each app weighed when it was last measured: measuring them all takes seconds.
    var appSizes: [URL: Int64] = [:]
    @Published var uninstallTarget: URL? { didSet { if uninstallTarget != nil { uninstallRequests += 1 } } }
    /// Counts them, so that the same app asked for twice is shown twice.
    private(set) var uninstallRequests = 0
    /// Which half of the Applications page shows: the app list, or the scan for updates and leftovers.
    @Published var applicationsTab: ApplicationsTab = .apps
    @Published var showsUnusedApps = false
    /// A folder Storage Map should open on (Home, then each folder down to it); it takes it when it appears.
    @Published var storageMapPath: [URL]?
    /// What is chosen on a page that has no scan: in Storage Map, or the app about to be uninstalled.
    @Published var chosen: Int64 = 0

    @Published var confirmation: Confirmation?
    @Published var sheet: WindowSheet?
    @Published var toast: ToastMessage?
    @Published var showsPalette = false
    /// The space a cleanup gave back once its Trash was emptied, until the next scan.
    @Published var gain: Int64?
    /// How much of the Trash refused to go.
    private(set) var leftInTrash = 0
    /// Access was granted while the window was open: what was scanned without it is worth scanning again.
    @Published var accessJustGranted = false
    /// How far the Full Scan is, 0 to 1.
    @Published private(set) var scanProgress = 0.0
    @Published private(set) var scanPlace = ""

    /// Set for every `--snapshot-main`: the window is drawn by an ImageRenderer, which has no scroll views or native views.
    var stillRender = false
    /// What a picture shows that the demo does not start with.
    var stage = DemoStage()
    /// Opens (or brings back) the main window; set once it has appeared.
    var openMain: (() -> Void)?
    /// Puts back what was removed last (⌘Z).
    private(set) var undoLast: (@MainActor () -> Void)?
    private var scanTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    init(demo: Bool = ProcessInfo.processInfo.arguments.contains("--demo")) {
        self.demo = demo
        actions = SystemActions(demo: demo)
        disk = DiskModel(demo: demo)
        map = StorageMapModel(actions: SystemActions(demo: demo))
        controllers = Dictionary(uniqueKeysWithValues: Module.allCases.map { ($0, ModuleController(module: $0, demo: demo)) })
        for controller in controllers.values { controller.onDone = { [weak self, weak controller] report in if let controller { self?.finished(report, on: controller) } } }
        map.onDone = { [weak self] report, putBack in self?.finishedMap(report, putBack) }
        map.onPutBack = { [weak self] result in self?.say(result) }
        if demo { loadDemo() }
    }

    private func finishedMap(_ report: ActionReport, _ putBack: @escaping @MainActor () -> Void) {
        disk.refresh()
        if let failure = report.failed.first {
            say(String(localized: "\(report.failed.count) items could not be removed. \(failure.0.title): \(failure.1)"), caution: true, undo: report.moved.isEmpty ? nil : putBack)
        } else if report.succeeded.isEmpty {
            say(String(localized: "Another cleanup was running. Try again."), caution: true)
        } else {
            announce(report, putBack: putBack)
        }
    }

    func controller(_ module: Module) -> ModuleController { controllers[module]! }
    /// Carries the state of the Full Scan, and of what "Clean Safe Items" did.
    var overview: ModuleController { controller(.smartCare) }
    var cleanup: ModuleController { controller(.cleanup) }
    var defaults: UserDefaults { Defaults.store(demo: demo) }

    // MARK: Going places

    func show(_ page: Module) {
        go(page)
        openMain?()
    }

    func go(_ page: Module) { animate(Motion.zoom) { module = page } }

    func openSettings(_ tab: SettingsTab? = nil) {
        if let tab { settingsTab = tab }
        animate(Motion.page) { showSettings = true }
        openMain?()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func left(_ page: Module) {
        chosen = 0
        confirmation = nil
        if page == .applications { uninstallTarget = nil }
        // The page says once what was done; coming back, the list speaks for itself.
        if page != .smartCare, page != .cleanup, let c = controllers[page], c.phase == .done, c.report?.failed.isEmpty != false, c.report?.busy.isEmpty != false { c.dismissReport() }
    }

    /// Runs one tool inside the page it belongs to, so a shortcut (All Tools, the search) lands on that tool's results
    /// with the sidebar showing where it lives. A page busy scanning or cleaning is shown as it is.
    func openTool(_ id: String) {
        guard let t = Toolbox.tools.first(where: { $0.id == id }) else { return }
        switch t.kind {
        case .screenCleaning: markOpened(t); startScreenCleaning()
        case .uninstaller: markOpened(t); openApplications(.apps)
        case .scan:
            guard let m = Module(rawValue: t.module), let c = controllers[m] else { return }
            if m == .applications { applicationsTab = .updates }
            go(m)
            if !c.isBusy { c.scan(only: t) }
        }
    }

    private func markOpened(_ tool: Tool) { if !demo { ToolHistory.markScanned(tool.id) } }

    func startScreenCleaning() { if !demo { screenCleaning.start() } }

    /// Shows Storage Map on a folder inside the home folder.
    func openStorageMap(at folder: URL) {
        let home = Paths.home.standardizedFileURL.pathComponents, parts = folder.standardizedFileURL.pathComponents
        if demo { go(.spaceLens); return }
        guard parts.starts(with: home) else { return }
        storageMapPath = (home.count...parts.count).map { n in URL(fileURLWithPath: NSString.path(withComponents: Array(parts.prefix(n)))) }
        go(.spaceLens)
    }

    /// Shows the Applications page on one of its halves. The updates start their scan if there is nothing to show yet.
    func openApplications(_ tab: ApplicationsTab, unused: Bool = false) {
        animate(Motion.page) { applicationsTab = tab }
        showsUnusedApps = unused
        go(.applications)
        if tab == .updates, controller(.applications).phase == .intro { controller(.applications).scanAll() }
    }

    // MARK: Scanning

    var isScanning: Bool { overview.phase == .scanning }

    /// The scan the page on screen offers, from the menu; nothing on a page that has none or while one is running.
    func scanPage() {
        guard !showSettings, !stillRender, let c = controllers[module], !c.isBusy, !isScanning else { return }
        switch module {
        case .smartCare: scanEverything()
        case .cleanup, .protection, .performance, .clutter: c.scan()
        case .applications: openApplications(.updates); if !c.isBusy { c.scan() }
        case .spaceLens, .myTools, .activity: break
        }
        openMain?()
    }

    /// Scans every page that Settings › Scanning leaves on, at the same time, and adds up what they find for the Overview.
    func scanEverything() {
        guard !isScanning else { return }
        let settings = ScanSettings.load(defaults: defaults)
        let pages = [Module.cleanup, .clutter, .applications, .performance, .protection].filter { settings.scansSmartCare($0.rawValue) }
        // What a page is busy removing is not looked at meanwhile.
        guard !pages.contains(where: { controller($0).phase == .running }) else { return }
        go(.smartCare)
        gain = nil; accessJustGranted = false; scanProgress = 0; scanPlace = ""
        overview.report = nil
        animate(Motion.fade) { overview.phase = .scanning }
        for page in pages { controller(page).scanAll(quiet: true) }
        scanTask = Task {
            while !Task.isCancelled, pages.contains(where: { controller($0).phase == .scanning }) {
                follow(pages)
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard !Task.isCancelled, overview.phase == .scanning else { return }
            disk.refresh()
            animate(Motion.fade) { overview.phase = .results }
            if !demo {
                let groups = pages.compactMap { controller($0).wholeGroups }.flatMap { $0 }
                ScanMemory.save(.smartCare, date: Date(), size: groups.reduce(0) { $0 + $1.totalSize }, items: groups.flatMap(\.items).count)
                Sounds.scanFinished()
            }
        }
    }

    /// The parts of each page's scan that have started, out of all of them. It never goes back.
    private func follow(_ pages: [Module]) {
        let shares = pages.map { page -> Double in
            let c = controller(page)
            return c.phase == .scanning ? min(Double(c.steps) / Double(ScanSteps.count(page) + 1), 0.97) : 1
        }
        let progress = max(scanProgress, shares.reduce(0, +) / Double(max(shares.count, 1)))
        if progress != scanProgress { animate(Motion.gauge) { scanProgress = progress } }
        if let place = pages.map({ controller($0) }).last(where: { $0.phase == .scanning && !$0.current.isEmpty })?.current, place != scanPlace { scanPlace = place }
    }

    /// Stops every page's scan. What had time to finish stays on its page.
    func stopScanning() {
        scanTask?.cancel()
        for c in controllers.values where c !== overview && c.phase == .scanning { c.stop() }
        animate(Motion.fade) { overview.phase = cleanup.wholeGroups == nil ? .intro : .results }
    }

    // MARK: Cleaning

    /// What "Clean Safe Items" would remove now.
    /// What was unticked on Cleanup stays: a click elsewhere does not take that back.
    var safeItems: [ResultItem] {
        let ticked = cleanup.wholeSelected
        return SafeCleanup.items(in: cleanup.wholeGroups ?? []).filter { ticked.contains($0.id) }
    }

    /// `safeItems` as the window shows them, several times in each redraw.
    var safe: (ids: Set<String>, size: Int64) {
        safeShown(cleanup.version) {
            let ticked = cleanup.wholeSelected
            let items = safeFound(cleanup.foundVersion) { SafeCleanup.items(in: cleanup.wholeGroups ?? []) }.filter { ticked.contains($0.id) }
            return (Set(items.map(\.id)), ResultItem.jointSize(items))
        }
    }
    private let safeFound = Memo<Int, [ResultItem]>()
    private let safeShown = Memo<Int, (ids: Set<String>, size: Int64)>()

    /// Asks before cleaning what is safe. The Dock's menu and the menu bar come through here too: nothing cleans on its own.
    func askToCleanSafeItems() {
        let items = safeItems
        guard !items.isEmpty, !cleanup.isBusy else { return }
        confirmation = .removing(items, in: cleanup.wholeGroups ?? [], message: String(localized: "Only the safe items. They come back when needed, and you can put everything back."),
                                 review: { [weak self] in self?.go(.cleanup) }) { [weak self] in
            // From here the page shows the whole list again, whichever tool it was on.
            guard let self else { return }
            if self.cleanup.tool != nil { self.cleanup.leaveTool() }
            self.cleanup.run(items)
        }
    }

    private func finished(_ report: ActionReport, on controller: ModuleController) {
        disk.refresh()
        if controller === cleanup {
            guard !report.succeeded.isEmpty || !report.failed.isEmpty || !report.busy.isEmpty else { return }
            overview.report = report
            gain = nil
            overview.phase = .done
            undoLast = nil
            if !report.moved.isEmpty { undoLast = { [weak self] in self?.putCleanupBack() } }
            if module == .cleanup, !showSettings, report.failed.isEmpty, report.busy.isEmpty {
                Task { try? await Task.sleep(nanoseconds: 350_000_000); if module == .cleanup, !showSettings { go(.smartCare) } }
            }
        } else if !report.succeeded.isEmpty {
            announce(report) { [weak self] in
                Task { if let result = await controller.putBack() { self?.say(result) } }
            }
        }
    }

    /// Says what a removal did, with a way back when there is one.
    func announce(_ report: ActionReport, putBack: @escaping @MainActor () -> Void) {
        let text = report.trashed > 0 ? String(localized: "\(formatSize(report.trashed)) in the Trash")
            : report.removed > 0 ? report.summary : String(localized: "\(report.succeeded.count) items done")
        let undo: (@MainActor () -> Void)? = report.moved.isEmpty ? nil : putBack
        undoLast = undo
        say(text, undo: undo)
    }

    /// Puts back everything the last cleanup moved to the Trash.
    func putCleanupBack() {
        Task {
            guard let result = await cleanup.putBack() else { return }
            undoLast = nil
            cleanup.dismissReport()
            animate(Motion.zoom) { overview.report = nil; overview.phase = .results }
            say(result)
        }
    }

    func askToEmptyTrash() {
        let cleaned = overview.report?.trashed ?? 0
        let reading = demo ? Demo.gigabytes(2.4) + cleaned : TrashSize.shared.latest?.size
        let earlier = reading.map { max($0 - cleaned, 0) } ?? 0
        var rows = [Confirmation.Row(id: "run", symbol: Module.cleanup.symbol, title: String(localized: "This cleanup"), value: formatSize(cleaned))]
        if earlier > 0 { rows.append(.init(id: "before", symbol: "trash", title: String(localized: "Already in the Trash"), value: formatSize(earlier))) }
        let total = cleaned + earlier
        confirmation = Confirmation(title: String(localized: "Empty the Trash?"),
                                    message: String(localized: "What it holds is deleted for good and can no longer be put back."), rows: rows,
                                    action: String(localized: "Empty (\(formatSize(total)))"), destructive: true) { [weak self] in self?.emptyTrash(expected: total) }
    }

    private func emptyTrash(expected: Int64) {
        Task {
            guard let report = await actions.emptyTrash() else {
                say(String(localized: "TidyMac cannot read the Trash. Allow Full Disk Access, or empty it in the Finder."), caution: true)
                return
            }
            guard report.failed.isEmpty || !report.succeeded.isEmpty else {
                say(String(localized: "\(report.failed.count) items could not be removed"), caution: true)
                return
            }
            undoLast = nil
            leftInTrash = report.failed.count
            if demo { animate(Motion.zoom) { disk.demoFree(expected) } } else { disk.refresh() }
            cleanup.dismissReport()
            if !demo, !report.failed.isEmpty {
                say(String(localized: "\(report.failed.count) items could not be removed"), caution: true)
            }
            // Only what the disk was measured to gain is called freed; when it could not be told, nothing is claimed.
            let gained = demo ? expected : report.reclaimed ?? 0
            animate(Motion.zoom) { gain = gained; overview.report = nil; overview.phase = .results }
        }
    }

    /// The Trash can be emptied elsewhere: what the last cleanup put there is then neither waiting nor there to put back.
    func checkTrash() async {
        guard !demo, overview.phase == .done, let moves = overview.report?.moved, !moves.isEmpty else { return }
        let receipt = overview.report?.receipt, paths = moves.map(\.trashed)
        guard await readInBackground({ paths.allSatisfy(Self.isGone) }) == true, overview.report?.receipt == receipt else { return }
        undoLast = nil
        cleanup.dismissReport()
        disk.refresh()
        animate(Motion.zoom) { overview.report = nil; overview.phase = .results }
    }

    /// Certain only when macOS says there is no such file: a folder it does not let read says something else.
    nonisolated static func isGone(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }

    // MARK: Messages

    func say(_ text: String, caution: Bool = false, undo: (@MainActor () -> Void)? = nil) {
        toastTask?.cancel()
        var message = ToastMessage(text: text, caution: caution)
        if let undo {
            message.undo = { [weak self] in
                self?.hideToast()
                self?.undoLast = nil
                undo()
            }
        }
        animate(Motion.popover) { toast = message }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: undo == nil ? 3_000_000_000 : 8_000_000_000)
            if !Task.isCancelled { hideToast() }
        }
    }

    func say(_ result: PutBackReport) {
        if result.failed.isEmpty {
            say(result.notLoaded.isEmpty ? String(localized: "Everything was put back") : String(localized: "Put back. Startup items load again at your next login."))
        } else {
            let first = result.failed[0]
            say(String(localized: "\(result.failed.count) items could not be put back. \(first.0.title): \(first.1)"), caution: true)
        }
    }

    /// The menu's "Check for Updates...". A newer version shows as the card in the corner.
    func checkForUpdate() async {
        guard !demo else { say(String(localized: "TidyMac is up to date.")); return }
        UserDefaults.standard.removeObject(forKey: SelfUpdate.skippedKey)
        guard let outcome = try? await SelfUpdate.check() else { say(String(localized: "Could not reach GitHub. Try again later."), caution: true); return }
        if outcome == .upToDate { say(String(localized: "TidyMac is up to date.")) }
    }

    func hideToast() { animate(Motion.fade) { toast = nil } }

    /// ⌘Z, when no text is being typed.
    func undo() { let last = undoLast; undoLast = nil; last?() }

    /// Remembers how to bring back what a page removed by its own means.
    func canUndo(_ action: (@MainActor () -> Void)?) { undoLast = action }

    // MARK: Demo

    private func loadDemo() {
        for page in [Module.cleanup, .clutter, .applications, .performance, .protection] { controller(page).demoLoad() }
        overview.demoLoad([])
    }

    /// A scan held where it is, for a picture.
    func demoScan(at progress: Double, place: String) { scanProgress = progress; scanPlace = place }
}

/// How many times each page's engine says where it is, for a scan's progress.
enum ScanSteps {
    struct Step: Identifiable { let id: String, title: String }

    /// What the page looks at, in the order it does.
    static func of(_ module: Module) -> [Step] {
        switch module {
        case .cleanup: CleanupEngine.categories.map { Step(id: $0.id, title: $0.title) }
        case .clutter: [
            Step(id: "icloud-downloads", title: String(localized: "Keep Only in iCloud")), Step(id: "large-old", title: String(localized: "Large & Old Files")),
            Step(id: "duplicates", title: String(localized: "Duplicates")), Step(id: "similar", title: String(localized: "Similar Images")),
            Step(id: "downloads", title: String(localized: "Downloads")), Step(id: "project-artifacts", title: String(localized: "Project Build Folders")),
            Step(id: "git-worktrees", title: String(localized: "Finished Git Worktrees")),
        ]
        case .performance: [
            Step(id: "maintenance", title: String(localized: "Maintenance Tasks")), Step(id: "background-items", title: String(localized: "Background Items")),
        ]
        case .protection: [
            Step(id: "malware", title: String(localized: "Suspicious Background Items")), Step(id: "privacy", title: String(localized: "Privacy")),
            Step(id: "permissions", title: String(localized: "Application Permissions")), Step(id: "security-settings", title: String(localized: "Security Settings")),
        ]
        case .applications: [
            Step(id: "updates", title: String(localized: "App Updater")), Step(id: "leftovers", title: String(localized: "App Leftovers")),
            Step(id: "installers", title: String(localized: "Installers in Downloads")),
        ]
        case .smartCare, .spaceLens, .myTools, .activity: []
        }
    }

    static func count(_ module: Module) -> Int { of(module).count + (module == .clutter ? 1 : 0) }

    /// The step under way once the engine has spoken `spoken` times. Files to Review first lists the files.
    static func running(_ module: Module, spoken: Int) -> Int { max(spoken - (module == .clutter ? 2 : 1), 0) }
}

/// What a picture of the demo shows that is not where it starts.
struct DemoStage {
    var strained = false
    var nothingToRecommend = false
    var limitedAccess = false
    var offline = false
    var notificationsOff = false
    var update: UpdateCard.Stage?
    var mapPath: [String] = []
    var mapPicked: String?
    var mapMarked: [String] = []
    var mapMeasuring = false
    var mapDrive = false
    var app: String?
    var appBlocked = false
    var confirmsApp = false
    var appsLoading = false
    var appsSearch = ""
    var noHistory = false
    var noRules = false
    var editsRule = false
    var openGroups: Set<String> = []
    var rowMenu: String?
}
