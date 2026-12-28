import AppKit
import SwiftUI

/// What turns or shimmers for as long as something is going on. Core Animation plays these: a `TimelineView` drew every
/// row again for each frame of the screen, and a page of rows being scanned took a third of a processor. A repeating
/// `withAnimation` is no better: started in `onAppear`, it also animates every layout change of the same transaction,
/// forever.
enum Loop {
    /// A quarter of a ring that turns.
    case ring
    /// A light that crosses from left to right: over letters, or over the block that stands for a row.
    case letters, block

    static let ringPeriod = 0.8, lightPeriod = 1.6
}

struct LoopLayer: NSViewRepresentable {
    let loop: Loop
    func makeNSView(context: Context) -> LoopView { LoopView(loop) }
    func updateNSView(_ view: LoopView, context: Context) { view.loop = loop }
}

final class LoopView: NSView {
    var loop: Loop { didSet { if loop != oldValue { restart() } } }
    private var drawn: CALayer?

    init(_ loop: Loop) {
        self.loop = loop
        super.init(frame: .zero)
        wantsLayer = true
        restart()
    }
    required init?(coder: NSCoder) { nil }

    /// Only a picture: the pointer goes through.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); restart() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); restart() }
    /// A layer forgets its animations when its view leaves a window.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restart() }

    override func layout() {
        super.layout()
        still { place() }
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private func restart() {
        still {
            drawn?.removeFromSuperlayer()
            var made = CALayer()
            // A layer's colours are fixed: they are read for the appearance the view has now.
            effectiveAppearance.performAsCurrentDrawingAppearance { made = make() }
            made.contentsScale = window?.backingScaleFactor ?? 2
            layer?.addSublayer(made)
            drawn = made
            place()
        }
    }

    private func place() {
        guard let drawn else { return }
        drawn.bounds = CGRect(origin: .zero, size: bounds.size)
        drawn.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if let ring = drawn as? CAShapeLayer {
            let radius = min(bounds.width, bounds.height) / 2, path = CGMutablePath()
            // From the top, clockwise, whichever way the view counts its height.
            path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: max(radius, 0), startAngle: .pi / 2, endAngle: 0, clockwise: true)
            ring.path = path
        }
    }

    private func make() -> CALayer {
        switch loop {
        case .ring:
            let ring = CAShapeLayer()
            ring.fillColor = nil; ring.strokeColor = NSColor(DS.accent).cgColor; ring.lineWidth = 2; ring.lineCap = .round
            ring.add(Self.repeating("transform.rotation.z", from: 0, to: -2 * Double.pi, Loop.ringPeriod), forKey: "turn")
            return ring
        case .letters, .block:
            let light = CAGradientLayer(), color = NSColor(loop == .letters ? DS.ink : DS.card).cgColor, edge = loop == .letters ? 0.35 : 0.3
            // From the same colour, unseen: from a clear black, its edges would be grey.
            light.colors = [0, loop == .letters ? 1 : 0.6, 0].map { color.copy(alpha: $0) ?? color }
            light.locations = [edge, 0.5, 1 - edge].map { NSNumber(value: $0) }
            light.startPoint = CGPoint(x: -1.2, y: 0.5); light.endPoint = CGPoint(x: -0.2, y: 0.5)
            light.add(Self.repeating("startPoint", from: CGPoint(x: -1.2, y: 0.5), to: CGPoint(x: 1.2, y: 0.5), Loop.lightPeriod), forKey: "start")
            light.add(Self.repeating("endPoint", from: CGPoint(x: -0.2, y: 0.5), to: CGPoint(x: 2.2, y: 0.5), Loop.lightPeriod), forKey: "end")
            return light
        }
    }

    /// Started as if it had always been going, so that every row of a page is at the same point.
    private static func repeating(_ key: String, from: Any, to: Any, _ period: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from; animation.toValue = to
        animation.duration = period; animation.repeatCount = .infinity
        animation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: period)
        animation.isRemovedOnCompletion = false
        return animation
    }
}
