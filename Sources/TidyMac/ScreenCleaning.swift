import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Screen Cleaning Mode:
/// black windows at the shielding level on every display, the cursor hidden, keyboard and clicks
/// swallowed while the app is in front, and ⌘ Esc as the only way out. The held keys are also polled
/// directly so the way out works even if another window takes focus. A countdown ends the session
/// on its own in case the way out is missed.
@MainActor
final class ScreenCleaningSession: ObservableObject {
    @Published private(set) var active = false
    @Published var showSuccess = false
    @Published private(set) var secondsRemaining = 0
    nonisolated static let duration = 180
    static let reminderKey = "TidyMac.screenCleaningReminder"

    private var windows: [NSWindow] = []
    private var monitor: Any?
    private var timer: Timer?
    private var ticks = 0
    private var savedOptions: NSApplication.PresentationOptions = []

    /// Set when the user turns on reminders; the menu bar recommends a wipe once it has passed.
    static var reminderDue: Bool {
        guard let d = UserDefaults.standard.object(forKey: reminderKey) as? Date else { return false }
        return d <= Date()
    }

    func start(duration: Int = ScreenCleaningSession.duration) {
        guard !active else { return }
        active = true
        secondsRemaining = duration
        ticks = 0
        NSApp.activate(ignoringOtherApps: true)
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication, .disableAppleMenu]
        for (i, screen) in NSScreen.screens.enumerated() {
            let w = ShieldWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.backgroundColor = .black
            w.isOpaque = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: ScreenCleaningOverlay(session: self, main: i == 0))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        windows.first?.makeKey()
        NSCursor.hide()
        // Everything that reaches the app is dropped, so wiping cannot type or click anything.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
                                                              .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
                                                              .leftMouseDragged, .scrollWheel, .magnify, .rotate, .swipe]) { [weak self] e in
            if e.type == .keyDown, e.keyCode == UInt16(kVK_Escape), e.modifierFlags.contains(.command) {
                MainActor.assumeIsolated { self?.end() }
            }
            return nil
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        let escHeld = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape))
        let cmdHeld = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
        if escHeld && cmdHeld { end(); return }
        ticks += 1
        if ticks % 10 == 0 {
            secondsRemaining -= 1
            if secondsRemaining <= 0 { end() }
        }
    }

    func end() {
        guard active else { return }
        active = false
        timer?.invalidate(); timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        NSApp.presentationOptions = savedOptions
        NSCursor.unhide()
        UserDefaults.standard.removeObject(forKey: Self.reminderKey)
        showSuccess = true
    }

    func turnOnReminders() {
        UserDefaults.standard.set(Date().addingTimeInterval(14 * 86_400), forKey: Self.reminderKey)
    }
}

/// Borderless windows refuse key status by default.
private final class ShieldWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct ScreenCleaningOverlay: View {
    @ObservedObject var session: ScreenCleaningSession
    let main: Bool
    @State private var sweep = false

    /// The session counts down once it runs; before, it says how long it will last.
    private var remaining: Int { session.active ? session.secondsRemaining : ScreenCleaningSession.duration }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                // One wiper pass across the screen when the session starts.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Color(hex: 0x78AAFF).opacity(0.16), location: 0.7), .init(color: .white.opacity(0.5), location: 0.98), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 300, height: geo.size.height * 1.3).rotationEffect(.degrees(8))
                    .offset(x: sweep ? geo.size.width / 2 + 300 : -geo.size.width / 2 - 300)
                if main {
                    VStack(spacing: 10) {
                        Text("Your screen is ready: wipe it.").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                        Text("The keyboard is locked. It ends by itself in \(remaining / 60):\(String(format: "%02d", remaining % 60)).").font(DS.Text.body).monospacedDigit().foregroundStyle(Color(hex: 0xA7ADB8))
                        // Clicks are swallowed while wiping: the keys are the way out.
                        Text("Press ⌘ Esc to leave").font(DS.Text.strong).foregroundStyle(.white).padding(.horizontal, 14).frame(height: DS.Size.button)
                            .background(Capsule().fill(.white.opacity(0.14))).padding(.top, 18)
                    }
                }
            }
            // The light is taller than the screen, which must not move the text.
            .frame(width: geo.size.width, height: geo.size.height).clipped()
        }
        .ignoresSafeArea()
        .onAppear { animate(.timingCurve(0.45, 0, 0.2, 1, duration: 2.2).delay(0.35)) { sweep = true } }
    }
}

struct ScreenCleaningSuccess: View {
    @ObservedObject var session: ScreenCleaningSession
    @State private var remindersOn = false

    var body: some View {
        SheetCard(symbol: "checkmark", tint: DS.safe, title: String(localized: "Your screen is clean"),
                  message: remindersOn ? String(localized: "Noted. TidyMac will remind you in two weeks.") : String(localized: "Once every two weeks is enough. TidyMac can remind you."), width: 440) {
            if !remindersOn { Button("Turn On Reminders") { session.turnOnReminders(); remindersOn = true }.buttonStyle(.secondary) }
            Button("Done") { session.showSuccess = false }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
        }
        .closesOnEscape { session.showSuccess = false }
    }
}
