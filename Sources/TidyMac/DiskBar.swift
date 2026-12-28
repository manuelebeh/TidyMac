import SwiftUI
import TidyCore

/// The disk, as one bar: the signature of the window. It shows the whole disk on the Overview and looks closer at the part
/// a page is about. Each block is a button, read by VoiceOver with its size.
struct DiskBar: View {
    struct Block: Identifiable {
        enum Look {
            case plain(Color, text: Color)
            /// Blue: `chosen` (0 to 1) of it is plain, the rest is striped.
            case recoverable(chosen: Double)
            /// Moved to the Trash, still taking up space.
            case trash
            case free
        }
        let id: String
        let title: String
        let bytes: Int64
        let look: Look
        /// Its page, if it leads somewhere.
        var action: (() -> Void)?
        /// Added to its size in the bubble.
        var note: String?
        var isRecoverable: Bool { if case .recoverable = look { true } else { false } }
    }

    let blocks: [Block]
    /// The first and last blocks in view; the whole disk when nil.
    var from: String?
    var to: String?
    /// The recoverable blocks read as one, without names, when the whole disk is shown.
    var joinsRecoverable = true
    @Binding var hovered: String?
    /// Which blocks stay bright while something is hovered.
    var isLit: (Block) -> Bool = { _ in true }
    /// How far a scan is: a line sweeps the bar up to there, and the blue blocks appear behind it.
    var sweep: Double?
    var showsBubble = true

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let placed = DiskLayout.place(blocks.map { .init(id: $0.id, bytes: $0.bytes) }, from: from, to: to)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(blocks, placed)), id: \.0.id) { block, place in
                    segment(block, place, width)
                }
                if let sweep { Sweep(at: sweep) }
            }
            .frame(width: width, height: DS.Size.bar, alignment: .topLeading)
            .background(DS.window)
            .clipShape(RoundedRectangle(cornerRadius: DS.Size.barRadius, style: .continuous))
            .overlay(alignment: .topLeading) { bubble(placed, width) }
        }
        .frame(height: DS.Size.bar)
        .accessibilityElement(children: .contain).accessibilityLabel(Text("Disk"))
    }

    @ViewBuilder private func segment(_ block: Block, _ place: DiskLayout.Placed, _ width: CGFloat) -> some View {
        let joined = joinsRecoverable && block.isRecoverable
        let last = blocks.last { $0.isRecoverable && $0.bytes > 0 }?.id == block.id
        let gap: CGFloat = joined && !last ? 0 : 2
        let full = max(place.width * width, 0), drawn = max(full - gap, block.bytes > 0 ? 1 : 0)
        let named = !joined && fits(block, drawn)
        Button { block.action?() } label: {
            face(block)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(block.title).font(DS.Text.label)
                        Text(formatSize(block.bytes)).font(DS.Text.badge)
                    }
                    .foregroundStyle(text(block)).lineLimit(1).fixedSize()
                    .padding(.leading, 8).padding(.bottom, 7)
                    .opacity(named ? 1 : 0)
                }
                .overlay(alignment: .trailing) {
                    // What the line has not reached yet still looks like the rest of the disk.
                    if let sweep, block.isRecoverable { Rectangle().fill(DS.s5).frame(width: min(max((place.end - sweep) * width, 0), drawn)) }
                }
                .frame(width: drawn, height: DS.Size.bar)
                .clipShape(RoundedRectangle(cornerRadius: joined ? 0 : 3))
        }
        .buttonStyle(RowButton(radius: 3))
        .disabled(block.action == nil)
        .onHover { hovered = $0 ? block.id : (hovered == block.id ? nil : hovered) }
        .opacity(hovered == nil || isLit(block) || sweep != nil ? 1 : 0.32)
        .animation(Motion.animation(Motion.fade), value: hovered)
        .offset(x: place.start * width)
        // Clipping hides what the zoom moved away, over the sidebar for instance, but leaves it under the pointer.
        .allowsHitTesting(place.isInView)
        .accessibilityLabel(Text(verbatim: "\(block.title), \(formatSize(block.bytes))" + (block.note.map { ", \($0)" } ?? "")))
        .accessibilityHidden(!place.isInView || block.bytes == 0)
    }

    /// A name is only written when it fits: the bubble says it otherwise.
    private func fits(_ block: Block, _ width: CGFloat) -> Bool {
        let longest = max(block.title.count, formatSize(block.bytes).count)
        return width > max(50, CGFloat(longest) * 5.5 + 12)
    }

    @ViewBuilder private func face(_ block: Block) -> some View {
        switch block.look {
        case .plain(let color, _): Rectangle().fill(color)
        case .free: Rectangle().fill(DS.track)
        case .trash:
            StripedFill(first: DS.track, second: DS.window, band: 5)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(DS.accent, lineWidth: 1.5))
        case .recoverable(let chosen):
            StripedFill().overlay(alignment: .leading) {
                GeometryReader { geo in
                    Rectangle().fill(DS.solid).frame(width: geo.size.width * min(max(chosen, 0), 1))
                        .animation(Motion.animation(Motion.toggle), value: chosen)
                }
            }
        }
    }

    private func text(_ block: Block) -> Color {
        switch block.look {
        case .plain(_, let text): text
        case .free, .trash: DS.sub
        case .recoverable(let chosen): chosen > 0.99 ? .white : DS.stripeText
        }
    }

    /// The name and size of the block under the pointer, below the bar.
    @ViewBuilder private func bubble(_ placed: [DiskLayout.Placed], _ width: CGFloat) -> some View {
        if showsBubble, sweep == nil, let block = blocks.first(where: { $0.id == hovered && $0.bytes > 0 }), let place = placed.first(where: { $0.id == block.id }), place.isInView {
            let middle = (max(place.start, 0) + min(place.end, 1)) / 2 * width
            Bubble(title: block.title, value: formatSize(block.bytes) + (block.note.map { ", \($0)" } ?? ""))
                .modifier(CenteredAt(x: middle, within: width))
                .offset(y: DS.Size.bar + 5)
                .transition(.opacity).allowsHitTesting(false)
        }
    }

    struct Bubble: View {
        let title: String, value: String
        var body: some View {
            HStack(spacing: 7) {
                Text(title).font(DS.Text.smallStrong).foregroundStyle(DS.ink)
                Text(value).font(DS.Text.smallMedium).monospacedDigit().foregroundStyle(DS.sub)
            }
            .fixedSize().padding(.horizontal, 10).padding(.vertical, 5)
            .floating(radius: 8)
        }
    }

    /// The line that crosses the bar during a scan, and the light behind it.
    private struct Sweep: View {
        let at: Double
        var body: some View {
            GeometryReader { geo in
                LinearGradient(colors: [Color(hex: 0x78AFFF).opacity(0), Color(hex: 0x78AFFF).opacity(0.55)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 170).overlay(alignment: .trailing) { Rectangle().fill(.white).frame(width: 2) }
                    .offset(x: geo.size.width * at - 170)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Centres a view on `x`, kept inside `width`.
struct CenteredAt: ViewModifier {
    let x: CGFloat, width: CGFloat
    init(x: CGFloat, within width: CGFloat) { self.x = x; self.width = width }
    @State private var own: CGFloat = 0
    func body(content: Content) -> some View {
        content.background(GeometryReader { geo in
            Color.clear.onAppear { own = geo.size.width }.onChange(of: geo.size.width) { own = $0 }
        })
        .offset(x: min(max(x - own / 2, 0), max(width - own, 0)))
    }
}

/// The part of the bar Cleanup is about, marked under it.
struct RecoverableBracket: View {
    let start: Double, width: Double
    let size: Int64

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 2) {
                Bracket().stroke(DS.accent, lineWidth: 1.5).frame(width: max(geo.size.width * width - 2, 6), height: 5)
                HStack(spacing: 5) {
                    Text("Recoverable").font(DS.Text.smallStrong)
                    Text(formatSize(size)).font(DS.Text.figureSmall)
                }
                .foregroundStyle(DS.accentText).fixedSize()
            }
            .frame(width: 0).offset(x: min(max(geo.size.width * (start + width / 2) - 1, 62), geo.size.width - 62), y: 5)
        }
        .accessibilityHidden(true)
    }

    private struct Bracket: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: 0.75, y: 0))
            path.addArc(tangent1End: CGPoint(x: 0.75, y: rect.maxY), tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: 4)
            path.addArc(tangent1End: CGPoint(x: rect.maxX - 0.75, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - 0.75, y: 0), radius: 4)
            path.addLine(to: CGPoint(x: rect.maxX - 0.75, y: 0))
            return path
        }
    }
}

/// The small disk at the bottom of the sidebar. It follows what is ticked and leads back to the Overview.
struct DiskGauge: View {
    let gauge: DiskLayout.Gauge
    /// What the blue part is called: safe, or chosen on this page.
    let chosenIsSelection: Bool
    /// "Not scanned yet", "Incomplete scan"...
    var note: String?
    var working = false
    /// Each part by name, when there is room.
    var showsLegend = true
    let action: () -> Void
    @State private var hover = false

    private struct Part: Identifiable { let id: String; let title: String; let bytes: Int64; let swatch: Swatch.Kind }

    private var parts: [Part] {
        [
            Part(id: "used", title: String(localized: "In use"), bytes: gauge.used, swatch: .color(DS.s2)),
            Part(id: "review", title: String(localized: "To check"), bytes: gauge.review, swatch: .stripes),
            Part(id: "trash", title: String(localized: "In the Trash"), bytes: gauge.trash, swatch: .trash),
            Part(id: "chosen", title: chosenIsSelection ? String(localized: "Your selection") : String(localized: "No risk"), bytes: gauge.chosen, swatch: .solid),
            Part(id: "free", title: String(localized: "Free"), bytes: gauge.free, swatch: .free),
        ]
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(formatSize(gauge.free)).font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(DS.ink).rolls(gauge.free)
                    Text("free").font(DS.Text.body).foregroundStyle(DS.sub)
                }
                MiniBar(parts: parts.filter { $0.id != "free" }.map { ($0.bytes, $0.swatch) }, total: gauge.total, height: 16, radius: 5)
                if let note { Text(note).font(DS.Text.small).foregroundStyle(DS.sub).shimmers(working) }
                ForEach(showsLegend ? parts.filter { $0.bytes > 5_000_000 } : []) { part in
                    HStack(spacing: 8) {
                        Swatch(kind: part.swatch, size: 8)
                        Text(part.title).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(formatSize(part.bytes)).font(DS.Text.figureSmall).foregroundStyle(part.id == "chosen" ? DS.accentText : DS.ink).rolls(part.bytes)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hover ? DS.fill2 : DS.fill))
        }
        .buttonStyle(RowButton(radius: 10))
        .onHover { hover = $0 }
        .animation(Motion.animation(Motion.gauge), value: gauge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(formatSize(gauge.free)) free. Back to the Overview."))
        .accessibilityValue(Text(verbatim: parts.filter { $0.bytes > 5_000_000 }.map { "\($0.title) \(formatSize($0.bytes))" }.joined(separator: ", ")))
        .accessibilityAddTraits(.isButton)
    }
}

/// Parts of a whole side by side, for the sidebar and the menu bar.
struct MiniBar: View {
    let parts: [(bytes: Int64, look: Swatch.Kind)]
    let total: Int64
    var height: CGFloat = 16
    var radius: CGFloat = 5
    var gap: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let shown = parts.filter { $0.bytes > 0 }
            HStack(spacing: gap) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, part in
                    // A part too small to see still leaves a line.
                    face(part.look).frame(width: max(geo.size.width * Double(part.bytes) / Double(max(total, 1)) - gap, 2))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(DS.track)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DS.line, lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func face(_ look: Swatch.Kind) -> some View {
        switch look {
        case .color(let color): Rectangle().fill(color)
        case .solid: Rectangle().fill(DS.solid)
        case .stripes: StripedFill()
        case .trash: StripedFill(first: DS.s3, second: DS.track, band: 2)
        case .free: Rectangle().fill(DS.track)
        }
    }
}
