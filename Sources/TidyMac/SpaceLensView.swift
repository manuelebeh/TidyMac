import SwiftUI
import TidyCore

/// Storage Map: a folder as blocks as large as what they weigh, coloured by what can be done about them. A click explains a
/// block, two go in. What is chosen is kept from folder to folder and reviewed together.
struct SpaceLensScreen: View {
    @ObservedObject var app: AppState
    @ObservedObject private var map: StorageMapModel
    @State private var reviewing: [(URL, Int64)]?
    @AppStorage("TidyMac.mapOpened") private var wasOpened = false
    /// The zoom from a folder to another: where the one that grows or shrinks is, and the blocks that leave.
    @State private var zoom: Zoom?
    @State private var zoomed = true

    private struct Zoom { let from: CGRect; let leaving: [MapTile]; let isGoingIn: Bool }

    init(app: AppState) {
        self.app = app
        _map = ObservedObject(wrappedValue: app.map)
        guard app.demo, app.stillRender else { return }
        app.map.demoShow(app.stage)
        if !app.stage.mapMarked.isEmpty { _reviewing = State(initialValue: app.map.marked.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if map.path.isEmpty { intro } else {
                VStack(spacing: 0) {
                    line.frame(height: 34)
                    HStack(spacing: 16) {
                        tiles.frame(maxWidth: .infinity, maxHeight: .infinity)
                        MapPanel(app: app, map: map, enter: enter).frame(width: 262)
                    }
                }
                .padding(.horizontal, DS.Size.margin).padding(.bottom, 28)
            }
        }
        .background { Button("") { goUp() }.keyboardShortcut(.upArrow, modifiers: .command).opacity(0).accessibilityHidden(true) }
        .overlay(alignment: .topTrailing) { review }
        .overlay { if !map.appsToQuit.isEmpty { SheetBackdrop { QuitAppsSheet(apps: map.appsToQuit, onContinue: map.continueAfterQuitting, onCancel: { map.appsToQuit = [] }) } } }
        .animation(Motion.animation(Motion.popover), value: reviewing?.count)
        .onAppear { takeRequestedPath(); if map.path.isEmpty, wasOpened || app.demo, app.storageMapPath == nil, !app.stillRender { map.start(at: map.home) }; app.chosen = map.markedSize }
        .onChange(of: app.storageMapPath) { _ in takeRequestedPath() }
        .onChange(of: map.marked) { _ in app.chosen = map.markedSize }
        .task { await map.readDrives() }
    }

    /// A folder another page asked for; the selection carries over.
    private func takeRequestedPath() {
        guard let requested = app.storageMapPath else { return }
        app.storageMapPath = nil
        wasOpened = true
        map.open(requested)
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: Module.spaceLens.name, subtitle: Module.spaceLens.tagline) {
            if !map.path.isEmpty {
                placeMenu
                if !map.loading {
                    Button { Task { reviewing = await map.reviewed() } } label: {
                        Label(map.marked.isEmpty ? String(localized: "Review and Remove") : String(localized: "Review and Remove \(map.marked.count) (\(formatSize(map.markedSize)))"), systemImage: "trash")
                    }
                    .buttonStyle(.primary).disabled(map.marked.isEmpty || map.removing).help(String(localized: "Items chosen in every folder"))
                }
            }
        }
    }

    private var placeMenu: some View {
        let root = map.root ?? map.home, onDrive = map.drives.contains { $0.url == root }
        return PickButton(label: String(localized: "Where the map starts"), value: onDrive ? map.drives.first { $0.url == root }?.name ?? map.name(root) : map.name(root), symbol: onDrive ? "externaldrive" : "folder", large: true) {
            Button("Home Folder") { map.start(at: map.home) }
            if !map.drives.isEmpty { Section("External Drives") { ForEach(map.drives) { drive in Button(drive.name) { map.start(at: drive.url) } } } }
            Section { Button("Choose a Folder...") { choose() } }
        }
    }

    private func choose() {
        guard !app.demo else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.directoryURL = map.folder
        if panel.runModal() == .OK, let folder = panel.url { map.start(at: folder) }
    }

    private var intro: some View {
        EmptyState(art: .waiting, symbol: "chart.pie", title: String(localized: "Not measured yet"),
                   message: String(localized: "See what takes up space, folder by folder, and what you can do about it. macOS may ask for access to some of them."),
                   actionTitle: String(localized: "Measure My Home Folder"), primary: true) { wasOpened = true; map.start(at: map.home) }
            .padding(.bottom, 44).frame(maxHeight: .infinity)
    }

    // MARK: Path and legend

    private var line: some View {
        HStack(spacing: 4) {
            ForEach(Array(map.path.enumerated()), id: \.offset) { i, url in
                if i > 0 { Text(verbatim: "›").foregroundStyle(DS.sub) }
                let last = i == map.path.count - 1
                Button(map.name(url)) { if !last { go(to: Array(map.path.prefix(i + 1))) } }
                    .buttonStyle(LinkButton(color: last ? DS.ink : DS.accentText, small: true)).padding(.horizontal, 5)
                    .accessibilityAddTraits(last ? .isSelected : [])
            }
            if map.loading, !map.nodes.isEmpty { Spinner(size: 10).padding(.leading, 4) }
            Spacer(minLength: 12)
            HStack(spacing: 14) {
                legend(.solid, String(localized: "Made again"))
                legend(.stripes, String(localized: "No longer used"))
                legend(.color(DS.s2), String(localized: "Managed by a tool"))
                legend(.color(DS.s4), String(localized: "Yours"))
                legend(.color(DS.s5), String(localized: "System"))
            }
            .foregroundStyle(DS.sub).accessibilityElement(children: .combine)
        }
        .font(DS.Text.small).lineLimit(1).padding(.leading, 9)
    }

    private func legend(_ kind: Swatch.Kind, _ text: String) -> some View {
        HStack(spacing: 6) { Swatch(kind: kind); Text(text).fixedSize() }
    }

    // MARK: The map

    private var tiles: some View {
        GeometryReader { geo in
            let size = geo.size
            let layout = MapTile.layout(map.nodes, in: size)
            ZStack(alignment: .topLeading) {
                if map.nodes.isEmpty, map.loading { waiting(size) }
                else if layout.isEmpty, !map.loading {
                    EmptyState(art: .clean, symbol: "chart.pie", title: String(localized: "This folder is empty"), message: String(localized: "It holds nothing that takes up space."),
                               actionTitle: map.path.count > 1 ? String(localized: "Go Up One Level") : nil) { goUp() }
                        .frame(width: size.width, height: size.height).background(DS.fill)
                }
                if let zoom {
                    ForEach(zoom.leaving) { tile in
                        MapBlock(tile: tile, map: map, named: false, enter: {}).placed(zoomed ? (zoom.isGoingIn ? outside(tile.frame, zoom, size) : inside(tile.frame, zoom, size)) : tile.frame)
                            .opacity(zoomed ? 0 : 1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                ForEach(layout) { tile in
                    MapBlock(tile: tile, map: map, named: zoomed, enter: { enter(tile.node) })
                        .placed(zoomed || zoom == nil ? tile.frame : zoom!.isGoingIn ? inside(tile.frame, zoom!, size) : outside(tile.frame, zoom!, size))
                        .opacity(zoomed ? 1 : zoom?.isGoingIn == false ? 0 : 0.2)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: DS.Size.radius, style: .continuous))
            .animation(Motion.animation(Motion.gauge), value: map.nodes.map(\.url))
        }
        .accessibilityElement(children: .contain).accessibilityLabel(Text("Contents of \(map.folder.map(map.name) ?? "")"))
    }

    /// Where a block of the opened folder is while that folder is still one block of its parent.
    private func inside(_ r: CGRect, _ zoom: Zoom, _ size: CGSize) -> CGRect {
        let f = zoom.from
        let sx: CGFloat = f.width / size.width, sy: CGFloat = f.height / size.height
        return CGRect(x: f.minX + r.minX * sx, y: f.minY + r.minY * sy, width: r.width * sx, height: r.height * sy)
    }

    /// Where a block of the parent is once the opened folder fills the map.
    private func outside(_ r: CGRect, _ zoom: Zoom, _ size: CGSize) -> CGRect {
        let f = zoom.from
        let sx: CGFloat = size.width / f.width, sy: CGFloat = size.height / f.height
        return CGRect(x: (r.minX - f.minX) * sx, y: (r.minY - f.minY) * sy, width: r.width * sx, height: r.height * sy)
    }

    private func waiting(_ size: CGSize) -> some View {
        ForEach(Treemap.layout([30, 24, 18, 12, 9, 7, 5, 3], width: size.width, height: size.height), id: \.index) { tile in
            Skeleton(height: max(tile.height - 3, 1), radius: 8).frame(width: max(tile.width - 3, 1)).offset(x: tile.x + 1.5, y: tile.y + 1.5)
        }
    }

    private func enter(_ node: SpaceNode) {
        guard node.isDirectory, !node.isUnmeasured else { return }
        go(to: map.path + [node.url])
    }

    private func goUp() { if map.path.count > 1 { go(to: Array(map.path.dropLast())) } }

    /// The block grows until it fills the map while its neighbours leave, or the other way round.
    private func go(to path: [URL]) {
        let size = mapSize, isGoingIn = path.count > map.path.count
        let leaving = MapTile.layout(map.nodes, in: size), child = isGoingIn ? path.last : map.path[safe: path.count]
        let from = isGoingIn ? leaving.first { $0.id == child }?.frame : nil
        map.open(path)
        guard !Motion.reduced, size.width > 0 else { zoom = nil; zoomed = true; return }
        zoom = Zoom(from: from ?? CGRect(x: size.width * 0.3, y: size.height * 0.3, width: size.width * 0.4, height: size.height * 0.4), leaving: leaving, isGoingIn: isGoingIn)
        zoomed = false
        // The next frame starts from there, and moves to where everything belongs.
        DispatchQueue.main.async { animate(Motion.zoom) { zoomed = true } }
        Task { try? await Task.sleep(nanoseconds: UInt64(Motion.zoomTime * 1_050_000_000)); zoom = nil }
    }

    private var mapSize: CGSize {
        guard let window = NSApp.keyWindow?.contentView?.bounds.size else { return .zero }
        // The sidebar and its line, the margins, the panel and the gap before it; the header, the path and the bottom margin.
        let aside: CGFloat = DS.Size.sidebar + 1 + DS.Size.margin * 2 + 278
        let above: CGFloat = DS.Size.header + 62
        return CGSize(width: window.width - aside, height: window.height - above)
    }

    // MARK: Review

    @ViewBuilder private var review: some View {
        if let items = reviewing {
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001).onTapGesture { reviewing = nil }.accessibilityHidden(true)
                SpaceLensReviewSheet(items: items, reasons: map.reasons, home: map.home, remove: { urls in reviewing = nil; map.remove(urls) }, cancel: { reviewing = nil },
                                     name: map.name, drop: { url in map.marked[url] = nil })
                    .padding(.top, 62).padding(.trailing, DS.Size.margin).pops(UnitPoint(x: 0.86, y: 0))
            }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// One item of a folder and where it is on the map.
struct MapTile: Identifiable {
    var id: URL { node.url }
    let node: SpaceNode
    let frame: CGRect

    /// The sixty largest: the rest would be specks. Pure, but for the names.
    static func layout(_ nodes: [SpaceNode], in size: CGSize) -> [MapTile] {
        let shown = Array(nodes.filter { $0.size > 0 }.prefix(60))
        return Treemap.layout(shown.map(\.size), width: size.width, height: size.height).map { MapTile(node: shown[$0.index], frame: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)) }
    }
}

extension View {
    fileprivate func placed(_ frame: CGRect) -> some View { self.frame(width: max(frame.width, 1), height: max(frame.height, 1)).offset(x: frame.minX, y: frame.minY) }
}

/// A block of the map.
struct MapBlock: View {
    let tile: MapTile
    @ObservedObject var map: StorageMapModel
    let named: Bool
    let enter: () -> Void

    var body: some View {
        let node = tile.node, reason = map.reasons[node.url]
        let kind = reason?.kind ?? .yours, look = kind.look
        let picked = map.picked == node.url, marked = map.marked[node.url] != nil, locked = map.protection(node.url) == .essential && kind == .system
        let size = map.sizeText(node)
        Button { animate(Motion.toggle) { map.picked = node.url } } label: {
            ZStack(alignment: .topLeading) {
                face(look.fill)
                if tile.frame.width > 54, tile.frame.height > 36 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(map.name(node.url)).font(.system(size: 12.5, weight: .semibold))
                        Text(size).font(DS.Text.smallMedium).monospacedDigit()
                    }
                    .lineLimit(1).foregroundStyle(look.text).padding(.leading, 9).padding(.trailing, 6).padding(.top, 7).opacity(named ? 1 : 0)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if marked { CheckMark(state: true).overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(.white, lineWidth: 1)).padding(8) }
                else if locked, tile.frame.width > 70, tile.frame.height > 60 { Image(systemName: "lock").font(.system(size: 11, weight: .medium)).foregroundStyle(look.text.opacity(0.75)).padding(9) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.ink, lineWidth: 2.5).opacity(picked ? 1 : 0))
            .padding(1.5)
        }
        .buttonStyle(RowButton(radius: 8))
        .simultaneousGesture(TapGesture(count: 2).onEnded { enter() })
        .help("\(map.name(node.url)), \(size)")
        .contextMenu { Button("Show in Finder") { map.actions.reveal(node.url) } }
        .accessibilityLabel(Text(verbatim: "\(map.name(node.url)), \(size). \(reason?.text ?? "")"))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityAction(named: Text("Open Folder")) { enter() }
    }

    @ViewBuilder private func face(_ kind: Swatch.Kind) -> some View {
        switch kind {
        case .color(let color): Rectangle().fill(color)
        case .solid: Rectangle().fill(DS.solid)
        case .stripes: StripedFill()
        case .trash, .free: Rectangle().fill(DS.track)
        }
    }
}

extension StorageMapModel {
    /// A folder that was only read in part weighs at least what was read.
    func sizeText(_ node: SpaceNode) -> String {
        node.isUnmeasured ? String(localized: "Not measured") : node.state == .partial ? String(localized: "At least \(formatSize(node.size))") : formatSize(node.size)
    }
}

/// Beside the map: the folder and what it holds, or the block that was clicked, why it is there and what can be done.
struct MapPanel: View {
    @ObservedObject var app: AppState
    @ObservedObject var map: StorageMapModel
    let enter: (SpaceNode) -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if map.loading, map.nodes.isEmpty { measuring } else if let node = map.pickedNode { block(node) } else { folder }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private func title(_ text: String, tag: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(DS.Text.sheet).lineLimit(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if let tag { StatusTag(text: tag, symbol: "lock") }
        }
    }

    private func figure(_ text: String) -> some View {
        Text(text).font(DS.Text.mapHero).kerning(-0.4).lineLimit(1).minimumScaleFactor(0.7).rolls(text).padding(.top, 2).padding(.bottom, 8)
    }

    private var measuring: some View {
        Group {
            title(map.folder.map(map.name) ?? "")
            figure("\(Int(map.progress * 100)) %")
            Text("Measuring…")
            Text(map.folder.map(shortPath) ?? "").font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1).truncationMode(.middle).padding(.top, 8)
        }
    }

    // MARK: The folder

    private var about: String {
        guard let root = map.root, let dir = map.folder else { return "" }
        if dir == map.home { return String(localized: "Everything your home folder holds.") }
        if dir == root, let drive = map.drives.first(where: { $0.url == root }) {
            return drive.format.map { String(localized: "External drive of \(formatSize(drive.total)), \($0) format.") } ?? String(localized: "External drive of \(formatSize(drive.total)).")
        }
        return map.reasons[dir]?.text ?? shortPath(dir)
    }

    @ViewBuilder private var folder: some View {
        title(map.folder.map(map.name) ?? "")
        figure(map.isPartial ? String(localized: "At least \(formatSize(map.total))") : formatSize(map.total))
        Text(about).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        Text(map.isReadOnly ? String(localized: "TidyMac only reads here. To make room, open it in the Finder.") : String(localized: "Pick a block to know what it is and what you can do about it."))
            .font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        Scroller {
            VStack(spacing: 0) { ForEach(map.nodes.prefix(200)) { row($0) } }
        }
        .padding(.horizontal, -10).padding(.top, 14)
        if map.path.count == 1 {
            Hairline().padding(.top, 8)
            let links = map.isReadOnly ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
            links {
                Button("Measure Again") { map.measureAgain() }.buttonStyle(LinkButton(small: true))
                if map.isReadOnly { Button("Show in Finder") { if let root = map.root { app.actions.reveal(root) } }.buttonStyle(LinkButton(small: true)) }
                else { Button("Log") { app.sheet = .removalLog }.buttonStyle(LinkButton(small: true)) }
            }
            .padding(.top, 12)
        }
    }

    private func row(_ node: SpaceNode) -> some View {
        Button { map.picked = node.url } label: {
            HStack(spacing: 9) {
                Swatch(kind: (map.reasons[node.url]?.kind ?? .yours).look.fill)
                Text(map.name(node.url)).lineLimit(1).truncationMode(.middle).opacity(node.isHidden && !app.demo ? 0.75 : 1)
                Spacer(minLength: 6)
                if node.isUnmeasured { Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(DS.caution) }
                else { Text(formatSize(node.size)).font(DS.Text.figureMedium).foregroundStyle(DS.sub) }
            }
            .padding(.horizontal, 10).frame(height: 34).hoverRow(8)
        }
        .buttonStyle(RowButton())
        .accessibilityLabel(Text(verbatim: "\(map.name(node.url)), \(map.sizeText(node))"))
    }

    // MARK: A block

    @ViewBuilder private func block(_ node: SpaceNode) -> some View {
        let reason = map.reasons[node.url], protection = map.protection(node.url)
        title(map.name(node.url), tag: protection == .essential && reason?.kind == .system ? String(localized: "Essential") : nil)
        figure(map.sizeText(node))
        if let reason { Text(sentence(reason.text)).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
        Text(map.isReadOnly ? String(localized: "TidyMac removes nothing here. Open it in the Finder to make room.") : reason?.kind.hint ?? String(localized: "Only you can tell what it is for."))
            .font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        notes(node, protection).padding(.top, 12)
        if let command = reason?.command {
            Text("In a terminal:").font(DS.Text.small).foregroundStyle(DS.sub).padding(.top, 14).padding(.bottom, 5)
            Button { copy(command) } label: {
                HStack(spacing: 8) {
                    Text(command).font(DS.Text.code).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(copied ? String(localized: "Copied") : String(localized: "Copy")).font(DS.Text.smallStrong).foregroundStyle(DS.accentText)
                }
                .padding(.horizontal, 10).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill))
            }
            .buttonStyle(RowButton()).accessibilityLabel(Text("Copy the command: \(command)"))
        }
        Spacer(minLength: 12)
        VStack(spacing: 8) {
            if let tool = reason?.tool, !map.isReadOnly { Button("Open Its Tool") { app.openTool(tool) }.buttonStyle(PillButton(kind: .secondary, wide: true)) }
            if node.isDirectory, !node.isUnmeasured { Button("Open Folder") { enter(node) }.buttonStyle(PillButton(kind: .secondary, wide: true)) }
            if map.isReadOnly { Button("Show in Finder") { app.actions.reveal(node.url) }.buttonStyle(PillButton(kind: .secondary, wide: true)) }
            if map.canMark(node) {
                Button(map.marked[node.url] == nil ? String(localized: "Add to Selection") : String(localized: "Take Off the Selection")) { animate(Motion.toggle) { map.toggleMark(node) } }
                    .buttonStyle(PillButton(kind: .secondary, wide: true))
            }
        }
    }

    /// The reasons are written without a full stop, for the end of a line.
    private func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }

    @ViewBuilder private func notes(_ node: SpaceNode, _ protection: SpaceLens.Protection) -> some View {
        VStack(spacing: 8) {
            switch node.state {
            case .partial:
                NoteBox(text: String(localized: "Part of it could not be read. It is larger than this."), caution: true) { access }
            case .unreadable:
                NoteBox(text: String(localized: "Not readable without Full Disk Access."), caution: true) { access }
            case .waitingForPermission:
                NoteBox(text: String(localized: "macOS may be asking for permission to read this folder."), caution: true) {
                    Button("Measure Again") { map.measureAgain() }.buttonStyle(LinkButton(color: DS.caution, small: true, underlined: true))
                }
            case .measured: EmptyView()
            }
            if protection == .systemFolder {
                NoteBox(text: String(localized: "macOS uses this folder. Removing it is not recommended."), caution: true)
            }
            if map.reasons[node.url]?.kind == .cloud {
                NoteBox(text: String(localized: "Synced with iCloud Drive: what you remove here also goes from your other devices."))
            }
            if node.sharedBytes > 0 {
                NoteBox(text: node.size == 0 ? String(localized: "It shares all its data with another item, which is the one that counts it.")
                        : String(localized: "\(formatSize(node.sharedBytes)) of it is shared with a copy. TidyMac counts them once."))
            }
        }
    }

    private var access: some View {
        Button("Allow Access") { app.actions.open(Permissions.fullDiskAccessSettings) }.buttonStyle(LinkButton(color: DS.caution, small: true, underlined: true))
    }

    private func copy(_ command: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); copied = false }
    }
}

/// Everything chosen across folders, before it goes: a line can still be taken off.
struct SpaceLensReviewSheet: View {
    let items: [(URL, Int64)]
    var reasons: [URL: SpaceReason] = [:]
    var home: URL = Paths.home
    let remove: ([URL]) -> Void
    var cancel: () -> Void = {}
    var name: (URL) -> String = { $0.lastPathComponent }
    /// Told when a line is taken off, so the map forgets it too.
    var drop: (URL) -> Void = { _ in }
    @State private var dropped: Set<URL> = []

    private var chosen: [(URL, Int64)] { items.filter { !dropped.contains($0.0) } }

    var body: some View {
        let chosen = chosen, size = chosen.reduce(0) { $0 + $1.1 }
        ConfirmationBubble(confirmation: Confirmation(
            title: String(localized: "Move \(formatSize(size)) to the Trash?"),
            message: String(localized: "Take off the list what you want to keep. The rest can be put back from the History."),
            rows: chosen.map { url, size in
                .init(id: url.path, symbol: "doc.text", title: name(url), value: formatSize(size)) {
                    animate(Motion.fold) { _ = dropped.insert(url) }
                    drop(url)
                    if dropped.count == items.count { cancel() }
                }
            },
            notes: warnings(chosen.map(\.0)), action: String(localized: "Move to Trash")) { remove(chosen.map(\.0)) }, cancel: cancel, closesFirst: false)
        .onExitCommand(perform: cancel)
    }

    private func warnings(_ urls: [URL]) -> [Confirmation.Note] {
        var notes: [Confirmation.Note] = []
        let system = urls.filter { SpaceLens.protection(of: $0, home: home) == .systemFolder }.map(name)
        if !system.isEmpty { notes.append(.init(text: String(localized: "macOS uses \(system.joined(separator: ", ")). Removing it is not recommended."), caution: true)) }
        if urls.contains(where: { SpaceLens.isInCloud($0) }) {
            notes.append(.init(text: String(localized: "Some of these files are kept in iCloud. They will also go from the cloud and from your other devices."), caution: true))
        }
        return notes
    }
}

/// What was removed from Storage Map, with a way back while it is still in the Trash.
struct RemovalLogSheet: View {
    var close: () -> Void = {}
    var app: AppState?
    @State private var entries: [RemovalLog.Entry] = []
    /// What the receipts can still put back, by where it was.
    @State private var waiting: [String: TrashMove] = [:]

    init(close: @escaping () -> Void = {}, app: AppState? = nil) {
        self.close = close; self.app = app
        let entries = app?.demo == true ? RemovalLog.demo() : RemovalLog.entries()
        _entries = State(initialValue: entries)
        if app?.demo == true, let first = Demo.run([ResultItem(title: "demo", action: .trash(URL(fileURLWithPath: "/Users/demo/x")))]).moved.first {
            _waiting = State(initialValue: Dictionary(uniqueKeysWithValues: entries.prefix(2).map { ($0.path, first) }))
        }
    }

    var body: some View {
        SheetCard(symbol: "clock.arrow.circlepath", title: String(localized: "Removal Log"),
                  message: entries.isEmpty ? String(localized: "Nothing yet. What you remove from Storage Map is listed here.") : String(localized: "What you removed from Storage Map."), width: 520,
                  link: entries.isEmpty ? nil : SheetLink(title: String(localized: "Clear Log")) { if app?.demo != true { RemovalLog.clear() }; animate(Motion.fold) { entries = [] } }) {
            if !entries.isEmpty {
                Group { if entries.count > 6 { Scroller { rows }.frame(height: 330) } else { rows } }.card(radius: 12).padding(.top, 16)
            }
        } buttons: {
            Button("Done", action: close).buttonStyle(.primary).keyboardShortcut(.defaultAction)
        }
        .closesOnEscape(close)
        .task {
            guard app?.demo != true, let moves = await readInBackground({ Receipts.all().flatMap(\.waiting) }) else { return }
            waiting = Dictionary(moves.map { ($0.original, $0) }, uniquingKeysWith: { newest, _ in newest })
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                if i > 0 { Hairline() }
                HStack(spacing: 12) {
                    Image(systemName: entry.error == nil ? "doc.text" : "exclamationmark.triangle").font(.system(size: 14, weight: .medium)).foregroundStyle(entry.error == nil ? DS.sub : DS.caution).frame(width: 17)
                    VStack(alignment: .leading, spacing: 2) {
                        Text((entry.path as NSString).lastPathComponent).font(DS.Text.strong).lineLimit(1).truncationMode(.middle)
                        Text(line(entry)).font(DS.Text.small).foregroundStyle(entry.error == nil ? DS.sub : DS.caution).fixedSize(horizontal: false, vertical: true)
                    }
                    .help(shortPath(URL(fileURLWithPath: entry.path)))
                    Spacer(minLength: 8)
                    Text(formatSize(entry.size)).font(DS.Text.figure).foregroundStyle(DS.sub)
                    if entry.error == nil, let move = waiting[entry.path] { Button("Put Back") { putBack(move, entry) }.buttonStyle(.small) }
                }
                .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 7).frame(minHeight: 50)
            }
        }
    }

    private func line(_ entry: RemovalLog.Entry) -> String {
        if let error = entry.error { return error }
        let date = dayAndTime(entry.date)
        return waiting[entry.path] == nil ? String(localized: "\(date), no longer in the Trash") : date
    }

    private func putBack(_ move: TrashMove, _ entry: RemovalLog.Entry) {
        guard let app else { return }
        Task {
            let result = await app.actions.putBack([move])
            waiting[entry.path] = nil
            app.say(result)
            app.map.measureAgain()
        }
    }

}
