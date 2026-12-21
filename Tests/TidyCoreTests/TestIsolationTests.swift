import XCTest

/// `./test.sh` runs the tests in parallel, each in its own process. Two tests that use one preferences domain then empty
/// it under each other, and one of them fails now and then: three classes did.
final class TestIsolationTests: XCTestCase {
    func testNoTwoTestsShareAPreferencesDomain() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("..").standardized
        let files = try XCTUnwrap(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "TestIsolationTests.swift" }
        XCTAssertGreaterThan(files.count, 20, "the tests were not found")
        for problem in Self.sharedDomains(try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }) {
            XCTFail("\(problem): add \\(UUID().uuidString) to the name")
        }
    }

    /// The domains whose fixed name reaches more than one test: named by a property of the class, or in two functions.
    static func sharedDomains(_ files: [(name: String, code: String)]) -> [String] {
        var users: [String: Set<String>] = [:]
        var shared: Set<String> = []
        for (file, code) in files {
            var function: String?
            for line in code.components(separatedBy: "\n") {
                if let name = line.firstMatch(#"^ {4}(?:[a-z]+ )*func (\w+)"#) { function = name }
                if line.hasPrefix("    }") { function = nil }
                guard let domain = line.firstMatch(#"(?:suiteName: |let suite(?:: String)? = )"([^"\\]+)""#) else { continue }
                if let function { users[domain, default: []].insert("\(file) \(function)") } else { shared.insert("\(file) \(domain)") }
            }
        }
        for (domain, functions) in users where functions.count > 1 {
            shared.insert("\(domain) in \(functions.sorted().joined(separator: ", "))")
        }
        return shared.sorted()
    }

    func testASharedDomainIsFound() {
        let property = "final class A {\n    private let suite = \"A\"\n}"
        XCTAssertEqual(Self.sharedDomains([("A.swift", property)]), ["A.swift A"])

        let twice = "    func testOne() {\n        UserDefaults(suiteName: \"B\")\n    }\n    func testTwo() {\n        UserDefaults(suiteName: \"B\")\n    }"
        XCTAssertEqual(Self.sharedDomains([("B.swift", twice)]), ["B in B.swift testOne, B.swift testTwo"])

        let fine = "    private let suite = \"C.\\(UUID().uuidString)\"\n    func testOne() throws {\n        let suite = \"D\"\n        UserDefaults(suiteName: \"D\")\n    }"
        XCTAssertEqual(Self.sharedDomains([("C.swift", fine)]), [])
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
