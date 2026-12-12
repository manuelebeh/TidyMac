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
