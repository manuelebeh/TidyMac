import XCTest

/// `docs/safety-notes.md` says which test catches each incident. A note that names a test nobody runs any more is a
/// lesson that is only written down, so this reads the journal and the tests together.
final class SafetyNotesTests: XCTestCase {
    struct Entry {
        let title: String
        let text: String

        /// What follows "What catches it now", up to the next entry.
        var catches: String? { text.range(of: "### What catches it now").map { String(text[$0.upperBound...]) } }
    }

    static func entries(_ journal: String) -> [Entry] {
        journal.components(separatedBy: "\n## ").dropFirst().map {
            Entry(title: String($0.prefix { $0 != "\n" }), text: $0)
        }
    }

    /// The `Tests/…swift` files the section names, each with the `testX` names after it and before the next file.
    static func references(_ section: String) -> [(file: String, tests: [String])] {
        let token = try! NSRegularExpression(pattern: #"`(Tests/[A-Za-z0-9_/]+\.swift)`|`(test[A-Za-z0-9_]+)`"#)
        var out: [(file: String, tests: [String])] = []
        let whole = NSRange(section.startIndex..., in: section)
        for m in token.matches(in: section, range: whole) {
            if let file = Range(m.range(at: 1), in: section) {
                out.append((String(section[file]), []))
            } else if let name = Range(m.range(at: 2), in: section), !out.isEmpty {
                out[out.count - 1].tests.append(String(section[name]))
            }
        }
        return out
    }

    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized }

    func testEveryNoteNamesTheTestsThatCatchIt() throws {
        let journal = try String(contentsOf: root.appendingPathComponent("docs/safety-notes.md"), encoding: .utf8)
        let entries = Self.entries(journal)
        XCTAssertGreaterThan(entries.count, 15)
        for entry in entries {
            guard let section = entry.catches else { XCTFail("\(entry.title): no \"What catches it now\" section"); continue }
            let found = Self.references(section)
            XCTAssertFalse(found.isEmpty, "\(entry.title): names no test file")
            XCTAssertTrue(found.contains { !$0.tests.isEmpty }, "\(entry.title): names no test")
            for (file, tests) in found {
                guard let text = try? String(contentsOf: root.appendingPathComponent(file), encoding: .utf8) else {
                    XCTFail("\(entry.title): \(file) does not exist"); continue
                }
                for name in tests {
                    XCTAssertTrue(text.contains("func \(name)("), "\(entry.title): \(name) is not in \(file)")
                }
            }
        }
    }

    /// Where the fault came from and what fixed it, so that the next one is found the same way.
    func testEveryNoteSaysWhereItCameFromAndWhatFixedIt() throws {
        let journal = try String(contentsOf: root.appendingPathComponent("docs/safety-notes.md"), encoding: .utf8)
        for entry in Self.entries(journal) {
            XCTAssertNotNil(entry.text.range(of: #"\*\*Introduced:\*\* [0-9a-f]{7} \(\d{4}-\d{2}-\d{2}\)"#, options: .regularExpression),
                            "\(entry.title): no commit under Introduced")
            XCTAssertNotNil(entry.text.range(of: #"\*\*Fixed in:\*\* #\d+"#, options: .regularExpression), "\(entry.title): no pull request under Fixed in")
            for part in ["### What happened", "### What could be lost", "### What changed"] {
                XCTAssertTrue(entry.text.contains(part), "\(entry.title): no \(part)")
            }
        }
    }

    func testTheJournalIsReadTheWayItIsWritten() {
        let journal = """
        # Safety notes

        ## 2026-01-01: One

        ### What catches it now

        `Tests/TidyCoreTests/A.swift`: `testOne` and
        `testTwo`. `Tests/TidyCoreTests/B.swift`: `testThree`.

        ## 2026-01-02: Two
        """
        let entries = Self.entries(journal)
        XCTAssertEqual(entries.map(\.title), ["2026-01-01: One", "2026-01-02: Two"])
        let found = Self.references(entries[0].catches ?? "")
        XCTAssertEqual(found.map(\.file), ["Tests/TidyCoreTests/A.swift", "Tests/TidyCoreTests/B.swift"])
        XCTAssertEqual(found.map(\.tests), [["testOne", "testTwo"], ["testThree"]])
        XCTAssertNil(entries[1].catches)
    }
}
