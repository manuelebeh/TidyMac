import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: The administrator script looks again

    /// Runs the script a removal would give `rm`, with a plain shell, after what `during` does while the prompt is open.
    private func asRoot(_ url: URL, category: String? = nil, during: () throws -> Void) rethrows -> Set<String> {
        var item = ResultItem.file(url, action: .adminDelete(url))
        item.category = category
        let script = Executor.adminScript([Command("/bin/rm", "-rf", RemovalGuard.physicalPath(url.path)).shellText],
                                          guards: [Executor.rootGuard(url, item)], gate: nil)
        try during()
        return Executor.outputLines(Shell.run("/bin/sh", ["-c", script]).output)
    }

    func testRootScriptRemovesOnlyWhatWasScanned() throws {
        for name in TidyCoreTests.awkwardNames.map({ $0 }) {
            let file = try write("plain/\(name)", 10)
            XCTAssertEqual(asRoot(file) {}, ["OK:0"], name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), name)
        }
        let other = try write("other.log", 10)
        XCTAssertEqual(try asRoot(other) { try Data("new".utf8).write(to: other, options: .atomic) }, ["CHANGED:0"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testRootScriptAcceptsARewrittenFileOfATolerantCategory() throws {
        let log = try write("acme.log", 10)
        XCTAssertEqual(try asRoot(log, category: "system-logs") { try Data("new".utf8).write(to: log, options: .atomic) }, ["OK:0"])
        let swapped = try write("swapped.log", 10)
        let lines = try asRoot(swapped, category: "system-logs") {
            try FileManager.default.removeItem(at: swapped)
            _ = try write("swapped.log/mine.txt", 10)
        }
        XCTAssertEqual(lines, ["CHANGED:0"])
    }

    func testRootScriptRefusesAFolderThatBecameALink() throws {
        let file = try write("support/acme/data", 10)
        let folder = tmp.appendingPathComponent("support"), moved = tmp.appendingPathComponent("moved")
        let lines = try asRoot(file, category: "leftovers") {
            try FileManager.default.moveItem(at: folder, to: moved)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
        }
        XCTAssertEqual(lines, ["CHANGED:0"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("acme/data").path))
    }

    func testRootScriptRemovesALinkAsALink() throws {
        let target = try write("target.txt", 10), link = tmp.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(asRoot(link) {}, ["OK:0"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testAnItemAlreadyGoneIsDone() throws {
        let file = try write("gone", 10)
        XCTAssertEqual(try asRoot(file) { try FileManager.default.removeItem(at: file) }, ["OK:0"])
    }

    func testOnlyTheCancelCodeMeansCancelled() {
        XCTAssertEqual(Executor.adminFailure(.init(status: 1, output: "execution error: User canceled. (-128)")),
                       "Administrator authorization was cancelled")
        XCTAssertEqual(Executor.adminFailure(.init(status: 1, output: "boom (-60005)")),
                       "Administrator command failed: boom (-60005)")
    }

    func testAdministratorMoveLeavesWhatTookTheDestinationMeanwhile() throws {
        let bundle = try write("source/Acme.app/new", 10).deletingLastPathComponent()
        let destination = try write("Applications/Acme.app/old", 10).deletingLastPathComponent()
        let script = MoveToApplications.administratorScript(from: bundle, to: destination)
        try FileManager.default.moveItem(at: destination, to: tmp.appendingPathComponent("aside"))
        _ = try write("Applications/Acme.app/another", 10)
        XCTAssertEqual(Shell.run("/bin/sh", ["-c", script]).output, "CHANGED")
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("another").path))
    }
}
