import SwiftUI
import TidyCore

/// The window's visual tokens. No view writes a colour, a size of text or a curve of its own.
///
/// Blue means "can be recovered": plain for what is safe or chosen, striped for what stays until someone looks at it.
/// Everything else is graphite. Orange is a problem to deal with, green and red a state or an action that cannot be undone.
extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }

    /// A colour that switches with the appearance of the view that shows it. The second pair is for Increase Contrast.
    static func adaptive(_ light: NSColor, _ dark: NSColor, contrast: (light: NSColor, dark: NSColor)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            switch match {
            case .darkAqua: return dark
            case .accessibilityHighContrastAqua: return contrast?.light ?? light
            case .accessibilityHighContrastDarkAqua: return contrast?.dark ?? dark
            default: return light
            }
        })
    }

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color { adaptive(NSColor(hex: light), NSColor(hex: dark)) }
}

enum DS {
    // Surfaces
    static let window = Color.adaptive(0xFBFBFC, 0x1A1C1F)
    static let sidebar = Color.adaptive(0xF1F2F5, 0x212327)
    static let card = Color.adaptive(0xFFFFFF, 0x222428)
    static let line = Color.adaptive(NSColor(hex: 0x181E2D, alpha: 0.10), NSColor(hex: 0xFFFFFF, alpha: 0.09),
                                     contrast: (NSColor(hex: 0x181E2D, alpha: 0.45), NSColor(hex: 0xFFFFFF, alpha: 0.45)))
    static let fill = Color.adaptive(NSColor(hex: 0x181E2D, alpha: 0.055), NSColor(hex: 0xFFFFFF, alpha: 0.065),
                                     contrast: (NSColor(hex: 0x181E2D, alpha: 0.12), NSColor(hex: 0xFFFFFF, alpha: 0.16)))
    static let fill2 = Color.adaptive(NSColor(hex: 0x181E2D, alpha: 0.10), NSColor(hex: 0xFFFFFF, alpha: 0.12),
                                      contrast: (NSColor(hex: 0x181E2D, alpha: 0.22), NSColor(hex: 0xFFFFFF, alpha: 0.28)))
    static let track = Color.adaptive(0xE6E9EE, 0x2C2F35)
    /// The sliding half of a segmented control.
    static let thumb = Color.adaptive(0xFFFFFF, 0x3A3E45)
    static let dim = Color.adaptive(NSColor(hex: 0x0F1218, alpha: 0.28), NSColor(hex: 0x0F1218, alpha: 0.42))
    static let toast = Color.adaptive(0x23262C, 0xECEEF1)
    static let toastText = Color.adaptive(0xFFFFFF, 0x1A1C1F)

    // Text
    static let ink = Color.adaptive(0x1B1D21, 0xECEEF1)
    static let sub = Color.adaptive(NSColor(hex: 0x5A606B), NSColor(hex: 0xA5ABB6), contrast: (NSColor(hex: 0x33373F), NSColor(hex: 0xD4D8DF)))
    static let ter = Color.adaptive(NSColor(hex: 0x767C88), NSColor(hex: 0x868C98), contrast: (NSColor(hex: 0x4A4F59), NSColor(hex: 0xC2C7D0)))

    // Graphites of the bar, from System Settings-like greys: the names follow the drawings.
    static let s1 = Color.adaptive(0x565E6B, 0x4D5562)
    static let s2 = Color.adaptive(0x6B7381, 0x5E6673)
    static let s3 = Color.adaptive(0xA5ADBA, 0x8790A0)
    static let s4 = Color.adaptive(0xC0C6D0, 0x8C95A3)
    static let s5 = Color.adaptive(0x3B414C, 0x3D444F)
    /// Text on the light graphites, `s3` and `s4`.
    static let onLight = Color(hex: 0x1B1D21)

    // Blue
    static let accent = Color.adaptive(0x1F66E5, 0x3D87F5)
    static let accentButton = Color.adaptive(0x1F66E5, 0x2F78E8)
    static let accentText = Color.adaptive(0x1557CC, 0x8FBBFF)
    static let accentWash = Color.adaptive(NSColor(hex: 0xE8F0FE), NSColor(hex: 0x4B93FF, alpha: 0.16))
    static let solid = LinearGradient(colors: [Color(hex: 0x4A95FF), Color(hex: 0x1D62E2)], startPoint: .top, endPoint: .bottom)
    static let stripeA = Color.adaptive(0xD6E5FF, 0x2B4778)
    static let stripeB = Color.adaptive(0xC1D8FF, 0x23395F)
    static let stripeText = Color.adaptive(0x123F8F, 0xD5E4FF)

    // States
    static let caution = Color.adaptive(0x855000, 0xF2BD5C)
    static let cautionWash = Color.adaptive(0xFBEFD9, 0x372B14)
    /// The orange of a mark or a full gauge, which carries no text.
    static let cautionMark = Color(hex: 0xD98A00)
    static let safe = Color.adaptive(0x1B7A3C, 0x6FD58D)
    static let safeWash = Color.adaptive(0xE3F4E8, 0x1B3224)
    static let safeMark = Color(hex: 0x2FAE5B)
    static let danger = Color.adaptive(0xC9302A, 0xD9433C)
    static let dangerText = Color.adaptive(0xB9281F, 0xFF8D84)

    /// Sizes and distances, in points.
    enum Size {
        static let sidebar: CGFloat = 220
        static let margin: CGFloat = 32
        static let header: CGFloat = 68
        static let radius: CGFloat = 14
        static let button: CGFloat = 30
        static let small: CGFloat = 24
        static let bar: CGFloat = 56
        static let barRadius: CGFloat = 13
        static let category: CGFloat = 54
        static let item: CGFloat = 42
        static let side: CGFloat = 268
    }

    enum Text {
        static let title = Font.system(size: 19, weight: .semibold)
        static let hero = Font.system(size: 32, weight: .bold, design: .rounded).monospacedDigit()
        static let trayHero = Font.system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
        static let mapHero = Font.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit()
        static let sheet = Font.system(size: 16, weight: .semibold)
        static let empty = Font.system(size: 17, weight: .semibold)
        static let section = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let medium = Font.system(size: 13, weight: .medium)
        static let strong = Font.system(size: 13, weight: .semibold)
        static let small = Font.system(size: 12)
        static let smallMedium = Font.system(size: 12, weight: .medium)
        static let smallStrong = Font.system(size: 12, weight: .semibold)
        static let label = Font.system(size: 11, weight: .semibold)
        static let badge = Font.system(size: 11, weight: .medium, design: .rounded).monospacedDigit()
        static let code = Font.system(size: 11.5, design: .monospaced)
        static let figure = Font.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit()
        static let figureMedium = Font.system(size: 13, weight: .medium, design: .rounded).monospacedDigit()
        static let figureLarge = Font.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()
        static let figureSmall = Font.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit()
    }
}

// MARK: - Still pictures

private struct StillKey: EnvironmentKey { static let defaultValue = false }
private struct DemoKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Drawn once by an `ImageRenderer`, which has no scroll views, text fields or other native views.
    var still: Bool {
        get { self[StillKey.self] }
        set { self[StillKey.self] = newValue }
    }
    /// Started with `--demo`: nothing on screen is real, and what is changed is forgotten.
    var demo: Bool {
        get { self[DemoKey.self] }
        set { self[DemoKey.self] = newValue }
    }
}

/// The scrolling part of a page. In a still picture, the same content cut at the bottom.
struct Scroller<Content: View>: View {
    @Environment(\.still) private var still
    @ViewBuilder var content: Content

    var body: some View {
        if still {
            Color.clear.overlay(alignment: .top) { content.fixedSize(horizontal: false, vertical: true) }.clipped()
        } else {
            ScrollView { content.frame(maxWidth: .infinity, alignment: .top) }
        }
    }
}

/// The window's sidebar material (what Finder and System Settings use). Plain when Reduce Transparency is on.
struct SidebarMaterial: View {
    @Environment(\.still) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        if still || opaque { DS.sidebar } else { Effect() }
    }

    private struct Effect: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .followsWindowActiveState
            return view
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

// MARK: - Surfaces

extension View {
    /// A card: a hairline, no shadow.
    func card(radius: CGFloat = DS.Size.radius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(DS.card)).clipShape(shape).overlay(shape.strokeBorder(DS.line, lineWidth: 1))
    }

    /// What floats over the page: menus, bubbles, sheets, the update card.
    func floating(radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(DS.card).shadow(color: .black.opacity(0.22), radius: 25, y: 14).shadow(color: .black.opacity(0.08), radius: 4, y: 2))
            .clipShape(shape.inset(by: -60)).overlay(shape.strokeBorder(DS.line, lineWidth: 0.5))
    }

    /// Margins of a page's scrolling content.
    func pageMargins(top: CGFloat = 6, bottom: CGFloat = 28) -> some View {
        padding(.horizontal, DS.Size.margin).padding(.top, top).padding(.bottom, bottom)
    }

    /// Greys the row under the pointer.
    func hoverRow(_ radius: CGFloat = 0, active: Bool = false) -> some View { modifier(HoverRow(radius: radius, active: active)) }

    /// A page arriving: it sharpens and rises a little.
    func arrives() -> some View { transition(Motion.reduced ? .identity : .asymmetric(insertion: .modifier(active: Arrival(on: true), identity: Arrival(on: false)), removal: .opacity)) }

    /// A bubble, a menu or a sheet opening from nearly its size.
    func pops(_ anchor: UnitPoint = .center) -> some View { transition(Motion.reduced ? .identity : .scale(scale: 0.94, anchor: anchor).combined(with: .opacity)) }

    /// Digits rolling to their new value.
    func rolls(_ value: some Equatable) -> some View {
        contentTransition(.numericText()).animation(Motion.animation(Motion.numbers), value: value)
    }
}

private struct Arrival: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.opacity(on ? 0 : 1).blur(radius: on ? 6 : 0).offset(y: on ? 6 : 0) }
}

private struct HoverRow: ViewModifier {
    let radius: CGFloat, active: Bool
    @State private var hover = false
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hover || active ? DS.fill : .clear))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(Motion.animation(Motion.hover), value: hover)
    }
}

/// The hairline between two rows of a card.
struct Hairline: View {
    var leading: CGFloat = 0
    var body: some View { Rectangle().fill(DS.line).frame(height: 1).padding(.leading, leading) }
}

/// Stripes at 45 degrees, in bands of 4 points: what stays until someone looks at it.
struct StripedFill: View {
    var first = DS.stripeA
    var second = DS.stripeB
    var band: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(first))
            // Each band is `band` thick across the diagonal, which is √2 times that along an edge.
            let step = band * 2 * 2.squareRoot(), half = step / 2
            var bands = Path(), x = -size.height
            while x < size.width {
                bands.move(to: CGPoint(x: x, y: size.height)); bands.addLine(to: CGPoint(x: x + size.height, y: 0))
                bands.addLine(to: CGPoint(x: x + size.height + half, y: 0)); bands.addLine(to: CGPoint(x: x + half, y: size.height))
                bands.closeSubpath()
                x += step
            }
            context.fill(bands, with: .color(second))
        }
        // A canvas draws past its own edges.
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The small square that ties a line of text to a part of a bar.
struct Swatch: View {
    enum Kind { case color(Color), solid, stripes, trash, free }
    let kind: Kind
    var size: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        Group {
            switch kind {
            case .color(let color): shape.fill(color)
            case .solid: shape.fill(DS.solid)
            case .stripes: StripedFill(band: 2.4).clipShape(shape)
            case .trash: StripedFill(first: DS.s3, second: DS.track, band: 2).clipShape(shape)
            case .free: shape.fill(DS.track).overlay(shape.strokeBorder(DS.ter, lineWidth: 0.7))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Outlines what the keyboard is on.
private struct FocusRing: ViewModifier {
    @Environment(\.isFocused) private var focused
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.overlay(RoundedRectangle(cornerRadius: radius + 3, style: .continuous).strokeBorder(DS.accent, lineWidth: 2).padding(-3).opacity(focused ? 1 : 0))
    }
}

extension View {
    /// Esc closes it, for what has no Cancel button to carry the key.
    func closesOnEscape(_ close: @escaping () -> Void) -> some View {
        background { Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    func focusRing(_ radius: CGFloat = 8) -> some View { modifier(FocusRing(radius: radius)) }
}

/// The buttons of the window: one filled at most on a page, the rest on a grey fill.
struct PillButton: ButtonStyle {
    enum Kind { case primary, secondary, danger, quiet, onCard }
    var kind = Kind.secondary
    var small = false
    var wide = false

    func makeBody(configuration: Configuration) -> some View { Pill(style: self, configuration: configuration) }

    private struct Pill: View {
        let style: PillButton
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        private var height: CGFloat { style.small ? DS.Size.small : DS.Size.button }

        private var background: Color {
            guard enabled else { return DS.fill }
            switch style.kind {
            case .primary: return DS.accentButton
            case .danger: return DS.danger
            case .secondary: return hover ? DS.fill2 : DS.fill
            case .onCard: return hover ? DS.fill2 : DS.card
            case .quiet: return hover ? DS.fill : .clear
            }
        }

        private var foreground: Color {
            guard enabled else { return DS.sub }
            switch style.kind {
            case .primary, .danger: return .white
            case .secondary, .onCard: return DS.ink
            case .quiet: return DS.sub
            }
        }

        var body: some View {
            configuration.label
                .labelStyle(PillLabel())
                .font(style.small ? DS.Text.smallStrong : DS.Text.strong)
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, style.small ? 11 : 14)
                .fixedSize(horizontal: !style.wide, vertical: false)
                .frame(maxWidth: style.wide ? .infinity : nil).frame(height: height)
                .background(Capsule().fill(background))
                .opacity(hover && (style.kind == .primary || style.kind == .danger) && enabled ? 0.9 : 1)
                .contentShape(Capsule())
                .focusRing(height / 2)
                .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.97 : 1)
                .onHover { hover = $0 }
                .animation(Motion.animation(Motion.hover), value: hover)
                .animation(Motion.animation(Motion.hover), value: configuration.isPressed)
        }
    }

    private struct PillLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 7) { configuration.icon.font(.system(size: 12, weight: .medium)); configuration.title }
        }
    }
}

extension ButtonStyle where Self == PillButton {
    static var primary: PillButton { PillButton(kind: .primary) }
    static var secondary: PillButton { PillButton(kind: .secondary) }
    static var small: PillButton { PillButton(kind: .secondary, small: true) }
}

/// Blue text: a link, or an action that leads elsewhere.
struct LinkButton: ButtonStyle {
    var color = DS.accentText
    var small = false
    var underlined = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(small ? DS.Text.smallStrong : DS.Text.strong).underline(underlined)
            .foregroundStyle(color).opacity(configuration.isPressed ? 0.6 : 1).lineLimit(1)
            .contentShape(Rectangle()).focusRing(4)
    }
}

/// A menu that looks like the buttons beside it. macOS draws its own button around a plain title, so the look is in the
/// label.
struct MenuPill<Items: View>: View {
    let title: String
    var primary = false
    @ViewBuilder var items: Items
    @Environment(\.still) private var still
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        if still { face } else {
            Menu { items } label: { face }
                .menuStyle(.button).buttonStyle(RowButton(radius: 15)).menuIndicator(.hidden).fixedSize()
                .onHover { hover = $0 }.accessibilityLabel(Text(verbatim: title))
        }
    }

    private var face: some View {
        Text(title).font(primary ? DS.Text.strong : DS.Text.smallStrong).foregroundStyle(!enabled ? DS.sub : primary ? .white : DS.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, primary ? 14 : 11).frame(height: primary ? DS.Size.button : DS.Size.small)
            .background(Capsule().fill(!enabled ? DS.fill : primary ? DS.accentButton : hover ? DS.fill2 : DS.fill)).contentShape(Capsule())
    }
}

/// A row or a tile that acts as a button without looking like one.
struct RowButton: ButtonStyle {
    var radius: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.75 : 1).focusRing(radius)
    }
}

/// A round button with only a symbol, named for VoiceOver.
struct RoundButton: View {
    let symbol: String, label: String
    var size: CGFloat = DS.Size.small
    var filled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(filled ? DS.ink : DS.sub)
                .frame(width: size, height: size)
                .background(Circle().fill(hover ? DS.fill2 : filled ? DS.fill : .clear))
        }
        .buttonStyle(RowButton(radius: size / 2))
        .onHover { hover = $0 }
        .accessibilityLabel(Text(verbatim: label)).help(label)
    }
}

// MARK: - Controls

/// Round-cornered checkbox whose tick is drawn as it appears.
struct CheckBox: View {
    let state: Bool?   // true = on, false = off, nil = mixed
    /// What VoiceOver reads for the box: the name of what it selects.
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { CheckMark(state: state).contentShape(Rectangle().inset(by: -7)) }
            .buttonStyle(RowButton(radius: 4.5))
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(state == true ? Text("Selected") : state == false ? Text("Not selected") : Text("Partly selected"))
            .modifier(ToggleTrait())
    }
}

struct CheckMark: View {
    let state: Bool?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        ZStack {
            shape.fill(state == false ? Color.clear : DS.accent)
            shape.strokeBorder(state == false ? DS.ter : DS.accent, lineWidth: 1.4)
            Tick().trim(from: 0, to: state == true ? 1 : 0).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            Dash().trim(from: 0, to: state == nil ? 1 : 0).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(width: 16, height: 16)
        .animation(Motion.animation(Motion.toggle), value: state)
    }

    private struct Tick: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.width * 0.28, y: rect.height * 0.52))
            path.addLine(to: CGPoint(x: rect.width * 0.44, y: rect.height * 0.68))
            path.addLine(to: CGPoint(x: rect.width * 0.73, y: rect.height * 0.36))
            return path
        }
    }

    private struct Dash: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.width * 0.31, y: rect.midY)); path.addLine(to: CGPoint(x: rect.width * 0.69, y: rect.midY))
            return path
        }
    }
}

/// The toggle trait exists from macOS 14.
private struct ToggleTrait: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14, *) { content.accessibilityAddTraits(.isToggle) } else { content }
    }
}

/// The switch of the settings, 38 by 22, whose knob slides.
struct Switch: View {
    let label: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule().fill(isOn ? DS.accent : DS.fill2).frame(width: 38, height: 22)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 1).frame(width: 18, height: 18).padding(2)
                }
                .opacity(enabled ? 1 : 0.45)
                .animation(Motion.animation(Motion.toggle), value: isOn)
        }
        .buttonStyle(RowButton(radius: 11))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .modifier(ToggleTrait())
    }
}

/// Two choices or more on a grey rail, with a white half that slides under the one picked.
struct SegmentedPills<Value: Hashable>: View {
    struct Choice: Identifiable {
        let value: Value
        var title: String?
        var count: Int?
        var symbol: String?
        /// Read by VoiceOver when only a symbol shows.
        var label: String?
        var id: Value { value }
    }
    let label: String
    let choices: [Choice]
    @Binding var selection: Value
    var width: CGFloat = 92
    var height: CGFloat = 26
    /// The titles that are not picked are grey (tabs) or not (filters).
    var fades = false

    private var index: Int { choices.firstIndex { $0.value == selection } ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices) { choice in
                let on = choice.value == selection
                Button { selection = choice.value } label: {
                    HStack(spacing: 6) {
                        if let symbol = choice.symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
                        if let title = choice.title { Text(title).lineLimit(1).minimumScaleFactor(0.8) }
                        if let count = choice.count { Text("\(count)").font(DS.Text.figureSmall).foregroundStyle(DS.sub) }
                    }
                    .font(DS.Text.smallStrong).foregroundStyle(on || !fades ? DS.ink : DS.sub)
                    .padding(.horizontal, 4)
                    .frame(width: width, height: height)
                }
                .buttonStyle(RowButton(radius: 7))
                .accessibilityLabel(Text(verbatim: [choice.label ?? choice.title, choice.count.map { "\($0)" }].compactMap { $0 }.joined(separator: ", ")))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DS.thumb)
                .shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DS.line, lineWidth: 0.5))
                .frame(width: width, height: height).offset(x: CGFloat(index) * width)
                .animation(Motion.animation(Motion.toggle), value: index)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.fill))
        .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: label))
    }
}

/// A small field that opens a menu of choices, with the current one written in it.
struct PickButton<Items: View>: View {
    let label: String
    let value: String
    var symbol: String?
    var onCard = false
    var large = false
    @ViewBuilder var items: Items
    @Environment(\.still) private var still
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        // A menu is a native view, which a still picture cannot draw.
        if still { face } else {
            Menu { items } label: { face }
                .menuStyle(.button).buttonStyle(RowButton(radius: 8)).menuIndicator(.hidden).fixedSize()
                .onHover { hover = $0 }
                .accessibilityLabel(Text(verbatim: label)).accessibilityValue(Text(verbatim: value))
        }
    }

    private var face: some View {
        HStack(spacing: large ? 7 : 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(large ? DS.ink : DS.sub) }
            Text(value).font(large ? DS.Text.strong : DS.Text.body).foregroundStyle(DS.ink).lineLimit(1)
            if !large { Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.ink) }
        }
        .padding(.leading, large ? 14 : 11).padding(.trailing, large ? 14 : 9).frame(height: large ? DS.Size.button : 28)
        .background(RoundedRectangle(cornerRadius: large ? 15 : 8, style: .continuous).fill(hover ? DS.fill2 : onCard ? DS.card : DS.fill))
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Rectangle())
    }
}

/// A menu's choices, the current one ticked.
struct Choices<Value: Hashable>: View {
    let values: [Value]
    let title: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        ForEach(values, id: \.self) { value in
            Button { selection = value } label: {
                if value == selection { Label(title(value), systemImage: "checkmark") } else { Text(title(value)) }
            }
        }
    }
}

/// A search field on a grey fill, outlined in blue while it is typed in.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    @Environment(\.still) private var still
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.ter).accessibilityHidden(true)
            if still {
                Text(text.isEmpty ? prompt : text).font(DS.Text.body).foregroundStyle(text.isEmpty ? DS.sub : DS.ink).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(DS.sub)).textFieldStyle(.plain).font(DS.Text.body).focused($focused)
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(DS.ter) }
                        .buttonStyle(.plain).accessibilityLabel(Text("Clear the search"))
                }
            }
        }
        .padding(.horizontal, 10).frame(height: DS.Size.button)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.fill))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.accent, lineWidth: 2).opacity(focused ? 1 : 0))
        .onExitCommand { if text.isEmpty { focused = false } else { text = "" } }
    }
}

// MARK: - Small pieces

/// A word about an item: "Old", "Open", "Firewall is off".
struct StatusTag: View {
    enum Kind { case neutral, caution, safe }
    let text: String
    var kind = Kind.neutral
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) }
            Text(text).font(DS.Text.label).lineLimit(1)
        }
        .foregroundStyle(kind == .neutral ? DS.sub : kind == .caution ? DS.caution : DS.safe)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(kind == .neutral ? DS.fill : kind == .caution ? DS.cautionWash : DS.safeWash))
        .fixedSize()
    }
}

/// A thin gauge.
struct Meter: View {
    let fraction: Double
    var color: Color = DS.s2
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.track)
                Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
                    .animation(Motion.animation(Motion.gauge), value: fraction)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// How far a scan or a download is, in the blue of what will come back.
struct ProgressBar: View {
    let fraction: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(DS.track)
                Rectangle().fill(DS.solid).frame(width: geo.size.width * min(max(fraction, 0.02), 1))
                    .animation(Motion.animation(Motion.gauge), value: fraction)
            }
            .clipShape(RoundedRectangle(cornerRadius: height / 2))
        }
        .frame(height: height)
        .accessibilityElement().accessibilityLabel(Text("Progress")).accessibilityValue(Text(verbatim: "\(Int(fraction * 100)) %"))
    }
}

/// A small turning ring. `ProgressView` is a native view, and keeps turning with reduced motion.
struct Spinner: View {
    var size: CGFloat = 14
    var body: some View {
        Cycle(period: 0.8) { phase in
            ZStack {
                Circle().stroke(DS.fill2, lineWidth: 2)
                Circle().trim(from: 0, to: 0.25).stroke(DS.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(phase * 360 - 90))
            }
        }
        .frame(width: size, height: size).padding(1)
        .accessibilityLabel(Text("In progress"))
    }
}

/// Text that shimmers while what it says is going on.
struct Shimmer: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on && !Motion.reduced {
            content.overlay {
                Cycle(period: 1.6) { phase in
                    LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: DS.ink, location: 0.5), .init(color: .clear, location: 0.65)],
                                   startPoint: UnitPoint(x: phase * 2.4 - 1.2, y: 0), endPoint: UnitPoint(x: phase * 2.4 - 0.2, y: 0))
                }
                .mask(content).accessibilityHidden(true).allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

extension View {
    func shimmers(_ on: Bool) -> some View { modifier(Shimmer(on: on)) }
}

/// A block standing for a row that is still being read.
struct Skeleton: View {
    var width: CGFloat?
    var height: CGFloat
    var radius: CGFloat = 4
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(DS.fill2)
            .overlay {
                Cycle(period: 1.6) { phase in
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: DS.card.opacity(Motion.reduced ? 0 : 0.6), location: 0.5), .init(color: .clear, location: 0.7)],
                                   startPoint: UnitPoint(x: phase * 2.4 - 1.2, y: 0), endPoint: UnitPoint(x: phase * 2.4 - 0.2, y: 0))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

/// A white symbol on a graphite or blue tile: the five areas of the Overview.
struct AreaTile: View {
    let symbol: String, color: Color
    var size: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(shape.fill(color).overlay(shape.fill(LinearGradient(
                stops: [.init(color: .white.opacity(0.2), location: 0), .init(color: .white.opacity(0), location: 0.5), .init(color: .black.opacity(0.1), location: 1)],
                startPoint: .top, endPoint: .bottom))))
            .overlay(shape.strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// A note in a card or a bubble: what cannot be undone, or something good to know.
struct NoteBox<Extra: View>: View {
    let text: String
    var caution = false
    var symbol: String?
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol ?? (caution ? "exclamationmark.triangle" : "info.circle")).font(.system(size: 13, weight: .medium)).frame(width: 16)
            VStack(alignment: .leading, spacing: 5) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                extra
            }
            Spacer(minLength: 0)
        }
        .font(DS.Text.small).foregroundStyle(caution ? DS.caution : DS.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(caution ? DS.cautionWash : DS.fill))
    }
}

extension NoteBox where Extra == EmptyView {
    init(text: String, caution: Bool = false, symbol: String? = nil) { self.init(text: text, caution: caution, symbol: symbol) { EmptyView() } }
}

// MARK: - Empty states

/// Nothing to show: a small drawing of what the page would hold, why, and the one thing to do about it.
struct EmptyState<Extra: View>: View {
    enum Art { case waiting, clean, locked, rows, chart }
    let art: Art
    let symbol: String
    var tint = DS.sub
    let title: String
    var message: String?
    var actionTitle: String?
    var primary = false
    var action: () -> Void = {}
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(spacing: 0) {
            Drawing(art: art).frame(width: 248, height: 74)
                .overlay {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(DS.card).shadow(color: .black.opacity(0.16), radius: 7, y: 5))
                        .overlay(Circle().strokeBorder(DS.line, lineWidth: 1))
                }
                .accessibilityHidden(true)
                .padding(.bottom, 18)
            Text(title).font(DS.Text.empty).foregroundStyle(DS.ink).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message).font(DS.Text.body).foregroundStyle(DS.sub).multilineTextAlignment(.center).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 5)
            }
            if let actionTitle {
                Button(actionTitle, action: action).buttonStyle(PillButton(kind: primary ? .primary : .secondary)).padding(.top, 16)
            }
            extra
        }
        .frame(maxWidth: 430)
        .frame(maxWidth: .infinity)
    }

    private struct Drawing: View {
        let art: Art

        private func block(_ x: CGFloat, _ width: CGFloat, first: Bool = false, last: Bool = false) -> (CGRect, UnevenCorners) {
            (CGRect(x: x, y: 20, width: width, height: 34), UnevenCorners(left: first ? 9 : 3, right: last ? 9 : 3))
        }

        var body: some View {
            ZStack(alignment: .topLeading) {
                switch art {
                case .waiting:
                    bar(block(0, 62, first: true), DS.s2.opacity(0.55)); bar(block(64, 96), DS.s5.opacity(0.55))
                    RoundedRectangle(cornerRadius: 3).strokeBorder(DS.accent, lineWidth: 1.5).frame(width: 34, height: 34).offset(x: 162, y: 20)
                    bar(block(198, 50, last: true), DS.track)
                case .clean:
                    bar(block(0, 62, first: true), DS.s2); bar(block(64, 96), DS.s5); bar(block(162, 86, last: true), DS.track)
                case .locked:
                    bar(block(0, 62, first: true), DS.s2)
                    StripedFill().opacity(0.75).clipShape(RoundedRectangle(cornerRadius: 3)).frame(width: 132, height: 34).offset(x: 64, y: 20)
                    bar(block(198, 50, last: true), DS.track)
                case .rows:
                    ForEach(0..<3, id: \.self) { i in
                        let y = CGFloat(i) * 26, strength = 1 - Double(i) * 0.28
                        ghost(10, 2 + y, 20, 18, 6, strength); ghost(38, 4 + y, [116, 84, 132][i], 6, 3, strength)
                        ghost(38, 13 + y, [70, 96, 60][i], 5, 2.5, 0.6 - Double(i) * 0.16); ghost(206, 7 + y, 32, 7, 3, strength)
                    }
                case .chart:
                    ForEach(Array([14, 26, 42, 18, 30, 54, 22, 34].enumerated()), id: \.offset) { i, height in
                        RoundedRectangle(cornerRadius: 5).strokeBorder(DS.fill2, lineWidth: 1.5)
                            .frame(width: 24, height: CGFloat(height)).offset(x: 6 + CGFloat(i) * 30, y: 70 - CGFloat(height))
                    }
                    Rectangle().fill(DS.fill2).frame(width: 248, height: 1.5).offset(y: 71)
                }
            }
            .frame(width: 248, height: 74, alignment: .topLeading)
        }

        private func bar(_ block: (CGRect, UnevenCorners), _ color: Color) -> some View {
            block.1.fill(color).frame(width: block.0.width, height: block.0.height).offset(x: block.0.minX, y: block.0.minY)
        }

        private func ghost(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, _ opacity: Double) -> some View {
            RoundedRectangle(cornerRadius: radius).fill(DS.fill2).frame(width: width, height: height).offset(x: x, y: y).opacity(opacity)
        }
    }
}

extension EmptyState where Extra == EmptyView {
    init(art: Art, symbol: String, tint: Color = DS.sub, title: String, message: String? = nil, actionTitle: String? = nil,
         primary: Bool = false, action: @escaping () -> Void = {}) {
        self.init(art: art, symbol: symbol, tint: tint, title: title, message: message, actionTitle: actionTitle, primary: primary, action: action) { EmptyView() }
    }
}

/// A rectangle whose left and right corners differ. (`UnevenRoundedRectangle` exists from macOS 13.3 only.)
struct UnevenCorners: Shape {
    var left: CGFloat, right: CGFloat
    /// Only the top corners are round, as on a bar of a chart.
    var topOnly = false

    func path(in rect: CGRect) -> Path {
        let left = min(self.left, rect.width / 2, rect.height / 2), right = min(self.right, rect.width / 2, rect.height / 2)
        let bottomLeft = topOnly ? 0 : left, bottomRight = topOnly ? 0 : right
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + left, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: right)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: bottomRight)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: bottomLeft)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: left)
        path.closeSubpath()
        return path
    }
}

// MARK: - Page header

/// The top of every page: its name, one line about it, and its actions on the right, always in the same place.
struct PageHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    /// The subtitle is a location being looked at, or something going on.
    var working = false
    var back: (() -> Void)?
    var backLabel = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            if let back { RoundButton(symbol: "chevron.left", label: backLabel, size: DS.Size.button, action: back).padding(.trailing, 4) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(DS.Text.title).foregroundStyle(DS.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1).truncationMode(.middle).shimmers(working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions.fixedSize()
        }
        .padding(.top, 8).padding(.horizontal, DS.Size.margin)
        .frame(height: DS.Size.header)
    }
}

/// The large figure of a page, with a few words beside it.
struct Hero: View {
    let figure: String
    var detail = ""
    var trailing = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(figure).font(DS.Text.hero).kerning(-0.6).foregroundStyle(DS.ink).lineLimit(1).fixedSize().rolls(figure)
            Text(detail).font(DS.Text.body).foregroundStyle(DS.sub).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if !trailing.isEmpty { Text(trailing).font(DS.Text.figureMedium).foregroundStyle(DS.sub).lineLimit(1).fixedSize().rolls(trailing) }
        }
        .frame(height: 42)
        .accessibilityElement(children: .combine)
    }
}
