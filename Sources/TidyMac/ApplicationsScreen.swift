import SwiftUI
import TidyCore

enum ApplicationsTab: Hashable { case apps, updates }

/// Applications: opens on the list of installed apps, the thing people come here for. The second tab is the
/// module's scan for updates, leftovers of removed apps and installers left behind.
struct ApplicationsScreen: View {
    @ObservedObject var app: AppState
    @ObservedObject var controller: ModuleController

    @Namespace private var tabNS

    /// Two pages, one switch: the highlight slides from one to the other.
    private var tabs: some View {
        HStack(spacing: 2) {
            tab(.apps, String(localized: "Apps"), symbol: "square.grid.2x2.fill")
            tab(.updates, String(localized: "Updates & Leftovers"), symbol: "arrow.triangle.2.circlepath")
        }
        .padding(3)
        .background(Capsule().fill(DS.track))
    }

    private func tab(_ value: ApplicationsTab, _ title: String, symbol: String) -> some View {
        let on = app.applicationsTab == value
        return Button {
            withAnimation(Motion.animation(.spring(response: 0.38, dampingFraction: 0.82))) { app.applicationsTab = value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: on ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .padding(.horizontal, 14).frame(height: 30)
            .background {
                if on {
                    Capsule().fill(DS.card)
                        .overlay(Capsule().strokeBorder(DS.border, lineWidth: 0.8))
                        .matchedGeometryEffect(id: "applicationsTab", in: tabNS)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        Group {
            switch app.applicationsTab {
            case .apps:
                VStack(alignment: .leading, spacing: 0) {
                    ScreenHeader(title: Module.applications.name, subtitle: String(localized: "Select an app to see everything it leaves on your Mac.")) {
                        tabs
                    }
                    .headerPadding()
                    UninstallerSheet(module: .applications, embedded: true)
                }
            case .updates:
                ModuleScreen(controller: controller, accessory: AnyView(tabs))
            }
        }
    }
}
