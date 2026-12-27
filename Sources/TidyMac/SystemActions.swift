import AppKit
import SwiftUI
import TidyCore

/// Everything the window can do to the Mac, in one place: removing, putting back, quitting apps, ejecting, opening
/// something else. The demo gets the same answers without any of it happening. No view calls the system directly.
@MainActor
struct SystemActions {
    let isDemo: Bool
    init(demo: Bool) { isDemo = demo }

    /// How many times something real was done, for the test that shows the demo does nothing.
    private(set) static var reached = 0
    private func reaches() { Self.reached += 1 }

    // MARK: Files

    /// Removes through `Executor`, which checks each item again right before.
    func run(_ items: [ResultItem], measure: Bool = true, onMeasure: @escaping @Sendable () -> Void = {}) async -> ActionReport {
        guard !isDemo else { return await Demo.pretend(items) }
        reaches()
        return await Task.detached { await Executor.run(items, measure: measure, onMeasure: onMeasure) }.value
    }

    func putBack(_ moves: [TrashMove]) async -> PutBackReport {
        guard !isDemo else { return Demo.putBack(moves) }
        reaches()
        return await Task.detached { PutBack.run(moves) }.value
    }

    func uninstall(_ app: InstalledApp, leftovers: [Leftover], cask: HomebrewCask?) async -> ParentFirstReport {
        guard !isDemo else { return Demo.uninstall(app, leftovers: leftovers, cask: cask) }
        reaches()
        return await Task.detached { await Uninstaller.uninstall(app, leftovers: leftovers, cask: cask) }.value
    }

    /// What is in the person's Trash, deleted for good. Same rule as Cleanup's Trash Bins.
    /// Nil when macOS does not let the Trash be read, which is not the same as an empty one.
    func emptyTrash() async -> ActionReport? {
        guard !isDemo else { return Demo.run([]) }
        let items = await readInBackground { () -> [ResultItem]? in
            guard let kids = try? FileManager.default.contentsOfDirectory(at: Paths.home(".Trash"), includingPropertiesForKeys: nil) else { return nil }
            return kids.map { url -> ResultItem in
                var item = ResultItem.file(url, subtitle: String(localized: "Trash"), action: .delete(url)); item.category = "trash"; return item
            }
        }
        guard let items = items ?? nil else { return nil }
        return await run(items)
    }

    // MARK: Apps

    /// The open apps that hold what is about to be removed.
    func openApps(holding urls: [URL]) -> [NSRunningApplication] { isDemo ? [] : RunningApps.related(to: urls) }

    func quit(_ app: NSRunningApplication, force: Bool = false) {
        guard !isDemo else { return }
        reaches()
        _ = force ? app.forceTerminate() : app.terminate()
    }

    func forceQuit(_ hung: [ForceQuit.Target]) {
        guard !isDemo else { return }
        reaches()
        HungApps.forceQuit(hung)
    }

    // MARK: Drives and the Mac

    func eject(_ drive: SystemMonitor.Drive) async -> Bool {
        guard !isDemo else { return true }
        reaches()
        return await Task.detached { (try? NSWorkspace.shared.unmountAndEjectDevice(at: drive.url)) != nil }.value
    }

    func restart() {
        guard !isDemo else { return }
        reaches()
        // macOS may ask for permission first, and the window must not wait for the answer.
        Task { _ = await readInBackground { Shell.osascript("tell application \"System Events\" to restart") } }
    }

    func speedTest() async -> (download: Double, upload: Double)? {
        guard !isDemo else { return Demo.speed }
        reaches()
        return await readInBackground { SystemMonitor.speedTest() } ?? nil
    }

    // MARK: Elsewhere

    func open(_ url: URL) {
        guard !isDemo else { return }
        reaches()
        NSWorkspace.shared.open(url)
    }

    func reveal(_ url: URL) {
        guard !isDemo else { return }
        reaches()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// Places in System Settings.
enum SettingsPane {
    static let timeMachine = URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!
    static let notifications = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
    static let keyboard = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
    static let battery = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!
    static let appleIntelligence = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!
    static let network = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!
}

/// Where settings are kept. The demo's go to a place of their own, emptied at each start, so that trying a switch there
/// changes nothing for real.
enum Defaults {
    nonisolated(unsafe) static let demo: UserDefaults = {
        let name = "io.github.manuelebeh.TidyMac.demo"
        let store = UserDefaults(suiteName: name) ?? UserDefaults()
        store.removePersistentDomain(forName: name)
        return store
    }()
    static func store(demo isDemo: Bool) -> UserDefaults { isDemo ? demo : .standard }
}
