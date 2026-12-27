import SwiftUI
import TidyCore

/// What System Data holds, measured part by part, and what can be done about each.
@MainActor
final class SystemDataModel: ObservableObject {
    private let demo: Bool
    /// The last measurement, shown at once when the page opens again while a new one runs.
    private static var last: [SystemData.Entry] = []
    @Published private(set) var entries: [SystemData.Entry]
    @Published private(set) var measuring = false

    init(demo: Bool) {
        self.demo = demo
        entries = demo ? Demo.systemData : Self.last
    }

    func measure() async {
        guard !demo else { return }
        measuring = true
        for await measured in SystemData.measure() { animate(Motion.gauge) { entries = measured }; Self.last = measured }
        measuring = false
    }

    struct Row: Identifiable {
        let id: String
        let title: String, short: String, detail: String
        /// Nil when no size can be known.
        let bytes: Int64?
        let color: Color, text: Color
        /// Names and sizes under the detail.
        var parts: [(String, String)] = []
        var button: String?
        var action: () -> Void = {}
    }

    /// The parts with a size, the largest first, then those without one. What is left of `total` comes at the top: macOS, and
    /// what apps keep in the Library.
    func rows(total: Int64, found: [ResultItem], app: AppState) -> [Row] {
        let known = SystemData.without(found, in: entries, home: demo ? SpaceLensDemo.home : Paths.home).filter { $0.size == nil || $0.size! >= SystemData.minimumSize }
        var left = total
        var out: [Row] = []
        let colors: [(Color, Color)] = [(DS.s1, .white), (DS.s2, .white), (DS.s3, DS.onLight), (DS.s4, DS.onLight)]
        for entry in known.sorted(by: { ($0.size ?? -1) > ($1.size ?? -1) }) {
            // The parts cannot add up to more than the whole: files may be shared, or have changed between two readings.
            let bytes = entry.size.map { min($0, left) }
            left -= bytes ?? 0
            out.append(row(entry, bytes: bytes, colors[out.count % colors.count], app))
        }
        out.insert(Row(id: "rest", title: String(localized: "macOS and data of your apps"), short: "macOS",
                       detail: measuring ? String(localized: "Measuring…") : String(localized: "The system, its updates, and what apps file in your Library."), bytes: max(left, 0), color: DS.s5, text: .white,
                       button: String(localized: "View in the Map")) { app.openStorageMap(at: Paths.library) }, at: 0)
        return out
    }

    private func row(_ e: SystemData.Entry, bytes: Int64?, _ color: (Color, Color), _ app: AppState) -> Row {
        func make(_ title: String, _ short: String, _ detail: String, parts: [(String, String)] = [], button: String? = nil, action: @escaping () -> Void = {}) -> Row {
            Row(id: e.id, title: title, short: short, detail: bytes == nil && e.kind != .snapshots ? String(localized: "Size needs Full Disk Access") : detail, bytes: bytes,
                color: color.0, text: color.1, parts: parts, button: button, action: action)
        }
        let review = String(localized: "Review")
        switch e.kind {
        case .snapshots:
            return make(String(localized: "Time Machine snapshots"), String(localized: "Snapshots"),
                        e.count == 0 ? String(localized: "None on this Mac right now") : String(localized: "\(e.count) local snapshots. macOS removes them when space runs low."),
                        button: e.removable == 0 ? nil : String(localized: "Manage")) { app.openTool("timeMachineSnapshot") }
        case .appleIntelligence:
            return make("Apple Intelligence", "Apple Intelligence", String(localized: "Its models, by Apple's figures. macOS frees them when Apple Intelligence is turned off."),
                        parts: e.models.filter { $0.bytes > 0 }.map { (Self.title($0.kind), formatSize($0.bytes)) }, button: String(localized: "Open System Settings")) { app.actions.open(SettingsPane.appleIntelligence) }
        case .caches:
            return make(String(localized: "Caches and logs"), String(localized: "Caches"), String(localized: "Apps make them again when needed."), button: review) { app.openTool("systemJunk") }
        case .developer:
            return make(String(localized: "Developer files"), String(localized: "Development"), String(localized: "Simulators, SDKs and Docker's disk."), button: review) { app.openTool("developerJunk") }
        case .localModels:
            return make(String(localized: "Downloaded AI models"), String(localized: "AI models"), String(localized: "Models downloaded with Ollama, LM Studio or Hugging Face tools."), button: review) { app.openTool("aiClutter") }
        case .deviceFiles:
            return make(String(localized: "iPhone and iPad files"), "iPhone", String(localized: "Local backups and update files of your devices."), button: review) { app.openTool("deviceFiles") }
        case .swap:
            return make(String(localized: "Swap and sleep image"), String(localized: "Swap"), String(localized: "Depends on the apps you have open. A restart gives part of it back."), button: String(localized: "Restart...")) { app.sheet = .restart }
        }
    }

    private static func title(_ kind: AppleModels.Kind) -> String {
        switch kind {
        case .core: String(localized: "Core Apple Intelligence models")
        case .image: String(localized: "Image generation models")
        case .code: String(localized: "Code completion models")
        case .photosCleanUp: String(localized: "Photos Clean Up models")
        case .spatialPhotos: String(localized: "Spatial Photos models")
        }
    }
}

/// System Data cut in its parts, in the bar.
struct SystemDataBar: View {
    let rows: [SystemDataModel.Row]
    @Binding var hovered: String?

    var body: some View {
        GeometryReader { geo in
            let sized = rows.filter { ($0.bytes ?? 0) > 0 }
            let placed = DiskLayout.place(sized.map { .init(id: $0.id, bytes: $0.bytes ?? 0) })
            ZStack(alignment: .topLeading) {
                DS.window
                ForEach(Array(zip(sized, placed)), id: \.0.id) { row, place in
                    let width = max(place.width * geo.size.width - 2, 1)
                    Rectangle().fill(row.color)
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 0) { Text(row.short).font(DS.Text.label); Text(formatSize(row.bytes ?? 0)).font(DS.Text.badge) }
                                .foregroundStyle(row.text).fixedSize().padding(.leading, 8).padding(.bottom, 7)
                                .opacity(width > max(56, CGFloat(row.short.count) * 6.4 + 14) ? 1 : 0)
                        }
                        .frame(width: width, height: DS.Size.bar).clipShape(RoundedRectangle(cornerRadius: 3))
                        .opacity(hovered == nil || hovered == "system" || hovered == "sys:" + row.id ? 1 : 0.4)
                        .offset(x: place.start * geo.size.width)
                        .onHover { hovered = $0 ? "sys:" + row.id : nil }
                        .accessibilityElement().accessibilityLabel(Text(verbatim: "\(row.title), \(formatSize(row.bytes ?? 0))"))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Size.barRadius, style: .continuous))
            .animation(Motion.animation(Motion.fade), value: hovered)
        }
    }
}

/// The same parts as rows: what each is, and where to deal with it.
struct SystemDataList: View {
    @ObservedObject var app: AppState
    @ObservedObject var model: SystemDataModel
    let rows: [SystemDataModel.Row]
    @Binding var hovered: String?

    var body: some View {
        Scroller {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        if i > 0 { Hairline() }
                        line(row)
                    }
                }
                .card()
                if let space = app.disk.purgeable, space > 0 {
                    Text("\(formatSize(space)) of the disk is purgeable: macOS clears it by itself when space runs low, and already counts it as free.")
                        .font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 640, alignment: .leading).padding(.horizontal, 4).padding(.top, 10)
                }
            }
            .pageMargins(top: 2)
        }
    }

    private func line(_ row: SystemDataModel.Row) -> some View {
        HStack(spacing: 13) {
            Swatch(kind: .color(row.color)).opacity(row.bytes == nil ? 0 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title).font(DS.Text.strong)
                Text(row.parts.isEmpty ? row.detail : row.parts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(2)
                    .help(row.detail)
            }
            Spacer(minLength: 8)
            if let button = row.button { Button(button, action: row.action).buttonStyle(.small) }
            Text(row.bytes.map(formatSize) ?? "").font(DS.Text.figure).rolls(row.bytes).frame(width: 74, alignment: .trailing)
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 8).frame(minHeight: 54)
        .hoverRow()
        .opacity(hovered == nil || hovered == "sys:" + row.id ? 1 : 0.4)
        .onHover { hovered = $0 ? "sys:" + row.id : nil }
        .animation(Motion.animation(Motion.fade), value: hovered)
        .accessibilityElement(children: .contain)
    }
}
