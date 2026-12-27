import SwiftUI
import TidyCore

/// Downloads, checks and swaps in a release, then quits. Returns what to tell the user when it cannot.
@MainActor
func installAndRestart(_ release: SelfUpdate.Release, progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> String? {
    let failed = String(localized: "The update could not be installed. Download it from the project page instead.")
    do {
        try await UpdateInstaller.stage(release, progress: progress)
        guard UpdateInstaller.apply(relaunch: true) else { return failed }
        NSApp.terminate(nil)
        return nil
    } catch UpdateInstaller.Failure.folderNotWritable {
        return String(localized: "TidyMac cannot replace itself in this folder. Download the update instead.")
    } catch is URLError {
        return String(localized: "The connection was cut. Nothing has changed.")
    } catch {
        return failed
    }
}

/// "A new version is out", in the bottom right corner of the window until it is installed or put off.
struct UpdateCard: View {
    enum Stage: Equatable { case available, downloading(Double), failed(String) }

    @ObservedObject var app: AppState
    @AppStorage(SelfUpdate.latestKey) private var latest = ""
    @AppStorage(SelfUpdate.skippedKey) private var skipped = ""
    @State private var canInstall = false
    @State private var stage = Stage.available
    @State private var dismissed = false

    private var version: String { app.demo ? "7.8" : latest }
    private var shown: Stage { app.stage.update ?? stage }
    private var isShown: Bool { app.demo ? app.stage.update != nil && !dismissed : SelfUpdate.shows(latest, skipped: skipped) }

    var body: some View {
        if isShown, app.sheet == nil {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 38, height: 38).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(DS.Text.strong)
                        Text(line).font(DS.Text.small).foregroundStyle(isFailure ? DS.caution : DS.sub)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                if case .downloading(let done) = shown { ProgressBar(fraction: done, height: 6).padding(.top, 13) } else { buttons.padding(.top, 13) }
            }
            .padding(.horizontal, 16).padding(.vertical, 14).frame(width: DS.Size.side)
            .floating()
            .padding(.trailing, DS.Size.margin).padding(.bottom, 24)
            .transition(Motion.reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .task { if !app.demo, let can = await readInBackground({ UpdateInstaller.canInstall() }) { canInstall = can } }
            .accessibilityElement(children: .contain)
        }
    }

    private var isFailure: Bool { if case .failed = shown { true } else { false } }

    private var title: String {
        switch shown {
        case .available: String(localized: "TidyMac \(version) is available")
        case .downloading(let done): done >= 1 ? String(localized: "TidyMac is restarting…") : String(localized: "Installing TidyMac \(version)")
        case .failed: String(localized: "The update failed")
        }
    }

    private var line: String {
        switch shown {
        case .available: return canInstall || app.demo ? String(localized: "TidyMac will restart.") : String(localized: "To download from the project page.")
        case .downloading(let done):
            let size = app.demo ? 14_000_000 : SelfUpdate.details(of: version)?.size
            return size.map { String(localized: "\(formatSize(Int64(Double($0) * done))) of \(formatSize($0))") } ?? "\(Int(done * 100)) %"
        case .failed(let reason): return reason
        }
    }

    private var buttons: some View {
        HStack(spacing: 7) {
            if shown == .available { Button("What’s New") { showNews() }.buttonStyle(LinkButton(small: true)) }
            Spacer(minLength: 0)
            Button("Later") { if app.demo { dismissed = true } else { skipped = latest } }.buttonStyle(.small)
            Button(isFailure ? String(localized: "Try Again") : canInstall || app.demo ? String(localized: "Install") : String(localized: "Download...")) {
                if canInstall { Task { await install() } } else { app.actions.open(SelfUpdate.page(of: version)) }
            }
            .buttonStyle(PillButton(kind: .primary, small: true))
        }
    }

    /// The text of the release when the check brought it back, its page otherwise.
    private func showNews() {
        guard !app.demo else { app.sheet = .news(NewsSheet.demo); return }
        let details = SelfUpdate.details(of: latest)
        guard let notes = details?.notes, !SelfUpdate.changes(notes).isEmpty else { app.actions.open(SelfUpdate.page(of: latest)); return }
        app.sheet = .news(SelfUpdate.Release(version: latest, page: SelfUpdate.page(of: latest), notes: notes, published: details?.published, size: details?.size))
    }

    /// Only the version is remembered, so the release is asked for again before anything is downloaded.
    private func install() async {
        stage = .downloading(0)
        guard let outcome = try? await SelfUpdate.check() else {
            stage = .failed(String(localized: "Could not reach GitHub. Try again later."))
            return
        }
        guard case .available(let release) = outcome else { stage = .available; return }
        let error = await installAndRestart(release) { done in Task { @MainActor in if case .downloading = stage { stage = .downloading(done) } } }
        if let error { stage = .failed(error) }
    }
}

/// What a version brings, as its release says it.
struct NewsSheet: View {
    let release: SelfUpdate.Release
    @ObservedObject var app: AppState
    let close: () -> Void
    @State private var canInstall = false
    @State private var installing = false
    @State private var error: String?

    static var demo: SelfUpdate.Release {
        let notes = Demo.text("- **The Map reads external drives**: Pick a drive or a folder at the top of the page.\n- **Finished Git worktrees**: Find the copies of branches already merged.\n- **Receipts to export**: Keep a trace of what you removed.",
                              "- **La Carte lit les disques externes** : Choisissez un disque ou un dossier en haut de la page.\n- **Worktrees Git terminés** : Retrouvez les copies de branches déjà fusionnées.\n- **Reçus à exporter** : Gardez une trace de ce que vous avez retiré.")
        return SelfUpdate.Release(version: "7.8", page: SelfUpdate.page(of: "7.8"), notes: notes, published: Date().addingTimeInterval(-5 * 86_400), size: 14_000_000)
    }

    private var line: String? {
        let date = release.published.map { $0.formatted(.dateTime.day().month(.wide)) }, size = release.size.map(formatSize)
        return switch (date, size) {
        case (let date?, let size?): String(localized: "Released on \(date), \(size).")
        case (let date?, nil): String(localized: "Released on \(date).")
        case (nil, _): nil
        }
    }

    var body: some View {
        let changes = SelfUpdate.changes(release.notes ?? "")
        SheetCard(logo: true, title: String(localized: "What’s New in TidyMac \(release.version)"), message: line) {
            Group { if changes.count > 5 { Scroller { rows(changes) }.frame(height: 330) } else { rows(changes) } }.card(radius: 12).padding(.top, 16)
            if let error { NoteBox(text: error, caution: true).padding(.top, 12) }
        } buttons: {
            if installing { Spinner() }
            Button("Later", action: close).buttonStyle(.secondary).keyboardShortcut(.cancelAction)
            Button(canInstall || app.demo ? String(localized: "Install and Restart") : String(localized: "Download update")) {
                if app.demo { close() } else if canInstall { Task { await install() } } else { app.actions.open(release.page); close() }
            }
            .buttonStyle(.primary).disabled(installing).keyboardShortcut(.defaultAction)
        }
        .task { if !app.demo, let can = await readInBackground({ UpdateInstaller.canInstall() }) { canInstall = can } }
    }

    private func rows(_ changes: [SelfUpdate.Change]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(changes.enumerated()), id: \.offset) { i, change in
                if i > 0 { Hairline() }
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.sub).frame(width: 17).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.title).font(change.detail == nil ? DS.Text.body : DS.Text.strong)
                        if let detail = change.detail { Text(detail).font(DS.Text.small).foregroundStyle(DS.sub) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 8)
            }
        }
    }

    private func install() async {
        installing = true
        defer { installing = false }
        guard case .available(let fresh)? = try? await SelfUpdate.check() else { error = String(localized: "Could not reach GitHub. Try again later."); return }
        error = await installAndRestart(fresh)
    }
}
