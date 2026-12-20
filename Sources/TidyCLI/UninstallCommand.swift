import AppKit
import ArgumentParser
import Foundation
import TidyCore

struct AppList: TextReport {
    struct App: Encodable {
        let name: String
        @Nullable var bundleId: String?
        let path: String
        let kind: String
        let store: String
        @Nullable var homebrewCask: String?
        @Nullable var lastUsed: String?
        let sizeBytes: Int64
    }

    let schemaVersion = Output.schemaVersion
    let command = "uninstall_list"
    @Nullable var version: String?
    let apps: [App]

    static func app(_ app: InstalledApp, size: Int64, cask: String?) -> App {
        let store = switch app.store {
        case .appStore: "app_store"
        case .setapp: "setapp"
        case .steam: "steam"
        case .other: "other"
        }
        return App(name: app.name, bundleId: app.bundleID, path: app.url.path,
                   kind: app.kind == .app ? "app" : "audio_plugin", store: store, homebrewCask: cask,
                   lastUsed: app.lastUsed.map { ISO8601DateFormatter().string(from: $0) }, sizeBytes: size)
    }

    func text(_ paint: Paint) -> String {
        Table.lines(apps.map { app in
            [Cell(Output.plain(app.name), paint.bold), Cell(FileSize.format(app.sizeBytes), right: true),
             Cell(joining: [Cell(Output.plain(app.bundleId ?? ""), paint.dim),
                            Cell(app.homebrewCask.map { "Homebrew: " + Output.plain($0) } ?? "", paint.accent)], with: "  ", paint: paint)]
        }, indent: "").joined(separator: "\n")
    }
}

/// What the app's Uninstaller would remove, without removing it.
struct UninstallPlan: TextReport {
    struct Item: Encodable {
        let path: String
        /// "app" for the app itself, else the Uninstaller's group, such as "caches".
        let kind: String
        let sizeBytes: Int64
        let preselected: Bool
        /// Why it is not preselected.
        @Nullable var note: String?
        let action: String
        let removal: String
        let admin: Bool
        /// Why the app would refuse to remove it.
        @Nullable var refused: String?
    }

    let schemaVersion = Output.schemaVersion
    let command = "uninstall"
    var dryRun = true
    @Nullable var version: String?
    let name: String
    @Nullable var bundleId: String?
    /// The Homebrew cask that installed it: the app then also offers to let Homebrew remove it.
    @Nullable var homebrewCask: String?
    let fullDiskAccess: Bool
    /// Open apps that the app would ask to quit first.
    let running: [String]
    let totalBytes: Int64
    let preselectedBytes: Int64
    let items: [Item]
    /// Null for a dry run.
    @Nullable var result: CleanReport.Outcome? = nil
    /// Whether the app itself is gone. Null for a dry run.
    @Nullable var appRemoved: Bool? = nil

    static func make(_ app: InstalledApp, size: Int64, leftovers: [Leftover], cask: String?, fullDiskAccess: Bool,
                     version: String?, home: URL = Paths.home, open: [AppTerminator.App] = []) -> UninstallPlan {
        func item(_ url: URL, kind: String, size: Int64, preselected: Bool, note: String?, action: ItemAction) -> Item {
            let removal = ResultItem(title: url.lastPathComponent, size: size, action: action).removal
            let permanent = Executor.needsRoot(action)
            // A package receipt is forgotten with a command, not removed as a file.
            let refused = action.paths.isEmpty ? nil : RemovalGuard.refusal(for: url, permanent: permanent, home: home)
            return Item(path: url.path, kind: kind, sizeBytes: size, preselected: preselected && refused == nil, note: note,
                        action: ScanReport.name(action), removal: ScanReport.name(removal), admin: permanent, refused: refused)
        }
        var items = [item(app.removalURL, kind: "app", size: size, preselected: true, note: nil,
                          action: Uninstaller.removalAction(for: app, home: home))]
        items += leftovers.map {
            item($0.url, kind: $0.kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"), size: $0.size,
                 preselected: $0.selected, note: $0.note, action: $0.action)
        }
        return UninstallPlan(version: version, name: app.name, bundleId: app.bundleID, homebrewCask: cask,
                             fullDiskAccess: fullDiskAccess,
                             running: AppTerminator.related(to: [app.url, app.removalURL] + leftovers.map(\.url), among: open).map(\.name).sorted(),
                             totalBytes: items.reduce(0) { $0 + $1.sizeBytes },
                             preselectedBytes: items.filter(\.preselected).reduce(0) { $0 + $1.sizeBytes }, items: items)
    }

    func text(_ paint: Paint) -> String {
        var lines = [paint.bold(Output.plain(name)) + "  " + paint.dim(Output.plain(bundleId ?? "no bundle id"))]
        lines += Table.lines(items.map { item in
            var notes: [Cell] = []
            if item.admin { notes.append(Cell("(administrator password, deleted for good)", paint.red)) }
            if let note = item.note { notes.append(Cell("- " + Output.plain(note), paint.dim)) }
            if let refused = item.refused { notes.append(Cell("- refused: " + Output.plain(refused), paint.red)) }
            return [Cell(item.preselected ? "●" : "○") { _ in paint.mark(item.preselected) },
                    Cell(FileSize.format(item.sizeBytes), right: true),
                    Cell(Output.plain(Paths.abbreviate(URL(fileURLWithPath: item.path))), item.kind == "app" ? paint.bold : { $0 }),
                    Cell(joining: notes, with: "  ", paint: paint)]
        })
        lines.append("")
        if !running.isEmpty { lines.append(paint.amber("Open now, to quit first: ") + Output.plain(running.joined(separator: ", "))) }
        if let homebrewCask { lines.append(paint.dim("Installed by Homebrew (") + paint.accent(Output.plain(homebrewCask)) + paint.dim(").")) }
        if let result {
            lines += CleanReport.lines(of: result, selected: items.filter(\.preselected).count, paint: paint)
            if appRemoved == false { lines.append(paint.amber("\(Output.plain(name)) is still installed, so its files were not touched.")) }
        } else {
            lines.append(paint.dim("Total ") + paint.bold(FileSize.format(totalBytes)) + paint.separator
                            + FileSize.format(preselectedBytes) + paint.dim(" preselected. Nothing was removed."))
        }
        if !fullDiskAccess {
            lines.append(paint.amber("Partial: this terminal has no Full Disk Access, so some files may be missing."))
        }
        return lines.joined(separator: "\n")
    }
}

struct UninstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "List apps, preview removing one, or remove it to the Trash.",
        discussion: """
        --list prints the installed apps. --dry-run shows what removing one would take with it. Without either, the \
        app and the files the app ticks go to the Trash, and the files are only removed once the app is gone.

        Without a terminal, or with --json, nothing is removed unless --yes is given. With a terminal, the list is \
        shown and you are asked. An app that is open, TidyMac itself, apps in system folders and anything that needs \
        the administrator password are left for the app. --keep leaves a file out; --include adds one the app does \
        not tick. --homebrew has Homebrew remove an app it installed, which deletes it for good.

        Exit status: 0 removed, 1 not removed or only partly, 2 refused (no --yes, an app that is open, wrong \
        arguments), 3 macOS did not allow it (App Management, Full Disk Access), 130 stopped.
        """)

    @Argument(help: "The app's name, bundle id or path.")
    var app: String?

    @Flag(help: "List the installed apps.")
    var list = false

    @Flag(help: "Show what removing the app would take with it.")
    var dryRun = false

    @Flag(help: "Do not ask. Needed without a terminal.")
    var yes = false

    @Flag(help: "Have Homebrew remove an app it installed. This deletes it for good.")
    var homebrew = false

    @Option(name: .customLong("keep"), help: ArgumentHelp("Leave this file or folder out. Can be repeated.", valueName: "path"),
            completion: .file())
    var keep: [String] = []

    @Option(name: .customLong("include"), help: ArgumentHelp("Also remove this file the app does not tick. Can be repeated.", valueName: "path"),
            completion: .file())
    var include: [String] = []

    @Flag(help: "Print JSON. It never asks: add --yes to remove.")
    var json = false

    func validate() throws {
        if list {
            if app != nil || dryRun || yes || homebrew || !keep.isEmpty || !include.isEmpty {
                throw ValidationError("--list takes no app and no other option but --json.")
            }
        } else if app == nil {
            throw ValidationError("Name an app, or use --list.")
        } else if dryRun, yes || homebrew {
            throw ValidationError("--dry-run removes nothing, so --yes and --homebrew have nothing to do.")
        }
    }

    /// A path names one app; a name or a bundle id may name several copies.
    static func matches(_ query: String, in apps: [InstalledApp]) -> [InstalledApp] {
        let wanted = query.lowercased()
        let name = wanted.hasSuffix(".app") ? String(wanted.dropLast(4)) : wanted
        return apps.filter { $0.bundleID?.lowercased() == wanted || $0.name.lowercased() == name }
    }

    func run() async throws {
        let removing = app != nil && !list && !dryRun
        // Decided before anything is looked at, so that a script missing --yes fails every time.
        let canAsk = !json && isatty(STDIN_FILENO) != 0
        if removing && !yes && !canAsk {
            Output.error("Nothing is removed without --yes when there is no terminal to ask. Try --dry-run first.")
            throw ExitCode(CommandLineTool.refused)
        }
        Output.progress("installed apps")
        let installed = Uninstaller.installedApps()
        guard let app, !list else {
            let sizes = FileSize.allocated(all: installed.map(\.removalURL))
            let report = AppList(version: ToolVersion.current, apps: zip(installed, sizes).map {
                AppList.app($0, size: $1, cask: HomebrewCask.owner(of: $0.url)?.token)
            })
            try Output.show(report, json: json)
            return
        }
        let target = try find(app, in: installed)
        Output.progress("files of " + target.name)
        let size = Uninstaller.size(of: target)
        let cask = HomebrewCask.owner(of: target.url)
        let selection: UninstallSelection
        do {
            selection = try UninstallSelection.make(Uninstaller.leftovers(for: target, installed: installed), keep: keep, include: include)
        } catch let error as ValidationError {
            Output.error(error.message)
            throw ExitCode(CommandLineTool.refused)
        }
        let open = OpenApps.current()
        var plan = UninstallPlan.make(target, size: size, leftovers: selection.adjusted, cask: cask?.token,
                                      fullDiskAccess: Permissions.hasFullDiskAccess, version: ToolVersion.current, open: open)
        guard removing else { try Output.show(plan, json: json); return }

        if let reason = Self.refusal(for: target, cask: cask, homebrew: homebrew) {
            Output.error(reason)
            throw ExitCode(CommandLineTool.refused)
        }
        if !plan.running.isEmpty {
            Output.error("Quit \(Output.plain(plan.running.joined(separator: ", "))) first: it uses files of \(Output.plain(target.name)).")
            throw ExitCode(CommandLineTool.refused)
        }
        if !yes {
            Output.show(plan.text(.stdout))
            let how = homebrew ? "Homebrew removes the app for good" : "to the Trash"
            guard Self.confirm("Remove \(target.name) and \(selection.taken.count) files, \(how)? [y/N] ") else {
                Output.error("Nothing was removed.")
                throw ExitCode(CommandLineTool.refused)
            }
        }
        if RunLock.isHeld() {
            Output.error("TidyMac is cleaning right now. Try again when it is done.")
            throw ExitCode.failure
        }

        var chosen = target
        chosen.size = size
        let leftovers = selection.taken
        let work = Task.detached {
            await Uninstaller.uninstall(chosen, leftovers: leftovers, cask: homebrew ? cask : nil, administrator: false, source: "cli")
        }
        let watch = Interrupt.watch(work)
        let result = await work.value
        watch.cancel()
        signal(SIGINT, SIG_DFL)

        plan.dryRun = false
        plan.result = CleanReport.outcome(result.report)
        plan.appRemoved = result.parentRemoved
        try Output.show(plan, json: json)
        if result.parentRemoved, !homebrew, let cask {
            Output.error("Homebrew still lists it. To clear that: brew uninstall --cask --force \(cask.token)")
        }
        let code = Self.exitCode(result)
        if code != 0 { throw ExitCode(code) }
    }

    /// Why the app cannot be removed from here, when it cannot.
    static func refusal(for app: InstalledApp, cask: HomebrewCask?, homebrew: Bool) -> String? {
        if app.bundleID == BundleMigration.bundleID { return "tidymac does not remove TidyMac itself. Use the app's own uninstaller." }
        if homebrew, cask == nil { return "No Homebrew cask owns \(Output.plain(app.name))." }
        // Root owns it, or it sits in a system folder: only the administrator prompt removes it, and tidymac never asks.
        if !homebrew, case .adminDelete = Uninstaller.removalAction(for: app) {
            return "\(Output.plain(app.name)) needs the administrator password to be removed. Use the app."
        }
        return nil
    }

    /// 0 when the app is gone and nothing failed, 3 when macOS refused to move the app, 130 when stopped.
    static func exitCode(_ result: ParentFirstReport) -> Int32 {
        if !result.report.notStarted.isEmpty { return 130 }
        if !result.parentRemoved { return result.report.needsAccess.isEmpty ? 1 : CommandLineTool.noPermission }
        return result.report.failed.isEmpty && result.report.busy.isEmpty ? 0 : 1
    }

    private static func confirm(_ question: String) -> Bool {
        FileHandle.standardError.write(Data(Output.question(question).utf8))
        guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return answer == "y" || answer == "yes"
    }

    private func find(_ query: String, in installed: [InstalledApp]) throws -> InstalledApp {
        if query.contains("/") {
            let url = Folder.url(query)
            if let found = installed.first(where: { $0.url.standardizedFileURL.path == url.path }) ?? Uninstaller.app(at: url) {
                return found
            }
        }
        let found = Self.matches(query, in: installed)
        if found.count > 1 {
            throw ValidationError("Several apps match. Give the path: "
                                    + found.map { "'\(Output.plain($0.url.path))'" }.joined(separator: ", "))
        }
        guard let app = found.first else {
            Output.error("No app matches '\(Output.plain(query))'. See 'tidymac uninstall --list'.")
            throw ExitCode.failure
        }
        return app
    }
}
