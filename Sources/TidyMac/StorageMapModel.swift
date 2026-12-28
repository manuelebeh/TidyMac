import SwiftUI
import TidyCore

/// What Storage Map shows: a place, the folders opened from it, and what was chosen along the way. It outlives the page.
@MainActor
final class StorageMapModel: ObservableObject {
    let actions: SystemActions
    private var demo: Bool { actions.isDemo }

    /// Where the map starts, then each folder opened from there. Empty before the first measure.
    @Published private(set) var path: [URL] = []
    @Published private(set) var nodes: [SpaceNode] = []
    @Published private(set) var loading = false
    /// How many of the folder's items have been measured, out of how many.
    @Published private(set) var progress = 0.0
    /// The block that is explained beside the map.
    @Published var picked: URL?
    /// Chosen items from every folder visited, with their sizes.
    @Published var marked: [URL: Int64] = [:]
    /// Why each item listed so far takes room, kept across folders so the review can show it too.
    @Published private(set) var reasons: [URL: SpaceReason] = [:]
    /// Those looked into, with a reason or not: nothing can be chosen before.
    private var explained: Set<URL> = []
    private var explaining: Task<Void, Never>?
    @Published private(set) var drives: [SystemMonitor.Drive] = []
    @Published private(set) var removing = false
    @Published var appsToQuit: [NSRunningApplication] = []
    private var toRemove: [URL] = []
    private var task: Task<Void, Never>?
    /// What the demo's "removal" took off its fictional disk.
    private var demoRemoved: Set<URL> = []
    /// Answered "Measure Again" in the demo: its folder waiting for permission is sized.
    private var demoAnswered = false
    var onDone: ((ActionReport, @escaping @MainActor () -> Void) -> Void)?

    init(actions: SystemActions) { self.actions = actions }

    var home: URL { demo ? SpaceLensDemo.home : Paths.home }
    var root: URL? { path.first }
    var folder: URL? { path.last }
    /// Outside the home folder the map only reads: `Executor` would refuse the removal anyway.
    var isReadOnly: Bool {
        guard let root = root?.standardizedFileURL.path else { return false }
        let home = home.standardizedFileURL.path
        return root != home && !root.hasPrefix(home + "/")
    }
    var pickedNode: SpaceNode? { picked.flatMap { url in nodes.first { $0.url == url } } }
    var total: Int64 { nodes.reduce(0) { $0 + $1.size } }
    /// Some of it could not be read, so the total is a minimum.
    var isPartial: Bool { nodes.contains { $0.isUnmeasured || $0.state == .partial } }
    var markedSize: Int64 { marked.values.reduce(0, +) }

    // MARK: Going around

    func start(at root: URL) {
        marked = [:]
        open([root])
    }

    func open(_ path: [URL]) {
        self.path = path
        picked = nil
        measure()
    }

    func enter(_ node: SpaceNode) { if node.isDirectory, !node.isUnmeasured { open(path + [node.url]) } }
    func up() { if path.count > 1 { open(Array(path.dropLast())) } }

    /// The name the Finder gives it.
    func name(_ url: URL) -> String {
        if url == home { return String(localized: "Home Folder") }
        guard !demo else { return SpaceLensDemo.name(of: url) }
        if let known = names[url.path] { return known }
        let name = FileManager.default.displayName(atPath: url.path)
        names[url.path] = name
        return name
    }
    /// By path. Every block asks for its name on every redraw, and the Finder's names are read from the disk.
    private var names: [String: String] = [:]
    private var naming: Task<Void, Never>?

    /// Reads the names of a folder's items off the main thread, for the blocks to find them there.
    private func readNames(in folder: URL) async {
        let read = await readInBackground { SpaceLens.names(in: folder) }
        if let read { names.merge(read) { _, new in new } }
    }

    // MARK: Measuring

    func measureAgain() { demoAnswered = true; measure() }

    func measure() {
        task?.cancel(); naming?.cancel()
        guard let dir = folder else { return }
        loading = true; nodes = []; progress = 0
        if demo, !Motion.reduced || !demoRemoved.isEmpty { nodes = [] }
        // On its own: the map does not wait for the names, a block reads its own until they are there.
        if !demo { naming = Task { await readNames(in: dir) } }
        task = Task {
            if demo {
                let count = SpaceLensDemo.children(of: dir, removed: demoRemoved).count
                for await partial in SpaceLensDemo.childrenProgressively(of: dir, removed: demoRemoved, answered: demoAnswered) { take(partial, of: count) }
            } else {
                let count = await readInBackground { Paths.children(dir, hidden: true).count } ?? 0
                for await partial in SpaceLens.childrenProgressively(of: dir) { take(partial, of: count) }
            }
            guard !Task.isCancelled else { return }
            loading = false; progress = 1
            await explain()
        }
    }

    private func take(_ partial: [SpaceNode], of count: Int) {
        guard !Task.isCancelled else { return }
        nodes = partial
        // One folder can wait minutes for an answer to macOS. The others are ready to be looked at.
        if partial.count >= count, partial.contains(where: { $0.state == .waitingForPermission }) { loading = false }
        if explaining == nil { explaining = Task { await explain(); explaining = nil } }
        progress = min(Double(partial.count) / Double(max(count, 1)), 1)
    }

    /// The reason of each item, found off the main thread: it reads dates and asks Spotlight.
    private func explain() async {
        let missing = nodes.filter { !explained.contains($0.url) }.prefix(300), demo = demo
        guard !missing.isEmpty else { return }
        let found = await readInBackground { missing.compactMap { n in (demo ? SpaceLensDemo.reason(for: n) : SpaceLens.reason(for: n)).map { (n.url, $0) } } }
        guard let found else { return }
        explained.formUnion(missing.map(\.url))
        animate(Motion.fade) { for (url, reason) in found { reasons[url] = reason } }
    }

    func readDrives() async {
        if demo { drives = [SystemMonitor.Drive(url: SpaceLensDemo.drive, name: SpaceLensDemo.name(of: SpaceLensDemo.drive), total: 1_000_000_000_000, available: 258_000_000_000, format: "APFS", isDiskImage: false)] }
        else if let found = await readInBackground({ SystemMonitor.externalDrives() }) { drives = found }
    }

    // MARK: Choosing and removing

    func protection(_ url: URL) -> SpaceLens.Protection { SpaceLens.protection(of: url, home: home) }

    /// What another tool looks after is left to it, and what macOS needs is never offered.
    func canMark(_ node: SpaceNode) -> Bool {
        guard !isReadOnly, !node.isUnmeasured, explained.contains(node.url), protection(node.url) != .essential else { return false }
        switch reasons[node.url]?.kind {
        case .managed, .system: return false
        case .rebuilds, .unused, .yours, .cloud, nil: return true
        }
    }

    func toggleMark(_ node: SpaceNode) {
        guard canMark(node) else { return }
        marked[node.url] = marked[node.url] == nil ? node.size : nil
    }

    /// What is chosen, read again: a file gone since is taken off before the question is asked.
    func reviewed() async -> [(URL, Int64)] {
        if !demo {
            let urls = Array(marked.keys)
            if let gone = await readInBackground({ urls.filter { !Paths.exists($0) } }) { for url in gone { marked[url] = nil } }
        }
        return marked.map { ($0.key, $0.value) }.sorted { ($0.1, $1.0.path) > ($1.1, $0.0.path) }
    }

    /// Asks to quit the apps holding the items first.
    func remove(_ urls: [URL]) {
        let apps = actions.openApps(holding: urls)
        toRemove = urls
        if apps.isEmpty { trash(urls) } else { appsToQuit = apps }
    }

    func continueAfterQuitting() { appsToQuit = []; trash(toRemove) }

    /// Moves them to the Trash through the executor, which also refuses anything outside the home folder.
    private func trash(_ urls: [URL]) {
        guard !isReadOnly, !removing else { return }
        let items = urls.map { url -> ResultItem in
            var item = ResultItem(title: name(url), size: marked[url], url: url, action: .trash(url))
            item.category = "space-lens"
            return item
        }
        removing = true
        Task {
            let report = await actions.run(items)
            if !demo { RemovalLog.record(report); Sounds.cleanupFinished() }
            for item in report.succeeded { if let url = item.url { marked[url] = nil; if demo { demoRemoved.insert(url) } } }
            removing = false
            picked = nil
            measure()
            onDone?(report) { self.putBack(report.moved) }
        }
    }

    var onPutBack: ((PutBackReport) -> Void)?

    private func putBack(_ moves: [TrashMove]) {
        Task {
            let result = await actions.putBack(moves)
            demoRemoved = []
            measure()
            onPutBack?(result)
        }
    }

    // MARK: Demo

    func demoShow(_ stage: DemoStage) {
        let start = stage.mapDrive ? SpaceLensDemo.drive : home
        path = [start] + stage.mapPath.indices.map { i in stage.mapPath[...i].reduce(start) { $0.appendingPathComponent($1) } }
        loading = stage.mapMeasuring; progress = 0.62
        let all = SpaceLensDemo.children(of: path.last!)
        nodes = stage.mapMeasuring ? [] : all
        reasons = Dictionary(all.compactMap { n in SpaceLensDemo.reason(for: n).map { (n.url, $0) } }, uniquingKeysWith: { a, _ in a })
        explained = Set(all.map(\.url))
        picked = stage.mapPicked.map { path.last!.appendingPathComponent($0) }
        let sizes = ["Movies/wedding-2023.mov": 14.2, "Developer/shop-web/node_modules": 6.9, "Downloads/Installer.dmg": 1.8, "Developer/experiments": 5.7]
        marked = Dictionary(uniqueKeysWithValues: stage.mapMarked.map { (home.appendingPathComponent($0), Demo.gigabytes(sizes[$0] ?? 1)) })
        drives = [SystemMonitor.Drive(url: SpaceLensDemo.drive, name: SpaceLensDemo.name(of: SpaceLensDemo.drive), total: 1_000_000_000_000, available: 258_000_000_000, format: "APFS", isDiskImage: false)]
    }
}

extension SpaceReason.Kind {
    /// How a block of the map looks: the colours of the disk bar, by what can be done about it.
    var look: (fill: Swatch.Kind, text: Color) {
        switch self {
        case .rebuilds: (.solid, .white)
        case .unused: (.stripes, DS.stripeText)
        case .managed: (.color(DS.s2), .white)
        case .yours, .cloud: (.color(DS.s4), DS.onLight)
        case .system: (.color(DS.s5), .white)
        }
    }

    /// What to make of it, in a sentence.
    var hint: String {
        switch self {
        case .rebuilds: String(localized: "Its app or its tool can make it again, sometimes with a download. Look inside if you are not sure.")
        case .unused: String(localized: "Probably no longer needed. Only you can tell if it still serves.")
        case .managed: String(localized: "TidyMac does not touch it directly: the tool that looks after it does it better.")
        case .yours: String(localized: "It is yours. TidyMac will never tick it for you.")
        case .cloud: String(localized: "It is yours, and shared with your other devices.")
        case .system: String(localized: "TidyMac does not offer to remove it.")
        }
    }
}
