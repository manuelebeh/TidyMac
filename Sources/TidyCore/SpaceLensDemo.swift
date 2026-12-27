import Foundation

/// A made-up home folder for Storage Map, for screenshots and for trying the screen without touching a disk: `--demo`.
/// Nothing in it exists, so nothing is ever read or removed; its sizes, states and dates are fixed.
public enum SpaceLensDemo {
    public static let home = URL(fileURLWithPath: "/Users/demo")
    /// The date the demo's "last opened" ages are counted from.
    public static let now = Date(timeIntervalSince1970: 1_797_000_000)

    private struct Entry {
        let name: String, size: Int64
        var dir = true
        var hidden = false
        var state: SpaceNode.State = .measured
        var shared: Int64 = 0
        /// Days since it was last opened.
        var opened: Int?
    }

    private static func gb(_ v: Double) -> Int64 { Int64(v * 1_000_000_000) }
    private static func mb(_ v: Double) -> Int64 { Int64(v * 1_000_000) }

    /// The folders of the demo, by path below the home folder ("" is the home folder).
    private static let tree: [String: [Entry]] = [
        "": [
            Entry(name: "Library", size: gb(41.2), state: .partial),
            Entry(name: "Movies", size: gb(38.4), opened: 20),
            Entry(name: "Developer", size: gb(24.6), opened: 1),
            Entry(name: ".ollama", size: gb(18.2), hidden: true),
            Entry(name: "Downloads", size: gb(9.8), opened: 3),
            Entry(name: "Documents", size: gb(8.6), opened: 2),
            Entry(name: "Pictures", size: gb(6.1), opened: 9),
            Entry(name: "Applications", size: gb(5.5)),
            Entry(name: ".Trash", size: gb(2.4), hidden: true),
            Entry(name: "Music", size: 0, state: .waitingForPermission),
            Entry(name: ".docker", size: gb(11.0), hidden: true),
            Entry(name: ".npm", size: gb(2.1), hidden: true),
            Entry(name: ".zshrc", size: 8_192, dir: false, hidden: true),
        ],
        "Library": [
            Entry(name: "Containers", size: gb(14.0)),
            Entry(name: "Developer", size: gb(9.0)),
            Entry(name: "Caches", size: gb(7.4)),
            Entry(name: "Application Support", size: gb(6.2)),
            Entry(name: "Logs", size: mb(410)),
            Entry(name: "Mail", size: 0, state: .unreadable),
        ],
        "Library/Developer": [
            Entry(name: "Xcode", size: gb(7.1)),
            Entry(name: "CoreSimulator", size: gb(1.9)),
        ],
        "Library/Developer/Xcode": [
            Entry(name: "DerivedData", size: gb(4.2)),
            Entry(name: "Archives", size: gb(2.1), opened: 240),
            Entry(name: "iOS DeviceSupport", size: mb(800)),
        ],
        "Library/Caches": [
            Entry(name: "com.apple.Safari", size: gb(2.6)),
            Entry(name: "Google", size: gb(1.9)),
            Entry(name: "com.spotify.client", size: gb(1.4)),
            Entry(name: "Homebrew", size: gb(1.1)),
        ],
        "Developer": [
            Entry(name: "shop-web", size: gb(8.4), opened: 1),
            Entry(name: "mobile-app", size: gb(6.1), opened: 5),
            Entry(name: "experiments", size: gb(5.7), opened: 410),
            Entry(name: "tools", size: gb(4.4), opened: 60),
        ],
        "Developer/shop-web": [
            Entry(name: "node_modules", size: gb(6.9)),
            Entry(name: ".git", size: mb(640), hidden: true),
            Entry(name: ".next", size: mb(580), hidden: true),
            Entry(name: "src", size: mb(240), opened: 1),
        ],
        "Movies": [
            Entry(name: "wedding-2023.mov", size: gb(14.2), dir: false, opened: 380),
            Entry(name: "holiday.mov", size: gb(11.6), dir: false, opened: 700),
            Entry(name: "holiday copy.mov", size: 0, dir: false, shared: gb(11.6), opened: 700),
            Entry(name: "Screen Recordings", size: gb(7.8), opened: 40),
            Entry(name: "Final Cut Backups", size: gb(4.8), opened: 520),
        ],
        "Downloads": [
            Entry(name: "Backup 2024.zip", size: gb(3.1), dir: false, opened: 300),
            Entry(name: "Installer.dmg", size: gb(1.8), dir: false, opened: 120),
            Entry(name: "talk-recording.mp4", size: gb(1.6), dir: false, opened: 15),
            Entry(name: "Xcode-beta.xip", size: gb(1.2), dir: false, opened: 200),
            Entry(name: "invoices", size: mb(900), opened: 4),
        ],
        "Pictures": [
            Entry(name: "Photos Library.photoslibrary", size: gb(5.2), opened: 2),
            Entry(name: "Screenshots", size: mb(900), opened: 6),
        ],
    ]

    /// A made-up external drive, which Storage Map only reads.
    public static let drive = URL(fileURLWithPath: "/Volumes/Demo T7")
    private static let driveEntries: [Entry] = [
        Entry(name: "Films", size: gb(312), opened: 15), Entry(name: "Photo archives", size: gb(208), opened: 90),
        Entry(name: "Backups.backupdb", size: gb(168)), Entry(name: "Old installers", size: gb(31), opened: 730),
        Entry(name: ".Trashes", size: gb(12.4), hidden: true, opened: 400), Entry(name: "Other folders", size: gb(10.6), opened: 60),
    ]

    /// What the Finder would call it: standard folders have a name in the person's language.
    public static func name(of url: URL) -> String {
        let french = ["Library": "Bibliothèque", "Movies": "Vidéos", "Developer": "Développement", "Downloads": "Téléchargements", "Pictures": "Images", "Music": "Musique",
                      ".Trash": "Corbeille", "wedding-2023.mov": "mariage-2023.mov", "holiday.mov": "vacances.mov", "Photo archives": "Archives photo", "Old installers": "Anciens installeurs",
                      "Backups.backupdb": "Sauvegardes Time Machine", "Other folders": "Autres dossiers", "Caches": "Caches", "Logs": "Journaux", "Containers": "Conteneurs", "Demo T7": "Sauvegarde T7"]
        let english = [".Trash": "Trash", "Backups.backupdb": "Time Machine backups", "Demo T7": "Backup T7"]
        let name = url.lastPathComponent
        return Demo.text(english[name] ?? name, french[name] ?? name)
    }

    private static func relative(_ url: URL) -> String? {
        let path = url.standardizedFileURL.path, h = home.path
        if path == h { return "" }
        return path.hasPrefix(h + "/") ? String(path.dropFirst(h.count + 1)) : nil
    }

    /// The children of `url`, largest first, without what was "removed" in this run. A folder waiting for permission
    /// is sized once `answered`.
    public static func children(of url: URL, removed: Set<URL> = [], answered: Bool = false) -> [SpaceNode] {
        let onDrive = url.standardizedFileURL.path == drive.path
        guard let rel = onDrive ? "" : relative(url) else { return [] }
        return (onDrive ? driveEntries : tree[rel] ?? []).compactMap { e in
            let child = url.appendingPathComponent(e.name)
            guard !removed.contains(child) else { return nil }
            let waiting = e.state == .waitingForPermission
            return SpaceNode(url: child, size: waiting && answered ? gb(3.2) : e.size, isDirectory: e.dir, isHidden: e.hidden,
                             sharedBytes: e.shared, state: waiting && answered ? .measured : e.state)
        }.sorted { $0.size > $1.size }
    }

    /// The same, filling in one child at a time, as a real scan does.
    public static func childrenProgressively(of url: URL, removed: Set<URL> = [], answered: Bool = false) -> AsyncStream<[SpaceNode]> {
        AsyncStream { cont in
            let task = Task {
                let all = children(of: url, removed: removed, answered: answered)
                var shown: [SpaceNode] = []
                for node in all.sorted(by: { $0.name < $1.name }) {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    if Task.isCancelled { break }
                    shown.append(node)
                    cont.yield(shown.sorted { $0.size > $1.size })
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// Why an item takes room: the same rules as the real screen, with the demo's own dates.
    public static func reason(for node: SpaceNode) -> SpaceReason? {
        if node.url.deletingLastPathComponent().path == drive.path, node.name == "Backups.backupdb" {
            return SpaceReason(text: String(localized: "macOS and your apps need this"), kind: .system)
        }
        return SpaceLens.reason(for: node, home: home, now: now, lastOpened: { url in
            if url.deletingLastPathComponent().path == drive.path {
                return driveEntries.first { $0.name == url.lastPathComponent }?.opened.map { now.addingTimeInterval(-Double($0) * 86_400) }
            }
            guard let rel = relative(url.deletingLastPathComponent()),
                  let days = tree[rel]?.first(where: { $0.name == url.lastPathComponent })?.opened else { return nil }
            return now.addingTimeInterval(-Double(days) * 86_400)
        }, inCloud: { _ in false })
    }

    /// What macOS would call purgeable.
    public static let purgeable: Int64 = Demo.purgeable
}
