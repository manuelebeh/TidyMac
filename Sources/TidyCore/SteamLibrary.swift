import Foundation

/// The games Steam installs. Each has a folder in `steamapps/common` and a record, `steamapps/appmanifest_<id>.acf`,
/// that makes Steam list it as installed. The app bundle is only a part of that folder.
enum SteamLibrary {
    struct Record: Equatable {
        let id: String
        let manifest: URL
    }

    struct Install {
        /// `steamapps/common/<installdir>`
        let folder: URL
        let steamapps: URL
        /// The games installed in that folder. Half-Life's holds several.
        let records: [Record]
    }

    /// The `steamapps` folders Steam installs into: the one in the home folder, and the libraries it lists in
    /// `libraryfolders.vdf` (other disks), when they are there now.
    static func libraries(home: URL, fm: FileManager = .default) -> [URL] {
        let main = home.appendingPathComponent("Library/Application Support/Steam/steamapps")
        var found = [main]
        if let text = try? String(contentsOf: main.appendingPathComponent("libraryfolders.vdf"), encoding: .utf8),
           let pattern = try? NSRegularExpression(pattern: "\"path\"[ \t]+\"((?:\\\\.|[^\"\\\\])*)\"") {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let path = text[range].replacingOccurrences(of: "\\\\", with: "\\")
                var isFolder: ObjCBool = false
                let steamapps = URL(fileURLWithPath: path).appendingPathComponent("steamapps")
                guard path.hasPrefix("/"), fm.fileExists(atPath: steamapps.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
                found.append(steamapps)
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert(RemovalGuard.resolved($0.path).lowercased()).inserted }
    }

    /// The install `app` sits directly in, when it is in one of Steam's libraries.
    static func install(of app: URL, home: URL, fm: FileManager = .default) -> Install? {
        let folder = app.standardizedFileURL.deletingLastPathComponent()
        let steamapps = folder.deletingLastPathComponent().deletingLastPathComponent()
        let there = RemovalGuard.resolved(steamapps.path).lowercased()
        guard isGameFolder(folder), libraries(home: home, fm: fm).contains(where: { RemovalGuard.resolved($0.path).lowercased() == there })
        else { return nil }
        return Install(folder: folder, steamapps: steamapps, records: records(of: folder.lastPathComponent, in: steamapps, fm: fm))
    }

    /// What the Workshop holds for a game: the mods its player subscribed to, which Steam downloads again.
    static func workshop(of id: String, in steamapps: URL, fm: FileManager = .default) -> [URL] {
        [steamapps.appendingPathComponent("workshop/content/\(id)"), steamapps.appendingPathComponent("workshop/appworkshop_\(id).acf")]
            .filter { fm.fileExists(atPath: $0.path) }
    }

    private static func isGameFolder(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents.suffix(3).map { $0.lowercased() }
        return parts.count == 3 && parts[0] == "steamapps" && parts[1] == "common"
    }

    static func records(of installdir: String, in steamapps: URL, fm: FileManager = .default) -> [Record] {
        ((try? fm.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? []).compactMap { url in
            guard url.lastPathComponent.hasPrefix("appmanifest_"), url.pathExtension == "acf",
                  let text = try? String(contentsOf: url, encoding: .utf8),
                  value("installdir", in: text)?.lowercased() == installdir.lowercased(),
                  let id = value("appid", in: text), !id.isEmpty, id.allSatisfy(\.isNumber) else { return nil }
            return Record(id: id, manifest: url)
        }.sorted { $0.id < $1.id }
    }

    /// The first `"key"  "value"` of Valve's text format.
    static func value(_ key: String, in text: String) -> String? {
        guard let pattern = try? NSRegularExpression(pattern: "\"\(key)\"[ \t]+\"((?:\\\\.|[^\"\\\\])*)\""),
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return text[range].replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Why a game's folder, record or shaders must not go now, or nil. Steam writes its records back while it is open.
    static func refusal(for url: URL, category: String?, running: () -> [AppTerminator.App]?) -> String? {
        guard category == "uninstalled" || category == "leftovers" else { return nil }
        let parent = url.standardizedFileURL.deletingLastPathComponent().lastPathComponent.lowercased()
        let record = parent == "steamapps" && url.pathExtension == "acf"
        let shaders = parent == "shadercache"
        let path = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        let workshop = path.contains("steamapps") && path.contains("workshop")
        guard isGameFolder(url) || record || shaders || workshop else { return nil }
        // The folder an uninstall takes as the app itself: another game may have been installed there since.
        if category == "uninstalled", isGameFolder(url),
           records(of: url.lastPathComponent, in: url.deletingLastPathComponent().deletingLastPathComponent()).count > 1 {
            return String(localized: "Changed since the scan")
        }
        guard let now = running() else { return String(localized: "Could not check whether its app is open") }
        let steam = now.contains { $0.bundleID?.lowercased().hasPrefix("com.valvesoftware.steam") == true || $0.name == "steam_osx" }
        return steam ? String(localized: "\("Steam") is open") : nil
    }
}
