import Foundation

/// What one click may clean: the rule Full Scan ticks by, shared with the window's "Clean Safe Items".
public enum SafeCleanup {
    /// The junk a Full Scan lists: what Cleanup preselects in the categories offered to run unattended.
    static func listed(_ cleanup: [ResultGroup]) -> [ResultItem] {
        cleanup.filter { CleanupEngine.unattended.contains($0.id) }.flatMap(\.items).filter(\.selectedByDefault)
    }

    /// One click only ticks what is safe; the rest is listed for the person to pick.
    static func oneClick(_ items: [ResultItem]) -> [ResultItem] {
        items.map { $0.level == .safe ? $0 : $0.unticked() }
    }

    /// What "Clean Safe Items" removes from the groups Cleanup found: exactly what a Full Scan ticks among them.
    public static func items(in cleanup: [ResultGroup]) -> [ResultItem] {
        ResultItem.distinct(oneClick(listed(cleanup)).filter(\.selectedByDefault))
    }
}
