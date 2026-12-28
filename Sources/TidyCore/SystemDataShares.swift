import Foundation

extension SystemData {
    /// The measured parts without what Cleanup already found in the same folders, so that a file is not counted in System
    /// Data and among what can be recovered.
    public static func without(_ found: [ResultItem], in entries: [Entry], home: URL = Paths.home) -> [Entry] {
        let found = found.compactMap { item in item.url.map { (path: $0.standardizedFileURL.path, size: item.size ?? 0) } }
        return entries.map { entry in
            guard let size = entry.size else { return entry }
            let folders = folders(entry.kind, home: home).map { $0.standardizedFileURL.path }
            let taken = found.reduce(Int64(0)) { sum, item in
                folders.contains { item.path == $0 || item.path.hasPrefix($0 + "/") } ? sum + item.size : sum
            }
            guard taken > 0 else { return entry }
            return Entry(kind: entry.kind, size: max(size - taken, 0), count: entry.count, removable: entry.removable, models: entry.models)
        }
    }

    private static func folders(_ kind: Kind, home: URL) -> [URL] {
        switch kind {
        case .caches: cacheFolders(home: home)
        case .developer: developerFolders(home: home, fullDiskAccess: true)
        case .localModels: modelFolders(home: home)
        case .deviceFiles: [backupFolder(home: home)] + updateFolders(home: home)
        case .snapshots, .appleIntelligence, .swap: []
        }
    }
}
