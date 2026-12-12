import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Old versions of nvm, rustup, pyenv and uv

    /// A version folder with something in it, three days old.
    @discardableResult
    private func version(_ path: String, extra: [String] = []) throws -> URL {
        for file in ["bin/tool"] + extra { _ = try write("\(path)/\(file)", 100) }
        let folder = tmp.appendingPathComponent(path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3 * 86_400)], ofItemAtPath: folder.path)
        return folder
    }

    private func found(_ env: [String: String] = [:], launch: String = "") -> [String] {
        let evidence = OldToolVersions.evidence(home: tmp, launchText: launch)
        return OldToolVersions.candidates(home: tmp, environment: env, evidence: evidence).map { "\($0.tool) \($0.name)" }.sorted()
    }

    private func write(_ path: String, text: String) throws {
        let url = tmp.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testNvmKeepsTheNewestOfEachMajorAndWhatIsNamed() throws {
        for v in ["v18.0.0", "v18.5.0", "v20.0.0", "v20.1.0", "v16.2.0", "v14.1.0", "v12.0.0", "v12.9.0"] { try version(".nvm/versions/node/\(v)") }
        try version(".nvm/versions/node/v16.0.0", extra: ["lib/node_modules/typescript/index.js", "lib/node_modules/npm/index.js"])
        try version(".nvm/versions/node/v14.0.0")
        XCTAssertEqual(found(), ["nvm v12.0.0", "nvm v14.0.0", "nvm v16.0.0", "nvm v18.0.0", "nvm v20.0.0"].filter { $0 != "nvm v16.0.0" })
        // A package someone installed globally lives in the version; nvm's own default alias and a project file name two more.
        try write(".nvm/alias/default", text: "lts/*\n")
        try write(".nvm/alias/lts/*", text: "lts/hydrogen\n")
        try write(".nvm/alias/lts/hydrogen", text: "v14.0.0\n")
        try write("work/app/.nvmrc", text: "20.0.0\n")
        XCTAssertEqual(found(), ["nvm v12.0.0", "nvm v18.0.0"])
        try write("other/.node-version", text: "v12\n")
        XCTAssertEqual(found(), ["nvm v18.0.0"])
        // A name that cannot be resolved keeps every version.
        try write("odd/.nvmrc", text: "lts/unknown\n")
        XCTAssertEqual(found(), [])
    }

    func testNvmKeepsTheCurrentVersionAndThoseNamedByTheShell() throws {
        for v in ["v18.0.0", "v18.5.0", "v20.0.0", "v20.1.0"] { try version(".nvm/versions/node/\(v)") }
        try FileManager.default.createSymbolicLink(atPath: tmp.appendingPathComponent(".nvm/current").path, withDestinationPath: "versions/node/v18.0.0")
        XCTAssertEqual(found(), ["nvm v20.0.0"])
        try write(".zshrc", text: "export PATH=$HOME/.nvm/versions/node/v20.0.0/bin:$PATH\n")
        XCTAssertEqual(found(), [])
    }

    func testRustupOffersOnlyReleasesAndDatedChannelsNobodyNames() throws {
        for t in ["1.84.0", "1.85.0", "nightly-2024-05-01", "stable", "nightly", "esp"].map({ $0 + ($0 == "esp" ? "" : "-aarch64-apple-darwin") }) {
            try version(".rustup/toolchains/\(t)")
        }
        XCTAssertEqual(found(), ["rustup 1.84.0-aarch64-apple-darwin", "rustup 1.85.0-aarch64-apple-darwin", "rustup nightly-2024-05-01-aarch64-apple-darwin"])
        try write(".rustup/settings.toml", text: "version = \"12\"\ndefault_toolchain = \"stable-aarch64-apple-darwin\"\n[overrides]\n\"/p\" = \"1.85.0\"\n")
        try write("work/a/rust-toolchain.toml", text: "[toolchain]\nchannel = \"nightly-2024-05-01\"  # pinned\ncomponents = [\"clippy\"]\n")
        XCTAssertEqual(found(), ["rustup 1.84.0-aarch64-apple-darwin"])
        XCTAssertEqual(found(["RUSTUP_TOOLCHAIN": "1.84.0"]), [])
        XCTAssertEqual(found(launch: "run: cargo +1.84.0 build"), [])
        // 1.84.01 is another version: a word is not a prefix of one.
        XCTAssertEqual(found(launch: "cargo +1.84.01 build"), ["rustup 1.84.0-aarch64-apple-darwin"])
    }

    func testPyenvKeepsTheNewestOfEachMinorAndWhatIsUsed() throws {
        for v in ["3.11.8", "3.11.9", "3.12.1", "3.12.3", "3.10.0", "3.9.1", "3.9.5", "3.8.1", "3.8.2"] { try version(".pyenv/versions/\(v)") }
        XCTAssertEqual(found(), ["pyenv 3.11.8", "pyenv 3.12.1", "pyenv 3.8.1", "pyenv 3.9.1"])
        try write("work/api/.python-version", text: "3.12.1\n")
        try write("work/api/.venv/pyvenv.cfg", text: "home = \(tmp.path)/.pyenv/versions/3.9.1/bin\ninclude-system-site-packages = false\n")
        try write(".pyenv/version", text: "3.8\n")
        XCTAssertEqual(found(), ["pyenv 3.11.8"])
        XCTAssertEqual(found(["PYENV_VERSION": "3.11"]), [])
    }

    func testPyenvKeepsAVersionWithEnvironmentsOrPackagesOfItsOwn() throws {
        for v in ["3.11.8", "3.11.9", "3.12.1", "3.12.3", "3.13.0", "3.13.2"] { try version(".pyenv/versions/\(v)") }
        _ = try write(".pyenv/versions/3.11.8/envs/myenv/bin/python", 10)
        try version(".pyenv/versions/3.12.1", extra: ["lib/python3.12/site-packages/numpy/__init__.py"])
        try version(".pyenv/versions/3.13.0", extra: ["lib/python3.13/site-packages/pip/__init__.py", "lib/python3.13/site-packages/pip-24.0.dist-info/METADATA"])
        XCTAssertEqual(found(), ["pyenv 3.13.0"])
        // A name that is not a version names an environment, which keeps nothing here.
        try write("work/.python-version", text: "myenv\n")
        XCTAssertEqual(found(), ["pyenv 3.13.0"])
    }

    func testUvOffersAPatchOnlyWhenItsMinorLinkLeadsToANewerOne() throws {
        let rest = "-macos-aarch64-none"
        for v in ["3.12.1", "3.12.3", "3.13.0"] { try version(".local/share/uv/python/cpython-\(v)\(rest)") }
        let root = tmp.appendingPathComponent(".local/share/uv/python")
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("cpython-3.12\(rest)").path, withDestinationPath: "cpython-3.12.3\(rest)")
        XCTAssertEqual(found(), ["uv cpython-3.12.1\(rest)"], "3.13.0 has no link, so it is not an old patch")
        try write("work/.python-version", text: "3.12.1\n")
        XCTAssertEqual(found(), [])
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("work/.python-version"))
        // A virtual environment made from it, or a link leading to it, keeps it.
        try write("work/x/.venv/pyvenv.cfg", text: "home = \(root.path)/cpython-3.12.1\(rest)/bin\n")
        XCTAssertEqual(found(), [])
    }

    func testNothingIsOfferedWhenTheWalkIsCutShortOrTheVersionIsYoung() throws {
        for v in ["v18.0.0", "v18.5.0"] { try version(".nvm/versions/node/\(v)") }
        XCTAssertEqual(found(), ["nvm v18.0.0"])
        var evidence = OldToolVersions.evidence(home: tmp, launchText: "")
        evidence.complete = false
        XCTAssertTrue(OldToolVersions.candidates(home: tmp, environment: [:], evidence: evidence).isEmpty)
        // Installed today: still being set up, or just used.
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: tmp.appendingPathComponent(".nvm/versions/node/v18.0.0").path)
        XCTAssertEqual(found(), [])
    }

    func testProjectsAreReadToAModestDepthAndNotInsideDependencies() throws {
        for v in ["v18.0.0", "v18.5.0"] { try version(".nvm/versions/node/\(v)") }
        try write("a/b/c/d/e/f/g/h/.nvmrc", text: "18.0.0\n")
        try write("web/node_modules/dep/.nvmrc", text: "18.0.0\n")
        try write(".cache/x/.nvmrc", text: "18.0.0\n")
        XCTAssertEqual(found(), ["nvm v18.0.0"], "too deep, inside a dependency or inside a hidden folder: not read")
        try write("a/b/c/.nvmrc", text: "18.0.0\n")
        XCTAssertEqual(found(), [])
    }

    func testTheGroupIsNeverTickedAndTheVersionIsJudgedAgainBeforeItGoes() async throws {
        for v in ["v18.0.0", "v18.5.0"] { try version(".nvm/versions/node/v\(v.dropFirst())") }
        let candidates = OldToolVersions.candidates(home: tmp, environment: [:], evidence: OldToolVersions.evidence(home: tmp, launchText: ""))
        let group = CleanupEngine.oldToolVersions(found: candidates)
        XCTAssertEqual(group.id, "old-tool-versions")
        XCTAssertEqual(group.items.map(\.title), ["nvm Node.js v18.0.0"])
        XCTAssertFalse(group.items[0].selectedByDefault)
        XCTAssertEqual(group.items[0].level, .review)
        XCTAssertFalse(CleanupEngine.unattended.contains("old-tool-versions"))

        let items = group.items
        let version = tmp.appendingPathComponent(".nvm/versions/node/v18.0.0")
        let nobody = FileHolders(openFiles: [:], process: { _ in nil })
        func run(_ judge: ToolVersions, fm: FileManager = .default) async -> ActionReport {
            await Executor.run(items, fm: fm, home: tmp, processes: { [] }, holders: { nobody }, versions: judge, space: nil)
        }
        let running = await run(ToolVersions(candidates: { _ in candidates }, processes: { [RemovalGuard.physicalPath(version.path) + "/bin/node"] }))
        XCTAssertEqual(running.failed.map(\.1), ["Something is running from it"])
        let unread = await run(ToolVersions(candidates: { _ in candidates }, processes: { nil }))
        XCTAssertEqual(unread.failed.map(\.1), ["Could not check whether something is using it"])
        let named = await run(ToolVersions(candidates: { _ in [] }, processes: { [] }))
        XCTAssertEqual(named.failed.map(\.1), ["Changed since the scan"])
        XCTAssertTrue(Paths.exists(version))
        let fm = MovingTrash()
        fm.trash = tmp.appendingPathComponent(".Trash")
        let done = await run(ToolVersions(candidates: { _ in candidates }, processes: { ["/somewhere/else"] }), fm: fm)
        XCTAssertEqual(done.succeeded.count, 1)
        XCTAssertFalse(Paths.exists(version))
    }

    func testVersionFilesAreReadWordByWord() {
        XCTAssertEqual(OldToolVersions.tokens(["[toolchain]\nchannel = \"1.84.0\"  # pinned\ncomponents = [\"clippy\"]"]),
                       ["toolchain", "channel", "1.84.0", "components", "clippy"])
        XCTAssertEqual(OldToolVersions.tokens(["3.11.2\n\n  3.12  "]), ["3.11.2", "3.12"])
    }
}
