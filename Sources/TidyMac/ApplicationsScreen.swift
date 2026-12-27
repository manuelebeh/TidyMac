import SwiftUI
import TidyCore

/// Applications: the list of installed apps, the thing people come here for, and behind one button the page of their
/// updates, of what removed apps left behind, and of installers nobody needs any more.
struct ApplicationsScreen: View {
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController
    @ObservedObject private var network = NetworkWatcher.shared
    @State private var focus: ResultsList.Focus?
    @State private var hovered: String?

    /// Nothing answered: without a connection, "up to date" would be a guess.
    private var isOffline: Bool {
        if app.demo { return app.stage.offline }
        return network.isOffline && controller.hasResults && !controller.groups.contains { $0.id == "updates" && !$0.isEmpty }
    }

    var body: some View {
        switch app.applicationsTab {
        case .apps:
            UninstallerSheet(module: .applications, filter: app.showsUnusedApps ? .unused : .all, select: app.uninstallTarget, embedded: true, app: app)
                // A link opened while the page shows starts it again on the new app.
                .id("\(app.uninstallTarget?.path ?? "")\(app.showsUnusedApps)")
        case .updates:
            VStack(spacing: 0) {
                if isOffline {
                    PageHeader(title: Module.applications.name, subtitle: String(localized: "Updates and leftovers"), back: { app.openApplications(.apps) }, backLabel: String(localized: "Back to \(Module.applications.name)")) {
                        Button { app.openApplications(.apps) } label: { Label("Uninstall an App", systemImage: "macwindow") }.buttonStyle(.secondary)
                    }
                    EmptyState(art: .rows, symbol: "wifi.slash", title: String(localized: "No Internet connection"),
                               message: String(localized: "TidyMac could not look for updates. Check your connection and try again."), actionTitle: String(localized: "Try Again")) { controller.scanAll() }
                        .padding(.bottom, 44).frame(maxHeight: .infinity)
                } else {
                    ResultsHeader(app: app, controller: controller)
                    ResultsPage(app: app, controller: controller, byName: false, focus: $focus, hovered: $hovered)
                }
            }
        }
    }
}
