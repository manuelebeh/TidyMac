import XCTest
@testable import TidyCore

/// Virtual machine disks are never preselected.
extension TidyCoreTests {
    private func vmLeftovers(_ name: String, id: String, files: [String]) throws -> [Leftover] {
        let app = InstalledApp(url: try bundle("home/Applications/\(name).app", id: id), name: name, bundleID: id, size: 0)
        for f in files { _ = try write("home/Library/" + f, 10) }
        return Uninstaller.leftovers(for: app, installed: [app], home: tmp.appendingPathComponent("home"),
                                     system: tmp.appendingPathComponent("sys"), appGroups: { _ in [] })
    }

    func testDockerContainerIsNotPreselected() throws {
        let found = try vmLeftovers("Docker", id: "com.docker.docker",
                                    files: ["Containers/com.docker.docker/Data/log", "Preferences/com.docker.docker.plist"])
        XCTAssertEqual(found.first { $0.kind == .container }?.selected, false)
        XCTAssertEqual(found.first { $0.kind == .preferences }?.selected, true)
    }

    func testOnlyFoldersThatCanHoldADiskAreConcerned() throws {
        let found = try vmLeftovers("Docker", id: "com.docker.docker",
                                    files: ["Application Scripts/com.docker.docker/s", "HTTPStorages/com.docker.docker.binarycookies"])
        XCTAssertEqual(found.map(\.selected), [true, true])
    }

    func testFolderHoldingAVirtualMachineIsNotPreselected() throws {
        for (i, disk) in ["Data/Documents/Linux.utm/config", "Data/vms/0/data/Docker.raw", "disk.qcow2"].enumerated() {
            let id = "com.acme.runner\(i)"
            let found = try vmLeftovers("Runner\(i)", id: id, files: ["Containers/\(id)/\(disk)"])
            XCTAssertEqual(found.map(\.selected), [false], disk)
            XCTAssertNotNil(found.first?.note, disk)
        }
    }

    func testFolderWithoutADiskStaysPreselected() throws {
        let found = try vmLeftovers("Editor", id: "com.acme.editor", files: ["Containers/com.acme.editor/Data/Documents/notes.txt"])
        XCTAssertEqual(found.map(\.selected), [true])
    }
}
