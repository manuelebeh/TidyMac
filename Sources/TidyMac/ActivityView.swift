import AppKit
import SwiftUI
import TidyCore

/// History: what TidyMac has done for the Mac so far. Mac Health and recommendations live on the Overview.
/// A scrolling page of cards in two rows: storage and time, security and recent runs.
struct ActivityScreen: View {
    @ObservedObject var app: AppState
    @State private var summary: ActivitySummary
    @State private var recent: [History.Entry]
    @State private var receipts: [Receipt]
    @State private var putBackResult: PutBackReport?

    init(app: AppState) {
        self.app = app
        // `--demo`: a made-up History, already loaded so that a still picture has it.
        let entries = app.demo ? HistoryDemo.entries() : nil
        _summary = State(initialValue: entries.map { ActivitySummary($0) } ?? ActivitySummary())
        _recent = State(initialValue: entries.map { Array($0.suffix(6).reversed()) } ?? [])
        _receipts = State(initialValue: app.demo ? HistoryDemo.receipts() : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenHeader(title: String(localized: "History"),
                         subtitle: summary.since.map { String(localized: "From \($0.formatted(date: .abbreviated, time: .omitted))") }) { EmptyView() }
                .headerPadding()
            // A still picture renders once and has no scrolling: it gets the cards as they are.
            if app.demoSnapshot { cards } else { ScrollView { cards } }
        }
        .task { reload() }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: DS.Space.section) {
            row { storageCard; timeCard }
            row { malwareCard; recentCard }
            if !receipts.isEmpty { receiptsCard }
        }
        .pagePadding()
    }

    /// Two cards side by side, the same height.
    private func row<A: View>(@ViewBuilder _ content: () -> A) -> some View {
        HStack(alignment: .top, spacing: DS.Space.section) { content() }.fixedSize(horizontal: false, vertical: true)
    }

    private func reload() {
        guard !app.demo else { return }
        summary = ActivitySummary()
        recent = Array(History.entries.suffix(6).reversed())
        receipts = Array(Receipts.all().prefix(6))
    }

    private var receiptsCard: some View {
        HistoryCard(title: String(localized: "Receipts"), symbol: "doc.text",
                    info: String(localized: "What your last 50 runs removed. What is still in the Trash can be put back; what was deleted cannot. Older runs stay in the history, without Put Back.")) {
            VStack(spacing: 0) {
                ForEach(Array(receipts.enumerated()), id: \.element.id) { i, receipt in
                    receiptRow(receipt)
                    if i < receipts.count - 1 { Divider().padding(.vertical, 10) }
                }
                if let putBackResult { PutBackSummary(result: putBackResult).padding(.top, 10) }
            }
        }
    }

    private func receiptRow(_ receipt: Receipt) -> some View {
        let names = receipt.moves.map(\.title) + receipt.deleted.map { ($0 as NSString).lastPathComponent }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(receipt.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 13, weight: .medium))
                Text(names.prefix(3).joined(separator: ", ")).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !receipt.waiting.isEmpty {
                Button("Put Back") { putBack(receipt) }.help(receipt.waiting.map(\.original).prefix(10).joined(separator: "\n"))
            }
            // A still picture cannot draw a button, and a made-up receipt has nothing to export.
            if !app.demo { Button("Export...") { export(receipt) } }
        }
    }

    private func putBack(_ receipt: Receipt) {
        let moves = receipt.waiting
        Task {
            putBackResult = await Task.detached { PutBack.run(moves) }.value
            reload()
        }
    }

    private func export(_ receipt: Receipt) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "TidyMac-\(receipt.date.formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Receipts.export(receipt, to: url) } catch { NSAlert(error: error).runModal() }
    }

    // MARK: Row 1: storage and time

    private static func color(_ part: ActivityCategory.Storage) -> Color {
        switch part {
        case .systemJunk: Module.cleanup.tint
        case .applications: Module.applications.tint
        case .personalFiles: Module.clutter.tint
        }
    }

    private var storageCard: some View {
        HistoryCard(title: String(localized: "Removed with TidyMac"), symbol: "internaldrive.fill",
                    info: String(localized: "The size of everything you remove with TidyMac, from junk files to uninstalled apps. What went to the Trash takes up space until you empty it. Freed space is what the disk was measured to gain after a deletion, so it can be lower.")) {
            if summary.removed == 0 {
                CardEmpty(message: String(localized: "Clean up storage and see what you removed add up."),
                          action: String(localized: "Go to the Overview")) { app.module = .smartCare }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.item) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(formatSize(summary.removed)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                        Delta(text: String(localized: "+\(formatSize(summary.removedThisMonth)) this month"))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(whereItWent, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(.secondary) }
                    }
                    let total = max(Double(summary.removed), 1)
                    UsageBar(segments: summary.removedBy.filter { $0.1 > 0 }.map { .init(fraction: Double($0.1) / total, color: Self.color($0.0)) }, height: 8)
                    VStack(spacing: 8) {
                        ForEach(summary.removedBy, id: \.0) { part, bytes in
                            HStack(spacing: 8) {
                                Circle().fill(Self.color(part)).frame(width: 8, height: 8)
                                Text(part.title).font(.system(size: 12.5))
                                Spacer()
                                Text(formatSize(bytes)).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }


    private var timeCard: some View {
        HistoryCard(title: String(localized: "Total Time Saved"), symbol: "stopwatch.fill",
                    info: String(localized: "TidyMac estimates the time you’ve saved by skipping manual Mac maintenance: figuring out what to remove, where to find it, and removing it. Each cleanup, including Full Scan, adds to your total here.")) {
            if summary.minutesSaved == 0 {
                CardEmpty(message: String(localized: "Start using TidyMac to see your recent time saved."),
                          action: String(localized: "Go to the Overview")) { app.module = .smartCare }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.item) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ActivitySummary.format(minutes: summary.minutesSaved)).font(.system(size: 30, weight: .semibold))
                        Delta(text: String(localized: "+\(ActivitySummary.format(minutes: summary.minutesThisMonth)) this month"))
                    }
                    Text(summary.timeSavedHint).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Saved by Activity").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(summary.savedBy.prefix(3), id: \.0) { c, m in
                            HStack {
                                Text(c.title).font(.system(size: 12.5)).lineLimit(1)
                                Spacer()
                                Text(ActivitySummary.format(minutes: m)).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Row 2: security and recent runs

    private var malwareCard: some View {
        HistoryCard(title: String(localized: "Background Item Checks"), symbol: "hand.raised.fill",
                    info: String(localized: "TidyMac counts how many background items were checked and how many looked suspicious - whether through Full Scan, Privacy & Security or the Suspicious Background Items tool.")) {
            if summary.malwareScans == 0 {
                CardEmpty(message: String(localized: "No scans yet. It’s time to protect your Mac."),
                          action: String(localized: "Go to Privacy & Security")) { app.module = .protection }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.item) {
                    Text("\(summary.itemsScanned) items").font(.system(size: 30, weight: .semibold))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Check History").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                        factRow("magnifyingglass", String(localized: "\(summary.malwareScans) scans run"))
                        factRow(summary.threatsFound == 0 ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                                summary.threatsFound == 0 ? String(localized: "Nothing suspicious found") : String(localized: "\(summary.threatsFound) suspicious items found"),
                                tint: summary.threatsFound == 0 ? DS.safe : DS.caution)
                        if let d = summary.lastMalwareScan {
                            factRow("clock", String(localized: "Last scan \(RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date()))"))
                        }
                    }
                }
            }
        }
    }

    private func factRow(_ symbol: String, _ text: String, tint: Color = .secondary) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tint).frame(width: 16)
            Text(text).font(.system(size: 12.5))
        }
    }

    private var recentCard: some View {
        HistoryCard(title: String(localized: "Recent Activity"), symbol: "clock.arrow.circlepath",
                    info: String(localized: "Your latest runs, with the time each one saved.")) {
            if recent.isEmpty {
                CardEmpty(message: String(localized: "What you do with TidyMac will show up here."),
                          action: String(localized: "See All Tools")) { app.module = .myTools }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.offset) { i, e in
                        entryRow(e)
                        if i < recent.count - 1 { Divider().padding(.vertical, 13) }
                    }
                }
            }
        }
    }

    /// What became of the total, leaving out what did not happen.
    private var whereItWent: [String] {
        var lines: [String] = []
        if summary.trashed > 0 { lines.append(String(localized: "\(formatSize(summary.trashed)) moved to the Trash")) }
        if summary.deleted > 0 { lines.append(String(localized: "\(formatSize(summary.deleted)) deleted")) }
        if summary.evicted > 0 { lines.append(String(localized: "\(formatSize(summary.evicted)) kept only in iCloud")) }
        if summary.unsplit > 0 { lines.append(String(localized: "\(formatSize(summary.unsplit)) removed before the two were counted apart")) }
        if summary.reclaimed > 0 { lines.append(String(localized: "\(formatSize(summary.reclaimed)) of disk space freed")) }
        return lines
    }

    private func entryRow(_ e: History.Entry) -> some View {
        let scan = e.scanned != nil
        let parts = (e.categories ?? [:]).compactMap { k, v in ActivityCategory(rawValue: k).map { ($0, v.bytes) } }.sorted { $0.1 > $1.1 }
        let title: String = scan ? ActivityCategory.malwares.title
            : parts.first.map { parts.count > 1 ? "\($0.0.title) +\(parts.count - 1)" : $0.0.title } ?? String(localized: "\(e.items) items done")
        let result: String = scan
            ? ((e.threats ?? 0) == 0 ? String(localized: "Nothing suspicious found") : String(localized: "\(e.threats ?? 0) suspicious items found"))
            : e.removed > 0 ? formatSize(e.removed) : String(localized: "\(e.items) items done")
        return HStack(spacing: 12) {
            IconChip(symbol: scan ? "hand.raised.fill" : "sparkles", tint: scan ? Module.protection.tint : Module.cleanup.tint, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(e.date.formatted(date: .abbreviated, time: .shortened) + (e.source == "cli" ? " · " + String(localized: "from the Terminal") : ""))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(result).font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1)
                if !scan, e.minutesSaved > 0 {
                    Text(ActivitySummary.format(minutes: e.minutesSaved)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// One History card: a small icon and title on top (with an optional info popover), then its content.
struct HistoryCard<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = DS.glyph
    var info: String? = nil
    var trailing: AnyView = AnyView(EmptyView())
    @ViewBuilder var content: Content
    @State private var showInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.section) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18)
                Text(title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                trailing
                if let info {
                    Button { showInfo = true } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help(info)
                        .popover(isPresented: $showInfo) { Text(info).padding().frame(width: 280) }
                }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(DS.Space.card)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .card()
    }
}

/// What a card shows before there is anything to count: a sentence, and a way to start.
struct CardEmpty: View {
    var symbol: String? = nil
    var tint: Color = DS.glyph
    var title: String? = nil
    let message: String
    var action: String? = nil
    var run: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            if let symbol { IconChip(symbol: symbol, tint: tint, size: 40) }
            if let title { Text(title).font(.system(size: 14, weight: .semibold)) }
            Text(message).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action { Button(action, action: run).buttonStyle(SecondaryButtonStyle()).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 8)
    }
}

struct Delta: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "arrow.up.right").font(.system(size: 12, weight: .medium)).foregroundStyle(DS.safe)
            .help("Monthly change")
    }
}
