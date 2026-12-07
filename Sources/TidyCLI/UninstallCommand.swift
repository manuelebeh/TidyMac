import AppKit
import ArgumentParser
import Foundation
import TidyCore

struct AppList: Encodable {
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

    var text: String {
        apps.map { app in
            let extra = [app.bundleId, app.homebrewCask.map { "Homebrew: \($0)" }].compactMap { $0 }
            return Output.plain(([app.name, FileSize.format(app.sizeBytes)] + extra).joined(separator: "  "))
        }.joined(separator: "\n")
    }
}

/// What the app's Uninstaller would remove, without removing it.
struct UninstallPlan: Encodable {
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
    let dryRun = true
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
        var items = [item(app.url, kind: "app", size: size, preselected: true, note: nil,
                          action: Uninstaller.removalAction(for: app, home: home))]
        items += leftovers.map {
            item($0.url, kind: $0.kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"), size: $0.size,
                 preselected: $0.selected, note: $0.note, action: $0.action)
        }
        return UninstallPlan(version: version, name: app.name, bundleId: app.bundleID, homebrewCask: cask,
                             fullDiskAccess: fullDiskAccess,
                             running: AppTerminator.related(to: [app.url] + leftovers.map(\.url), among: open).map(\.name).sorted(),
                             totalBytes: items.reduce(0) { $0 + $1.sizeBytes },
                             preselectedBytes: items.filter(\.preselected).reduce(0) { $0 + $1.sizeBytes }, items: items)
    }

    var text: String {
        var lines = [Output.plain("\(name)  \(bundleId ?? "no bundle id")")]
        for item in items {
            var details = [FileSize.format(item.sizeBytes), Paths.abbreviate(URL(fileURLWithPath: item.path))]
            if item.admin { details.append("(administrator password, deleted for good)") }
            if let note = item.note { details.append("- " + note) }
            if let refused = item.refused { details.append("- refused: " + refused) }
            lines.append("   [\(item.preselected ? "x" : " ")] " + Output.plain(details.joined(separator: "  ")))
        }
        if !running.isEmpty { lines.append("Open now, to quit first: " + Output.plain(running.joined(separator: ", "))) }
        if let homebrewCask { lines.append("Installed by Homebrew (\(Output.plain(homebrewCask))).") }
        lines.append("Total \(FileSize.format(totalBytes)), \(FileSize.format(preselectedBytes)) preselected. Nothing was removed.")
        if !fullDiskAccess {
            lines.append("Partial: this terminal has no Full Disk Access, so some files may be missing.")
        }
        return lines.joined(separator: "\n")
    }
}

struct UninstallCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "List apps, or preview removing one. Nothing is removed.",
        discussion: "tidymac cannot uninstall yet: use the app for that.")

    @Argument(help: "The app's name, bundle id or path.")
    var app: String?

    @Flag(help: "List the installed apps.")
    var list = false

    @Flag(help: "Show what removing the app would take with it.")
    var dryRun = false

    @Flag(help: "Print JSON.")
    var json = false

    func validate() throws {
        if list {
            if app != nil || dryRun { throw ValidationError("--list takes no app.") }
        } else if app == nil {
            throw ValidationError("Name an app, or use --list.")
        } else if !dryRun {
            throw ValidationError("tidymac cannot remove anything yet. Add --dry-run to see what the app would remove.")
        }
    }

    /// A path names one app; a name or a bundle id may name several copies.
    static func matches(_ query: String, in apps: [InstalledApp]) -> [InstalledApp] {
        let wanted = query.lowercased()
        let name = wanted.hasSuffix(".app") ? String(wanted.dropLast(4)) : wanted
        return apps.filter { $0.bundleID?.lowercased() == wanted || $0.name.lowercased() == name }
    }

    func run() throws {
        Output.progress("installed apps")
        let installed = Uninstaller.installedApps()
        guard let app, !list else {
            let sizes = FileSize.allocated(all: installed.map(\.url))
            let report = AppList(version: ToolVersion.current, apps: zip(installed, sizes).map {
                AppList.app($0, size: $1, cask: HomebrewCask.owner(of: $0.url)?.token)
            })
            Output.show(json ? try Output.json(report) : report.text)
            return
        }
        let target = try find(app, in: installed)
        Output.progress("files of " + target.name)
        let plan = UninstallPlan.make(target, size: Uninstaller.size(of: target),
                                      leftovers: Uninstaller.leftovers(for: target, installed: installed),
                                      cask: HomebrewCask.owner(of: target.url)?.token,
                                      fullDiskAccess: Permissions.hasFullDiskAccess, version: ToolVersion.current,
                                      open: Self.openApps())
        Output.show(json ? try Output.json(plan) : plan.text)
    }

    /// The apps that can be asked to quit, as in the app's own window.
    private static func openApps() -> [AppTerminator.App] {
        NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && AppTerminator.canBeAsked(hasDockIcon: $0.activationPolicy == .regular,
                                                         isBackgroundOnly: $0.activationPolicy == .prohibited,
                                                         bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL)
        }.map {
            AppTerminator.App(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier,
                              bundleURL: $0.bundleURL)
        }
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
