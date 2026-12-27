import XCTest
@testable import TidyCore

/// The figures the window draws: the disk bar, the gauge, the storage map, the history chart, the filters.
final class RedesignRulesTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/nonexistent/home")
    private func gb(_ v: Double) -> Int64 { Int64(v * 1_000_000_000) }
    private func item(_ path: String, _ size: Double, safe: Bool = true, selected: Bool = true, delete: Bool = false) -> ResultItem {
        let url = home.appendingPathComponent(path)
        return ResultItem(title: url.lastPathComponent, size: gb(size), url: url, action: delete ? .delete(url) : .trash(url),
                          selectedByDefault: selected, costsNothing: safe)
    }
    private func group(_ id: String, _ items: [ResultItem]) -> ResultGroup {
        ResultGroup(id: id, title: id, description: "", symbol: "trash", items: items)
    }

    // MARK: The disk bar

    func testTheBarShowsTheWholeDiskEndToEnd() {
        let placed = DiskLayout.place([.init(id: "a", bytes: 25), .init(id: "b", bytes: 50), .init(id: "c", bytes: 25)])
        XCTAssertEqual(placed.map(\.start), [0, 0.25, 0.75])
        XCTAssertEqual(placed.map(\.width), [0.25, 0.5, 0.25])
        XCTAssertTrue(placed.allSatisfy(\.isInView))
    }

    func testZoomingMovesTheOthersOutOfView() {
        let parts: [DiskLayout.Part] = [.init(id: "a", bytes: 40), .init(id: "b", bytes: 10), .init(id: "c", bytes: 30), .init(id: "d", bytes: 20)]
        let placed = DiskLayout.place(parts, from: "b", to: "c")
        XCTAssertEqual(placed.map(\.isInView), [false, true, true, false])
        XCTAssertEqual(placed[1].start, 0)
        XCTAssertEqual(placed[1].width, 0.25)
        XCTAssertEqual(placed[2].end, 1)
        XCTAssertEqual(placed[0].start, -1)
        // A stretch that is not there shows everything rather than nothing.
        XCTAssertEqual(DiskLayout.place(parts, from: "x", to: "y"), DiskLayout.place(parts))
        XCTAssertTrue(DiskLayout.place([.init(id: "a", bytes: 0)]).allSatisfy { !$0.isInView })
    }

    func testWhatCanBeRecoveredIsTakenFromTheGroupItLiesIn() {
        let storage = SystemMonitor.Storage(name: "Disk", total: gb(500), available: gb(100))
        let parts: [StorageBreakdown.Part] = [.init(kind: .applications, bytes: gb(50)), .init(kind: .documents, bytes: gb(40))]
        let found = [item("Library/Caches/a", 10), item("Downloads/b.crdownload", 5)]
        let shares = DiskLayout.shares(storage: storage, parts: parts, recoverable: found, trash: gb(3), home: home)
        XCTAssertEqual(shares.groups[.documents], gb(35))
        XCTAssertEqual(shares.groups[.applications], gb(50))
        XCTAssertEqual(shares.recoverable, gb(15))
        XCTAssertEqual(shares.trash, gb(3))
        XCTAssertEqual(shares.system, gb(297))
        XCTAssertEqual(shares.groups.values.reduce(0, +) + shares.system + shares.recoverable + shares.trash + shares.free, storage.total)
    }

    func testTheBarNeverShowsMoreThanWhatIsUsed() {
        let storage = SystemMonitor.Storage(name: "Disk", total: gb(100), available: gb(90))
        let parts: [StorageBreakdown.Part] = [.init(kind: .applications, bytes: gb(50)), .init(kind: .documents, bytes: gb(40))]
        let shares = DiskLayout.shares(storage: storage, parts: parts, recoverable: [item("Library/Caches/a", 30)], trash: gb(3), home: home)
        XCTAssertEqual(shares.groups[.applications], gb(10))
        XCTAssertEqual(shares.groups[.documents], 0)
        XCTAssertEqual(shares.system, 0)
        XCTAssertEqual(shares.trash, 0)
        XCTAssertLessThanOrEqual(shares.recoverable, gb(10))
    }

    func testTheGaugeAddsUpToTheDisk() {
        let idle = DiskLayout.gauge(total: 1000, free: 300, found: 120, safe: 20, chosen: nil)
        XCTAssertEqual(idle, .init(used: 580, review: 100, trash: 0, chosen: 20, free: 300))
        // What is ticked elsewhere (files, an app) leaves everything Cleanup found to check.
        let picked = DiskLayout.gauge(total: 1000, free: 300, found: 120, safe: 20, chosen: 50, trash: 10)
        XCTAssertEqual(picked, .init(used: 520, review: 120, trash: 10, chosen: 50, free: 300))
        for gauge in [idle, picked, DiskLayout.gauge(total: 100, free: 90, found: 500, safe: 400, chosen: 800, trash: 60)] {
            XCTAssertEqual(gauge.total, gauge.total > 100 ? 1000 : 100)
            XCTAssertTrue([gauge.used, gauge.review, gauge.trash, gauge.chosen, gauge.free].allSatisfy { $0 >= 0 })
        }
    }

    // MARK: The safe items

    func testTheSafeButtonTakesWhatFullScanTicks() {
        let groups = [
            group("user-cache", [item("a", 1), item("b", 1, safe: false), item("c", 1, selected: false)]),
            group("dev-tools", [item("d", 1)]),
            group("trash", [item(".Trash/e", 1, delete: true)]),
            group("ai-junk", [item("f", 1)]),
        ]
        let taken = SafeCleanup.items(in: groups)
        XCTAssertEqual(taken.map(\.title), ["a", "f"])
        XCTAssertTrue(taken.allSatisfy { $0.level == .safe && $0.selectedByDefault && $0.removal != .delete })
        // Full Scan lists the same groups and ticks the same items.
        let fullScan = SmartCareEngine.oneClick(SafeCleanup.listed(groups))
        XCTAssertEqual(fullScan.filter(\.selectedByDefault).map(\.id), taken.map(\.id))
        XCTAssertEqual(fullScan.map(\.title), ["a", "b", "e", "f"])
    }

    // MARK: The storage map

    func testTheTilesCoverTheMapInProportion() {
        let sizes: [Int64] = [6, 6, 4, 3, 2, 2, 1]
        let tiles = Treemap.layout(sizes, width: 600, height: 400)
        XCTAssertEqual(tiles.map(\.index).sorted(), Array(0..<7))
        XCTAssertEqual(tiles.reduce(0) { $0 + $1.width * $1.height }, 240_000, accuracy: 0.01)
        for tile in tiles {
            XCTAssertEqual(tile.width * tile.height, Double(sizes[tile.index]) / 24 * 240_000, accuracy: 0.01)
            XCTAssertTrue(tile.x >= -0.001 && tile.y >= -0.001 && tile.x + tile.width <= 600.001 && tile.y + tile.height <= 400.001)
        }
        for (i, a) in tiles.enumerated() {
            for b in tiles[(i + 1)...] {
                let across: Double = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
                let down: Double = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
                XCTAssertLessThan(max(0, across) * max(0, down), 0.01)
            }
        }
    }

    func testTheMapLeavesOutWhatHasNoSize() {
        XCTAssertEqual(Treemap.layout([0, 5, -1, 5], width: 10, height: 10).map(\.index), [1, 3])
        XCTAssertTrue(Treemap.layout([], width: 10, height: 10).isEmpty)
        XCTAssertTrue(Treemap.layout([0], width: 10, height: 10).isEmpty)
        XCTAssertTrue(Treemap.layout([3], width: 0, height: 10).isEmpty)
    }

    // MARK: The history

    private var monday: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4
        return c
    }
    private func day(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T12:00:00Z")! }
    private func run(_ date: String, _ parts: [ActivityCategory: Double], other: Double = 0) -> History.Entry {
        History.Entry(date: day(date), items: 1, trashed: gb(parts.values.reduce(0, +)), unsplit: gb(other),
                      categories: Dictionary(uniqueKeysWithValues: parts.map { ($0.key.rawValue, History.Stat(items: 1, bytes: gb($0.value))) }))
    }

    func testTheHistoryIsCutInWeeks() {
        let entries = [run("2026-12-21", [.systemJunk: 2, .applicationsUninstalled: 1]), run("2026-12-20", [.largeFiles: 4]),
                       run("2026-12-27", [.systemJunk: 1]), run("2025-01-01", [.systemJunk: 9])]
        let weeks = HistoryChart.buckets(entries, by: .week, now: day("2026-12-27"), calendar: monday)
        XCTAssertEqual(weeks.count, 12)
        XCTAssertEqual([weeks[11].junk, weeks[11].applications, weeks[11].files], [gb(3), gb(1), 0])
        XCTAssertEqual(weeks[10].files, gb(4), "the 20th is the Sunday before")
        XCTAssertEqual(weeks.reduce(0) { $0 + $1.total }, gb(8), "last year's run is out of the chart")
        XCTAssertEqual(zip(weeks, weeks.dropFirst()).filter { $0.end != $1.start }.count, 0)
    }

    func testTheHistoryIsCutInMonthsSinceTheFirstRun() {
        let entries = [run("2026-10-05", [.systemJunk: 2]), run("2026-12-01", [.duplicates: 1], other: 3)]
        let months = HistoryChart.buckets(entries, by: .month, now: day("2026-12-27"), calendar: monday)
        XCTAssertEqual(months.map(\.total), [gb(2), 0, gb(4)])
        XCTAssertEqual(months[2].other, gb(3), "what was not told apart is not passed off as junk")
        XCTAssertEqual(HistoryChart.buckets([], by: .month, now: day("2026-12-27"), calendar: monday).count, 1)
        let long = (1...12).map { run("2025-\(String(format: "%02d", $0))-10", [.systemJunk: 1]) }
        XCTAssertEqual(HistoryChart.buckets(long, by: .month, now: day("2026-12-27"), calendar: monday).count, 12)
    }

    func testTheChartHasRoundLinesUnderItsTop() {
        for largest in [gb(11.5), gb(9.3), gb(0.02), gb(130), 1] {
            let scale = HistoryChart.scale(for: largest)
            XCTAssertGreaterThanOrEqual(scale.top, largest)
            XCTAssertTrue(scale.lines.allSatisfy { $0 <= scale.top })
        }
        XCTAssertEqual(HistoryChart.scale(for: gb(11.5)).lines, [gb(5), gb(10)])
        XCTAssertTrue(HistoryChart.scale(for: 0).lines.isEmpty)
    }

    // MARK: Filters and orders

    func testASearchForgivesAccentsCaseAndOneSlip() {
        XCTAssertEqual(Search.rank("réglages", name: "Reglages"), 0)
        XCTAssertEqual(Search.rank("map", name: "Storage Map"), 1)
        XCTAssertEqual(Search.rank("docker", name: "Developer Junk", words: ["build folders", "docker"]), 3)
        XCTAssertNotNil(Search.rank("aplications", name: "Applications"))
        XCTAssertNil(Search.rank("xcode", name: "Duplicate Finder", words: ["copies"]))
        XCTAssertNil(Search.rank("map", name: "Maths tap"), "three letters are too few to guess")
        XCTAssertEqual(Search.rank("  ", name: "Anything"), 0)
    }

    func testResultsAreOrderedBySizeOrName() {
        let items = [item("b", 1), item("A", 3), item("c", 3)]
        XCTAssertEqual(ListOrder.bySize(items).map(\.title), ["A", "c", "b"])
        XCTAssertEqual(ListOrder.byName(items).map(\.title), ["A", "b", "c"])
    }

    func testACategoryIsCutByLevel() {
        let mixed = group("user-cache", [item("a", 1), item("b", 2, safe: false)])
        XCTAssertEqual(ListOrder.part(of: mixed, level: .safe)?.items.map(\.title), ["a"])
        XCTAssertEqual(ListOrder.part(of: mixed, level: .review)?.totalSize, gb(2))
        XCTAssertNil(ListOrder.part(of: group("x", [item("a", 1)]), level: .review))
    }

    // MARK: System Data

    func testWhatCleanupFoundIsNotCountedAgainInSystemData() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let cache = ResultItem(title: "cache", size: gb(2), url: home.appendingPathComponent("Library/Caches/com.example.app"), action: .run(Command("/usr/bin/true"), admin: false))
        let elsewhere = ResultItem(title: "film", size: gb(5), url: home.appendingPathComponent("Movies/film.mov"), action: .run(Command("/usr/bin/true"), admin: false))
        let entries = [SystemData.Entry(kind: .caches, size: gb(6)), SystemData.Entry(kind: .swap, size: gb(3)), SystemData.Entry(kind: .snapshots, size: nil, count: 2)] as [SystemData.Entry]
        let left = SystemData.without([cache, elsewhere], in: entries, home: home)
        XCTAssertEqual(left.map(\.size), [gb(4), gb(3), nil])
        XCTAssertEqual(left[2].count, 2)
        XCTAssertEqual(SystemData.without([ResultItem(title: "all", size: gb(9), url: cache.url, action: .run(Command("/usr/bin/true"), admin: false))], in: entries, home: home)[0].size, 0)
    }

    // MARK: What is new

    func testReleaseNotesAreReadAsAList() {
        let notes = """
        ## New
        - **Storage Map reads drives**: pick one at the top of the page.
        * Fixes a [crash](https://example.com/1)

        ---
        **Full Changelog**: https://example.com/compare
        """
        let changes = SelfUpdate.changes(notes)
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.first?.title, "Storage Map reads drives")
        XCTAssertEqual(changes.last?.title, "Fixes a crash")
        XCTAssertNil(SelfUpdate.notes(in: ["body": "<!-- for the maintainer -->\n"]))
        XCTAssertEqual(SelfUpdate.notes(in: ["body": "<!-- a -->Text"]), "Text")
    }

    func testTheNotesOfAnotherVersionAreNotShown() throws {
        let name = "TidyMacTests.\(UUID().uuidString)", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let kept = SelfUpdate.Details(version: "2.0", notes: "Text", published: nil, size: 14_000_000)
        store.set(try JSONEncoder().encode(kept), forKey: SelfUpdate.detailsKey)
        XCTAssertEqual(SelfUpdate.details(of: "2.0", store), kept)
        XCTAssertNil(SelfUpdate.details(of: "2.1", store))
    }
}
