import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Git worktrees whose work is merged

    private var realGit: FinishedWorktrees.Git { { arguments, directory, timeout in Shell.run("/usr/bin/git", arguments, in: directory, timeout: timeout) } }

    @discardableResult
    private func git(_ folder: URL, _ arguments: String...) throws -> String {
        let r = Shell.run("/usr/bin/git", ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments, in: folder, timeout: 30)
        XCTAssertEqual(r.status, 0, "git \(arguments.joined(separator: " ")): \(r.output)")
        return r.output
    }

    /// A repository on `main` with one commit.
    private func repository(_ name: String) throws -> URL {
        let folder = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try git(folder, "init", "-q", "-b", "main")
        _ = try write("\(name)/readme.txt", 10)
        try git(folder, "add", ".")
        try git(folder, "commit", "-q", "-m", "first")
        return folder
    }

    @discardableResult
    private func worktree(_ repo: URL, _ path: String, branch: String) throws -> URL {
        try git(repo, "worktree", "add", "-q", "-b", branch, tmp.appendingPathComponent(path).path)
        return tmp.appendingPathComponent(path)
    }

    private func finished(_ git: FinishedWorktrees.Git? = nil, working: [String]? = []) -> [String] {
        FinishedWorktrees.find(root: tmp, git: git ?? realGit, workingFolders: working)
            .map { "\($0.repository)/\($0.url.lastPathComponent) \($0.branch ?? "-")\($0.upstreamGone ? " gone" : "")" }.sorted()
    }

    func testAMergedCleanWorktreeIsFoundWhereverItIs() throws {
        let repo = try repository("app")
        try worktree(repo, "work/app-feature", branch: "feature")
        try worktree(repo, "app/.claude/worktrees/agent", branch: "agent")
        // A folder that only looks like one, and the repository's own folder.
        _ = try write("plain/readme.txt", 3)
        XCTAssertEqual(finished(), ["app/agent agent", "app/app-feature feature"])
    }

    func testWorkNotInTheMainBranchKeepsTheWorktree() throws {
        let repo = try repository("app")
        let tree = try worktree(repo, "wt", branch: "feature")
        _ = try write("wt/new.txt", 5)
        try git(tree, "add", ".")
        try git(tree, "commit", "-q", "-m", "work")
        XCTAssertEqual(finished(), [])
        try git(repo, "merge", "-q", "feature")
        XCTAssertEqual(finished(), ["app/wt feature"])
    }

    func testAChangedOrUntrackedFileKeepsTheWorktree() throws {
        let repo = try repository("app")
        let tree = try worktree(repo, "wt", branch: "feature")
        _ = try write("wt/untracked.txt", 5)
        XCTAssertEqual(finished(), [])
        try FileManager.default.removeItem(at: tree.appendingPathComponent("untracked.txt"))
        XCTAssertEqual(finished(), ["app/wt feature"])
        _ = try write("wt/readme.txt", 99)
        XCTAssertEqual(finished(), [])
    }

    func testAnIgnoredFileDoesNotKeepIt() throws {
        let repo = try repository("app")
        _ = try write("app/.gitignore", 0)
        try "*.env\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try git(repo, "add", ".")
        try git(repo, "commit", "-q", "-m", "ignore")
        try worktree(repo, "wt", branch: "feature")
        _ = try write("wt/local.env", 5)
        XCTAssertEqual(finished(), ["app/wt feature"])
    }

    func testALockedWorktreeAMissingRepositoryAndABrokenLinkAreLeftAlone() throws {
        let repo = try repository("app")
        try worktree(repo, "locked", branch: "a")
        try worktree(repo, "moved", branch: "b")
        try worktree(repo, "orphan", branch: "c")
        try git(repo, "worktree", "lock", tmp.appendingPathComponent("locked").path)
        XCTAssertEqual(finished(), ["app/moved b", "app/orphan c"])
        // The repository's record names another place.
        let record = repo.appendingPathComponent(".git/worktrees/moved/gitdir")
        try "/somewhere/else/.git\n".write(to: record, atomically: true, encoding: .utf8)
        XCTAssertEqual(finished(), ["app/orphan c"])
        try FileManager.default.moveItem(at: repo, to: tmp.appendingPathComponent("renamed"))
        XCTAssertEqual(finished(), [])
    }

    func testWhatCannotBeCheckedOffersNothing() throws {
        let repo = try repository("app")
        try worktree(repo, "wt", branch: "feature")
        XCTAssertEqual(finished(), ["app/wt feature"])
        // A process works in it, or the processes cannot be read.
        XCTAssertEqual(finished(working: [RemovalGuard.physicalPath(tmp.appendingPathComponent("wt/src").path)]), [])
        XCTAssertEqual(finished(working: [RemovalGuard.physicalPath(tmp.path) + "/elsewhere"]), ["app/wt feature"])
        XCTAssertEqual(finished(working: nil), [])
        // No developer tools, or git failing.
        XCTAssertEqual(finished({ _, _, _ in nil }), [])
        XCTAssertEqual(finished({ arguments, directory, timeout in
            arguments.first == "merge-base" ? Shell.Result(status: 128, output: "fatal") : Shell.run("/usr/bin/git", arguments, in: directory, timeout: timeout)
        }), [])
    }

    func testABranchWhoseUpstreamIsGoneSaysSo() throws {
        let repo = try repository("app")
        try worktree(repo, "wt", branch: "feature")
        try git(repo, "remote", "add", "origin", "/nowhere")
        try git(repo, "config", "branch.feature.remote", "origin")
        try git(repo, "config", "branch.feature.merge", "refs/heads/feature")
        XCTAssertEqual(finished(), ["app/wt feature gone"])
    }

    func testTheGroupIsNeverTickedAndTheWorktreeIsJudgedAgainBeforeItGoes() async throws {
        let repo = try repository("app")
        let tree = try worktree(repo, "wt", branch: "feature")
        let found = FinishedWorktrees.find(root: tmp, git: realGit, workingFolders: [])
        let group = ClutterEngine.finishedWorktrees(found: found)
        XCTAssertEqual(group.id, "git-worktrees")
        XCTAssertEqual(group.items.map(\.title), ["app: wt"])
        XCTAssertFalse(group.items[0].selectedByDefault)
        XCTAssertEqual(group.items[0].level, .review)
        let nobody = FileHolders(openFiles: [:], process: { _ in nil })
        func run(working: [String]? = [], git: @escaping FinishedWorktrees.Git, fm: FileManager = .default) async -> ActionReport {
            await Executor.run(group.items, fm: fm, home: tmp, processes: { [] }, holders: { nobody },
                               worktrees: Worktrees(refusal: { FinishedWorktrees.refusal(for: $0, git: git, workingFolders: working) }), space: nil)
        }
        // Someone started working in it, or the processes cannot be read.
        let busy = await run(working: [RemovalGuard.physicalPath(tree.path)], git: realGit)
        XCTAssertEqual(busy.failed.map(\.1), ["Something is running from it"])
        let unread = await run(working: nil, git: realGit)
        XCTAssertEqual(unread.failed.map(\.1), ["Could not check whether something is using it"])
        // A file was added since the scan.
        _ = try write("wt/after.txt", 4)
        let changed = await run(git: realGit)
        XCTAssertEqual(changed.failed.map(\.1), ["Changed since the scan"])
        XCTAssertTrue(Paths.exists(tree))
        try FileManager.default.removeItem(at: tree.appendingPathComponent("after.txt"))
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let done = await run(git: realGit, fm: fm)
        XCTAssertEqual(done.succeeded.count, 1)
        XCTAssertFalse(Paths.exists(tree))
        // The folder put back is a worktree again.
        try FileManager.default.moveItem(at: tmp.appendingPathComponent(".Trash/wt"), to: tree)
        XCTAssertEqual(finished(), ["app/wt feature"])
        XCTAssertTrue(try git(repo, "worktree", "list").contains("wt"))
    }
}
