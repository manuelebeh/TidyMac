import Foundation

/// Git worktrees whose work is done: a folder made by `git worktree add` (by hand, by an editor or by a coding tool)
/// that has nothing left in it. It is offered only when every one of these holds, and a doubt about any of them keeps it:
/// - its `.git` file and the repository's record of it point at each other, and the repository is still there;
/// - it is not locked, and `git status` says nothing is changed or untracked;
/// - what it has checked out is already part of the repository's main branch;
/// - no process works inside it.
///
/// It goes to the Trash. The repository keeps its record and its branch, which git tidies itself, and a folder put back
/// is a worktree again.
enum FinishedWorktrees {
    struct Candidate: Equatable, Sendable {
        let url: URL
        let repository: String
        /// nil when HEAD is detached.
        let branch: String?
        /// The branch had an upstream that no longer exists.
        let upstreamGone: Bool
    }

    typealias Git = @Sendable (_ arguments: [String], _ directory: URL?, _ timeout: TimeInterval?) -> Shell.Result?

    static let walkLimit = 400_000
    static let maxDepth = 6
    private static let skippedFolders: Set<String> = ["Library", "node_modules", "Pods", "target", "build", "dist", "vendor", "__pycache__", "DerivedData"]
    /// The hidden folders where tools keep worktrees.
    private static let hiddenWorktreeParents: Set<String> = [".claude", ".worktrees", ".codex", ".cursor"]
    private static let gitTimeout: TimeInterval = 20

    // MARK: Finding them

    /// The worktrees under `root`. Empty when the walk was cut short or the processes cannot be read.
    static func find(root: URL, git: Git, workingFolders: [String]?) -> [Candidate] {
        guard let workingFolders else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
                                                         errorHandler: { _, _ in true }) else { return [] }
        var found: [Candidate] = []
        var seen = 0
        for case let url as URL in walk {
            seen += 1
            if seen > walkLimit || Cancellation.isRequested { return [] }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true {
                if walk.level > maxDepth || skippedFolders.contains(name) || name == ".git"
                    || (name.hasPrefix(".") && !hiddenWorktreeParents.contains(name)) {
                    walk.skipDescendants()
                }
            } else if name == ".git", let candidate = evaluate(url.deletingLastPathComponent(), git: git, workingFolders: workingFolders) {
                found.append(candidate)
            }
        }
        return found
    }

    /// The worktree at `folder`, or nil when it is not one or something in it is not finished.
    static func evaluate(_ folder: URL, git: Git, workingFolders: [String]) -> Candidate? {
        let dotGit = folder.appendingPathComponent(".git")
        guard let text = try? String(contentsOf: dotGit, encoding: .utf8), text.hasPrefix("gitdir:") else { return nil }
        let recorded = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recorded.isEmpty else { return nil }
        let adminDir = URL(fileURLWithPath: recorded, relativeTo: folder).standardizedFileURL
        // <repository>/.git/worktrees/<name>
        let worktrees = adminDir.deletingLastPathComponent()
        let repositoryGit = worktrees.deletingLastPathComponent()
        guard worktrees.lastPathComponent == "worktrees", repositoryGit.lastPathComponent == ".git" else { return nil }
        let repository = repositoryGit.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: repositoryGit.path, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        // The repository's record has to lead back here, and a locked worktree is kept by its owner.
        guard let back = try? String(contentsOf: adminDir.appendingPathComponent("gitdir"), encoding: .utf8),
              RemovalGuard.physicalPath(back.trimmingCharacters(in: .whitespacesAndNewlines)) == RemovalGuard.physicalPath(dotGit.path),
              !FileManager.default.fileExists(atPath: adminDir.appendingPathComponent("locked").path) else { return nil }
        let inside = RemovalGuard.physicalPath(folder.path)
        guard !workingFolders.contains(where: { path in
            let p = RemovalGuard.physicalPath(path)
            return p == inside || p.hasPrefix(inside + "/")
        }) else { return nil }

        func run(_ arguments: [String]) -> Shell.Result? { git(arguments, folder, gitTimeout) }
        guard let status = run(["status", "--porcelain"]), status.status == 0,
              status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let target = mainBranch(run), let merged = run(["merge-base", "--is-ancestor", "HEAD", target]), merged.status == 0 else { return nil }
        let head = run(["symbolic-ref", "-q", "--short", "HEAD"])
        let branch = head.flatMap { $0.status == 0 ? $0.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil }.flatMap { $0.isEmpty ? nil : $0 }
        let gone = branch.flatMap { run(["for-each-ref", "--format=%(upstream:track)", "refs/heads/\($0)"]) }
            .map { $0.output.contains("[gone]") } ?? false
        return Candidate(url: folder, repository: repository.lastPathComponent, branch: branch, upstreamGone: gone)
    }

    /// The ref work is merged into: the remote's default branch, else a local `main` or `master`.
    private static func mainBranch(_ run: ([String]) -> Shell.Result?) -> String? {
        var refs: [String] = []
        if let head = run(["symbolic-ref", "-q", "refs/remotes/origin/HEAD"]), head.status == 0 {
            refs.append(head.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        refs += ["refs/heads/main", "refs/heads/master"]
        return refs.first { ref in !ref.isEmpty && run(["rev-parse", "--verify", "-q", ref + "^{commit}"])?.status == 0 }
    }

    // MARK: Before it goes

    /// Why `url` must not go now, or nil: it has to be judged finished again, right now.
    static func refusal(for url: URL, git: Git, workingFolders: [String]?) -> String? {
        guard let workingFolders else { return String(localized: "Could not check whether something is using it") }
        let inside = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        if workingFolders.contains(where: { let p = RemovalGuard.physicalPath($0); return p == inside || p.hasPrefix(inside + "/") }) {
            return String(localized: "Something is running from it")
        }
        return evaluate(url.standardizedFileURL, git: git, workingFolders: workingFolders) == nil ? String(localized: "Changed since the scan") : nil
    }
}

/// How a worktree is judged again right before it goes.
struct Worktrees: Sendable {
    var refusal: @Sendable (URL) -> String?

    static let live = Worktrees(refusal: { url in
        // Without developer tools `git` would open the installer: `DeveloperTools` answers nil then, and nothing goes.
        FinishedWorktrees.refusal(for: url, git: DeveloperTools.git(), workingFolders: RunningProcesses.workingFolders())
    })
}

extension ClutterEngine {
    static func finishedWorktrees(root: URL) -> ResultGroup {
        finishedWorktrees(found: FinishedWorktrees.find(root: root, git: DeveloperTools.git(), workingFolders: RunningProcesses.workingFolders()))
    }

    /// Never ticked: what is in a worktree's ignored files (an `.env`, a build) is not part of what git judged.
    static func finishedWorktrees(found: [FinishedWorktrees.Candidate]) -> ResultGroup {
        let sizes = FileSize.allocated(all: found.map(\.url))
        let items = found.indices.map { i -> ResultItem in
            let w = found[i]
            let branch = w.branch ?? String(localized: "detached HEAD")
            let subtitle = w.upstreamGone ? String(localized: "\(branch) · deleted on the server") : branch
            return ResultItem.file(w.url, size: sizes[i], subtitle: subtitle, selected: false)
                .with(title: "\(w.repository): \(w.url.lastPathComponent)")
        }
        return ResultGroup(id: "git-worktrees", title: String(localized: "Finished Git Worktrees"),
                           description: String(localized: "Folders made by git worktree add whose work is already in the main branch, with nothing changed or untracked in them. The repository keeps its branch, and putting the folder back makes it a worktree again. Files git ignores, such as an .env, go with the folder."),
                           symbol: "arrow.triangle.branch", items: items.sorted { ($0.size ?? 0) > ($1.size ?? 0) }, verb: String(localized: "to review"))
    }
}
