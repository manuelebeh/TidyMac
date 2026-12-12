import Foundation
import TidyCore

/// What `scan`, `large`, `duplicates` and `leftovers` print.
struct ScanReport: Encodable {
    struct Item: Encodable {
        let id: String
        let title: String
        @Nullable var subtitle: String?
        @Nullable var path: String?
        /// Every file or folder the item's action removes.
        let paths: [String]
        /// For a duplicate, the copy that stays.
        @Nullable var keeping: String?
        @Nullable var sizeBytes: Int64?
        /// The app would tick it. This is not a promise that removing it is safe: `level` says that.
        let preselected: Bool
        /// "safe" or "review".
        let level: String
        @Nullable var badge: String?
        let removal: String
        let action: String
        let admin: Bool
    }

    struct Group: Encodable {
        let id: String
        let title: String
        let description: String
        let totalBytes: Int64
        let items: [Item]
    }

    let schemaVersion = Output.schemaVersion
    let command: String
    @Nullable var version: String?
    /// The module `scan` ran; null for the other commands.
    @Nullable var module: String?
    /// "partial" without Full Disk Access, or when part of the scan took too long and was left out.
    let scanStatus: String
    let fullDiskAccess: Bool
    let durationSeconds: Double
    let totalBytes: Int64
    let preselectedBytes: Int64
    /// What the safe items take, ticked or not.
    let safeBytes: Int64
    let groups: [Group]

    init(command: String = "scan", module: String? = nil, groups: [ResultGroup], fullDiskAccess: Bool,
         duration: TimeInterval, version: String?, timedOut: Bool = Deadlines.missedCount > 0) {
        self.command = command
        self.version = version
        self.module = module
        self.fullDiskAccess = fullDiskAccess
        scanStatus = fullDiskAccess && !timedOut ? "complete" : "partial"
        durationSeconds = (duration * 10).rounded() / 10
        totalBytes = groups.reduce(0) { $0 + $1.totalSize }
        preselectedBytes = groups.flatMap(\.items).filter(\.selectedByDefault).reduce(0) { $0 + ($1.size ?? 0) }
        safeBytes = groups.flatMap(\.items).filter { $0.level == .safe }.reduce(0) { $0 + ($1.size ?? 0) }
        self.groups = groups.map { group in
            Group(id: group.id, title: group.title, description: group.description, totalBytes: group.totalSize,
                  items: group.items.map(Self.item))
        }
    }

    private static func item(_ item: ResultItem) -> Item {
        // The engine speaks of the app; here the access that counts is the terminal's.
        let subtitle = item.id == "tcc-fda" ? "Allow your terminal in Privacy & Security to list app permissions." : item.subtitle
        return Item(id: item.id, title: item.title, subtitle: subtitle, path: item.url?.path,
             paths: item.action.paths.map(\.path), keeping: keeping(item.action), sizeBytes: item.size, preselected: item.selectedByDefault,
             level: item.level.rawValue, badge: item.badge, removal: name(item.removal), action: name(item.action),
             admin: Executor.needsRoot(item.action))
    }

    private static func keeping(_ action: ItemAction) -> String? {
        if case .trashDuplicate(_, let kept, _) = action { kept.path } else { nil }
    }

    static func name(_ removal: Removal) -> String {
        switch removal {
        case .trash: "trash"
        case .delete: "delete"
        case .evict: "evict"
        case .none: "none"
        }
    }

    static func name(_ action: ItemAction) -> String {
        switch action {
        case .trash: "trash"
        case .trashFiles: "trash_files"
        case .deleteFiles: "delete_files"
        case .trashDuplicate: "trash_duplicate"
        case .delete: "delete"
        case .adminDelete: "admin_delete"
        case .homebrewUninstall: "homebrew_uninstall"
        case .evict: "evict"
        case .deleteSnapshot: "delete_snapshot"
        case .prune: "prune"
        case .run: "run"
        case .removeLaunchItem: "remove_launch_item"
        case .removeLoginItem: "remove_login_item"
        case .open: "open"
        }
    }

    var text: String {
        var lines: [String] = []
        for group in groups {
            let ticked = group.items.filter(\.preselected).count
            lines.append("== \(group.title): \(group.items.count) items, \(FileSize.format(group.totalBytes)), \(ticked) preselected")
            for item in group.items {
                let removal = switch item.removal {
                case "trash": "to the Trash"
                case "delete": "deleted for good"
                case "evict": "kept only in iCloud"
                default: ""
                }
                let details = [item.sizeBytes.map(FileSize.format) ?? "", item.level, removal,
                               item.path.map { Paths.abbreviate(URL(fileURLWithPath: $0)) } ?? item.subtitle ?? ""]
                let line = ([item.title] + details).filter { !$0.isEmpty }.joined(separator: "  ")
                lines.append("   [\(item.preselected ? "x" : " ")] " + Output.plain(line))
            }
        }
        if groups.allSatisfy(\.items.isEmpty) { lines.append("Nothing found.") }
        lines.append("Total \(FileSize.format(totalBytes)), \(FileSize.format(preselectedBytes)) preselected, \(FileSize.format(safeBytes)) safe. Nothing was removed.")
        if !fullDiskAccess {
            lines.append("Partial scan: this terminal has no Full Disk Access. See 'tidymac doctor'.")
        }
        if fullDiskAccess, scanStatus == "partial" { lines.append("Partial scan: part of it took too long and was left out.") }
        return lines.joined(separator: "\n")
    }
}
