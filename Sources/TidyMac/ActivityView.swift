import AppKit
import SwiftUI
import TidyCore

/// History: how much TidyMac removed, week by week or month by month, and a receipt for each run, from which what is still
/// in the Trash can be put back.
struct ActivityScreen: View {
    @ObservedObject var app: AppState
    @State private var entries: [History.Entry] = []
    @State private var receipts: [UUID: Receipt] = [:]
    /// Receipts whose files are no longer in the Trash.
    @State private var emptied: Set<UUID> = []
    @State private var loaded = false
    @State private var period = HistoryChart.Period.week
    /// The bar the receipts are limited to.
    @State private var chosen: Date?
    @State private var open: Date?

    init(app: AppState) {
        self.app = app
        guard app.demo else { return }
        // Already loaded, so that a still picture has it.
        let page = app.stage.noHistory ? (entries: [], receipts: []) : HistoryDemo.page()
        _entries = State(initialValue: page.entries); _loaded = State(initialValue: true)
        _receipts = State(initialValue: Dictionary(uniqueKeysWithValues: page.receipts.map { ($0.id, $0) }))
        _emptied = State(initialValue: Set(page.receipts.filter(\.waiting.isEmpty).map(\.id)))
        _open = State(initialValue: page.entries.dropLast().last?.date)
    }

    private var summary: ActivitySummary { ActivitySummary(entries) }
    private var buckets: [HistoryChart.Bucket] { HistoryChart.buckets(entries, by: period) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: Module.activity.name) { EmptyView() }
            if entries.isEmpty {
                if loaded || app.stillRender {
                    EmptyState(art: .chart, symbol: "clock.arrow.circlepath", title: String(localized: "Nothing yet"),
                               message: String(localized: "What you remove with TidyMac shows up here, with a receipt to put it all back."), actionTitle: String(localized: "Run a Full Scan"), primary: true) { app.scanEverything() }
                        .padding(.bottom, 44).frame(maxHeight: .infinity)
                } else { Spacer() }
            } else {
                Scroller {
                    VStack(alignment: .leading, spacing: 0) {
                        total.padding(.bottom, 12)
                        WeekChart(buckets: buckets, period: period, since: entries.first?.date, chosen: $chosen).padding(.bottom, 8)
                        Text(whereItWent.joined(separator: " · ")).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.bottom, 18)
                        list
                    }
                    .pageMargins(top: 0)
                }
            }
        }
        .task { await reload() }
        .onChange(of: period) { _ in chosen = nil }
    }

    private var total: some View {
        let summary = summary
        return HStack(spacing: 10) {
            Hero(figure: formatSize(summary.removed), detail: summary.since.map { since in
                summary.removedThisMonth > 0 ? String(localized: "removed with TidyMac since \(Self.month(since)), \(formatSize(summary.removedThisMonth)) of it this month")
                    : String(localized: "removed with TidyMac since \(Self.month(since))")
            } ?? "")
            SegmentedPills(label: String(localized: "Period"), choices: [.init(value: .week, title: String(localized: "Weeks")), .init(value: .month, title: String(localized: "Months"))], selection: $period, width: 84)
        }
    }

    static func month(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month(.wide).year())
    }

    /// What became of the total, leaving out what did not happen. Only a deletion can give space back.
    private var whereItWent: [String] {
        let summary = summary
        var lines: [String] = []
        if summary.trashed > 0 { lines.append(String(localized: "\(formatSize(summary.trashed)) moved to the Trash")) }
        if summary.deleted > 0 { lines.append(String(localized: "\(formatSize(summary.deleted)) deleted")) }
        if summary.evicted > 0 { lines.append(String(localized: "\(formatSize(summary.evicted)) kept only in iCloud")) }
        if summary.unsplit > 0 { lines.append(String(localized: "\(formatSize(summary.unsplit)) removed before the two were counted apart")) }
        if summary.reclaimed > 0 { lines.append(String(localized: "\(formatSize(summary.reclaimed)) of disk space freed")) }
        return lines
    }

    // MARK: Receipts

    private var shown: [History.Entry] {
        let newest = Array(entries.reversed())
        guard let chosen, let bucket = buckets.first(where: { $0.start == chosen }) else { return Array(newest.prefix(60)) }
        return newest.filter { bucket.contains($0.date) }
    }

    @ViewBuilder private var list: some View {
        let shown = shown
        HStack(spacing: 10) {
            Text(chosen.map { String(localized: "Receipts, \(WeekChart.name($0, period))") } ?? String(localized: "Receipts")).font(DS.Text.smallStrong).foregroundStyle(DS.sub).accessibilityAddTraits(.isHeader)
            Spacer()
            if chosen != nil { Button("Show All") { animate(Motion.fold) { chosen = nil } }.buttonStyle(LinkButton(small: true)) }
            if !receipts.isEmpty { Button("Export Receipts...") { exportAll() }.buttonStyle(LinkButton(small: true)) }
        }
        .padding(.horizontal, 4).padding(.bottom, 7)
        VStack(spacing: 0) {
            if shown.isEmpty { Text("Nothing removed in this period.").foregroundStyle(DS.sub).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 16) }
            ForEach(Array(shown.enumerated()), id: \.element.date) { i, entry in
                if i > 0 { Hairline() }
                row(entry)
            }
        }
        .card()
    }

    private func row(_ entry: History.Entry) -> some View {
        let receipt = entry.receipt.flatMap { receipts[$0] }, isOpen = open == entry.date
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { animate(Motion.fold) { open = isOpen ? nil : entry.date } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.ter).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.date.formatted(.dateTime.day().month(.wide).hour().minute())).font(DS.Text.strong)
                            Text(Self.what(entry)).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if entry.removed > 0 { Text(formatSize(entry.removed)).font(DS.Text.figure) }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .buttonStyle(RowButton(radius: 0)).accessibilityElement(children: .combine).accessibilityValue(isOpen ? Text("Open") : Text("Folded"))
                state(entry, receipt).frame(minWidth: 112).padding(.leading, 6)
            }
            .padding(.trailing, 14).hoverRow()
            .contextMenu { if let receipt { Button("Export...") { export(receipt) } } }
            if isOpen { details(entry, receipt).padding(.leading, 42).padding(.trailing, 14).padding(.bottom, 12).transition(.opacity) }
        }
    }

    @ViewBuilder private func state(_ entry: History.Entry, _ receipt: Receipt?) -> some View {
        if entry.scanned != nil {
            let threats = entry.threats ?? 0
            StatusTag(text: threats == 0 ? String(localized: "Nothing suspicious") : String(localized: "\(threats) to check"), kind: threats == 0 ? .safe : .caution)
        } else if let receipt {
            if receipt.moves.isEmpty, !app.demo { EmptyView() }
            else if !receipt.moves.isEmpty, receipt.waiting.isEmpty { Text("Put back").font(DS.Text.smallStrong).foregroundStyle(DS.sub) }
            else if emptied.contains(receipt.id) { Text("Trash emptied").font(DS.Text.smallStrong).foregroundStyle(DS.sub).padding(.horizontal, 11).frame(height: DS.Size.small).background(Capsule().fill(DS.fill)) }
            else { Button { putBack(receipt) } label: { Text("Put Back").frame(minWidth: 90) }.buttonStyle(.small) }
        }
    }

    /// "52 items, junk files", with where the run came from when it was not the app.
    static func what(_ e: History.Entry) -> String {
        if let scanned = e.scanned { return String(localized: "Background items, \(scanned) checked") }
        let names = (e.categories ?? [:]).compactMap { k, v in ActivityCategory(rawValue: k).map { ($0, v.bytes) } }.sorted { ($0.1, $1.0.rawValue) > ($1.1, $0.0.rawValue) }.prefix(2).map(\.0.noun).joined(separator: ", ")
        if e.source == "cli" { return names.isEmpty ? String(localized: "\(e.items) items, from the Terminal") : String(localized: "\(e.items) items, \(names), from the Terminal") }
        return names.isEmpty ? String(localized: "\(e.items) items") : String(localized: "\(e.items) items, \(names)")
    }

    private func details(_ entry: History.Entry, _ receipt: Receipt?) -> some View {
        let paths = (receipt.map { $0.moves.map(\.original) + $0.deleted } ?? []).map { Paths.abbreviate(URL(fileURLWithPath: $0.replacingOccurrences(of: "~", with: Paths.home.path))) }
        var lines = Array(paths.prefix(12))
        if paths.count > 12 { lines.append(String(localized: "And \(paths.count - 12) more")) }
        if entry.scanned != nil { lines.append(String(localized: "Agents and daemons of your apps and of your account")) }
        else if receipt == nil { lines.append(String(localized: "TidyMac keeps the receipts of the last 50 cleanups. This one was cleared, its total still counts.")) }
        let parts = [entry.trashed > 0 ? String(localized: "\(formatSize(entry.trashed)) moved to the Trash") : nil, entry.deleted > 0 ? String(localized: "\(formatSize(entry.deleted)) deleted") : nil,
                     entry.evicted > 0 ? String(localized: "\(formatSize(entry.evicted)) kept only in iCloud") : nil, entry.reclaimed.flatMap { $0 > 0 ? String(localized: "\(formatSize($0)) of disk space freed") : nil }].compactMap { $0 }
        if !parts.isEmpty { lines.append(parts.joined(separator: " · ")) }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).lineLimit(2).truncationMode(.middle).textSelection(.enabled) }
        }
        .font(DS.Text.code).foregroundStyle(DS.sub)
    }

    // MARK: Actions

    private func reload() async {
        guard !app.demo else { return }
        entries = History.entries
        if let found = await readInBackground({ () -> ([Receipt], Set<UUID>) in
            let all = Receipts.all()
            // Nothing of the run is left in a Trash: it was emptied since.
            return (all, Set(all.filter { r in !r.waiting.isEmpty && !r.waiting.contains { Paths.exists(URL(fileURLWithPath: $0.trashed)) } }.map(\.id)))
        }) {
            receipts = Dictionary(found.0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }); emptied = found.1
        }
        loaded = true
    }

    private func putBack(_ receipt: Receipt) {
        Task {
            let result = await app.actions.putBack(receipt.waiting)
            app.say(result)
            if app.demo { animate(Motion.fold) { entries.removeAll { $0.receipt == receipt.id } } } else { await reload() }
        }
    }

    private func export(_ receipt: Receipt) {
        guard !app.demo else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.fileName(receipt)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Receipts.export(receipt, to: url) } catch { app.say(error.localizedDescription, caution: true) }
    }

    /// Every receipt shown, one file each, in the folder the person picks.
    private func exportAll() {
        guard !app.demo else { return }
        let list = shown.compactMap { $0.receipt.flatMap { receipts[$0] } }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export")
        guard !list.isEmpty, panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            for receipt in list { try Receipts.export(receipt, to: folder.appendingPathComponent(Self.fileName(receipt))) }
            app.say(String(localized: "\(list.count) receipts saved in \(folder.lastPathComponent)"))
        } catch { app.say(error.localizedDescription, caution: true) }
    }

    private static func fileName(_ receipt: Receipt) -> String {
        "TidyMac-\(receipt.date.formatted(.iso8601.year().month().day()))-\(receipt.id.uuidString.prefix(4)).json"
    }
}

extension ActivityCategory {
    /// What a run removed, inside a sentence.
    var noun: String {
        switch self {
        case .systemJunk: String(localized: "junk files")
        case .mailAttachments: String(localized: "mail attachments")
        case .trashBin: String(localized: "the Trash")
        case .privacyItems: String(localized: "privacy traces")
        case .appPermissions: String(localized: "permissions")
        case .backgroundItems: String(localized: "background items")
        case .loginItems: String(localized: "login items")
        case .maintenanceTasks: String(localized: "maintenance")
        case .leftovers: String(localized: "leftovers")
        case .installers: String(localized: "installers")
        case .applicationsUpdated: String(localized: "app updates")
        case .applicationsUninstalled: String(localized: "apps")
        case .duplicates: String(localized: "duplicates")
        case .largeFiles: String(localized: "large files")
        case .similarImages: String(localized: "similar images")
        case .downloads: String(localized: "downloads")
        case .malwares: String(localized: "background items")
        case .spaceLens: String(localized: "files from Storage Map")
        }
    }
}

/// What was removed each week or month, in stacked bars. The pointer reads a bar, a click limits the receipts to it.
struct WeekChart: View {
    let buckets: [HistoryChart.Bucket]
    let period: HistoryChart.Period
    let since: Date?
    @Binding var chosen: Date?
    @State private var hovered: Date?

    private var read: HistoryChart.Bucket? { (hovered ?? chosen).flatMap { date in buckets.first { $0.start == date } } }

    private struct Part: Identifiable { let id: String; let title: String; let color: Color; let bytes: (HistoryChart.Bucket) -> Int64 }

    private var parts: [Part] {
        let all = [
            Part(id: "junk", title: String(localized: "Junk files"), color: DS.accent, bytes: \.junk), Part(id: "apps", title: String(localized: "Applications"), color: DS.s2, bytes: \.applications),
            Part(id: "files", title: String(localized: "Your files"), color: DS.s3, bytes: \.files), Part(id: "other", title: String(localized: "Other"), color: DS.s4, bytes: \.other),
        ]
        // Runs of old versions did not say what they removed: a part of their own, only when there are some.
        return buckets.contains { $0.other > 0 } ? all : Array(all.prefix(3))
    }

    static func name(_ start: Date, _ period: HistoryChart.Period) -> String {
        period == .month ? start.formatted(.dateTime.month(.wide).year()) : String(localized: "week of \(start.formatted(.dateTime.day().month(.wide)))")
    }

    private func label(_ b: HistoryChart.Bucket) -> String {
        if period == .month { return b.start.formatted(.dateTime.month(.abbreviated)) }
        return b.contains(Date()) ? String(localized: "This week") : b.start.formatted(.dateTime.day().month(.abbreviated))
    }

    var body: some View {
        let read = read
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(read.map { Self.name($0.start, period).capitalizedFirst } ?? (period == .week ? String(localized: "Last 12 weeks") : since.map { String(localized: "Since \(ActivityScreen.month(max($0, buckets.first?.start ?? $0)))") } ?? "")).font(DS.Text.small).foregroundStyle(DS.sub)
                    let total = read?.total ?? buckets.reduce(0) { $0 + $1.total }
                    Text(total == 0 ? String(localized: "Nothing removed") : formatSize(total)).font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit()).rolls(total)
                }
                Spacer()
                ForEach(parts) { part in
                    let bytes = read.map(part.bytes) ?? buckets.reduce(0) { $0 + part.bytes($1) }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 7) { Swatch(kind: .color(part.color), size: 8); Text(part.title).font(DS.Text.small).foregroundStyle(DS.sub) }
                        Text(bytes == 0 ? String(localized: "None") : formatSize(bytes)).font(DS.Text.figure).foregroundStyle(bytes == 0 ? DS.sub : DS.ink).padding(.leading, 15).rolls(bytes)
                    }
                    .frame(minWidth: 104, alignment: .leading)
                }
            }
            .frame(height: 38, alignment: .top)
            chart.frame(height: 170)
        }
        .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 12)
        .card()
    }

    private var chart: some View {
        let scale = HistoryChart.scale(for: buckets.map(\.total).max() ?? 0), largest = buckets.max { $0.total < $1.total }?.start
        let room: CGFloat = 126, foot: CGFloat = 26
        func height(_ bytes: Int64) -> CGFloat { CGFloat(Double(bytes) / Double(scale.top)) * room }
        return ZStack(alignment: .bottomLeading) {
            ForEach([0] + scale.lines, id: \.self) { line in
                Rectangle().fill(DS.line).frame(height: 1).overlay(alignment: .topTrailing) { if line > 0 { Text(formatWhole(line)).font(DS.Text.small).foregroundStyle(DS.sub).fixedSize().offset(y: -17) } }
                    .offset(y: -foot - height(line))
            }
            .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(buckets) { bucket in
                    let on = read?.start == bucket.start, tall = bucket.total > 0 ? max(height(bucket.total), 4) : 0
                    Button { animate(Motion.fold) { chosen = chosen == bucket.start ? nil : bucket.start } } label: {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? DS.fill : .clear)
                            VStack(spacing: 2) {
                                ForEach(parts.reversed().filter { $0.bytes(bucket) > 0 }) { part in Rectangle().fill(part.color).frame(height: max(height(part.bytes(bucket)) - 1, 2)) }
                            }
                            .frame(width: 26, height: tall, alignment: .bottom).clipShape(UnevenCorners(left: 4, right: 4, topOnly: true)).padding(.bottom, foot).opacity(read == nil || on ? 1 : 0.4)
                            if on || (read == nil && bucket.total > 0 && (bucket.start == largest || bucket.start == buckets.last?.start)) {
                                Text(formatSize(bucket.total)).font(DS.Text.figureSmall).fixedSize().padding(.horizontal, 4).background(on ? .clear : DS.card).padding(.bottom, foot + tall + 4)
                            }
                            Text(label(bucket)).font(on ? DS.Text.smallStrong : DS.Text.small).foregroundStyle(on ? DS.ink : DS.sub).lineLimit(1).minimumScaleFactor(0.7).padding(.bottom, 4)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(RowButton())
                    .onHover { hovered = $0 ? bucket.start : (hovered == bucket.start ? nil : hovered) }
                    .accessibilityLabel(Text(verbatim: spoken(bucket))).accessibilityAddTraits(chosen == bucket.start ? .isSelected : [])
                }
            }
            .padding(.trailing, 56)
            .animation(Motion.animation(Motion.gauge), value: buckets)
            .animation(Motion.animation(Motion.hover), value: read?.start)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .contain).accessibilityLabel(Text("What was removed over time"))
    }

    private func spoken(_ b: HistoryChart.Bucket) -> String {
        let name = Self.name(b.start, period)
        guard b.total > 0 else { return "\(name): \(String(localized: "Nothing removed"))" }
        return "\(name): \(formatSize(b.total)). " + parts.filter { $0.bytes(b) > 0 }.map { "\($0.title) \(formatSize($0.bytes(b)))" }.joined(separator: ", ")
    }
}

extension String {
    /// "week of 5 October" at the start of a line.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
