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

    // MARK: Blocking the task pool

    /// What `Task.detached` may hold: work that waits without a thread, and what puts back or ejects and must not be cut
    /// short. It runs on the task pool, so anything else that blocks delays every other task of the app. This only reads
    /// `Task.detached`: a blocking call straight in an `async` function is on the pool too, and is looked for below.
    static let mayBeDetached = ["Executor.run(", "Uninstaller.uninstall(", "PutBack.run(", "engine.scan", "Automations.items(", "unmountAndEjectDevice("]

    func testNoDetachedTaskOnlyReads() throws {
        var found = 0
        // The flags of `App.swift` print one thing and quit.
        for file in try SourceFiles.all() where file.name != "App.swift" {
            for body in Self.detachedBodies(in: file.code) {
                found += 1
                XCTAssertTrue(Self.mayBeDetached.contains { body.contains($0) },
                              "\(file.name) reads on the task pool. Go through readInBackground or withDeadline: \(body.prefix(120))")
            }
        }
        XCTAssertGreaterThan(found, 5, "the detached tasks were not found")
    }

    func testTheDetachedScanFindsWhatItShould() {
        let code = """
        a = await Task.detached { SystemMonitor.machineName() }.value
        if await Task.detached(operation: { Permissions.hasFullDiskAccess }).value { b() }
        Task.detached(priority: .low) { if c { d() }; e() }
        """
        XCTAssertEqual(Self.detachedBodies(in: code), ["{ SystemMonitor.machineName() }", "{ Permissions.hasFullDiskAccess }", "{ if c { d() }; e() }"])
        XCTAssertEqual(Self.detachedBodies(in: "Task.detached { Task.detached { a() } }").first, "unreadable")
    }

    /// What blocks: it reads folders, asks Spotlight or runs a program. In an `async` function of TidyCore it goes in the
    /// closure of one of `leavesThePool`. A name is enough here: `TaskPoolTests` sees what the scans really do.
    static let blocks = #"\b(installedApps|suspiciousLaunchItems|privacyItems|firefoxHistory|permissions|securitySettings|leftovers|unusedInstallers|isSameApp|adamID|updateGroup|Bundle|contentsOfDirectory|enumerator|index|icloudDownloads|largeAndOld|duplicates|similarImages|downloads|projectArtifacts|finishedWorktrees|claimOnce|osascript|requirement|verify|matches|homebrewUpdates|spotlightIsBroken|clutter)\(|LaunchItems\.all\(|ExternalDrives\.groups\(|LocalSnapshotReader\.read\("#
    static let leavesThePool = #"\b(readInBackground|withDeadline|offload|reading)\b"#

    private func blockingCall(in body: String) -> Substring? {
        let onThePool = Self.withoutHops(body)
        return onThePool.range(of: Self.blocks, options: .regularExpression).map { onThePool[$0] }
    }

    func testNoAsyncFunctionOfTheCoreBlocksTheTaskPool() throws {
        var found = 0
        for file in try SourceFiles.all() where file.isCore {
            for body in Self.asyncBodies(in: file.code) {
                found += 1
                if let call = blockingCall(in: body) {
                    XCTFail("\(file.name) blocks the task pool with \(call)…). Go through readInBackground, withDeadline or Cancellation.offload.")
                }
            }
        }
        XCTAssertGreaterThan(found, 20, "the async functions were not found")
    }

    /// The tools are closures, not functions. `groups` and `clutter` take what they run off the pool.
    func testNoToolBlocksTheTaskPool() throws {
        let toolbox = try XCTUnwrap(SourceFiles.all().first { $0.name == "Toolbox.swift" }).code
        let tools = try XCTUnwrap(toolbox.range(of: "static let tools"))
        let code = toolbox[tools.lowerBound...].replacingOccurrences(of: #"\((groups|clutter)\b"#, with: "(reading", options: .regularExpression)
            .replacingOccurrences(of: #"await groups\b"#, with: "await reading", options: .regularExpression)
        XCTAssertTrue(code.contains("ExternalDrives.groups()"))
        XCTAssertNil(blockingCall(in: code))
    }

    /// It runs `diskutil`. `App.swift` prints it for a flag, and quits.
    func testNoScreenReadsTheDiagnosticsOnTheMainThread() throws {
        var found = 0
        for file in try SourceFiles.all() where file.name != "App.swift" && file.code.contains("DiagnosticInfo.current(") {
            found += 1
            XCTAssertFalse(Self.withoutHops(file.code).contains("DiagnosticInfo.current("), file.name)
        }
        XCTAssertGreaterThan(found, 0)
    }

    func testTheAsyncScanFindsWhatItShould() {
        let code = """
        func a() async -> Int { let x = index(root); return x }
        func b() async throws -> Int { try await readInBackground({ index(root) }) ?? withDeadline(45) { downloads() } }
        func c() -> Int { index(root) }
        func d() async { if let g = await withDeadline(45, build), g > 0 { index(root) } }
        func e() async { if let g = await withDeadline(45, build) { index(root) } }
        func f() { let t = Task { index(root) } }
        """
        let bodies = Self.asyncBodies(in: code)
        XCTAssertEqual(bodies.map { blockingCall(in: $0) != nil }, [true, false, true, true, true])
    }

    /// The body of each `async` function and of each `Task`, braces included.
    static func asyncBodies(in code: String) -> [String] {
        var bodies: [String] = [], rest = code[...]
        while let head = rest.range(of: #"\) async (throws )?(-> [^{\n]+)?\{|\bTask \{"#, options: .regularExpression) {
            let open = rest.index(before: head.upperBound)
            guard let body = enclosed(rest[open...], "{", "}") else { break }
            bodies.append(String(body))
            rest = rest[body.endIndex...]
        }
        return bodies
    }

    /// `body` without what is given to a function that runs it off the pool: its arguments, and the closure after them unless
    /// the work was one of the arguments, as in `if let g = await withDeadline(45, build) {`.
    static func withoutHops(_ body: String) -> String {
        var kept = "", rest = body[...]
        while let hop = rest.range(of: leavesThePool, options: .regularExpression) {
            kept += rest[..<hop.lowerBound]
            rest = rest[hop.upperBound...]
            var hasWork = false
            if rest.first == "(", let arguments = enclosed(rest, "(", ")") {
                hasWork = arguments.contains { $0 == "," || $0 == "{" }
                rest = rest[arguments.endIndex...]
            }
            let next = rest.drop { $0 == " " }
            if !hasWork, next.first == "{", let closure = enclosed(next, "{", "}") { rest = rest[closure.endIndex...] }
        }
        return kept + rest
    }

    /// From an opening brace, or parenthesis, to the one that closes it.
    private static func enclosed(_ text: Substring, _ open: Character, _ close: Character) -> Substring? {
        var depth = 0
        for i in text.indices {
            if text[i] == open { depth += 1 } else if text[i] == close { depth -= 1 }
            if depth == 0 { return text[...i] }
        }
        return nil
    }

    /// The closure of each `Task.detached`, braces included. One that cannot be read whole is "unreadable", which the ban refuses.
    static func detachedBodies(in code: String) -> [String] {
        code.components(separatedBy: "Task.detached").dropFirst().map { rest in
            guard let open = rest.firstIndex(of: "{") else { return "unreadable" }
            var depth = 0
            for i in rest[open...].indices {
                if rest[i] == "{" { depth += 1 } else if rest[i] == "}" { depth -= 1 }
                if depth == 0 { return String(rest[open...i]) }
            }
            return "unreadable"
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
    let isCore: Bool
    let code: String

    static func all(file: StaticString = #filePath) throws -> [SourceFiles] {
        let sources = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appendingPathComponent("../../Sources").standardized
        let urls = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(urls.count, 20, "the sources were not found")
        return try urls.sorted { $0.path < $1.path }.map {
            SourceFiles(name: $0.lastPathComponent, isCore: $0.path.contains("/TidyCore/"), code: SwitchScan.withoutComments(try String(contentsOf: $0, encoding: .utf8)))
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
