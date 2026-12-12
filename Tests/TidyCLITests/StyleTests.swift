import XCTest
@testable import TidyCLI
import TidyCore

final class StyleTests: XCTestCase {
    func testColorsOnlyReachATerminalThatWantsThem() {
        // The test's own output may or may not be a terminal: a pipe never is.
        var pipe: [Int32] = [0, 0]
        XCTAssertEqual(Darwin.pipe(&pipe), 0)
        defer { close(pipe[0]); close(pipe[1]) }
        XCTAssertFalse(Paint.wanted(for: pipe[1], environment: ["TERM": "xterm-256color"]))
        XCTAssertTrue(Paint.wanted(for: pipe[1], environment: ["CLICOLOR_FORCE": "1"]))
        XCTAssertFalse(Paint.wanted(for: pipe[1], environment: ["CLICOLOR_FORCE": "0"]))
        XCTAssertFalse(Paint.wanted(for: pipe[1], environment: ["CLICOLOR_FORCE": "1", "NO_COLOR": "1"]), "NO_COLOR wins")
        XCTAssertTrue(Paint.wanted(for: pipe[1], environment: ["CLICOLOR_FORCE": "1", "NO_COLOR": ""]), "an empty NO_COLOR is unset")
    }

    func testPlainHasNoEscapes() {
        let paint = Paint.plain
        let text = paint.bold("a") + paint.dim("b") + paint.level("safe") + paint.bar(0.5, width: 4, color: paint.green) + paint.separator
        XCTAssertEqual(text, "absafe■■··" + " · ")
        XCTAssertEqual(Paint(on: true).bold("a"), "\u{1b}[1ma\u{1b}[0m")
        XCTAssertEqual(Paint(on: true).bold(""), "", "nothing to color, no codes")
    }

    func testBarShowsAnyPartAndStaysInBounds() {
        let paint = Paint.plain
        XCTAssertEqual(paint.bar(0, width: 5, color: paint.green), "·····")
        XCTAssertEqual(paint.bar(0.001, width: 5, color: paint.green), "■····", "a small part still shows")
        XCTAssertEqual(paint.bar(2, width: 5, color: paint.green), "■■■■■")
        XCTAssertEqual(paint.bar(.nan, width: 5, color: paint.green), "·····")
    }

    func testColumnsLineUpOnWhatIsVisible() {
        let colored = Paint(on: true)
        let rows = [[Cell("1 KB", right: true), Cell("short", colored.bold), Cell("end")],
                    [Cell("100 MB", right: true), Cell("much longer", colored.dim), Cell("end")]]
        let stripped = Table.lines(rows).map { $0.replacingOccurrences(of: "\u{1b}\\[[0-9]+m", with: "", options: .regularExpression) }
        XCTAssertEqual(stripped, ["    1 KB  short        end", "  100 MB  much longer  end"])
    }

    func testRowsEndWithoutTrailingSpaces() {
        let lines = Table.lines([[Cell("a"), Cell("")], [Cell("bbb"), Cell("")]])
        XCTAssertEqual(lines, ["  a", "  bbb"])
    }
}

final class StyleLayoutTests: XCTestCase {
    func testAPlaceDoesNotRepeatTheName() {
        let home = Paths.home.path
        XCTAssertEqual(ItemRow.place(path: home + "/Library/Caches/pnpm", title: "pnpm"), "~/Library/Caches/")
        XCTAssertEqual(ItemRow.place(path: home + "/Library/Caches/pnpm", title: "pnpm cache"), "~/Library/Caches/pnpm")
        XCTAssertNil(ItemRow.place(path: nil, title: "x"))
    }

    func testHintsOnlyForAPersonAtATerminal() {
        XCTAssertEqual(Paint.plain.hints([("tidymac scan", "what can go")]), [])
        XCTAssertEqual(Paint(on: false, hints: true).hints([("a", "b"), ("c", "d")]), ["", "a b   c d"])
    }

    func testPastedPathsSurviveTheShell() {
        XCTAssertEqual(AnalyzeReport.quoted("~/WORK/target"), "~/WORK/target")
        XCTAssertEqual(AnalyzeReport.quoted("~/My Files/it's"), "~/'My Files/it'\\''s'")
        XCTAssertEqual(AnalyzeReport.quoted("/Volumes/A B"), "'/Volumes/A B'")
    }
}

final class LongNameTests: XCTestCase {
    func testALongNameIsCutAndTheWholePathShown() {
        let home = Paths.home.path
        let name = String(repeating: "n", count: 50)
        let cells = ItemRow.cells(mark: true, size: 1, title: name, level: "safe", removal: "trash",
                                  path: home + "/Library/Caches/" + name, paint: .plain)
        XCTAssertEqual(cells[2].raw.count, Table.widest)
        XCTAssertTrue(cells[2].raw.hasSuffix("…"))
        XCTAssertEqual(cells[4].raw, "~/Library/Caches/" + name)
    }
}
