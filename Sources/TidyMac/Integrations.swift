import AppKit
import SwiftUI
import TidyCore

/// The "Uninstall with TidyMac" service declared in Info.plist (`NSServices`). A service rather than a Finder Sync
/// extension, since a SwiftPM build cannot produce an extension.
@MainActor
final class FinderService: NSObject {
    static let shared = FinderService()

    @objc func uninstallApplications(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard let app = urls.first(where: { $0.pathExtension == "app" }) else {
            error.pointee = String(localized: "Select an application to uninstall.") as NSString
            return
        }
        // The same link Shortcuts can open; it brings the main window forward on the Uninstaller.
        NSWorkspace.shared.open(Uninstaller.uninstallURL(for: app))
    }
}

/// "Move TidyMac to Applications?" on launch when it runs from somewhere else, such as Downloads or a disk image.
@MainActor
enum MoveOffer {
    static func offerIfNeeded(_ app: AppState) {
        guard Bundle.main.bundleIdentifier != nil, MoveToApplications.shouldOffer(bundle: Bundle.main.bundleURL) else { return }
        NSApp.activate(ignoringOtherApps: true)
        app.sheet = .move
    }
}

struct MoveSheet: View {
    let close: () -> Void
    @State private var problem: String?
    @State private var moving = false
    @Environment(\.demo) private var demo

    private var folder: String { demo ? Demo.text("Downloads", "Téléchargements") : FileManager.default.displayName(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path) }

    var body: some View {
        SheetCard(logo: true, title: String(localized: "Move TidyMac to Applications?"),
                  message: String(localized: "The app is open from \(folder). In Applications, it can update itself and keep its permissions."), width: 440) {
            if let problem { NoteBox(text: problem, caution: true).padding(.top, 12) }
        } buttons: {
            Button("Not Now") {
                if !demo { UserDefaults.standard.set(true, forKey: MoveToApplications.declinedKey) }
                close()
            }
            .buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button("Move and Reopen", action: move).buttonStyle(.primary).keyboardShortcut(.defaultAction).disabled(moving)
        }
    }

    private func move() {
        guard !demo else { close(); return }
        let bundle = Bundle.main.bundleURL
        moving = true
        defer { moving = false }
        do {
            relaunch(from: try MoveToApplications.move(bundle))
        } catch MoveToApplications.Failure.needsAdministrator {
            do { relaunch(from: try MoveToApplications.moveAsAdministrator(bundle)) } catch { fail(error) }
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: Error) { problem = String(localized: "TidyMac could not be moved to Applications. \(error.localizedDescription)") }

    private func relaunch(from app: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: config) { @Sendable _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
