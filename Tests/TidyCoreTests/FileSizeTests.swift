import XCTest
@testable import TidyCore

final class FileSizeTests: XCTestCase {
    private let fm = FileManager.default
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: tmp) }

    private func folder(_ name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ url: URL) throws {
        try Data(repeating: 1, count: 1_000_000).write(to: url)
    }

    func testAFileWithTwoNamesCountsOnce() throws {
        let one = try folder("one")
        try write(one.appendingPathComponent("file"))
        let alone = FileSize.allocated(one)
        try fm.linkItem(at: one.appendingPathComponent("file"), to: one.appendingPathComponent("again"))
        XCTAssertEqual(FileSize.allocated(one), alone)
    }

    func testAFileSharedByTwoFoldersCountsForTheFirstByName() async throws {
        let a = try folder("a"), b = try folder("b")
        try write(a.appendingPathComponent("shared"))
        try write(b.appendingPathComponent("own"))
        try fm.linkItem(at: a.appendingPathComponent("shared"), to: b.appendingPathComponent("shared"))
        let children = await SpaceLens.children(of: tmp)
        let sizes = Dictionary(uniqueKeysWithValues: children.map { ($0.name, $0.size) })
        // One file each, although `b` holds two.
        XCTAssertEqual(sizes["a"], sizes["b"])
        XCTAssertEqual(children.reduce(0) { $0 + $1.size }, FileSize.allocated(tmp))
    }

    func testAMountedVolumeIsLeftOut() async throws {
        let outer = try folder("outer"), mount = try folder("outer/mounted")
        try write(outer.appendingPathComponent("file"))
        let before = FileSize.allocated(outer)
        let image = tmp.appendingPathComponent("image.dmg").path
        guard Shell.run("/usr/bin/hdiutil", ["create", "-size", "8m", "-fs", "HFS+", "-volname", "T", image]).status == 0,
              Shell.run("/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-mountpoint", mount.path]).status == 0 else {
            throw XCTSkip("No disk image can be mounted here")
        }
        defer { Shell.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        try write(mount.appendingPathComponent("elsewhere"))
        XCTAssertEqual(FileSize.allocated(outer), before)
        let names = await SpaceLens.children(of: outer).map(\.name)
        XCTAssertEqual(names, ["file"])
    }
}
