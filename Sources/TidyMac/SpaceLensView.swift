import SwiftUI
import TidyCore

/// Storage Map: intro, then a bubble map of the current folder with a size list beside it.
/// Selections are kept while moving between folders and reviewed together before removal.
struct SpaceLensScreen: View {
    @ObservedObject var app: AppState
    @State private var path: [URL] = []
    @State private var nodes: [SpaceNode] = []
    @State private var loading = false
    /// Selected items from every folder visited, with their sizes.
    @State private var selected: [URL: Int64] = [:]
    @State private var hovered: URL?
    @State private var message: String?
    @State private var moved: [TrashMove] = []
    @State private var putBackResult: PutBackReport?
    @State private var reviewing = false
    /// Chosen in the review sheet, removed once it has closed so that the quit sheet can open.
    @State private var reviewed: [URL] = []
    @State private var pending: PendingRemoval?
    @State private var showLog = false
    @State private var purgeable: Int64?
    @State private var purgeableInfo = false
    @State private var refresh = 0
    /// What the demo's "removal" took off its fictional disk.
    @State private var demoRemoved: Set<URL> = []
    /// Why each item listed so far takes room, kept across folders so the review sheet can show it too.
    @State private var reasons: [URL: SpaceReason] = [:]
    /// Answered "Measure Again" in the demo: its folder waiting for permission is sized.
    @State private var demoAnswered = false
    private let module = Module.spaceLens
    private var home: URL { app.demo ? SpaceLensDemo.home : Paths.home }

    init(app: AppState) {
        _app = ObservedObject(wrappedValue: app)
        // A snapshot renders once, before anything has loaded: start on the demo's home folder, already listed.
        if app.demoSnapshot {
            let nodes = SpaceLensDemo.children(of: SpaceLensDemo.home)
            _path = State(initialValue: [SpaceLensDemo.home])
            _nodes = State(initialValue: nodes)
            _reasons = State(initialValue: Dictionary(nodes.compactMap { n in SpaceLensDemo.reason(for: n).map { (n.url, $0) } },
                                                       uniquingKeysWith: { a, _ in a }))
            _purgeable = State(initialValue: SpaceLensDemo.purgeable)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if path.isEmpty {
                ScreenHeader(title: module.name) { EmptyView() }
                    .headerPadding()
                Spacer(minLength: 0)
                EmptyState(symbol: module.symbol, tint: module.tint, title: nil, message: module.tagline,
                           actionTitle: String(localized: "Scan")) { selected = [:]; message = nil; moved = []; putBackResult = nil; path = [home]; demoAnswered = false } extra: {
                    FeaturePills(features: module.features, tint: module.tint)
                }
                Spacer(minLength: 0)
                Spacer(minLength: 0).frame(height: 40)
            } else {
                map
            }
        }
        .onAppear(perform: takeRequestedPath)
        .onChange(of: app.storageMapPath) { _ in takeRequestedPath() }
        .task(id: "\(path.last?.path ?? "")#\(refresh)") {
            guard let dir = path.last else { return }
            loading = true; nodes = []
            if app.demo {
                purgeable = SpaceLensDemo.purgeable
                for await partial in SpaceLensDemo.childrenProgressively(of: dir, removed: demoRemoved, answered: demoAnswered) { nodes = partial }
            } else {
                if let space = await readInBackground({ SpaceLens.purgeableSpace() }) { purgeable = space }
                for await partial in SpaceLens.childrenProgressively(of: dir) { nodes = partial }
            }
            loading = false
        }
        .task(id: nodes.map(\.url)) {
            let missing = nodes.filter { reasons[$0.url] == nil }.prefix(300)
            let demo = app.demo
            // In a task of its own: the list changes many times while a folder is measured, which cancels this one, and a reason
            // found for a folder holds whatever the list became.
            let found = await Task {
                await readInBackground { missing.compactMap { n in (demo ? SpaceLensDemo.reason(for: n) : SpaceLens.reason(for: n)).map { (n.url, $0) } } }
            }.value
            for (url, reason) in found ?? [] { reasons[url] = reason }
        }
        .sheet(isPresented: $reviewing, onDismiss: { if !reviewed.isEmpty { remove(reviewed); reviewed = [] } }) {
            SpaceLensReviewSheet(items: selected.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }, reasons: reasons, home: home) { reviewed = $0 }
        }
        .sheet(isPresented: $showLog) { RemovalLogSheet() }
        .sheet(item: $pending) { p in
            QuitAppsSheet(apps: p.apps, onContinue: { pending = nil; trash(p.urls) }, onCancel: { pending = nil })
        }
    }

    /// A folder another page asked for (Overview's System Data card); the selection carries over.
    private func takeRequestedPath() {
        guard let requested = app.storageMapPath, !app.demo else { return }
        app.storageMapPath = nil
        message = nil
        path = requested
    }

    var map: some View {
        VStack(alignment: .leading, spacing: DS.Space.item) {
            HStack(spacing: 6) {
                Button { path.removeLast() } label: { Image(systemName: "chevron.left") }.buttonStyle(SecondaryButtonStyle()).help(String(localized: "Back"))
                ForEach(Array(path.enumerated()), id: \.offset) { i, u in
                    Button(i == 0 ? String(localized: "Home") : u.lastPathComponent) { path = Array(path.prefix(i + 1)) }
                        .buttonStyle(.plain).foregroundStyle(.primary.opacity(i == path.count - 1 ? 1 : 0.6))
                    if i < path.count - 1 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                // A folder waiting for permission holds the listing open: its row says so, a spinner would not.
                if loading, !nodes.contains(where: { $0.state == .waitingForPermission }) { ProgressView().controlSize(.small) }
                if let purgeable, purgeable > 0 { purgeableChip(purgeable) }
                let total = formatSize(nodes.reduce(0) { $0 + $1.size })
                Text(nodes.contains { $0.isUnmeasured || $0.state == .partial } ? String(localized: "At least \(total)") : total)
                    .foregroundStyle(.primary.opacity(0.8))
            }
            HStack(spacing: DS.Space.section) {
                list.frame(width: 320)
                bubbles
            }
            HStack {
                if app.demo {
                    Label("Demo: nothing here is real, and nothing is removed.", systemImage: "play.rectangle").font(.callout).foregroundStyle(DS.caution)
                } else {
                    Button("View Log") { showLog = true }.buttonStyle(.plain).foregroundStyle(.primary.opacity(0.8))
                }
                if let message { Text(message).foregroundStyle(.primary.opacity(0.8)) }
                if !moved.isEmpty { Button("Put Back") { putBack() } }
                if let putBackResult { PutBackSummary(result: putBackResult) }
                Spacer()
                let size = selected.values.reduce(0, +)
                Button("Review and Remove \(selected.count) (\(formatSize(size)))") { reviewing = true }
                    .buttonStyle(SecondaryButtonStyle()).disabled(selected.isEmpty)
                    .help("This includes items from all selected folders.")
            }
        }
        .padding(.horizontal, DS.Space.page).padding(.top, DS.Space.headerTop).padding(.bottom, DS.Space.pageBottom)
    }

    func purgeableChip(_ size: Int64) -> some View {
        Button { purgeableInfo = true } label: {
            Label("Purgeable Space: \(formatSize(size))", systemImage: "info.circle").font(.callout)
        }
        .buttonStyle(.plain).foregroundStyle(.primary.opacity(0.8))
        .popover(isPresented: $purgeableInfo) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Purgeable space includes files your macOS marks as safe to remove when storage runs low - like caches, temporary data, and redownloadable content. Clean it in the Performance module.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clean Purgeable Space") { purgeableInfo = false; app.module = .performance }
            }
            .padding().frame(width: 300)
        }
    }

    private var rows: some View {
            VStack(spacing: 2) {
                ForEach(nodes) { n in
                    let protection = SpaceLens.protection(of: n.url, home: home)
                    HStack {
                        if protection == .essential {
                            Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 18)
                                .help("This is an essential system item and it cannot be deleted.")
                        } else {
                            if app.demoSnapshot {
                                // Native toggles come out as "prohibited" signs in a still picture.
                                Image(systemName: "square").foregroundStyle(.secondary).frame(width: 18)
                            } else {
                                Toggle(n.name, isOn: Binding(get: { selected[n.url] != nil }, set: { _ in toggle(n) })).labelsHidden()
                                    .disabled(n.isUnmeasured)
                            }
                        }
                        Image(systemName: n.isDirectory ? "folder.fill" : "doc.fill").foregroundStyle(.primary.opacity(n.isHidden ? 0.5 : 0.9))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(n.name).lineLimit(1).foregroundStyle(.primary.opacity(n.isHidden ? 0.6 : 1))
                            if let note = note(for: n.state) {
                                // The button goes under the note: beside it, it left the note too narrow to read.
                                Text(note).font(.caption2).foregroundStyle(DS.caution).fixedSize(horizontal: false, vertical: true)
                                if n.state == .unreadable {
                                    Button("Allow Access") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettings) }
                                        .buttonStyle(SecondaryButtonStyle()).padding(.top, 3)
                                } else if n.state == .waitingForPermission {
                                    Button("Measure Again") { demoAnswered = app.demo; refresh += 1 }
                                        .buttonStyle(SecondaryButtonStyle()).padding(.top, 3)
                                }
                            } else if let reason = reasons[n.url] {
                                ReasonLine(reason: reason) { tool in app.openTool(tool) }
                            }
                        }
                        if protection == .systemFolder {
                            Text("System folder").font(.caption2).foregroundStyle(DS.caution)
                                .help("This folder is required for the system to operate. It’s not recommended to remove system folders.")
                        }
                        Spacer()
                        if n.sharedBytes > 0 {
                            Image(systemName: "square.on.square").font(.caption).foregroundStyle(.secondary)
                                .help(n.size == 0
                                      ? String(localized: "This item shares all its data with another item, which is the one that counts it.")
                                      : String(localized: "\(formatSize(n.sharedBytes)) of this item's data is shared with another item, which counts it."))
                        }
                        if !n.isUnmeasured {
                            Text(formatSize(n.size)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(hovered == n.url ? DS.selection : Color.clear))
                    .contentShape(Rectangle())
                    .onHover { if $0 { hovered = n.url } }
                    .onTapGesture(count: 2) { if n.isDirectory { path.append(n.url) } }
                }
            }
    }

    var list: some View {
        // A still picture is drawn without scrolling: a scroll view comes out empty in it.
        Group {
            if app.demoSnapshot { rows } else { ScrollView { rows } }
        }
        .padding(8)
        .card()
    }

    /// Why an item has no size, or not all of it.
    private func note(for state: SpaceNode.State) -> String? {
        switch state {
        case .measured: nil
        case .partial: String(localized: "Part of it could not be read")
        case .unreadable: String(localized: "Not readable without Full Disk Access")
        case .waitingForPermission: String(localized: "macOS may be asking for permission to read this folder")
        }
    }

    var bubbles: some View {
        GeometryReader { geo in
            let shown = Array(nodes.filter { $0.size > 0 }.prefix(60))
            let radius = min(geo.size.width, geo.size.height) / 2 - 6
            let packed = SpaceLens.pack(shown.map(\.size), radius: radius)
            ZStack {
                ForEach(Array(zip(shown, packed).enumerated()), id: \.offset) { _, pair in
                    let (n, b) = pair
                    let isSel = selected[n.url] != nil, isHover = hovered == n.url
                    Circle()
                        .fill(module.tint.opacity(isSel ? 0.85 : isHover ? 0.7 : 0.5))
                        .overlay(Circle().stroke(isSel ? Color.white : Color.white.opacity(0.25), lineWidth: isSel ? 2.5 : 1))
                        .overlay {
                            if b.r > 34 {
                                VStack(spacing: 2) {
                                    Text(n.name).font(.system(size: min(13, b.r / 4), weight: .semibold)).lineLimit(1)
                                    Text(formatSize(n.size)).font(.system(size: min(11, b.r / 5)))
                                }
                                .foregroundStyle(.white).padding(.horizontal, 6)
                            }
                        }
                        .frame(width: b.r * 2, height: b.r * 2)
                        .position(x: geo.size.width / 2 + b.x, y: geo.size.height / 2 + b.y)
                        .onHover { if $0 { hovered = n.url } }
                        .onTapGesture(count: 2) { if n.isDirectory { path.append(n.url) } }
                        .onTapGesture { toggle(n) }
                        .help("\(n.name) - \(formatSize(n.size))")
                }
            }
            .animation(Motion.animation(.spring(duration: 0.5)), value: nodes.map(\.url))
        }
    }

    func toggle(_ n: SpaceNode) {
        guard SpaceLens.protection(of: n.url, home: home) != .essential, !n.isUnmeasured else { return }
        selected[n.url] = selected[n.url] == nil ? n.size : nil
    }

    /// Asks to quit the apps holding the reviewed items first.
    func remove(_ urls: [URL]) {
        if app.demo { trash(urls); return }
        let apps = RunningApps.related(to: urls)
        if apps.isEmpty { trash(urls) } else { pending = PendingRemoval(urls: urls, apps: apps) }
    }

    private func putBack() {
        let moves = moved
        Task {
            let result = await Task.detached { PutBack.run(moves) }.value
            moved = []; message = nil; putBackResult = result
            refresh += 1
        }
    }

    /// Moves the reviewed items to the Trash through the executor, which also refuses anything outside the home folder.
    func trash(_ urls: [URL]) {
        // The demo has no disk: the items only leave its list, and nothing is logged or put in the Trash.
        if app.demo {
            demoRemoved.formUnion(urls)
            for u in urls { selected[u] = nil }
            moved = []; putBackResult = nil
            message = String(localized: "Removal complete! \(urls.count) items successfully removed.") + " (demo)"
            refresh += 1
            return
        }
        let items = urls.map { u -> ResultItem in
            var item = ResultItem(title: u.lastPathComponent, size: selected[u], url: u, action: .trash(u))
            item.category = "space-lens"
            return item
        }
        Task {
            let report = await Task.detached { await Executor.run(items) }.value
            RemovalLog.record(report)
            moved = report.moved; putBackResult = nil
            for item in report.succeeded { if let u = item.url { selected[u] = nil } }
            message = report.failed.isEmpty
                ? String(localized: "Removal complete! \(report.succeeded.count) items successfully removed.")
                : String(localized: "Removal failed... Some files were not removed. Please make sure none of your apps are using them and try again.")
            Sounds.cleanupFinished()
            refresh += 1
        }
    }
}

/// One line saying why an item takes room, with the TidyMac tool that deals with it and the owner's command to copy.
struct ReasonLine: View {
    let reason: SpaceReason
    /// nil where there is nowhere to go (the review sheet).
    let open: ((String) -> Void)?

    private var tint: Color {
        switch reason.kind {
        case .rebuilds: DS.safe
        case .unused, .cloud: DS.caution
        case .system, .managed, .yours: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(reason.text).font(.caption2).foregroundStyle(tint).lineLimit(1).truncationMode(.tail)
                .help(reason.command.map { "\(reason.text)\n\(String(localized: "In a terminal:")) \($0)" } ?? reason.text)
            if let tool = reason.tool, let open {
                Button("Open") { open(tool) }.buttonStyle(.plain).font(.caption2).foregroundStyle(Color.accentColor)
            }
            if let command = reason.command {
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) } label: {
                    Image(systemName: "terminal").font(.caption2)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help(String(localized: "Copy the command: \(command)"))
            }
        }
    }
}

private struct PendingRemoval: Identifiable {
    let id = UUID()
    let urls: [URL]
    let apps: [NSRunningApplication]
}

/// "Review files before removal": everything selected across folders, each item can still be unticked.
struct SpaceLensReviewSheet: View {
    let items: [(URL, Int64)]
    var reasons: [URL: SpaceReason] = [:]
    var home: URL = Paths.home
    let remove: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kept: Set<URL> = []

    private var chosen: [(URL, Int64)] { items.filter { !kept.contains($0.0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review files before removal").font(.title2.weight(.semibold))
            Text("This includes items from all selected folders.").font(.callout).foregroundStyle(.secondary)
            List(items, id: \.0) { url, size in
                HStack {
                    Toggle(url.lastPathComponent, isOn: Binding(get: { !kept.contains(url) }, set: { on in if on { kept.remove(url) } else { kept.insert(url) } }))
                        .labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent).lineLimit(1)
                        Text(Paths.abbreviate(url.deletingLastPathComponent())).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let reason = reasons[url] { ReasonLine(reason: reason, open: nil) }
                        if SpaceLens.protection(of: url, home: home) == .systemFolder {
                            Label("This folder is required for the system to operate. It’s not recommended to remove system folders.",
                                  systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(DS.caution)
                        }
                    }
                    Spacer()
                    Text(formatSize(size)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if chosen.contains(where: { SpaceLens.isInCloud($0.0) }) {
                Label("Some selected files are stored in cloud storage. Removing them will permanently delete them from the cloud and all your connected devices.",
                      systemImage: "icloud.fill").font(.callout).foregroundStyle(DS.caution)
            }
            HStack {
                Text("Items go to the Trash.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Remove \(formatSize(chosen.reduce(0) { $0 + $1.1 }))") { dismiss(); remove(chosen.map(\.0)) }
                    .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 600, height: 480)
    }
}

/// Storage Map's "Removal Log".
struct RemovalLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entries = RemovalLog.entries()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Removal Log").font(.title2.weight(.semibold))
            if entries.isEmpty {
                Text("Items you remove with Storage Map are listed here.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(entries) { e in
                    HStack {
                        Image(systemName: e.error == nil ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(e.error == nil ? DS.safe : DS.danger)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Paths.abbreviate(URL(fileURLWithPath: e.path))).lineLimit(1).truncationMode(.middle)
                            Text(e.error ?? e.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(formatSize(e.size)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Clear Log") { RemovalLog.clear(); entries = [] }.disabled(entries.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600, height: 440)
    }
}
