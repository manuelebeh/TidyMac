import Combine
import SwiftUI
import TidyCore

/// The menu bar item and its panel. SwiftUI's MenuBarExtra window grows with its content but never shrinks back,
/// which left an invisible strip under the menu, so TidyMac shows its own panel, hanging under the menu bar item
/// (kept inside the screen). It closes on a click elsewhere, on the item again, or on Escape.
@MainActor
final class TrayController: NSObject {
    private(set) static weak var shared: TrayController?
    private let app: AppState
    private let monitor: MonitorModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = TrayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    private var monitors: [Any] = []
    private var changes: AnyCancellable?
    private var attention: Bool?
    private var top: CGFloat = 0
    /// Gap between the panel and the menu bar or the screen edge.
    static let margin: CGFloat = 8

    /// Takes the keyboard (Escape) without activating TidyMac.
    private final class TrayPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    init(app: AppState, monitor: MonitorModel) {
        self.app = app; self.monitor = monitor
        super.init()
        // The content reports its size, but sets no minimum or maximum on the panel: TrayView sizes it (`fitWindow`).
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        item.button?.target = self
        item.button?.action = #selector(toggle)
        updateIcon()
        updateVisibility()
        // Whatever resizes the panel, its top stays under the menu bar.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, abs(self.panel.frame.maxY - self.top) > 0.5 else { return }
                self.panel.setFrameTopLeftPoint(NSPoint(x: self.panel.frame.minX, y: self.top))
            }
        }
        changes = monitor.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.updateIcon() } }
        Self.shared = self
    }

    var isOpen: Bool { panel.isVisible }

    /// Settings › General › Show TidyMac in the menu bar.
    static func updateVisibility() { shared?.updateVisibility() }

    private func updateVisibility() {
        let shown = GeneralSettings.showsMenuBarItem()
        if !shown { close() }
        item.isVisible = shown
    }

    @objc func toggle() { isOpen ? close() : open() }

    func open() {
        guard !isOpen else { return }
        host.rootView = AnyView(TrayView(app: app, monitor: monitor))
        let size = host.fittingSize
        let screen = item.button?.window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        top = visible.maxY - Self.margin
        // Centred under the item, then kept inside the screen.
        let anchor = item.button?.window?.frame.midX ?? visible.maxX
        let x = min(max(anchor - size.width / 2, visible.minX + Self.margin), visible.maxX - Self.margin - size.width)
        panel.setFrame(NSRect(x: x, y: visible.maxY - Self.margin - size.height, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = Motion.reduced ? 0 : 0.15; panel.animator().alphaValue = 1 }
        item.button?.highlight(true)
        watchOutsideClicks()
    }

    func close() {
        guard isOpen else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        item.button?.highlight(false)
        panel.orderOut(nil)
        // Ends TrayView, which stops the fast readings.
        host.rootView = AnyView(EmptyView())
    }

    /// Whether a click seen outside TidyMac is on its menu bar item. macOS can draw the item in another process, and then
    /// reports the press as a click elsewhere: closing on it would let `toggle`, which follows, open the panel again.
    /// `NSMouseInRect` counts the top row of the screen, where the pointer stops when it is thrown at the menu bar.
    static func isOnItem(_ point: NSPoint, frame: NSRect?) -> Bool {
        frame.map { NSMouseInRect(point, $0, false) } ?? false
    }

    private func watchOutsideClicks() {
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            // Without a window, an event's location is on the screen.
            let point = event.locationInWindow
            MainActor.assumeIsolated {
                guard let self, !Self.isOnItem(point, frame: self.item.button?.window?.frame) else { return }
                self.close()
            }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            let escape = event.type == .keyDown && event.keyCode == 53
            guard event.type != .keyDown || escape else { return event }
            let window = event.window
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                if escape { self.close(); return true }
                // Clicks in the panel, in a menu it opened or on the menu bar item (which toggles) keep it open.
                let mine = [self.panel] + (self.panel.childWindows ?? []) + [self.item.button?.window].compactMap { $0 }
                if !mine.contains(where: { $0 === window }) { self.close() }
                return false
            }
            return swallow ? nil : event
        }) { monitors.append(local) }
    }

    private func updateIcon() {
        let needs = monitor.needsAttention
        guard needs != attention else { return }
        attention = needs
        item.button?.image = MenuBarIcon.image(attention: needs)
    }
}
