import Foundation

/// A made-up History for `--demo`, for screenshots and for trying the screen without anyone's real runs.
/// Nothing is read from or written to the real History or the receipts folder; the dates are counted back from `now`.
public enum HistoryDemo {
    private static func gb(_ v: Double) -> Int64 { Int64(v * 1_000_000_000) }
    private static func stat(_ items: Int, _ bytes: Int64) -> History.Stat { History.Stat(items: items, bytes: bytes) }

    public static func entries(now: Date = Date()) -> [History.Entry] {
        func ago(_ days: Double, _ hours: Double = 0) -> Date { now.addingTimeInterval(-(days * 86_400 + hours * 3_600)) }
        func run(_ date: Date, items: Int, trashed: Int64, deleted: Int64 = 0, _ cats: [ActivityCategory: History.Stat]) -> History.Entry {
            History.Entry(date: date, items: items, trashed: trashed, deleted: deleted, reclaimed: trashed + deleted,
                          categories: Dictionary(uniqueKeysWithValues: cats.map { ($0.key.rawValue, $0.value) }))
        }
        func scan(_ date: Date, _ scanned: Int, threats: Int = 0) -> History.Entry {
            History.Entry(date: date, items: 0, categories: [ActivityCategory.malwares.rawValue: stat(0, 0)], scanned: scanned, threats: threats)
        }
        return [
            run(ago(41), items: 64, trashed: gb(6.2), [.systemJunk: stat(64, gb(6.2))]),
            scan(ago(38), 120),
            run(ago(29), items: 9, trashed: gb(8.4), [.applicationsUninstalled: stat(3, gb(7.9)), .leftovers: stat(6, gb(0.5))]),
            run(ago(21), items: 120, trashed: gb(11.3), deleted: gb(0.2), [.systemJunk: stat(118, gb(10.1)), .trashBin: stat(2, gb(1.4))]),
            scan(ago(14), 126),
            run(ago(9), items: 14, trashed: gb(3.6), [.duplicates: stat(8, gb(0.9)), .largeFiles: stat(6, gb(2.7))]),
            run(ago(5), items: 88, trashed: gb(5.1), [.systemJunk: stat(88, gb(5.1))]),
            scan(ago(3), 128),
            run(ago(2, 3), items: 5, trashed: gb(1.8), [.applicationsUninstalled: stat(1, gb(1.7)), .leftovers: stat(4, gb(0.1))]),
            run(ago(1), items: 52, trashed: gb(2.4), [.systemJunk: stat(52, gb(2.4))]),
            scan(ago(0, 2), 128),
        ]
    }

    /// Receipts of the latest runs. Nothing in them waits in a Trash, so none offers "Put Back".
    public static func receipts(now: Date = Date()) -> [Receipt] {
        let rows: [(Double, [String])] = [
            (1, ["/Users/demo/Library/Caches/com.example.editor", "/Users/demo/Library/Caches/com.example.player", "/Users/demo/Library/Logs/Example Sync"]),
            (2.1, ["/Applications/Sample Notes.app", "/Users/demo/Library/Application Support/Sample Notes"]),
            (5, ["/Users/demo/Library/Developer/Xcode/DerivedData/Demo-abcdef", "/Users/demo/Library/Caches/com.example.build"]),
        ]
        return rows.map { Receipt(id: UUID(), date: now.addingTimeInterval(-$0.0 * 86_400), moves: [], deleted: $0.1) }
    }
}

extension HistoryDemo {
    /// Ten months of a made-up history, for the chart and the receipts of the History page.
    public static func page(now: Date = Date(), calendar: Calendar = .current) -> (entries: [History.Entry], receipts: [Receipt]) {
        // Days ago, hour, then what went: junk, apps and files in GB, and how many items.
        let runs: [(Double, Int, Double, Double, Double, Int)] = [
            (290, 10, 11.2, 3.1, 4.3, 140), (262, 9, 4.4, 1.8, 0, 61), (229, 18, 3.6, 0, 6.2, 42), (198, 12, 4.1, 0, 0, 77), (139, 20, 7.7, 2.5, 2.2, 95), (111, 8, 2.6, 4.7, 0, 38),
            (81, 8, 2.8, 0, 0, 31), (66, 12, 1.9, 3.5, 0, 24), (59, 19, 0.7, 0, 2, 9), (42, 14, 6.2, 0, 0, 64), (30, 17, 0, 8.4, 0, 9), (22, 9, 11.5, 0, 0, 118), (10, 20, 0, 0, 3.6, 14),
            (6, 11, 5.1, 0, 0, 88), (3, 15, 0, 1.8, 0, 5), (2, 18, 2.4, 0, 0, 52),
        ]
        func date(_ days: Double, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 4, second: 0, of: now.addingTimeInterval(-days * 86_400)) ?? now }
        var entries: [History.Entry] = [], receipts: [Receipt] = []
        for (days, hour, junk, apps, files, items) in runs {
            var categories: [String: History.Stat] = [:]
            if junk > 0 { categories[ActivityCategory.systemJunk.rawValue] = .init(items: items, bytes: gb(junk)) }
            if apps > 0 { categories[ActivityCategory.applicationsUninstalled.rawValue] = .init(items: max(items / 5, 1), bytes: gb(apps)) }
            if files > 0 { categories[ActivityCategory.largeFiles.rawValue] = .init(items: max(items / 3, 1), bytes: gb(files)) }
            let deleted = days == 2 ? 0.5 : days == 22 ? 1.4 : 0
            var entry = History.Entry(date: date(days, hour), items: items, trashed: gb(junk + apps + files - deleted), deleted: gb(deleted), reclaimed: deleted > 0 ? gb(deleted) : nil, categories: categories)
            let paths = apps > 0 && junk == 0 ? ["/Applications/Ancien Carnet.app", "~/Library/Application Support/Ancien Carnet"]
                : files > 0 && junk == 0 ? ["~/Movies/anniversaire (1).mov", "~/Downloads/presentation-v2.zip"] : ["~/Library/Caches/com.partition.player", "~/Library/Logs/Studio Audio"]
            let id = UUID()
            // The two latest still wait in the Trash; it was emptied after the others.
            let waits = days <= 3
            receipts.append(Receipt(id: id, date: entry.date, moves: waits ? moves(paths, receipt: id, bytes: gb(junk + apps + files)) : [], deleted: waits ? [] : paths))
            entry.receipt = id
            if days == 6 { entry.source = "cli" }
            entries.append(entry)
        }
        entries.append(History.Entry(date: now.addingTimeInterval(-3 * 3_600), items: 0, categories: [ActivityCategory.malwares.rawValue: .init(items: 0, bytes: 0)], scanned: 128, threats: 0))
        return (entries, receipts.sorted { $0.date > $1.date })
    }

    private static func moves(_ paths: [String], receipt: UUID, bytes: Int64) -> [TrashMove] {
        guard let identity = FileIdentity.read(URL(fileURLWithPath: "/")) else { return [] }
        return paths.map { TrashMove(receipt: receipt, itemID: $0, title: ($0 as NSString).lastPathComponent, original: $0, trashed: "", identity: identity, folder: "demo", bytes: bytes / Int64(paths.count), category: nil) }
    }
}

extension RemovalLog {
    /// What the demo's Storage Map removed.
    public static func demo(now: Date = Date()) -> [Entry] {
        [("Installer.dmg", 1.8, 0.2), ("DerivedData", 4.2, 1), (Demo.text("birthday (1).mov", "anniversaire (1).mov"), 2.1, 10), ("node_modules", 0.9, 22)].map {
            Entry(date: now.addingTimeInterval(-$0.2 * 86_400), path: "/Users/demo/\($0.0)", size: Demo.gigabytes($0.1), error: nil)
        }
    }
}
