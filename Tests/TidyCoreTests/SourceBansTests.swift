import XCTest

/// What the sources must never contain again, each from an incident of `docs/safety-notes.md`. The tests read
/// `Sources/` as text, so a ban holds whoever adds the code and whatever else the tests cover.
final class SourceBansTests: XCTestCase {
    // MARK: Deleting outside Executor

    /// Every file that removes with `FileManager`, `rm` or the system calls, and why it may. A file not listed here
    /// sends its removals through `Executor`, which checks `RemovalGuard`, the identity and the open apps first.
    static let mayRemoveItself: [String: String] = [
        "Executor.swift": "the one place that removes what a scan found",
        "MoveToApplications.swift": "installing TidyMac itself, with the same RemovalGuard check",
        "CommandLineLink.swift": "only replaces a link to a TidyMac tool",
        "Receipts.swift": "drops the oldest receipts, which are TidyMac's own files",
        "UpdateInstaller.swift": "its own staging folder and the swap of the app being updated",
        "Model.swift": "the empty home folder that `Paths` makes for a test run, removed when the run ends",
        "LaunchJobs.swift": "the line of a root script that `Executor` runs after the copy of the plist",
    ]

    static let removalCalls = #"\bremoveItem\(|\btrashItem\(|\bunlink\(|\brmdir\(|\bremovefile\(|/(usr/)?bin/rm(dir)?\b"#

    func testNoCodeDeletesOutsideTheExecutor() throws {
        var found = Set<String>()
        for file in try SourceFiles.all() where file.code.range(of: Self.removalCalls, options: .regularExpression) != nil {
            found.insert(file.name)
            XCTAssertNotNil(Self.mayRemoveItself[file.name],
                            "\(file.name) removes files itself. Describe it as an ItemAction and let Executor run it, or list it in mayRemoveItself with the reason.")
        }
        for name in Self.mayRemoveItself.keys where !found.contains(name) {
            XCTFail("\(name) no longer removes anything itself: take it off mayRemoveItself so the list does not grow in silence.")
        }
    }

    // MARK: Programs that open the installer

    /// `git` and `xcrun` open the installer of the developer tools on the person's screen when they are missing.
    /// `DeveloperTools` is the one place that names them, after `xcode-select -p` said yes.
    func testGitAndXcrunAreOnlyNamedByDeveloperTools() throws {
        let patterns = [#""/usr/bin/(git|xcrun|xcode-select)""#, #"\.tool\(\s*"(git|xcrun|simctl)""#, #""/usr/bin/env",\s*"(git|xcrun)""#]
        for file in try SourceFiles.all() where file.name != "DeveloperTools.swift" {
            for pattern in patterns {
                XCTAssertNil(file.code.range(of: pattern, options: .regularExpression),
                             "\(file.name) names a program of the developer tools. Go through DeveloperTools.")
            }
        }
    }

    /// `plutil -p` prints for people, and its text changes between releases.
    func testNoPlistIsReadFromPlutilsDisplayFormat() throws {
        for file in try SourceFiles.all() {
            XCTAssertNil(file.code.range(of: #"plutil[^\n]*(\s-p\b|"-p")"#, options: .regularExpression), file.name)
        }
    }

    /// Removing snapshots is guarded by `LocalSnapshotsTests.testNoOtherCodeDeletesSnapshots`, which also bans
    /// `deletelocalsnapshots`, `thinlocalsnapshots` and `fs_snapshot_delete`. This only checks that the bans are still there.
    func testTheSnapshotBansAreStillThere() throws {
        let tests = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("LocalSnapshotsTests.swift"), encoding: .utf8)
        for banned in ["deletelocalsnapshots", "thinlocalsnapshots", "fs_snapshot_delete"] { XCTAssertTrue(tests.contains(banned), banned) }
    }

    // MARK: switch on ItemAction

    /// A `default:` would send a new action to the old answer without anyone choosing it. Without one, the compiler
    /// names every `switch` the new case must be placed in.
    func testNoSwitchOnAnItemActionHasADefault() throws {
        for file in try SourceFiles.all() {
            for found in SwitchScan.itemActionSwitchesWithDefault(in: file.code) {
                XCTFail("\(file.name):\(found): a switch on ItemAction has a default:. Name every case.")
            }
        }
    }

    func testTheSwitchScanFindsWhatItShould() {
        let bad = """
        func a(_ action: ItemAction) -> Int {
            switch action {
            case .trash: 1
            case .adminDelete(let u), .prune(_, _, let u): 2
            default: 3
            }
        }
        """
        XCTAssertEqual(SwitchScan.itemActionSwitchesWithDefault(in: bad), [2])

        // Another type's default, a default in a nested switch, and a dictionary default are not an ItemAction's.
        let fine = """
        switch removal {
        case .trash: 1
        default: 2
        }
        switch action {
        case .trashFiles, .adminDelete:
            switch kind {
            case .a: x[key, default: 0] += 1
            default: break
            }
        case .evict: 3
        }
        """
        XCTAssertEqual(SwitchScan.itemActionSwitchesWithDefault(in: fine), [])

        // A case list that goes on over several lines still names an ItemAction.
        let wrapped = """
        switch a {
        case .trash, .delete,
             .homebrewUninstall, .evict: 1
        default: 2
        }
        """
        XCTAssertEqual(SwitchScan.itemActionSwitchesWithDefault(in: wrapped), [1])

        // Comments do not count either way.
        let comment = """
        switch a {
        // default: is not allowed
        case .prune: 1
        }
        """
        XCTAssertEqual(SwitchScan.itemActionSwitchesWithDefault(in: comment), [])
    }
}

/// The text of every Swift file of `Sources/`, comments removed.
struct SourceFiles {
    let name: String
    let code: String

    static func all(file: StaticString = #filePath) throws -> [SourceFiles] {
        let sources = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("../../Sources").standardized
        let urls = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(urls.count, 20, "the sources were not found")
        return try urls.sorted { $0.path < $1.path }.map {
            SourceFiles(name: $0.lastPathComponent, code: SwitchScan.withoutComments(try String(contentsOf: $0, encoding: .utf8)))
        }
    }
}

enum SwitchScan {
    /// The cases that only `ItemAction` has.
    static let itemActionCases = "trashFiles|trashDuplicate|adminDelete|homebrewUninstall|deleteSnapshot|prune|removeLaunchItem|removeLoginItem|evict"

    /// Line comments and block comments become blanks, so line numbers stay. A `//` after a colon is a URL.
    static func withoutComments(_ text: String) -> String {
        var out = text.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"(?<!:)//[^\n]*"#, with: "", options: .regularExpression)
        return out
    }

    /// The lines of the `switch` statements that have a `default:` of their own and a case of `ItemAction`. A nested
    /// switch is its own statement: what is inside its braces is not read for the one around it.
    static func itemActionSwitchesWithDefault(in code: String) -> [Int] {
        let chars = Array(code)
        var lines: [Int] = []
        var line = 1, i = 0
        while i < chars.count {
            if chars[i] == "\n" { line += 1 }
            if isKeyword("switch", at: i, in: chars), let open = chars[i...].firstIndex(of: "{") {
                // Only the text at the switch's own depth.
                var own = "", depth = 0, j = open
                while j < chars.count {
                    let c = chars[j]
                    if c == "{" { depth += 1 } else if c == "}" { depth -= 1; if depth == 0 { break } } else if depth == 1 { own.append(c) }
                    if depth == 1, c == "{" { own.append("{") }
                    j += 1
                }
                let hasDefault = own.range(of: #"(?m)^\s*default\s*:"#, options: .regularExpression) != nil
                let hasItemActionCase = own.range(of: #"(?m)^\s*(?:case\b[^\n]*?)?\.(\#(itemActionCases))\b"#, options: .regularExpression) != nil
                if hasDefault, hasItemActionCase { lines.append(line) }
            }
            i += 1
        }
        return lines
    }

    private static func isKeyword(_ word: String, at i: Int, in chars: [Character]) -> Bool {
        let w = Array(word)
        guard i + w.count < chars.count, Array(chars[i..<i + w.count]) == w else { return false }
        let before = i == 0 ? " " : chars[i - 1]
        let after = chars[i + w.count]
        func part(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "." }
        return !part(before) && !part(after)
    }
}
