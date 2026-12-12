import Foundation

/// The web apps Safari makes with File › Add to Dock. Each is a small bundle whose ID is
/// `com.apple.Safari.WebApp.<UUID>`, and each keeps its data in a container named after that ID, inside the container
/// every web app shares (`Containers/com.apple.Safari.WebApp`). Only a folder named by the exact ID of one web app is
/// ever touched: the shared container, and the folders of other web apps, stay.
public enum SafariWebApps {
    static let template = "com.apple.Safari.WebApp"
    static let idPrefix = template + "."

    /// The UUID of a web app, or nil for anything else. The ID, the template the bundle declares and its UUID have to
    /// agree, so an app that merely borrows the ID is not taken for one.
    public static func uuid(of app: InstalledApp, fm: FileManager = .default) -> String? {
        guard let id = app.bundleID, id.lowercased().hasPrefix(idPrefix.lowercased()) else { return nil }
        let uuid = String(id.dropFirst(idPrefix.count))
        guard UUID(uuidString: uuid) != nil,
              let info = NSDictionary(contentsOf: app.url.appendingPathComponent("Contents/Info.plist")),
              let parameters = info["LSTemplateApplicationParameters"] as? [String: Any],
              (parameters["CFBundleIdentifier"] as? String) == template,
              (parameters["TemplateAppUUID"] as? String)?.lowercased() == uuid.lowercased() else { return nil }
        return uuid
    }

    /// The ID of the web app with this UUID, in the case it was written with.
    static func id(uuid: String) -> String { idPrefix + uuid }

    /// The folders of the web app with this UUID, which exist, most specific first. Those inside the shared container
    /// are looked for only with Full Disk Access: without it, reading them would make macOS ask about other apps' data.
    public static func dataFolders(uuid: String, library lib: URL, fullDiskAccess: Bool, fm: FileManager = .default) -> [URL] {
        guard UUID(uuidString: uuid) != nil else { return [] }
        let id = id(uuid: uuid)
        var folders = [lib.appendingPathComponent("Containers/\(id)")]
        if fullDiskAccess {
            let shared = lib.appendingPathComponent("Containers/\(template)/Data")
            folders += [shared.appendingPathComponent("Library/Containers/\(id)"), shared.appendingPathComponent("tmp/WebApp/\(id)")]
        }
        return folders.filter { fm.fileExists(atPath: $0.path) }
    }

    /// The web app folders in the shared container that no web app owns: its UUID is not in `known`. Only with Full
    /// Disk Access.
    public static func orphanFolders(library lib: URL, known: Set<String>, fullDiskAccess: Bool, fm: FileManager = .default) -> [URL] {
        guard fullDiskAccess else { return [] }
        let shared = lib.appendingPathComponent("Containers/\(template)/Data")
        let parents = [shared.appendingPathComponent("Library/Containers"), shared.appendingPathComponent("tmp/WebApp"),
                       lib.appendingPathComponent("Containers")]
        let known = Set(known.map { $0.lowercased() })
        var found: [URL] = []
        for parent in parents {
            for u in (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [] {
                let name = u.lastPathComponent
                guard name.lowercased().hasPrefix(idPrefix.lowercased()),
                      UUID(uuidString: String(name.dropFirst(idPrefix.count))) != nil,
                      !known.contains(String(name.dropFirst(idPrefix.count)).lowercased()) else { continue }
                found.append(u)
            }
        }
        return found
    }
}
