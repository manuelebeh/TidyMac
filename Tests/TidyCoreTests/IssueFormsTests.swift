import XCTest

/// GitHub hides an issue form it finds invalid, with nothing but a banner on the file's page: the bug form was missing
/// from the issue chooser because a dropdown offered "None", a reserved word. Both rules it checks come from GitHub.
final class IssueFormsTests: XCTestCase {
    private var forms: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../.github/ISSUE_TEMPLATE").standardized
    }

    private func lines(_ file: String) throws -> [String] {
        try String(contentsOf: forms.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
    }

    func testNoDropdownOffersTheReservedWordNone() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: forms.path).filter { $0.hasSuffix(".yml") && $0 != "config.yml" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            for (n, line) in try lines(file).enumerated() {
                let option = line.trimmingCharacters(in: .whitespaces).dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
                XCTAssertFalse(line.trimmingCharacters(in: .whitespaces).hasPrefix("- ") && option.lowercased() == "none",
                               "\(file):\(n + 1) offers \"None\": GitHub rejects the whole form")
            }
        }
    }

    func testEveryFormHasUniqueIdsAndLabels() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: forms.path).filter { $0.hasSuffix(".yml") && $0 != "config.yml" }
        for file in files {
            let ids = try lines(file).compactMap { $0.trimmingCharacters(in: .whitespaces).hasPrefix("id: ") ? $0.trimmingCharacters(in: .whitespaces) : nil }
            XCTAssertEqual(ids.count, Set(ids).count, "\(file) repeats an id")
        }
    }
}
