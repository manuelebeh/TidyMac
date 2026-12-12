import Foundation

/// Old versions of the Chromium framework an app keeps beside its current one:
/// `<App>.app/Contents/Frameworks/<Name> Framework.framework/Versions/<version>`. A browser that updates itself leaves
/// the version it ran before until the next launch, and some updaters never remove it. Only a folder named like a
/// Chromium build (four numbers, `157.0.8103.81`) counts: Electron and Sparkle name theirs `A` or `B`.
enum OldFrameworkVersions {
    static func isVersionName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// The app `path` is a version folder of, or nil when it has not exactly that shape.
    static func app(ofVersionFolder path: String) -> URL? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 6 else { return nil }
        let tail = Array(parts.suffix(6))
        guard tail[0].hasSuffix(".app"), tail[1] == "Contents", tail[2] == "Frameworks",
              tail[3].hasSuffix(" Framework.framework"), tail[3].count > " Framework.framework".count,
              tail[4] == "Versions", isVersionName(tail[5]) else { return nil }
        return URL(fileURLWithPath: "/" + parts.dropLast(5).joined(separator: "/"))
    }

    /// A version folder of an app directly in /Applications: the one place outside the home folder that may be trashed.
    static func isInApplications(_ path: String) -> Bool {
        app(ofVersionFolder: path)?.deletingLastPathComponent().path == "/Applications"
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    private static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// The old versions in `app`, none of them reached through a link. Per framework: not the one `Current` points at
    /// (which has to exist), and not the newest folder when it is newer than that one, since it is an update waiting
    /// for the next launch. Anything not understood keeps the whole framework.
    static func candidates(in app: URL) -> [URL] {
        let frameworks = app.appendingPathComponent("Contents/Frameworks")
        guard !isLink(app), !isLink(app.appendingPathComponent("Contents")), !isLink(frameworks) else { return [] }
        var found: [URL] = []
        for framework in Paths.children(frameworks) where framework.lastPathComponent.hasSuffix(" Framework.framework") && !isLink(framework) {
            let versions = framework.appendingPathComponent("Versions")
            guard !isLink(versions),
                  let target = try? FileManager.default.destinationOfSymbolicLink(atPath: versions.appendingPathComponent("Current").path),
                  let current = target.split(separator: "/").last.map(String.init), current != "Current",
                  isFolder(versions.appendingPathComponent(current)), !isLink(versions.appendingPathComponent(current)),
                  let currentDate = modified(versions.appendingPathComponent(current)) else { continue }
            let old = Paths.children(versions).filter {
                $0.lastPathComponent != current && isVersionName($0.lastPathComponent) && !isLink($0) && isFolder($0)
            }
            let staged = old.compactMap { url in modified(url).map { (url, $0) } }.filter { $0.1 > currentDate }.max { $0.1 < $1.1 }?.0
            found += old.filter { $0 != staged }
        }
        return found
    }

    /// Why `version` must not be removed now, or nil: it has to be one `candidates` still finds, and its app has to be
    /// closed (a running browser may still be executing from it, and cannot be read as safe when the processes cannot).
    static func refusal(for version: URL, running: [AppTerminator.App]?) -> String? {
        let path = version.standardizedFileURL.path
        guard let app = app(ofVersionFolder: path),
              candidates(in: app).contains(where: { $0.standardizedFileURL.path == path }) else {
            return String(localized: "Changed since the scan")
        }
        guard let running else { return String(localized: "Could not check whether its app is open") }
        if let open = AppTerminator.related(to: [app], among: running).first { return String(localized: "\(open.name) is open") }
        return nil
    }
}

extension CleanupEngine {
    /// Apps directly in /Applications and ~/Applications.
    static func installedApps(home: URL = Paths.home) -> [URL] {
        (Paths.children(URL(fileURLWithPath: "/Applications")) + Paths.children(home.appendingPathComponent("Applications")))
            .filter { $0.pathExtension == "app" }
    }

    @Sendable static func oldChromiumVersions() -> ResultGroup {
        oldChromiumVersions(apps: installedApps(), running: RunningProcesses.current(), holders: .current())
    }

    /// Ticked when its app is closed and nothing has a file open in the folder; the app is judged by where it is, not by
    /// its name. TidyMac's own copy is left out.
    static func oldChromiumVersions(apps: [URL], running: [AppTerminator.App]?, holders: FileHolders,
                                    home: URL = Paths.home) -> ResultGroup {
        let ownID = Bundle.main.bundleIdentifier ?? BundleMigration.bundleID
        var items: [ResultItem] = []
        for app in apps {
            let old = OldFrameworkVersions.candidates(in: app)
            guard !old.isEmpty, Bundle(url: app)?.bundleIdentifier != ownID else { continue }
            let name = app.deletingPathExtension().lastPathComponent
            for version in old {
                let item = ResultItem.file(version, subtitle: Paths.abbreviate(app), selected: true, costsNothing: true)
                    .with(title: "\(name) \(version.lastPathComponent)")
                if let running {
                    if !AppTerminator.related(to: [app], among: running).isEmpty {
                        items.append(held(item, badge: String(localized: "In Use")))
                    } else {
                        items.append(heldItem(item, home: home, holders: holders))
                    }
                } else {
                    items.append(held(item, badge: String(localized: "Not Checked")))
                }
            }
        }
        return group("old-chromium", String(localized: "Old Chromium Versions"),
                     String(localized: "Old copies of the browser engine that Chrome, Edge, Brave and apps built on Chromium leave inside their app after an update. Those of an open app are left for you to check."),
                     "globe", items)
    }

    private static func held(_ item: ResultItem, badge: String) -> ResultItem {
        var out = item
        out.badge = badge
        out.selectedByDefault = false
        out.costsNothing = false
        return out
    }
}
