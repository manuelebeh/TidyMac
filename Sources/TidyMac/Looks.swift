import SwiftUI
import TidyCore

/// How a category of results is shown: its symbol, one short line, and the few letters that fit on the disk bar. The
/// engines keep their own texts, which the command line tool also prints.
struct CategoryLook {
    let symbol: String
    var short: String?
    var line: String?

    static func of(_ group: ResultGroup) -> CategoryLook {
        let known = of(id: group.id)
        return CategoryLook(symbol: known?.symbol ?? (NSImage(systemSymbolName: group.symbol, accessibilityDescription: nil) == nil ? "folder" : group.symbol),
                            short: known?.short ?? group.title, line: known?.line ?? group.description)
    }

    static func of(id: String) -> CategoryLook? {
        switch id {
        // Cleanup
        case "user-cache": .init(symbol: "square.stack.3d.up", short: String(localized: "Caches"), line: String(localized: "Apps make them again to load faster."))
        case "system-cache": .init(symbol: "square.stack.3d.up", short: String(localized: "Caches"), line: String(localized: "macOS makes them again when needed."))
        case "user-logs": .init(symbol: "doc.text", short: String(localized: "Logs"), line: String(localized: "Activity and crash logs written by your apps."))
        case "system-logs": .init(symbol: "doc.text", short: String(localized: "Logs"), line: String(localized: "Logs written by macOS."))
        case "xcode": .init(symbol: "chevron.left.forwardslash.chevron.right", short: "Xcode", line: String(localized: "Xcode makes again what it needs."))
        case "old-tool-versions": .init(symbol: "clock.arrow.circlepath", short: String(localized: "Old versions"), line: String(localized: "Versions of node, Rust, Python and uv that nothing is seen to use."))
        case "old-ide-caches": .init(symbol: "terminal", short: String(localized: "Editors"), line: String(localized: "Left by versions of your editors that are no longer installed."))
        case "old-chromium": .init(symbol: "globe", short: "Chromium", line: String(localized: "Old copies kept inside your apps after an update."))
        case "app-caches": .init(symbol: "globe", short: String(localized: "Web"), line: String(localized: "Pages and apps load more slowly the first time."))
        case "dev-tools": .init(symbol: "terminal", short: String(localized: "Tools"), line: String(localized: "Downloaded again when needed."))
        case "sim-runtimes": .init(symbol: "iphone", short: String(localized: "Simulators"), line: String(localized: "Xcode downloads them again if you need them."))
        case "docker": .init(symbol: "shippingbox", short: "Docker", line: String(localized: "Running containers and volumes stay."))
        case "homebrew": .init(symbol: "shippingbox", short: "Homebrew", line: String(localized: "Old versions and downloads that Homebrew itself would remove."))
        case "ios-backups": .init(symbol: "iphone", short: String(localized: "iOS backups"), line: String(localized: "Local backups of your iPhone and iPad."))
        case "ios-updates": .init(symbol: "iphone", short: String(localized: "iOS updates"), line: String(localized: "Update files your Mac downloaded for your devices."))
        case "incomplete-downloads": .init(symbol: "arrow.down.to.line", short: String(localized: "Downloads"), line: String(localized: "Selected once untouched for more than a week."))
        case "broken-prefs": .init(symbol: "gearshape", short: String(localized: "Settings"), line: String(localized: "Settings files that can no longer be read."))
        case "broken-login": .init(symbol: "power", short: String(localized: "Startup"), line: String(localized: "They point to an app that is gone."))
        case "deleted-users": .init(symbol: "person.crop.circle.badge.checkmark", short: String(localized: "Accounts"), line: String(localized: "Home folders of accounts removed from this Mac."))
        case "ai-junk": .init(symbol: "brain", short: String(localized: "AI"), line: String(localized: "Caches and logs of AI tools."))
        case "local-models": .init(symbol: "brain", short: String(localized: "AI models"), line: String(localized: "A removed model has to be downloaded again before use."))
        case "mail": .init(symbol: "paperclip", short: String(localized: "Mail"), line: String(localized: "Copies of attachments opened in Mail. The messages keep theirs."))
        case "trash": .init(symbol: "trash", short: String(localized: "Trash"), line: String(localized: "Items already removed. They will be deleted for good."))
        case "external-drives": .init(symbol: "externaldrive", short: String(localized: "Drives"), line: String(localized: "Files the Finder leaves on drives. They are deleted for good."))
        // Files to Review
        case "large-old": .init(symbol: "scalemass", line: String(localized: "Over 50 MB, the largest first."))
        case "project-artifacts": .init(symbol: "folder.badge.gearshape", line: String(localized: "The project makes them again on the next build."))
        case "downloads": .init(symbol: "opticaldisc", line: String(localized: "Downloaded more than a month ago."))
        case "installers": .init(symbol: "opticaldisc", line: String(localized: "Remove those whose app is installed."))
        case "duplicates": .init(symbol: "square.on.square", line: String(localized: "Identical copies. The most recent one is kept."))
        case "similar": .init(symbol: "photo.on.rectangle", line: String(localized: "Nearly identical photos. The largest one is kept."))
        case "icloud-downloads": .init(symbol: "icloud", line: String(localized: "Already in iCloud Drive. The file stays visible and downloads again when opened."))
        case "git-worktrees": .init(symbol: "arrow.triangle.branch", line: String(localized: "Merged branch, nothing waiting to be committed."))
        // Startup & Maintenance
        case "login-items": .init(symbol: "person.crop.circle.badge.checkmark", line: String(localized: "Apps that open when you log in."))
        case "background-items": .init(symbol: "cpu", line: String(localized: "Agents and daemons that run without a window."))
        case "maintenance": .init(symbol: "speedometer", line: String(localized: "Most ask once for your administrator password."))
        case "snapshots": .init(symbol: "clock.arrow.circlepath", line: String(localized: "macOS removes them by itself. Removing one cannot be undone."))
        // Privacy & Security
        case "security-settings": .init(symbol: "shield.lefthalf.filled", line: String(localized: "Protections of macOS that are turned off."))
        case "xprotect": .init(symbol: "shield.lefthalf.filled", line: String(localized: "Kept up to date by macOS"))
        case "privacy": .init(symbol: "eye.slash", line: String(localized: "Histories, cookies and lists of recent items."))
        case "firefox-history": .init(symbol: "clock.arrow.circlepath", line: String(localized: "Firefox keeps it with your bookmarks, so TidyMac leaves it alone."))
        case "permissions": .init(symbol: "key", line: String(localized: "Once revoked, macOS asks again the next time."))
        case "malware": .init(symbol: "ladybug", line: String(localized: "Unsigned, or run from an unusual folder. This is not a virus scan."))
        // Applications
        case "updates": .init(symbol: "arrow.up.circle", line: String(localized: "Latest features and security fixes."))
        case "leftovers": .init(symbol: "puzzlepiece.extension", line: String(localized: "No matching app is installed."))
        default: nil
        }
    }
}

/// How a tool is shown in All Tools, in the search and on a page that was not scanned yet.
struct ToolLook {
    let symbol: String, line: String

    static func of(_ tool: Tool) -> ToolLook {
        switch tool.id {
        case "screenCleaning": .init(symbol: "display", line: String(localized: "Black screen, locked keyboard"))
        case "aiClutter": .init(symbol: "brain", line: String(localized: "Caches, logs and local models"))
        case "leftovers": .init(symbol: "puzzlepiece.extension", line: String(localized: "What removed apps left behind"))
        case "updateApps": .init(symbol: "arrow.up.circle", line: String(localized: "Developer, App Store, Homebrew"))
        case "applicationPermissions": .init(symbol: "key", line: String(localized: "Camera, microphone, files"))
        case "backgroundItems": .init(symbol: "cpu", line: String(localized: "Agents and daemons"))
        case "developerJunk": .init(symbol: "chevron.left.forwardslash.chevron.right", line: String(localized: "Build folders, simulators, Docker"))
        case "deviceFiles": .init(symbol: "iphone", line: String(localized: "Backups and updates"))
        case "duplicateFinder": .init(symbol: "square.on.square", line: String(localized: "Identical copies"))
        case "downloads": .init(symbol: "opticaldisc", line: String(localized: "Files used only once"))
        case "externalDrives": .init(symbol: "externaldrive", line: String(localized: ".DS_Store and ._ files"))
        case "laof": .init(symbol: "scalemass", line: String(localized: "Over 50 MB, rarely opened"))
        case "loginItems": .init(symbol: "person.crop.circle.badge.checkmark", line: String(localized: "What opens with your Mac"))
        case "mailAttachments": .init(symbol: "paperclip", line: String(localized: "Copies opened in Mail"))
        case "maintenanceTasks": .init(symbol: "speedometer", line: String(localized: "DNS, Spotlight, permissions"))
        case "malwareFinder": .init(symbol: "ladybug", line: String(localized: "Unsigned or hidden"))
        case "privacyItems": .init(symbol: "eye.slash", line: String(localized: "Histories and cookies"))
        case "securitySettings": .init(symbol: "shield.lefthalf.filled", line: String(localized: "Gatekeeper, FileVault, firewall"))
        case "similarImages": .init(symbol: "photo.on.rectangle", line: String(localized: "Bursts and edits"))
        case "systemJunk": .init(symbol: "square.stack.3d.up", line: String(localized: "Caches, logs and leftovers"))
        case "timeMachineSnapshot": .init(symbol: "clock.arrow.circlepath", line: String(localized: "Local snapshots"))
        case "trashBin": .init(symbol: "trash", line: String(localized: "Every Trash of the Mac"))
        case "uninstaller": .init(symbol: "macwindow", line: String(localized: "The app and all its files"))
        default: .init(symbol: "folder", line: tool.description)
        }
    }

    /// Words someone may type for a page or a tool besides its name. The tools' own keywords are in English.
    static func words(_ id: String) -> [String] {
        let words: String = switch id {
        case "systemJunk", "cleanup": String(localized: "cache, logs, junk, space")
        case "developerJunk": String(localized: "npm, docker, xcode, node_modules, cache, build")
        case "aiClutter": String(localized: "ollama, models, cache, llm")
        case "duplicateFinder": String(localized: "copies, same files")
        case "uninstaller", "applications": String(localized: "uninstall, remove an app, apps")
        case "loginItems", "performance": String(localized: "startup, login, boot")
        case "screenCleaning": String(localized: "wipe, keyboard, display")
        case "laof", "clutter": String(localized: "large, old, videos, space")
        case "spaceLens": String(localized: "folders, size, space, map")
        case "securitySettings", "protection": String(localized: "firewall, protection, privacy")
        case "maintenanceTasks": String(localized: "repair, dns, spotlight, slow")
        case "activity": String(localized: "receipts, put back, undo")
        case "settings": String(localized: "preferences, notifications, automations, dark")
        default: ""
        }
        return words.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// The picture in front of a result: the icon of the app it belongs to, the logo of the tool, or nothing.
struct ItemIcon: View {
    let item: ResultItem
    var size: CGFloat = 22
    @Environment(\.demo) private var demo

    var body: some View {
        switch Self.source(item, demo: demo) {
        case .app(let url): AppIcon(url: url, size: size)
        case .logo(let logo): LogoView(logo: logo).frame(width: size, height: size)
        case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.62, weight: .medium)).foregroundStyle(DS.sub).frame(width: size, height: size).accessibilityHidden(true)
        case nil: EmptyView()
        }
    }

    enum Source { case app(URL), logo(BrandLogo), symbol(String) }

    /// The browsers whose traces are listed, by a part of the path they keep them in.
    private static let browsers = [("/Google/Chrome/", "com.google.Chrome"), ("/Firefox/", "org.mozilla.firefox"), ("Safari", "com.apple.Safari"), ("/Cookies/Cookies.binarycookies", "com.apple.Safari")]

    /// For a list where the other rows have an icon.
    private static func symbol(_ item: ResultItem) -> Source? {
        switch item.category {
        case "privacy": .symbol(item.title.hasPrefix("Safari") ? "safari" : "doc.text")
        case "updates": .symbol("shippingbox")
        default: nil
        }
    }

    /// Read again on every redraw of a row, so what macOS answers is kept.
    @MainActor private static var known: [String: URL?] = [:]

    @MainActor static func source(_ item: ResultItem, demo: Bool) -> Source? {
        if let logo = BrandLogo.of(title: item.title, path: item.url?.path) { return .logo(logo) }
        if demo {
            let name = item.title.split(separator: ",").first.map(String.init) ?? item.title
            return Demo.apps.first { $0.name == name || item.title == $0.bundleID }.map { .app($0.url) } ?? symbol(item)
        }
        if let url = item.url, url.pathExtension == "app" { return .app(url) }
        if item.category == "privacy" {
            guard let id = browsers.first(where: { item.url?.path.contains($0.0) == true })?.1 else { return symbol(item) }
            if known[id] == nil { known[id] = .some(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)) }
            return known[id]?.map { .app($0) } ?? symbol(item)
        }
        // Folders named after an app's identifier: its caches, its container.
        let name = item.url?.lastPathComponent ?? item.title
        guard name.split(separator: ".").count >= 3, !name.hasPrefix(".") else { return symbol(item) }
        if let answer = known[name] { return answer.map { .app($0) } ?? symbol(item) }
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name)
        known[name] = app
        return app.map { .app($0) } ?? symbol(item)
    }
}

/// An app's own icon. The demo's apps do not exist: a coloured tile stands for theirs.
struct AppIcon: View {
    let url: URL
    var size: CGFloat = 22

    @MainActor private static let icons = NSCache<NSURL, NSImage>()

    @MainActor private static func icon(_ url: URL) -> NSImage {
        if let kept = icons.object(forKey: url as NSURL) { return kept }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons.setObject(icon, forKey: url as NSURL)
        return icon
    }

    var body: some View {
        if let app = Demo.apps.first(where: { $0.url == url }) {
            AreaTile(symbol: app.symbol, color: Color(hex: app.color), size: size)
        } else {
            Image(nsImage: Self.icon(url)).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

extension StorageBreakdown.Kind {
    var title: String {
        switch self {
        case .applications: String(localized: "Applications")
        case .documents: String(localized: "Documents")
        case .photos: String(localized: "Photos")
        case .media: String(localized: "Media")
        }
    }
}
