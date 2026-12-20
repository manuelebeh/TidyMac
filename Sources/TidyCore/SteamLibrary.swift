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

    /// The install `app` sits directly in, when it is in the home folder's library.
    static func install(of app: URL, home: URL, fm: FileManager = .default) -> Install? {
        let folder = app.standardizedFileURL.deletingLastPathComponent()
        let steamapps = folder.deletingLastPathComponent().deletingLastPathComponent()
        let library = home.appendingPathComponent("Library/Application Support/Steam/steamapps")
        guard isGameFolder(folder), RemovalGuard.resolved(steamapps.path).lowercased() == RemovalGuard.resolved(library.path).lowercased()
        else { return nil }
        return Install(folder: folder, steamapps: steamapps, records: records(of: folder.lastPathComponent, in: steamapps, fm: fm))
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
        guard isGameFolder(url) || record || shaders else { return nil }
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
