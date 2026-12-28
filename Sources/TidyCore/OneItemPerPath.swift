import Foundation

/// Several lists can find the same file: an AI tool's cache is also a user cache, a large duplicate is also a download.
/// Kept twice, it is counted twice, and removing it the second time fails.
extension ResultItem {
    /// What running this item takes off the disk, with the folders leading to it resolved; a link is only itself.
    /// nil when the action removes no single path.
    private var removedPath: String? { removedPath(resolving: RemovalGuard.resolved) }

    private func removedPath(resolving resolved: (String) -> String) -> String? {
        switch action {
        case .trash(let url), .trashDuplicate(let url, _, _), .delete(let url), .adminDelete(let url), .removeLaunchItem(let url, _),
             .homebrewUninstall(let url, _), .evict(let url):
            resolved(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent
        case .trashFiles, .deleteFiles, .deleteSnapshot, .prune, .run, .removeLoginItem, .open: nil
        }
    }

    /// Two items with the same key are the same thing to do. An item that only opens or runs something is its own.
    var diskKey: String { removedPath ?? id }

    /// What to act on: each thing once, without what a folder in the list already takes with it.
    public static func distinct(_ items: [ResultItem]) -> [ResultItem] {
        // Most items share their folder with others: the disk is asked once for each folder, not three times for each item.
        var folders: [String: String] = [:]
        let paths = items.map { item in
            item.removedPath { folder in
                if let known = folders[folder] { return known }
                let resolved = RemovalGuard.resolved(folder)
                folders[folder] = resolved
                return resolved
            }
        }
        var seen = Set<String>()
        let once = items.indices.filter { seen.insert(paths[$0] ?? items[$0].id).inserted }
        let removed = Set(once.compactMap { paths[$0] })
        return once.filter { i in
            // A launch item is also stopped, which removing its folder would not do.
            if case .removeLaunchItem = items[i].action { return true }
            guard var path = paths[i] else { return true }
            while path.count > 1 {
                path = (path as NSString).deletingLastPathComponent
                if removed.contains(path) { return false }
            }
            return true
        }.map { items[$0] }
    }

    func unticked() -> ResultItem {
        var item = self
        item.selectedByDefault = false
        return item
    }
}

extension ResultGroup {
    /// Which group keeps an item found by several: the one that says the most about it. The others come after, in order.
    private static let mostSpecificFirst = ["icloud-downloads", "duplicates", "similar", "ai-junk", "project-artifacts", "installers", "downloads"]
    /// Lists to look through, which never preselect: finding an item says nothing against removing it.
    private static let reviewOnly: Set<String> = ["large-old", "similar", "downloads"]

    /// Leaves each item in one group only, preselected only if no group that judged it left it unticked, and safe only
    /// if none of them said to check it.
    /// Groups keep their order; those with nothing left are dropped.
    static func claimOnce(_ groups: [ResultGroup]) -> [ResultGroup] {
        let judged = groups.filter { !reviewOnly.contains($0.id) }.flatMap(\.items)
        let unticked = Set(judged.filter { !$0.selectedByDefault }.map(\.diskKey))
        let costly = Set(judged.filter { $0.level == .review }.map(\.diskKey))
        func rank(_ i: Int) -> (Int, Int) { (mostSpecificFirst.firstIndex(of: groups[i].id) ?? mostSpecificFirst.count, i) }
        var claimed = Set<String>()
        var out = groups
        for i in groups.indices.sorted(by: { rank($0) < rank($1) }) {
            out[i].items = groups[i].items.compactMap { item in
                let key = item.diskKey
                guard claimed.insert(key).inserted else { return nil }
                var kept = unticked.contains(key) ? item.unticked() : item
                if costly.contains(key) { kept.costsNothing = false }
                return kept
            }
        }
        return out.filter { !$0.isEmpty }
    }
}
