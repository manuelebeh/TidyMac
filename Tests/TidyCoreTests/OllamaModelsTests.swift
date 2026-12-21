import XCTest
@testable import TidyCore

extension TidyCoreTests {
    // MARK: Ollama models

    private var store: String { "home/.ollama/models" }

    private func blob(_ digest: String, _ bytes: Int) throws {
        _ = try write("\(store)/blobs/sha256-\(digest)", bytes)
    }

    private func manifest(_ layers: [String]) -> Data {
        let list = layers.map { #"{"digest":"sha256:\#($0)"}"# }.joined(separator: ",")
        return Data(#"{"layers":[\#(list)]}"#.utf8)
    }

    @discardableResult
    private func model(_ path: String, _ layers: [String]) throws -> URL {
        let url = tmp.appendingPathComponent("\(store)/\(path)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manifest(layers).write(to: url)
        return url
    }

    private func models() -> [ResultItem] {
        CleanupEngine.localModels(home: tmp.appendingPathComponent("home")).items
    }

    func testOllamaNamesKeepWhatOllamaNeeds() throws {
        try blob("a", 10)
        try model("manifests/registry.ollama.ai/library/llama3/8b", ["a"])
        try model("manifests/registry.ollama.ai/someone/tiny/latest", ["a"])
        try model("manifests/hf.co/user/repo/Q4_K_M", ["a"])
        try model("manifests-v2/ollama.com/library/qwen3/27b", ["a"])
        try model("manifests-v2/localhost%3A5000/team/own/v1", ["a"])
        try model("manifests/registry.ollama.ai/library/gemma4/._12b", ["a"])
        let items = models()
        XCTAssertEqual(Set(items.map(\.title)),
                       ["llama3:8b", "someone/tiny:latest", "hf.co/user/repo:Q4_K_M", "qwen3:27b", "localhost:5000/team/own:v1"])
        XCTAssertEqual(items.first { $0.title == "hf.co/user/repo:Q4_K_M" }?.action,
                       .run(.tool("ollama", "rm", "hf.co/user/repo:Q4_K_M"), admin: false))
    }

    func testSharedBlobsAreNotCountedAsFreed() throws {
        try blob("ba5e", 100_000)
        try blob("c", 20_000)
        try blob("d", 30_000)
        // The same layer listed twice is one file.
        try model("manifests/registry.ollama.ai/library/one/latest", ["ba5e", "c", "c"])
        try model("manifests/registry.ollama.ai/library/two/latest", ["ba5e", "d"])
        let items = models()
        func allocated(_ d: String) -> Int64 { FileSize.allocated(tmp.appendingPathComponent("\(store)/blobs/sha256-\(d)")) }
        XCTAssertEqual(items.first { $0.title == "one:latest" }?.size, allocated("c"))
        XCTAssertEqual(items.first { $0.title == "two:latest" }?.size, allocated("d"))
        XCTAssertTrue(items.allSatisfy { $0.subtitle?.contains(FileSize.format(allocated("ba5e"))) == true })
    }

    /// A second tag of the same model frees nothing, and must still be removable.
    func testAModelWithNothingOfItsOwnIsStillListed() throws {
        try blob("a", 10_000)
        try model("manifests/registry.ollama.ai/library/one/latest", ["a"])
        try model("manifests/registry.ollama.ai/library/one/copy", ["a"])
        let items = models()
        XCTAssertEqual(Set(items.map(\.title)), ["one:latest", "one:copy"])
        XCTAssertTrue(items.allSatisfy { $0.size == nil && $0.removal == .none })
    }

    func testAModelInBothFoldersIsListedOnce() throws {
        try blob("a", 10_000)
        try blob("ff", 100)
        try manifest(["a"]).write(to: tmp.appendingPathComponent("\(store)/blobs/sha256-ff"))
        let link = tmp.appendingPathComponent("\(store)/manifests-v2/ollama.com/library/llama3/latest")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../../../../blobs/sha256-ff")
        try model("manifests/registry.ollama.ai/library/llama3/latest", ["a"])
        let items = models()
        XCTAssertEqual(items.map(\.title), ["llama3:latest"])
        XCTAssertEqual(items.first?.url?.resolvingSymlinksInPath(), link.resolvingSymlinksInPath())
        XCTAssertTrue(items.first?.url?.path.contains("manifests-v2") == true)
        XCTAssertGreaterThan(items.first?.size ?? 0, 0)
    }

    func testAManifestLinkThatLeavesTheBlobsIsIgnored() throws {
        let outside = tmp.appendingPathComponent("home/sha256-aa")
        try blob("a", 10)
        try manifest(["a"]).write(to: outside)
        let link = tmp.appendingPathComponent("\(store)/manifests-v2/ollama.com/library/odd/latest")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertTrue(models().isEmpty)
    }

    func testAServerThatIsNotRunningCannotRemoveAModel() throws {
        try blob("a", 10)
        try model("manifests/registry.ollama.ai/library/llama3/8b", ["a"])
        let items = CleanupEngine.localModels(home: tmp.appendingPathComponent("home"), serverRunning: false).items
        XCTAssertEqual(items.map(\.title), ["llama3:8b"])
        XCTAssertTrue(items.allSatisfy { $0.isInformation && $0.action == .open($0.url!) })
    }

    func testACustomModelsFolderIsRead() throws {
        let home = tmp.appendingPathComponent("home")
        let elsewhere = try XCTUnwrap(try? write("disk/models/blobs/x", 1)).deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(OllamaModels.root(home: home, environment: ["OLLAMA_MODELS": elsewhere.path], session: { nil }), elsewhere)
        XCTAssertEqual(OllamaModels.root(home: home, environment: [:], session: { elsewhere.path }), elsewhere)
        // A relative or missing folder is not taken.
        for bad in ["models", tmp.appendingPathComponent("none").path, ""] {
            XCTAssertEqual(OllamaModels.root(home: home, environment: ["OLLAMA_MODELS": bad], session: { nil }),
                           home.appendingPathComponent(".ollama/models"))
        }
    }

    func testACustomFolderIsKnownOnlyWhenItMovesTheStore() throws {
        let home = tmp.appendingPathComponent("home")
        let elsewhere = try XCTUnwrap(try? write("disk/models/blobs/x", 1)).deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(OllamaModels.customRoot(home: home, environment: ["OLLAMA_MODELS": elsewhere.path], session: { nil }), elsewhere)
        XCTAssertNil(OllamaModels.customRoot(home: home, environment: [:], session: { nil }))
        XCTAssertNil(OllamaModels.customRoot(home: home, environment: ["OLLAMA_MODELS": "/nowhere"], session: { nil }))
    }

    func testASharedLayerIsFreedOnlyWhenEveryModelUsingItGoes() throws {
        try blob("ba5e", 100_000)
        try blob("c", 20_000)
        try blob("d", 30_000)
        try model("manifests/registry.ollama.ai/library/one/latest", ["ba5e", "c"])
        try model("manifests/registry.ollama.ai/library/two/latest", ["ba5e", "d"])
        try model("manifests/registry.ollama.ai/library/three/latest", ["ba5e"])
        let items = models()
        func allocated(_ d: String) -> Int64 { FileSize.allocated(tmp.appendingPathComponent("\(store)/blobs/sha256-\(d)")) }
        func pick(_ names: String...) -> [ResultItem] { items.filter { names.contains($0.title) } }
        XCTAssertEqual(ResultItem.jointSize(pick("one:latest")), allocated("c"))
        // The third still holds it.
        XCTAssertEqual(ResultItem.jointSize(pick("one:latest", "two:latest")), allocated("c") + allocated("d"))
        XCTAssertEqual(ResultItem.jointSize(pick("one:latest", "two:latest", "three:latest")),
                       allocated("c") + allocated("d") + allocated("ba5e"))
    }

    func testTheReportCountsASharedLayerOnlyOnceEveryModelUsingItWasRemoved() throws {
        try blob("ba5e", 100_000)
        try blob("c", 20_000)
        try model("manifests/registry.ollama.ai/library/one/latest", ["ba5e", "c"])
        // Nothing of its own: it has no removal of its own.
        try model("manifests/registry.ollama.ai/library/two/latest", ["ba5e"])
        let items = models()
        func allocated(_ d: String) -> Int64 { FileSize.allocated(tmp.appendingPathComponent("\(store)/blobs/sha256-\(d)")) }
        var report = ActionReport()
        report.succeeded = items.filter { $0.title == "one:latest" }
        XCTAssertEqual(report.deleted, allocated("c"))
        report.succeeded = items
        XCTAssertEqual(report.deleted, allocated("c") + allocated("ba5e"))
    }
}
