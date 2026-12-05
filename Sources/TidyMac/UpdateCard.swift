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

/// "A new version is out", in the bottom right corner of the window until it is installed or put off.
struct UpdateCard: View {
    @AppStorage(SelfUpdate.latestKey) private var latest = ""
    @AppStorage(SelfUpdate.skippedKey) private var skipped = ""
    @State private var canInstall = false
    @State private var installing = false
    @State private var error: String?

    var body: some View {
        if SelfUpdate.shows(latest, skipped: skipped) {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 10) {
                    IconChip(symbol: "arrow.down", tint: DS.safe, size: 26)
                    Text("TidyMac \(latest) is available").font(.system(size: 12.5, weight: .semibold))
                    if installing { ProgressView().controlSize(.small) }
                    if canInstall {
                        Button("Install and Restart") { Task { await install() } }.buttonStyle(SecondaryButtonStyle())
                        Link("What’s new", destination: SelfUpdate.page(of: latest)).font(.system(size: 12.5))
                    } else {
                        Button("Download update") { NSWorkspace.shared.open(SelfUpdate.page(of: latest)) }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Later") { skipped = latest }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                .disabled(installing)
                if let error { Text(error).font(.caption).foregroundStyle(DS.danger) }
            }
            .padding(DS.Space.item)
            .card()
            .padding(DS.Space.item)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .background(DS.window)
            .task { canInstall = await Task.detached { UpdateInstaller.canInstall() }.value }
        }
    }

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
