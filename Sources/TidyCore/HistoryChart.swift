import Foundation

/// The history by week or by month, for the chart of the History page.
public enum HistoryChart {
    public enum Period: Sendable { case week, month }

    /// What was removed over one week or one month.
    public struct Bucket: Identifiable, Equatable, Sendable {
        public var id: Date { start }
        public let start: Date
        /// The first moment after it.
        public let end: Date
        public internal(set) var junk: Int64 = 0
        public internal(set) var applications: Int64 = 0
        public internal(set) var files: Int64 = 0
        /// Runs saved before what they removed was told apart.
        public internal(set) var other: Int64 = 0
        public var total: Int64 { junk + applications + files + other }

        public func contains(_ date: Date) -> Bool { date >= start && date < end }
    }

    /// The last `count` weeks, or the months since the first run (`count` at most), oldest first and empty ones included.
    public static func buckets(_ entries: [History.Entry], by period: Period, now: Date = Date(), count: Int = 12,
                               calendar: Calendar = .current) -> [Bucket] {
        let unit: Calendar.Component = period == .week ? .weekOfYear : .month
        guard let last = calendar.dateInterval(of: unit, for: now) else { return [] }
        var spans = [last]
        let first = entries.map(\.date).min()
        while spans.count < count, let before = calendar.dateInterval(of: unit, for: spans[0].start.addingTimeInterval(-1)) {
            // Months before the first run would only be empty. Weeks always fill the chart.
            if period == .month, before.end <= first ?? now { break }
            spans.insert(before, at: 0)
        }
        var out = spans.map { Bucket(start: $0.start, end: $0.end) }
        for entry in entries where entry.removed > 0 {
            guard let i = out.firstIndex(where: { $0.contains(entry.date) }) else { continue }
            var known: Int64 = 0
            for (name, stat) in entry.categories ?? [:] {
                guard let category = ActivityCategory(rawValue: name) else { continue }
                known += stat.bytes
                switch category.storage {
                case .systemJunk: out[i].junk += stat.bytes
                case .applications: out[i].applications += stat.bytes
                case .personalFiles: out[i].files += stat.bytes
                }
            }
            out[i].other += max(entry.removed - known, 0)
        }
        return out
    }

    /// The height of the chart and its two lines, in bytes: round figures a little under the tallest bar's value.
    public static func scale(for largest: Int64) -> (top: Int64, lines: [Int64]) {
        guard largest > 0 else { return (1_000_000_000, []) }
        // 1, 2 or 5 followed by zeros, so that two of them fit under the tallest bar or just above it.
        let half = Double(largest) / 2
        let power = pow(10, floor(log10(half)))
        let step = [5.0, 2, 1].first { $0 * power <= half * 1.05 }! * power
        return (max(Int64(step * 2.6), Int64(Double(largest) * 1.12)), [Int64(step), Int64(step * 2)])
    }
}
