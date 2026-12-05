import Foundation

/// Several lists can find the same file: an AI tool's cache is also a user cache, a large duplicate is also a download.
/// Kept twice, it is counted twice, and removing it the second time fails.
extension ResultItem {
    /// What running this item takes off the disk, with the folders leading to it resolved; a link is only itself.
    /// nil when the action removes no single path.
    private var removedPath: String? {
        switch action {
        case .trash(let url), .trashDuplicate(let url, _, _), .delete(let url), .adminDelete(let url), .removeLaunchItem(let url, _):
            RemovalGuard.resolved(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent
        case .trashFiles, .deleteSnapshot, .run, .removeLoginItem, .open: nil
        }
    }

    /// Two items with the same key are the same thing to do. An item that only opens or runs something is its own.
    var diskKey: String { removedPath ?? id }

    /// What to act on: each thing once, without what a folder in the list already takes with it.
    public static func distinct(_ items: [ResultItem]) -> [ResultItem] {
        var seen = Set<String>()
        let once = items.filter { seen.insert($0.diskKey).inserted }
        let removed = Set(once.compactMap(\.removedPath))
        return once.filter { item in
            // A launch item is also stopped, which removing its folder would not do.
            if case .removeLaunchItem = item.action { return true }
            guard var path = item.removedPath else { return true }
            while path.count > 1 {
                path = (path as NSString).deletingLastPathComponent
                if removed.contains(path) { return false }
            }
            return true
        }
    }

    func unticked() -> ResultItem {
        var item = ResultItem(id: id, title: title, subtitle: subtitle, size: size, url: url, action: action,
                              selectedByDefault: false, badge: badge)
        item.category = category
        return item
    }
}

extension ResultGroup {
    /// Which group keeps an item found by several: the one that says the most about it. The others come after, in order.
    private static let mostSpecificFirst = ["duplicates", "similar", "ai-junk", "project-artifacts", "installers", "downloads"]
    /// Lists to look through, which never preselect: finding an item says nothing against removing it.
    private static let reviewOnly: Set<String> = ["large-old", "similar", "downloads"]

    /// Leaves each item in one group only, preselected only if no group that judged it left it unticked.
    /// Groups keep their order; those with nothing left are dropped.
    static func claimOnce(_ groups: [ResultGroup]) -> [ResultGroup] {
        let unticked = Set(groups.filter { !reviewOnly.contains($0.id) }.flatMap(\.items)
            .filter { !$0.selectedByDefault }.map(\.diskKey))
        func rank(_ i: Int) -> (Int, Int) { (mostSpecificFirst.firstIndex(of: groups[i].id) ?? mostSpecificFirst.count, i) }
        var claimed = Set<String>()
        var out = groups
        for i in groups.indices.sorted(by: { rank($0) < rank($1) }) {
            out[i].items = groups[i].items.compactMap { item in
                let key = item.diskKey
                guard claimed.insert(key).inserted else { return nil }
                return unticked.contains(key) ? item.unticked() : item
            }
        }
        return out.filter { !$0.isEmpty }
    }
}
