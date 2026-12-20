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
        try Data(repeating: 1, count: 2_000_000).write(to: url)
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
        guard await Shell.run("/usr/bin/hdiutil", ["create", "-size", "8m", "-fs", "HFS+", "-volname", "T", image]).status == 0,
              await Shell.run("/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-mountpoint", mount.path]).status == 0 else {
            throw XCTSkip("No disk image can be mounted here")
        }
        defer { _ = Shell.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) as Shell.Result }
        try write(mount.appendingPathComponent("elsewhere"))
        XCTAssertEqual(FileSize.allocated(outer), before)
        let names = await SpaceLens.children(of: outer).map(\.name)
        XCTAssertEqual(names, ["file"])
    }

    // MARK: APFS clones

    private func clone(_ from: URL, to: URL) throws {
        guard clonefile(from.path, to.path, 0) == 0 else { throw XCTSkip("This volume cannot make clones") }
    }

    func testSmallClonesAreNotLookedFor() throws {
        let one = try folder("one")
        try Data(repeating: 1, count: 100_000).write(to: one.appendingPathComponent("small"))
        let alone = FileSize.allocated(one)
        try clone(one.appendingPathComponent("small"), to: one.appendingPathComponent("copy"))
        XCTAssertEqual(FileSize.allocated(one), alone * 2)
    }

    func testClonesInOneFolderCountOnce() throws {
        let one = try folder("one")
        try write(one.appendingPathComponent("original"))
        let alone = FileSize.allocated(one)
        try clone(one.appendingPathComponent("original"), to: one.appendingPathComponent("copy"))
        try clone(one.appendingPathComponent("original"), to: one.appendingPathComponent("copy 2"))
        XCTAssertEqual(FileSize.allocated(one), alone)
    }

    func testACloneInTwoFoldersCountsForTheFirstByName() async throws {
        let a = try folder("a"), b = try folder("b")
        try write(a.appendingPathComponent("original"))
        try write(b.appendingPathComponent("own"))
        try clone(a.appendingPathComponent("original"), to: b.appendingPathComponent("copy"))
        let children = await SpaceLens.children(of: tmp)
        let sizes = Dictionary(uniqueKeysWithValues: children.map { ($0.name, $0.size) })
        XCTAssertEqual(sizes["a"], sizes["b"])
        XCTAssertEqual(children.reduce(0) { $0 + $1.size }, FileSize.allocated(tmp))
    }

    func testACopyThatSharesAllItsDataStaysListed() async throws {
        let one = try folder("one")
        try write(one.appendingPathComponent("original"))
        try clone(one.appendingPathComponent("original"), to: one.appendingPathComponent("zcopy"))
        let children = await SpaceLens.children(of: one)
        XCTAssertEqual(children.map(\.name), ["original", "zcopy"])
        XCTAssertEqual(children.last?.size, 0)
        XCTAssertEqual(children.last?.sharedBytes, children.first?.size)
    }

    func testAChangedCloneCountsForWhatItNowHoldsOfItsOwn() throws {
        let one = try folder("one")
        try write(one.appendingPathComponent("original"))
        let alone = FileSize.allocated(one)
        try clone(one.appendingPathComponent("original"), to: one.appendingPathComponent("copy"))
        let handle = try FileHandle(forWritingTo: one.appendingPathComponent("copy"))
        try handle.write(contentsOf: Data(repeating: 2, count: 1_000_000))
        try handle.close()
        // Whatever APFS does with the blocks, the copy holds at least the megabyte it was given.
        XCTAssertGreaterThanOrEqual(FileSize.allocated(one), alone + 1_000_000)
        XCTAssertLessThanOrEqual(FileSize.allocated(one), alone * 2 + 1_000_000)
    }

    func testACloneKeepsWhatItHoldsOfItsOwn() throws {
        let one = try folder("one")
        let original = one.appendingPathComponent("original"), copy = one.appendingPathComponent("copy")
        try write(original)
        let alone = FileSize.allocated(one)
        try clone(original, to: copy)
        try Data(repeating: 3, count: 500_000).write(to: URL(fileURLWithPath: copy.path + "/..namedfork/rsrc"))
        let size = FileSize.allocated(one)
        XCTAssertGreaterThan(size, alone)
        XCTAssertLessThan(size, alone + 1_000_000)
    }

    func testANameAndACloneOfTheSameFileCountOnce() throws {
        let one = try folder("one")
        try write(one.appendingPathComponent("original"))
        let alone = FileSize.allocated(one)
        try fm.linkItem(at: one.appendingPathComponent("original"), to: one.appendingPathComponent("name"))
        try clone(one.appendingPathComponent("original"), to: one.appendingPathComponent("copy"))
        XCTAssertEqual(FileSize.allocated(one), alone)
    }

    // MARK: Folders that cannot be read

    func testAFolderThatCannotBeReadIsListedWithoutASize() async throws {
        let locked = try folder("locked")
        try write(locked.appendingPathComponent("inside"))
        try write(try folder("open").appendingPathComponent("file"))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let children = await SpaceLens.children(of: tmp)
        XCTAssertEqual(children.map(\.name), ["open", "locked"])
        XCTAssertEqual(children.last?.state, .unreadable)
        XCTAssertEqual(children.last?.size, 0)
        XCTAssertEqual(children.first?.state, .measured)
    }

    func testAFolderWithAnUnreadablePartIsMarkedPartial() async throws {
        let outer = try folder("outer"), inner = try folder("outer/inner")
        try write(outer.appendingPathComponent("file"))
        try write(inner.appendingPathComponent("hidden"))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: inner.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inner.path) }
        let children = await SpaceLens.children(of: tmp)
        XCTAssertEqual(children.map(\.name), ["outer"])
        XCTAssertEqual(children.first?.state, .partial)
        XCTAssertGreaterThan(children.first?.size ?? 0, 0)
    }

    func testAReadThatStandsStillIsListedAsWaitingAndSizedWhenItEnds() async throws {
        _ = try folder("waits"); let quick = try folder("quick")
        try write(quick.appendingPathComponent("file"))
        let gate = DispatchSemaphore(value: 0)
        let started = Date()
        var snapshots: [[SpaceNode]] = []
        for await list in SpaceLens.listing(of: tmp, waitingGrace: 30, stall: 0.3, measure: { url, progress in
            if url.lastPathComponent == "waits" {
                progress.tick()
                gate.wait()
                return (4_096, [:], .nothing)
            }
            return FileSize.measure(url, progress: progress)
        }) {
            snapshots.append(list)
            if list.contains(where: { $0.state == .waitingForPermission }) { gate.signal() }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        let states = snapshots.compactMap { $0.first { $0.name == "waits" }?.state }
        XCTAssertTrue(states.contains(.waitingForPermission))
        XCTAssertEqual(snapshots.last?.first { $0.name == "waits" }?.state, .measured)
        XCTAssertEqual(snapshots.last?.first { $0.name == "waits" }?.size, 4_096)
        XCTAssertNotNil(snapshots.last?.first { $0.name == "quick" })
    }

    func testAListingDoesNotWaitForAReadThatStandsStill() async throws {
        _ = try folder("waits")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        var last: [SpaceNode] = []
        let started = Date()
        for await list in SpaceLens.listing(of: tmp, waitingGrace: 0, stall: 0.3, measure: { _, progress in
            progress.tick(); gate.wait(); return (1, [:], .nothing)
        }) { last = list }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(last.map(\.state), [.waitingForPermission])
    }
}
