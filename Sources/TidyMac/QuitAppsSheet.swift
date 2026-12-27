import SwiftUI
import TidyCore

/// Running apps related to the files about to be removed, read from NSWorkspace.
@MainActor
enum RunningApps {
    /// Apps with a Dock icon or in the menu bar; Finder and TidyMac itself are never asked to quit.
    static func related(to urls: [URL]) -> [NSRunningApplication] {
        let running = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.processIdentifier != getpid()
                && AppTerminator.canBeAsked(hasDockIcon: $0.activationPolicy == .regular, isBackgroundOnly: $0.activationPolicy == .prohibited,
                                            bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL)
        }
        let candidates = running.map {
            AppTerminator.App(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL)
        }
        let pids = Set(AppTerminator.related(to: urls, among: candidates).map(\.pid))
        return running.filter { pids.contains($0.processIdentifier) }
    }
}

/// Asks to quit the apps holding files about to be removed: Quit / Quit All, Force Quit for apps that do not quit,
/// or Ignore and Continue. It continues on its own once every app has quit.
struct QuitAppsSheet: View {
    @State var apps: [NSRunningApplication]
    let onContinue: () -> Void
    let onCancel: () -> Void
    /// When Quit was asked for each app; after `patience` an app still running is shown as not responding.
    @State private var asked: [pid_t: Date] = [:]
    @State private var now = Date()
    @State private var finished = false
    private let patience: TimeInterval = 5
    @Environment(\.demo) private var demo

    var body: some View {
        QuitCard(rows: apps.map { app in
            QuitCard.Row(id: "\(app.processIdentifier)", name: app.localizedName ?? String(localized: "Application"), icon: app.icon, state: state(app),
                         quit: { quit(app) }, force: { SystemActions(demo: demo).quit(app, force: true) })
        }, ignore: finish, cancel: onCancel) { apps.filter { asked[$0.processIdentifier] == nil }.forEach(quit) }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                animate(Motion.fold) { apps.removeAll(where: \.isTerminated) }
                now = Date()
                if apps.isEmpty { finish(); return }
            }
        }
    }

    /// The poll and the button can both end the sheet; the caller runs only once.
    private func finish() {
        guard !finished else { return }
        finished = true
        onContinue()
    }

    private func quit(_ app: NSRunningApplication) {
        asked[app.processIdentifier] = Date()
        SystemActions(demo: demo).quit(app)
    }

    private func state(_ app: NSRunningApplication) -> QuitCard.Row.State {
        guard let since = asked[app.processIdentifier] else { return .open }
        return now.timeIntervalSince(since) > patience ? .stuck : .closing
    }
}

/// How the quit sheet looks, whatever apps are in it.
struct QuitCard: View {
    struct Row: Identifiable {
        enum State { case open, closing, stuck }
        let id: String, name: String
        var icon: NSImage?
        /// The demo's apps have no icon of their own.
        var demo: URL?
        var line: String?
        let state: State
        var quit: () -> Void = {}
        var force: () -> Void = {}
    }

    let rows: [Row]
    let ignore: () -> Void
    let cancel: () -> Void
    let quitAll: () -> Void

    var body: some View {
        let one = rows.count == 1 ? rows[0].name : nil
        SheetCard(symbol: "macwindow", title: one.map { String(localized: "Quit \($0) to continue?") } ?? String(localized: "Quit these apps to continue?"),
                  message: String(localized: "Removing the files of an open app can make it lose your work. Save it first."),
                  link: SheetLink(title: String(localized: "Ignore and Continue"), action: ignore)) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    if i > 0 { Hairline() }
                    HStack(spacing: 12) {
                        if let demo = row.demo { AppIcon(url: demo, size: 26) }
                        else if let icon = row.icon { Image(nsImage: icon).resizable().interpolation(.high).frame(width: 26, height: 26).accessibilityHidden(true) }
                        else { AreaTile(symbol: "globe", color: Color(hex: 0x7B8492), size: 26) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.name).font(DS.Text.strong)
                            Text(line(row)).font(DS.Text.small).foregroundStyle(row.state == .stuck ? DS.caution : DS.sub).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        switch row.state {
                        case .open: Button("Quit", action: row.quit).buttonStyle(.small)
                        case .closing: Spinner()
                        case .stuck: Button("Force Quit", action: row.force).buttonStyle(.small)
                        }
                    }
                    .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 7).frame(minHeight: 50)
                }
            }
            .card(radius: 12).padding(.top, 16)
        } buttons: {
            Button("Cancel", action: cancel).buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(one.map { String(localized: "Quit \($0)") } ?? String(localized: "Quit All"), action: quitAll).buttonStyle(.primary).keyboardShortcut(.defaultAction)
                .disabled(!rows.contains { $0.state == .open })
        }
    }

    private func line(_ row: Row) -> String {
        switch row.state {
        case .open: row.line ?? String(localized: "Uses files about to be removed")
        case .closing: String(localized: "Closing…")
        case .stuck: String(localized: "Not responding. Forcing it loses what is not saved.")
        }
    }
}
