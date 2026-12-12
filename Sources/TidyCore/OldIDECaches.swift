import Foundation

/// The caches and logs a JetBrains IDE keeps for each version it has run: `~/Library/Caches/JetBrains/PhpStorm2025.1`,
/// `~/Library/Logs/JetBrains/…`, and Android Studio's under `Google`. An update starts a new folder and nobody removes
/// the old one, and an IDE that is deleted leaves its folders behind.
///
/// Each IDE says which folder is its own: `dataDirectoryName` in `Contents/Resources/product-info.json`. A folder is
/// offered only when no IDE that can be found names it, and anything that cannot be read keeps every folder: a doubt is
/// never a reason to offer. Settings and plugins (`Application Support`) are left alone: they are what a reinstall wants back.
enum OldIDECaches {
    struct Candidate: Equatable, Sendable {
        let name: String
        let url: URL
    }

    /// An IDE's cache that nothing wrote to for this long is ticked.
    static let minimumAge: TimeInterval = 30 * 86_400
    /// A folder with more entries than this is not measured for its age, and so is never ticked.
    static let ageLimit = 50_000

    /// Where the IDEs keep one folder per version, with the prefix a name must have (Google's folder is Chrome's too).
    private static let roots: [(path: String, prefix: String)] = [
        ("Library/Caches/JetBrains", ""), ("Library/Logs/JetBrains", ""),
        ("Library/Caches/Google", "AndroidStudio"), ("Library/Logs/Google", "AndroidStudio"),
    ]

    /// `PhpStorm2025.1`, `AndroidStudio2025.2.3`: letters, a year, one or two more numbers. `Toolbox` and `Daemon` are not.
    static func isVersionedName(_ name: String) -> Bool {
        let letters = name.prefix { $0.isASCII && $0.isLetter }
        guard !letters.isEmpty else { return false }
        let numbers = name.dropFirst(letters.count).split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(numbers.count), numbers[0].count == 4 else { return false }
        return numbers.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    // MARK: Which IDEs are installed

    /// What the installed IDEs call their data folder, lowercased since the volume ignores case. nil when something that
    /// should say so cannot be read.
    static func installedNames(apps: [URL], toolbox: URL) -> Set<String>? {
        var bundles = apps
        let state = toolbox.appendingPathComponent("state.json")
        if FileManager.default.fileExists(atPath: state.path) {
            guard let data = try? Data(contentsOf: state),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tools = json["tools"] as? [[String: Any]] else { return nil }
            bundles += tools.compactMap { ($0["installLocation"] as? String).map { URL(fileURLWithPath: $0) } }
        }
        bundles += toolboxBundles(in: toolbox.appendingPathComponent("apps"))
        var names: Set<String> = []
        for app in bundles {
            let info = app.appendingPathComponent("Contents/Resources/product-info.json")
            guard FileManager.default.fileExists(atPath: info.path) else { continue }
            guard let data = try? Data(contentsOf: info),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["dataDirectoryName"] as? String, !name.isEmpty else { return nil }
            names.insert(name.lowercased())
        }
        return names
    }

    /// The apps the Toolbox keeps in its own folder (`apps/<tool>/ch-0/<build>/<App>.app`), whether or not its list names them.
    private static func toolboxBundles(in apps: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: apps, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants],
                                                     errorHandler: { _, _ in true }) else { return [] }
        var found: [URL] = []
        for case let url as URL in e {
            if e.level > 6 { e.skipDescendants(); continue }
            if url.pathExtension == "app" { found.append(url) }
        }
        return found
    }

    static func installedNames(home: URL = Paths.home) -> Set<String>? {
        installedNames(apps: CleanupEngine.installedApps(home: home), toolbox: home.appendingPathComponent("Library/Application Support/JetBrains/Toolbox"))
    }

    // MARK: Which folders are left over

    private static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// The folders of versions no installed IDE names. Empty when the IDEs could not be read.
    static func candidates(library: URL, installed: Set<String>?) -> [Candidate] {
        guard let installed else { return [] }
        let home = library.deletingLastPathComponent()
        return roots.flatMap { root in
            Paths.children(home.appendingPathComponent(root.path)).filter {
                let name = $0.lastPathComponent
                return name.hasPrefix(root.prefix) && isVersionedName(name) && !installed.contains(name.lowercased()) && isFolder($0)
            }.map { Candidate(name: $0.lastPathComponent, url: $0) }
        }
    }

    /// The newest change inside `url`, or nil when it has too many entries to look through.
    static func lastChange(_ url: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, errorHandler: { _, _ in true }) else { return nil }
        var newest = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantFuture
        var count = 0
        for case let entry as URL in e {
            count += 1
            if count > ageLimit { return nil }
            if let date = (try? entry.resourceValues(forKeys: Set(keys)))?.contentModificationDate, date > newest { newest = date }
        }
        return newest
    }

    /// Why `url` must not go now, or nil: it has to still be a folder of a version nobody installed.
    static func refusal(for url: URL, home: URL, installed: Set<String>?) -> String? {
        guard let installed else { return String(localized: "Could not check which IDEs are installed") }
        let path = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        let now = candidates(library: home.appendingPathComponent("Library"), installed: installed)
        return now.contains { RemovalGuard.physicalPath($0.url.standardizedFileURL.path) == path } ? nil : String(localized: "Changed since the scan")
    }
}

/// How the IDEs that are installed are read again right before a folder goes.
struct IDEData: Sendable {
    var installed: @Sendable (URL) -> Set<String>?

    static let live = IDEData(installed: { OldIDECaches.installedNames(home: $0) })
}

extension CleanupEngine {
    @Sendable static func oldIDECaches() -> ResultGroup {
        oldIDECaches(home: Paths.home, installed: OldIDECaches.installedNames(), running: RunningProcesses.current(), holders: .current())
    }

    /// Ticked when nothing wrote to it for 30 days, its IDE's family is closed and no process holds a file in it.
    static func oldIDECaches(home: URL, installed: Set<String>?, running: [AppTerminator.App]?, holders: FileHolders,
                             now: Date = Date()) -> ResultGroup {
        let found = OldIDECaches.candidates(library: home.appendingPathComponent("Library"), installed: installed)
        let sizes = FileSize.allocated(all: found.map(\.url))
        let items = found.indices.map { i in
            let url = found[i].url
            let quiet = OldIDECaches.lastChange(url).map { now.timeIntervalSince($0) >= OldIDECaches.minimumAge } ?? false
            return cacheItem(url, name: url.deletingLastPathComponent().lastPathComponent, selected: quiet, size: sizes[i],
                             running: running, home: home, holders: holders).with(title: found[i].name)
        }
        return group("old-ide-caches", String(localized: "Old IDE Caches"),
                     String(localized: "Caches and logs that JetBrains IDEs and Android Studio keep for a version no longer installed. An IDE rebuilds its own when it opens a project."),
                     "hammer", items)
    }
}
