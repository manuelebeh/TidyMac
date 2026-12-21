import Darwin
import Foundation

/// Old versions kept by nvm, rustup, pyenv and uv. Each keeps every version until it is removed by hand, and a move to
/// the Trash does what their own uninstall does. A version is offered only when nothing that can be read names it, and
/// anything that cannot be read or understood keeps every version: a doubt is never a reason to offer.
///
/// Only the manager's own folder under the home folder counts: an app started from the Finder never sees `NVM_DIR`,
/// `RUSTUP_HOME`, `PYENV_ROOT` or `UV_PYTHON_INSTALL_DIR`.
enum OldToolVersions {
    struct Candidate: Equatable, Sendable {
        let tool: String
        let name: String
        let url: URL
    }

    /// What can name a version, read once.
    struct Evidence: Sendable {
        /// The text of each version file found in the home folder and in the projects below it, by file name.
        var versionFiles: [String: [String]] = [:]
        /// Shell startup files and launch agents, lowercased.
        var startupText = ""
        /// The Python each virtual environment runs from (`home`, `executable` and `base-*` of its `pyvenv.cfg`).
        var venvPaths: [String] = []
        /// False when the walk of the projects was cut short: then no version is offered.
        var complete = true
    }

    static let versionFileNames: Set<String> = [".nvmrc", ".node-version", ".python-version", "rust-toolchain", "rust-toolchain.toml"]
    /// Folders that cannot hold a project of someone's, or that hold thousands of files of other people's.
    private static let skippedFolders: Set<String> = ["Library", "node_modules", "Pods", "target", "build", "dist", "vendor", "__pycache__"]
    private static let venvFolders: Set<String> = [".venv", "venv"]
    private static let startupFiles = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".bashrc", ".bash_profile", ".profile",
                                       ".config/fish/config.fish"]
    /// Where tools and package managers keep virtual environments, one folder each.
    private static let venvParents = [".virtualenvs", ".local/share/uv/tools", ".local/pipx/venvs", ".local/share/virtualenvs",
                                      "Library/Caches/pypoetry/virtualenvs", ".cache/pypoetry/virtualenvs", ".pyenv/versions"]
    static let walkLimit = 400_000
    static let minimumAge: TimeInterval = 86_400

    // MARK: Evidence

    static func evidence(home: URL, launchText: String) -> Evidence {
        var e = Evidence()
        func text(_ url: URL) -> String? {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
            guard size < 1_000_000 else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }
        var startup = launchText.lowercased()
        for file in startupFiles { if let t = text(home.appendingPathComponent(file)) { startup += "\n" + t.lowercased() } }
        for file in Paths.children(home.appendingPathComponent(".config/fish/conf.d")) { if let t = text(file) { startup += "\n" + t.lowercased() } }
        e.startupText = startup

        for (key, file) in [(".pyenv/version", ".pyenv/version"), ("settings.toml", ".rustup/settings.toml")] {
            if let t = text(home.appendingPathComponent(file)) { e.versionFiles[key, default: []].append(t) }
        }
        for parent in venvParents {
            for folder in Paths.children(home.appendingPathComponent(parent)) { e.venvPaths += venvPaths(folder) }
        }
        for folder in Paths.children(home.appendingPathComponent(".pyenv/versions")) {
            for env in Paths.children(folder.appendingPathComponent("envs")) { e.venvPaths += venvPaths(env) }
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let walk = FileManager.default.enumerator(at: home, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
                                                         errorHandler: { _, _ in true }) else { e.complete = false; return e }
        var seen = 0
        for case let url as URL in walk {
            seen += 1
            if seen > walkLimit { e.complete = false; break }
            let v = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            if v?.isSymbolicLink == true { continue }
            if v?.isDirectory == true {
                if venvFolders.contains(name) {
                    e.venvPaths += venvPaths(url)
                    walk.skipDescendants()
                } else if walk.level > 6 || skippedFolders.contains(name) || name.hasPrefix(".") {
                    walk.skipDescendants()
                }
            } else if versionFileNames.contains(name), let t = text(url) {
                e.versionFiles[name, default: []].append(t)
            }
        }
        return e
    }

    /// The Python paths a virtual environment's `pyvenv.cfg` names.
    static func venvPaths(_ folder: URL) -> [String] {
        guard let cfg = try? String(contentsOf: folder.appendingPathComponent("pyvenv.cfg"), encoding: .utf8) else { return [] }
        return cfg.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, ["home", "executable", "base-prefix", "base-exec-prefix", "base-executable"].contains(parts[0]) else { return nil }
            return parts[1]
        }
    }

    /// Words of a version file or settings file: quoted strings and bare words alike, comments left out.
    static func tokens(_ texts: [String]) -> [String] {
        texts.flatMap { text in
            text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
                let code = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                return code.split { !($0.isLetter || $0.isNumber || ".+-_*/".contains($0)) }.map(String.init)
            }
        }
    }

    // MARK: Judging

    /// Every version no tool, file or environment variable is seen to want, per tool. Nothing when the evidence is incomplete.
    static func candidates(home: URL, environment: [String: String], evidence e: Evidence, now: Date = Date()) -> [Candidate] {
        guard e.complete else { return [] }
        let context = Context(home: home, environment: environment, evidence: e, now: now)
        return nvm(context) + rustup(context) + pyenv(context) + uv(context)
    }

    struct Context {
        let home: URL, environment: [String: String], evidence: Evidence, now: Date

        func folders(_ relative: String) -> [URL] {
            let root = home.appendingPathComponent(relative)
            return Paths.children(root).filter { isFolder($0) }
        }

        /// A real folder, not a link to one.
        func isFolder(_ url: URL) -> Bool {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
        }

        func isOldEnough(_ url: URL) -> Bool {
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return false }
            return now.timeIntervalSince(date) >= minimumAge
        }

        /// Every way a file may spell the path of `url`: as the disk has it, from the home folder as written or resolved,
        /// and with `~` or `$HOME`. Lowercased, since the volume ignores case.
        func spellings(_ url: URL) -> [String] {
            let real = RemovalGuard.resolved(url.path), realHome = RemovalGuard.resolved(home.path)
            guard real.hasPrefix(realHome + "/") else { return [real.lowercased()] }
            let relative = String(real.dropFirst(realHome.count))
            return [real, url.path, home.path + relative, realHome + relative, "~" + relative, "$home" + relative, "${home}" + relative].map { $0.lowercased() }
        }

        /// A virtual environment runs from this folder.
        func usedByEnvironment(_ url: URL) -> Bool {
            let own = spellings(url).filter { $0.hasPrefix("/") }.map { $0 + "/" }
            return evidence.venvPaths.contains { path in
                let p = path.lowercased() + "/"
                return own.contains { p.hasPrefix($0) }
            }
        }

        /// A startup file or launch agent names a path inside it.
        func namedByStartup(_ url: URL) -> Bool {
            spellings(url).contains { evidence.startupText.contains($0) }
        }

        func tokens(_ files: [String]) -> [String] { OldToolVersions.tokens(files.flatMap { evidence.versionFiles[$0] ?? [] }) }
    }

    struct Version: Comparable {
        let parts: [Int]
        init?(_ text: String) {
            let p = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard !p.isEmpty, !p.contains(nil) else { return nil }
            parts = p.compactMap { $0 }
        }
        static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
    }

    /// `name` is `token`, or a release of it (`3.12` for `3.12.8`).
    static func matches(_ name: String, _ token: String) -> Bool { name == token || name.hasPrefix(token + ".") }

    // MARK: nvm

    static func nvm(_ c: Context) -> [Candidate] {
        let all = c.folders(".nvm/versions/node").filter { $0.lastPathComponent.range(of: #"^v\d+\.\d+\.\d+$"#, options: .regularExpression) != nil }
        guard !all.isEmpty else { return [] }
        let names = all.map(\.lastPathComponent)
        func version(_ n: String) -> Version { Version(String(n.dropFirst()))! }
        var keep = Set<String>()
        // The newest of each major stays.
        for group in Dictionary(grouping: names, by: { version($0).parts[0] }).values { keep.insert(group.max { version($0) < version($1) }!) }

        let alias = c.home.appendingPathComponent(".nvm/alias")
        /// The installed versions a name stands for; nil when it cannot be told.
        func resolve(_ token: String, depth: Int = 0) -> Set<String>? {
            let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard depth < 5, !t.isEmpty else { return nil }
            if t == "system" { return [] }
            if t == "node" || t == "stable" { return Set(names.max { version($0) < version($1) }.map { [$0] } ?? []) }
            let bare = t.hasPrefix("v") ? String(t.dropFirst()) : t
            if bare.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) != nil {
                return Set(names.filter { matches(String($0.dropFirst()), bare) })
            }
            if t.hasPrefix("lts/"), !t.contains(".."),
               let next = try? String(contentsOf: alias.appendingPathComponent(t), encoding: .utf8) { return resolve(next, depth: depth + 1) }
            return nil
        }
        // What the aliases resolve to, and what the version files of projects ask for.
        var wanted: [String] = []
        if let e = FileManager.default.enumerator(at: alias, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let file as URL in e where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
                wanted.append(text)
            }
        }
        for text in (c.evidence.versionFiles[".nvmrc"] ?? []) + (c.evidence.versionFiles[".node-version"] ?? []) {
            wanted.append(text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
        }
        for token in wanted.map({ $0.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" }) {
            guard let found = resolve(token) else { return [] }
            keep.formUnion(found)
        }
        if let current = try? FileManager.default.destinationOfSymbolicLink(atPath: c.home.appendingPathComponent(".nvm/current").path) {
            keep.insert((current as NSString).lastPathComponent)
        }
        return all.compactMap { url in
            let name = url.lastPathComponent
            // A package someone installed globally lives inside the version.
            let packages = Paths.children(url.appendingPathComponent("lib/node_modules")).map(\.lastPathComponent).filter { !["npm", "corepack"].contains($0) }
            guard !keep.contains(name), packages.isEmpty, c.isOldEnough(url), !c.usedByEnvironment(url), !c.namedByStartup(url) else { return nil }
            return Candidate(tool: "nvm", name: name, url: url)
        }
    }

    // MARK: rustup

    static func rustup(_ c: Context) -> [Candidate] {
        // Only what rustup can install again by its name: a release, or a dated nightly or beta. Never stable, beta,
        // nightly (they move) or a custom or linked toolchain.
        let pattern = #"^(\d+\.\d+\.\d+|(nightly|beta)-\d{4}-\d{2}-\d{2})-[A-Za-z0-9_]+-[A-Za-z0-9_]+-[A-Za-z0-9_-]+$"#
        let toolchains = c.folders(".rustup/toolchains").filter { $0.lastPathComponent.range(of: pattern, options: .regularExpression) != nil }
        guard !toolchains.isEmpty else { return [] }
        var wanted = c.tokens(["settings.toml", "rust-toolchain", "rust-toolchain.toml"])
        if let env = c.environment["RUSTUP_TOOLCHAIN"] { wanted.append(env) }
        return toolchains.compactMap { url in
            let name = url.lastPathComponent
            // "1.84.0", or "nightly-2024-05-01": what comes before the target triple.
            let short = name.components(separatedBy: "-").prefix { $0.first?.isNumber == true || ["nightly", "beta"].contains($0) }.joined(separator: "-")
            let named = wanted.contains { name == $0 || name.hasPrefix($0 + "-") }
            // `cargo +1.84.0` and `rustup run 1.84.0` in a startup file or a launch agent.
            let spoken = wordIn(c.evidence.startupText, short)
            guard !named, !spoken, c.isOldEnough(url), !c.usedByEnvironment(url), !c.namedByStartup(url) else { return nil }
            return Candidate(tool: "rustup", name: name, url: url)
        }
    }

    /// `word` between characters that are not part of a version.
    static func wordIn(_ text: String, _ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        var from = text.startIndex
        while let r = text.range(of: word.lowercased(), range: from..<text.endIndex) {
            let before = r.lowerBound > text.startIndex ? text[text.index(before: r.lowerBound)] : " "
            let after = r.upperBound < text.endIndex ? text[r.upperBound] : " "
            let part: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
            if !part(before) && !part(after) { return true }
            from = r.upperBound
        }
        return false
    }

    // MARK: pyenv

    static func pyenv(_ c: Context) -> [Candidate] {
        let all = c.folders(".pyenv/versions").filter { $0.lastPathComponent.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil }
        guard !all.isEmpty else { return [] }
        let names = all.map(\.lastPathComponent)
        func minor(_ n: String) -> String { n.split(separator: ".").prefix(2).joined(separator: ".") }
        var keep = Set<String>()
        // The newest release of each minor stays.
        for group in Dictionary(grouping: names, by: minor).values { keep.insert(group.max { Version($0)! < Version($1)! }!) }
        // What pyenv, the environment and the projects ask for. A name that is no version names an environment.
        var asked = c.tokens([".pyenv/version", ".python-version"]).flatMap { $0.split(separator: ":").map(String.init) }
        if let env = c.environment["PYENV_VERSION"] { asked += env.split(whereSeparator: { $0 == ":" || $0.isWhitespace }).map(String.init) }
        for token in asked where token.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) != nil {
            keep.formUnion(names.filter { matches($0, token) })
        }
        // A link in the folder leads into a version.
        let linked = Set(Paths.children(c.home.appendingPathComponent(".pyenv/versions")).compactMap { link in
            (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)).map { ($0 as NSString).lastPathComponent }
        })
        keep.formUnion(linked)
        let shipped: Set<String> = ["pip", "setuptools", "wheel", "pkg_resources", "_distutils_hack", "distutils-precedence.pth", "__pycache__", "README.txt"]
        return all.compactMap { url in
            let name = url.lastPathComponent
            guard !keep.contains(name), c.isOldEnough(url), !c.usedByEnvironment(url), !c.namedByStartup(url),
                  Paths.children(url.appendingPathComponent("envs")).isEmpty else { return nil }
            // Something installed into it: any package besides what pyenv's build ships.
            let site = Paths.children(url.appendingPathComponent("lib")).filter { $0.lastPathComponent.hasPrefix("python") }
                .flatMap { Paths.children($0.appendingPathComponent("site-packages"), hidden: true) }.map(\.lastPathComponent)
            let own = site.allSatisfy { f in
                shipped.contains(f) || (f.hasSuffix(".dist-info") && ["pip-", "setuptools-", "wheel-"].contains { f.hasPrefix($0) })
            }
            guard own else { return nil }
            return Candidate(tool: "pyenv", name: name, url: url)
        }
    }

    // MARK: uv

    static func uv(_ c: Context) -> [Candidate] {
        let root = c.home.appendingPathComponent(".local/share/uv/python")
        let entries = Paths.children(root)
        let pattern = try! NSRegularExpression(pattern: #"^cpython-(\d+)\.(\d+)\.(\d+)-(.+)$"#)
        func parts(_ name: String) -> (minor: String, version: Version, rest: String)? {
            guard let m = pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)), m.numberOfRanges == 5 else { return nil }
            func g(_ i: Int) -> String { String(name[Range(m.range(at: i), in: name)!]) }
            return ("\(g(1)).\(g(2))", Version("\(g(1)).\(g(2)).\(g(3))")!, g(4))
        }
        var targets: [String: String] = [:]
        for link in entries {
            if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) { targets[link.lastPathComponent] = (dest as NSString).lastPathComponent }
        }
        let asked = c.tokens([".python-version"])
        return entries.compactMap { url -> Candidate? in
            let name = url.lastPathComponent
            guard targets[name] == nil, c.isFolder(url), let me = parts(name) else { return nil }
            // The link of its minor version leads to a newer release of the same build, and nothing else leads here.
            let minorLink = "cpython-\(me.minor)-\(me.rest)"
            guard let target = targets[minorLink], let newer = parts(target), newer.minor == me.minor, newer.rest == me.rest, newer.version > me.version,
                  !targets.values.contains(name) else { return nil }
            let release = me.version.parts.map(String.init).joined(separator: ".")
            guard !asked.contains(release), c.isOldEnough(url), !c.usedByEnvironment(url), !c.namedByStartup(url),
                  !c.evidence.startupText.contains(name.lowercased()) else { return nil }
            return Candidate(tool: "uv", name: name, url: url)
        }
    }

    // MARK: Group

    static func title(_ candidate: Candidate) -> String {
        switch candidate.tool {
        case "nvm": "nvm Node.js \(candidate.name)"
        case "rustup": "rustup toolchain \(candidate.name)"
        case "pyenv": "pyenv Python \(candidate.name)"
        default: "uv Python \(candidate.name)"
        }
    }

    /// What reading the Mac says now: the launch agents' text, and the environment of this process.
    static func liveLaunchText() -> String {
        LaunchItems.all().compactMap { NSDictionary(contentsOf: $0.plist)?.description }.joined(separator: "\n")
    }

    static func current(home: URL = Paths.home) -> [Candidate] {
        candidates(home: home, environment: ProcessInfo.processInfo.environment, evidence: evidence(home: home, launchText: liveLaunchText()))
    }

    /// Why `url` must not go now, or nil: it has to still be offered, and no process may run from it or work in it.
    static func refusal(for url: URL, candidates: [Candidate], processes: [String]?) -> String? {
        let path = RemovalGuard.physicalPath(url.standardizedFileURL.path)
        guard candidates.contains(where: { RemovalGuard.physicalPath($0.url.standardizedFileURL.path) == path }) else {
            return String(localized: "Changed since the scan")
        }
        guard let processes else { return String(localized: "Could not check whether something is using it") }
        if processes.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { return String(localized: "Something is running from it") }
        return nil
    }
}

extension RunningProcesses {
    /// The program and the current folder of every process that lets itself be read; nil when none does.
    static func programsAndFolders() -> [String]? {
        guard let folders = workingFolders() else { return nil }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var programs: [String] = folders
        for pid in pids.prefix(max(Int(found), 0)) where pid > 0 && pid != getpid() {
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0 { programs.append(RemovalGuard.physicalPath(String(nulTerminated: path))) }
        }
        return programs
    }
}

extension CleanupEngine {
    @Sendable static func oldToolVersions() -> ResultGroup {
        oldToolVersions(found: OldToolVersions.current())
    }

    /// Never ticked: a version comes back by installing it again, which takes a download or a build.
    static func oldToolVersions(found: [OldToolVersions.Candidate]) -> ResultGroup {
        let sizes = FileSize.allocated(all: found.map(\.url))
        let items = found.indices.map { i in
            ResultItem.file(found[i].url, size: sizes[i], subtitle: Paths.abbreviate(found[i].url.deletingLastPathComponent()), selected: false)
                .with(title: OldToolVersions.title(found[i]))
        }
        return group("old-tool-versions", String(localized: "Old Tool Versions"),
                     String(localized: "Versions that nvm, rustup, pyenv and uv keep after a newer one. Only those no project, shell setup or environment is seen to use. Installing one again takes a download or a build."),
                     "clock.arrow.circlepath", items)
    }
}
