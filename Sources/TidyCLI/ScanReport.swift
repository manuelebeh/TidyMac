import Foundation
import TidyCore

/// What `scan`, `large`, `duplicates` and `leftovers` print.
struct ScanReport: TextReport {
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

    func text(_ paint: Paint) -> String {
        var lines: [String] = []
        for group in groups where !group.items.isEmpty || groups.count == 1 {
            if !lines.isEmpty { lines.append("") }
            let ticked = group.items.filter(\.preselected).count
            lines.append(paint.bold(Output.plain(group.title)) + "  " + FileSize.format(group.totalBytes)
                            + paint.dim(" · \(group.items.count) items · \(ticked) preselected"))
            lines += Table.lines(group.items.map { item in
                ItemRow.cells(mark: item.preselected, size: item.sizeBytes, title: item.title, level: item.level, removal: item.removal,
                              path: item.path, otherwise: item.subtitle, paint: paint)
            })
        }
        if groups.allSatisfy(\.items.isEmpty) { lines.append(paint.dim("Nothing found.")) }
        lines.append("")
        // Once the items have scrolled by: each group's weight at a glance, the biggest first.
        let found = groups.filter { !$0.items.isEmpty }.sorted { $0.totalBytes > $1.totalBytes }
        if found.count > 1 {
            let largest = max(found.first?.totalBytes ?? 1, 1)
            lines += Table.lines(found.map { group in
                let safe = group.items.filter { $0.level == "safe" }.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
                return [Cell(Output.plain(group.title)), Cell(FileSize.format(group.totalBytes), right: true),
                        Cell(String(repeating: "■", count: 12)) { _ in paint.bar(Double(group.totalBytes) / Double(largest), width: 12, color: paint.accent) },
                        Cell(safe > 0 ? FileSize.format(safe) + " safe" : "", right: true, paint.green),
                        Cell("\(group.items.count) items", paint.dim)]
            })
            lines.append("")
        }
        // What can go without a second thought comes first, as the figure to act on.
        lines.append(paint.green(paint.bold(FileSize.format(safeBytes))) + paint.green(" safe to clear") + paint.separator
                        + FileSize.format(preselectedBytes) + paint.dim(" preselected") + paint.separator
                        + FileSize.format(totalBytes) + paint.dim(" found. Nothing was removed."))
        if !fullDiskAccess {
            lines.append(paint.amber("Partial scan: this terminal has no Full Disk Access. See 'tidymac doctor'."))
        }
        if fullDiskAccess, scanStatus == "partial" { lines.append(paint.amber("Partial scan: part of it took too long and was left out.")) }
        if !groups.allSatisfy(\.items.isEmpty) {
            lines += paint.hints([("tidymac clean --dry-run", "preview a cleanup"), ("--json", "for scripts")])
        }
        return lines.joined(separator: "\n")
    }
}

/// One item a command would take or leave, as `scan` and `clean` list them: ticked or not, its size, its name, how safe
/// it is and where it goes, then where it is.
enum ItemRow {
    static func removalText(_ removal: String) -> String {
        switch removal {
        case "trash": "to the Trash"
        case "delete": "deleted for good"
        case "evict": "kept only in iCloud"
        default: ""
        }
    }

    /// Where an item is, without repeating its name: the folder that holds it when the title is the file's own name.
    static func place(path: String?, title: String) -> String? {
        guard let path else { return nil }
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent == title, url.pathComponents.count > 2 else { return Paths.abbreviate(url) }
        return Paths.abbreviate(url.deletingLastPathComponent()) + "/"
    }

    /// `otherwise` is said when there is no path.
    static func cells(mark: Bool, size: Int64?, title: String, level: String, removal: String, path: String?, otherwise: String? = nil,
                      notes: [Cell] = [], paint: Paint) -> [Cell] {
        let removal = removalText(removal)
        // A long name is cut so the columns after it stay in line; the whole path then says the rest.
        let name = Output.plain(title)
        let cut = name.count > Table.widest
        let shown = cut ? String(name.prefix(Table.widest - 1)) + "…" : name
        let place = (cut ? path.map { Paths.abbreviate(URL(fileURLWithPath: $0)) } : self.place(path: path, title: title)) ?? otherwise ?? ""
        return [Cell(mark ? "●" : "○") { _ in paint.mark(mark) },
                Cell(size.map(FileSize.format) ?? "", right: true),
                Cell(shown),
                Cell(joining: [Cell(level, paint.level), Cell(removal, paint.removal)], paint: paint),
                Cell(joining: [Cell(Output.plain(place), paint.dim)] + notes, with: "  ", paint: paint)]
    }
}
