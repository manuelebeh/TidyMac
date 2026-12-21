import SwiftUI
import TidyCore

/// Downloads, checks and swaps in a release, then quits. Returns what to tell the user when it cannot.
@MainActor
func installAndRestart(_ release: SelfUpdate.Release) async -> String? {
    let failed = String(localized: "The update could not be installed. Download it from the project page instead.")
    do {
        try await UpdateInstaller.stage(release)
        guard UpdateInstaller.apply(relaunch: true) else { return failed }
        NSApp.terminate(nil)
        return nil
    } catch UpdateInstaller.Failure.folderNotWritable {
        return String(localized: "TidyMac cannot replace itself in this folder. Download the update instead.")
    } catch {
        return failed
    }
}

/// "A new version is out", floating over the bottom right corner of the window until it is installed or put off.
struct UpdateCard: View {
    @AppStorage(SelfUpdate.latestKey) private var latest = ""
    @AppStorage(SelfUpdate.skippedKey) private var skipped = ""
    @State private var canInstall = false
    @State private var installing = false
    @State private var error: String?

    var body: some View {
        if SelfUpdate.shows(latest, skipped: skipped) {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    Text("TidyMac \(latest) is available").font(.system(size: 13)).padding(.trailing, 4)
                    if installing { ProgressView().controlSize(.small) }
                    Button(canInstall ? "Install and Restart" : "Download update") {
                        if canInstall { Task { await install() } } else { openPage() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("What’s new") { openPage() }.buttonStyle(SecondaryButtonStyle())
                    Button("Later") { skipped = latest }.buttonStyle(SecondaryButtonStyle())
                }
                .disabled(installing)
                if let error { Text(error).font(.caption).foregroundStyle(DS.danger) }
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 10))
            // The card colour is see-through in dark mode, so the window colour goes under it.
            .background {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                shape.fill(DS.window).overlay(shape.fill(DS.card)).overlay(shape.strokeBorder(DS.border))
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            }
            .padding(20)
            .task { if let can = await readInBackground({ UpdateInstaller.canInstall() }) { canInstall = can } }
        }
    }

    private func openPage() { NSWorkspace.shared.open(SelfUpdate.page(of: latest)) }

    /// Only the version is remembered, so the release is asked for again before anything is downloaded.
    private func install() async {
        installing = true; error = nil
        defer { installing = false }
        guard let outcome = try? await SelfUpdate.check() else {
            error = String(localized: "Could not reach GitHub. Try again later.")
            return
        }
        if case .available(let release) = outcome { error = await installAndRestart(release) }
    }
}
