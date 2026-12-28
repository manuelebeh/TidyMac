import SwiftUI
import TidyCore

/// What one page found and what is done with it. It outlives the page, so results are still there on return.
@MainActor
final class ModuleController: ObservableObject {
    enum Phase { case intro, scanning, results, running, done }

    let module: Module
    let actions: SystemActions
    /// Set while the page shows one of its tools (System Junk, Login Items...) instead of everything it looks at.
    /// Back at the intro the page is whole again.
    @Published private(set) var tool: Tool? { didSet { foundVersion += 1 } }
    @Published var phase: Phase = .intro {
        didSet {
            foundVersion += 1
            if phase == .intro { tool = nil }
            if phase == .done { cleanedAt = Date() }
        }
    }
    @Published var current = ""
    @Published var groups: [ResultGroup] = [] { didSet { foundVersion += 1 } }
    @Published var selected: Set<String> = [] { didSet { version += 1 } }
    /// Changes with the results and with what is ticked: what a view works out from them holds until then.
    private(set) var version = 0
    /// Changes with the results alone: ticking a box leaves it as it is.
    private(set) var foundVersion = 0 { didSet { version += 1 } }
    @Published var report: ActionReport?
    /// Running apps that hold files about to be removed; non-empty shows the quit sheet.
    @Published var appsToQuit: [NSRunningApplication] = []
    @Published var clutterRoot = Paths.home
    /// These results were found without Full Disk Access, so protected folders are missing from them.
    @Published var scannedWithoutAccess = false
    /// How many parts of the scan have started (or ended, for Cleanup, which looks everywhere at once).
    @Published private(set) var steps = 0
    @Published private(set) var scannedAt: Date?
    /// When the last run ended.
    private(set) var cleanedAt: Date?
    /// The items a button of their own is working on.
    @Published private(set) var busy: Set<String> = []
    /// Login items are only read when asked for: macOS may want a permission to list them.
    @Published private(set) var loginItems = LoginItems.unread
    private var rereadsLoginItems = false
    enum LoginItems { case unread, reading, read }

    /// The whole page's results, kept while it shows one tool.
    private var whole: (groups: [ResultGroup], selected: Set<String>, withoutAccess: Bool)? { didSet { foundVersion += 1 } }
    private var task: Task<Void, Never>?
    private var pending: [ResultItem] = []
    /// The report `pending` completes, when it is a second try.
    private var completes: ActionReport?
    /// Part of a Full Scan, which makes one sound for all.
    private var quiet = false
    /// What the last run took off the list, to bring it back.
    private var taken: [(group: ResultGroup, item: ResultItem, wasSelected: Bool)] = []
    /// The last run, kept when the page stops talking about it: it can still be put back.
    private var last: ActionReport?
    /// Told about each run that ends, with what was done.
    var onDone: ((ActionReport) -> Void)?

    init(module: Module, demo: Bool = false) {
        self.module = module
        actions = SystemActions(demo: demo)
    }

    var isBusy: Bool { phase == .scanning || phase == .running }
    var hasResults: Bool { phase == .results || phase == .done || phase == .running }

    /// What the whole page found, whichever tool it shows; nil before its first full scan.
    var wholeGroups: [ResultGroup]? { tool == nil ? (hasResults ? groups : nil) : whole?.groups }

    /// What is ticked on the whole page, whichever tool it shows.
    var wholeSelected: Set<String> { tool == nil ? selected : whole?.selected ?? [] }

    var selectedItems: [ResultItem] { ResultItem.distinct(groups.flatMap(\.items).filter { selected.contains($0.id) }) }
    /// Only shown, several times in each redraw. `selectedItems`, which a removal starts from, is read again every time.
    var selectedSize: Int64 { sized(version) { ResultItem.jointSize(selectedItems) } }
    private let sized = Memo<Int, Int64>()
    var totalSize: Int64 { groups.reduce(0) { $0 + $1.totalSize } }

    // MARK: Scanning

    /// Scans everything the page looks at.
    func scanAll(quiet: Bool = false) {
        tool = nil; whole = nil
        self.quiet = quiet
        scan()
        self.quiet = false
    }

    /// Scans just one of the page's tools, shown under that tool's name.
    func scan(only t: Tool) {
        if tool == nil, hasResults { whole = (groups, selected, scannedWithoutAccess) }
        if !actions.isDemo { ToolHistory.markScanned(t.id) }
        tool = t
        scan()
    }

    /// Back from a tool to the whole page, as it was.
    func leaveTool() {
        task?.cancel()
        report = nil
        guard let kept = whole else { groups = []; selected = []; phase = .intro; return }
        (groups, selected, scannedWithoutAccess) = kept
        whole = nil; tool = nil
        phase = .results
    }

    /// Scans again what is on screen: the whole page, or the tool it shows.
    func scan() {
        task?.cancel()
        phase = .scanning; current = ""; report = nil; steps = 0; taken = []
        scannedWithoutAccess = !actions.isDemo && !Permissions.hasFullDiskAccess
        // Read once, they are read again after the scan: macOS has already asked.
        rereadsLoginItems = tool == nil && loginItems == .read
        if tool == nil { loginItems = .unread }
        let root = clutterRoot
        guard !actions.isDemo else { demoScan(); return }
        let quiet = quiet
        let engine: any ScanEngine = tool.map { ToolEngine($0, root: root) } ?? module.engine(clutterRoot: root)
        task = Task {
            let work = Task.detached(priority: .userInitiated) {
                await engine.scan { p in Task { @MainActor in if !Task.isCancelled { self.current = p; self.steps += 1 } } }
            }
            // Stop (or scanning again) has to reach the scan itself: a detached task is not a child of this one, and went on
            // reading the disk with nobody waiting for it.
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            finish(IgnoreList.apply(result))
            recordMalwareScan(groups)
            if tool == nil { ScanMemory.save(module, date: scannedAt ?? Date(), size: totalSize, items: groups.flatMap(\.items).count) }
            if !quiet { Sounds.scanFinished() }
        }
    }

    private func finish(_ result: [ResultGroup]) {
        groups = result
        selected = Set(result.flatMap(\.items).filter(\.selectedByDefault).map(\.id))
        scannedAt = Date()
        phase = .results
        if rereadsLoginItems { rereadsLoginItems = false; readLoginItems() }
    }


    func stop() {
        task?.cancel()
        // A tool or a page scanned before keeps what it had.
        if tool != nil, whole != nil { leaveTool() } else { groups = []; selected = []; phase = .intro }
    }

    /// Reads the login items and adds them to the page.
    func readLoginItems() {
        guard module == .performance, loginItems == .unread else { return }
        loginItems = .reading
        Task {
            let found: ResultGroup?
            if actions.isDemo { found = Demo.loginItems() }
            else { found = IgnoreList.apply(await PerformanceEngine(parts: [.loginItems]).scan { _ in }).first }
            // A scan started meanwhile begins from nothing again.
            guard loginItems == .reading else { return }
            groups.removeAll { $0.id == "login-items" }
            if let found { groups.insert(found, at: 0) }
            loginItems = .read
        }
    }

    /// Privacy & Security and the Suspicious Background Items tool check launch items; History counts those checks.
    private func recordMalwareScan(_ result: [ResultGroup]) {
        guard module == .protection, tool == nil || tool?.id == "malwareFinder" else { return }
        let threats = result.flatMap(\.items).filter { $0.category == "malware" }.count
        History.recordMalwareScan(scanned: LaunchItems.all().filter { !$0.label.hasPrefix("com.apple.") }.count, threats: threats)
    }

    // MARK: Removing

    /// Removes what is ticked.
    func run() { run(selectedItems) }

    /// Removes `items`, once the apps that hold them have been asked to quit.
    func run(_ items: [ResultItem]) {
        guard !items.isEmpty, phase == .results || phase == .done else { return }
        pending = items; completes = nil
        let apps = actions.openApps(holding: AppTerminator.removedURLs(items))
        if apps.isEmpty { execute(items) } else { appsToQuit = apps }
    }

    /// Called by the quit sheet once the apps have quit, or when the person continues anyway.
    func continueAfterQuitting() {
        appsToQuit = []
        guard phase == .results || phase == .done else { return }
        if let first = completes { again(pending, in: first) } else { execute(pending) }
    }

    private func execute(_ items: [ResultItem]) {
        phase = .running; report = nil
        // The scan's last location must not pass for what is being worked on.
        current = ""
        Task {
            let done = await actions.run(items) {
                Task { @MainActor in self.current = String(localized: "Measuring the space freed...") }
            }
            await end(done, of: items)
        }
    }

    /// Takes what is gone off the list, a row at a time, then says what happened.
    private func end(_ done: ActionReport, of items: [ResultItem]) async {
        var done = done
        if !actions.isDemo {
            PerformanceEngine.markRun(done.succeeded)
            // With access already there, it cannot be what is missing.
            if Permissions.hasFullDiskAccess { done.needsAccess = [] }
        }
        report = done; last = done
        await fold(done.succeeded)
        phase = .done
        remember()
        if !actions.isDemo { Sounds.cleanupFinished() }
        onDone?(done)
    }

    private func fold(_ gone: [ResultItem]) async {
        let ids = gone.map(\.id), all = Set(ids)
        taken = groups.flatMap { g in g.items.filter { all.contains($0.id) }.map { (g, $0, selected.contains($0.id)) } }
        // A long list goes in a second and a half, whatever its length.
        let shown = Motion.reduced ? 0 : min(ids.count, 12)
        for id in ids.prefix(shown) {
            animate(Motion.fold) { drop([id]) }
            try? await Task.sleep(nanoseconds: UInt64(max(70, min(190, 1_500 / max(shown, 1)))) * 1_000_000)
        }
        drop(all)
    }

    private func drop(_ ids: Set<String>) {
        selected.subtract(ids)
        for i in groups.indices { groups[i].items.removeAll { ids.contains($0.id) } }
        groups.removeAll(where: \.isEmpty)
        whole?.selected.subtract(ids)
        if var kept = whole?.groups {
            for i in kept.indices { kept[i].items.removeAll { ids.contains($0.id) } }
            whole?.groups = kept.filter { !$0.isEmpty }
        }
    }

    /// Puts back what the last run moved to the Trash, and shows it in the list again.
    @discardableResult
    func putBack() async -> PutBackReport? {
        guard var undone = last, !undone.moved.isEmpty else { return nil }
        let before = Set(undone.succeeded.map(\.id))
        let result = await actions.putBack(undone.moved)
        undone.putBack(result.restored)
        let back = before.subtracting(undone.succeeded.map(\.id))
        if last?.receipt == undone.receipt { last = undone }
        if report?.receipt == undone.receipt { report = undone }
        animate(Motion.fold) {
            for (group, item, wasSelected) in taken where back.contains(item.id) {
                if let i = groups.firstIndex(where: { $0.id == group.id }) { groups[i].items.append(item) }
                else { var g = group; g.items = [item]; groups.append(g) }
                if wasSelected { selected.insert(item.id) }
            }
        }
        taken.removeAll { back.contains($0.item.id) }
        remember()
        return result
    }

    /// One item with a button of its own: removed, revoked or run without touching what is ticked.
    func runAlone(_ item: ResultItem) async -> ActionReport? {
        guard !busy.contains(item.id), !isBusy else { return nil }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        let done = await actions.run([item])
        if !actions.isDemo { PerformanceEngine.markRun(done.succeeded) }
        // A maintenance task stays on the list, to run again another day.
        if !done.succeeded.isEmpty, item.category != "maintenance" { animate(Motion.fold) { drop([item.id]) } }
        remember()
        return done
    }

    /// After a run, the next visit should not be told about what has just been removed.
    private func remember() {
        guard tool == nil, !actions.isDemo else { return }
        ScanMemory.save(module, date: scannedAt ?? Date(), size: totalSize, items: groups.flatMap(\.items).count)
    }

    /// Finishes what macOS blocked, once access is granted: the person already confirmed these items.
    /// Whatever still fails is reported, and is not tried again.
    func retryBlockedItems() {
        guard phase == .done, let first = report, !first.needsAccess.isEmpty else { return }
        again(first.needsAccess, in: first)
    }

    /// Tries one item again after a failure, once the apps that hold it have been asked to quit.
    func retry(_ item: ResultItem) {
        guard phase == .done, let first = report else { return }
        pending = [item]; completes = first
        let apps = actions.openApps(holding: AppTerminator.removedURLs([item]))
        if apps.isEmpty { again([item], in: first) } else { appsToQuit = apps }
    }

    private func again(_ items: [ResultItem], in first: ActionReport) {
        phase = .running; completes = nil
        Task {
            let second = await actions.run(items)
            let tried = Set(items.map(\.id))
            var before = first
            before.needsAccess = items
            if !actions.isDemo { PerformanceEngine.markRun(second.succeeded) }
            var merged = before.merging(retry: second)
            merged.needsAccess = first.needsAccess.filter { !tried.contains($0.id) }
            report = merged; last = merged
            let earlier = taken
            await fold(second.succeeded)
            taken += earlier
            phase = .done
            remember()
            onDone?(merged)
        }
    }

    /// Stops talking about what failed.
    func dismissReport() {
        guard phase == .done else { return }
        report = nil
        phase = .results
    }

    /// Leaves what failed where it is, and does not come back to it once access is granted. What was moved can still be
    /// put back.
    func forgetFailures() {
        guard phase == .done else { return }
        report?.clearFailures()
        if report?.moved.isEmpty != false { dismissReport() }
    }

    // MARK: Choosing

    func toggle(_ item: ResultItem) {
        guard !item.isInformation else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    /// Ticks what a scan ticks by itself, and nothing else.
    func selectRecommended() { selected = Set(groups.flatMap(\.items).filter(\.selectedByDefault).map(\.id)) }

    /// Adds the item to the Ignore List and hides it from these results.
    func ignore(_ item: ResultItem) {
        if !actions.isDemo { IgnoreList.add([item]) }
        animate(Motion.fold) { drop([item.id]) }
    }

    // MARK: Demo

    /// What this page finds on the made-up Mac.
    var demoGroups: [ResultGroup] {
        switch module {
        case .cleanup: Demo.cleanup()
        case .clutter: Demo.clutter()
        case .performance: Demo.performance()
        case .protection: Demo.protection()
        case .applications: Demo.updates()
        case .smartCare, .spaceLens, .myTools, .activity: []
        }
    }

    /// A page that has been scanned already, for the start of the demo and for its pictures.
    func demoLoad(_ groups: [ResultGroup]? = nil, minutesAgo: Double = 6) {
        finish(groups ?? demoGroups)
        scannedAt = Date().addingTimeInterval(-minutesAgo * 60)
        if module == .performance { self.groups.insert(Demo.loginItems(), at: 0); loginItems = .read }
    }

    /// A step of a scan, held for a picture.
    func demoHold(step: Int, at place: String) { groups = []; phase = .scanning; steps = step; current = place }

    private func demoScan() {
        let count = max(demoGroups.count, 3)
        let places = ["~/Library/Caches", "~/Library/Containers", "~/Movies", "~/Library/Developer/Xcode", "~/.ollama/models", "~/Library/Logs", "/Library/LaunchDaemons"]
        let only = tool
        task = Task {
            for step in 0..<count {
                steps += 1; current = places[step % places.count]
                try? await Task.sleep(nanoseconds: 420_000_000)
                if Task.isCancelled { return }
            }
            finish(only == nil ? demoGroups : Array(demoGroups.prefix(2)))
        }
    }
}
