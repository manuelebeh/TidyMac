import XCTest

/// `./test.sh` runs the tests in parallel, each in its own process, and two checkouts can run it at the same time. A
/// preferences domain with a fixed name is then shared: one test empties it under another, which fails now and then.
/// Nine tests or classes did.
final class TestIsolationTests: XCTestCase {
    func testNoPreferencesDomainHasAFixedName() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("..").standardized
        let files = try XCTUnwrap(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "TestIsolationTests.swift" }
        XCTAssertGreaterThan(files.count, 20, "the tests were not found")
        for file in files {
            for (line, name) in Self.fixedNames(in: try String(contentsOf: file, encoding: .utf8)) {
                XCTFail("\(file.lastPathComponent):\(line) uses the domain \"\(name)\": add \\(UUID().uuidString) to the name")
            }
        }
    }

    /// The domains named by a plain text, with their line: given to `UserDefaults`, or kept in a constant called `suite`.
    static func fixedNames(in code: String) -> [(line: Int, name: String)] {
        code.components(separatedBy: "\n").enumerated().compactMap { index, line in
            line.firstMatch(#"(?:suiteName: |\bsuite(?:: String)? = )"([^"\\]+)""#).map { (index + 1, $0) }
        }
    }

    func testAFixedNameIsFound() {
        func found(_ code: String) -> [String] { Self.fixedNames(in: code).map { "\($0.line) \($0.name)" } }
        XCTAssertEqual(found("final class A {\n    private let suite = \"A\"\n}"), ["2 A"])
        XCTAssertEqual(found("    func testOne() {\n        let d = UserDefaults(suiteName: \"B\")\n    }"), ["2 B"], "even in one test only")
        XCTAssertEqual(found("    let suite: String = \"C\""), ["1 C"])
        XCTAssertEqual(found("    let suite = \"D.\\(UUID().uuidString)\"\n    UserDefaults(suiteName: suite)\n    UserDefaults(suiteName: UUID().uuidString)"), [])
    }
}

extension String {
    /// The first group of the first match.
    fileprivate func firstMatch(_ pattern: String) -> String? {
        guard let found = try? NSRegularExpression(pattern: pattern).firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let group = Range(found.range(at: 1), in: self) else { return nil }
        return String(self[group])
    }
}
