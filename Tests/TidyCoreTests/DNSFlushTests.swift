import XCTest
@testable import TidyCore

extension TidyCoreTests {
    func testDNSFlushOnlySignalsTheResponderOfItsOwnAccount() throws {
        let task = try XCTUnwrap(PerformanceEngine.tasks.first { $0.id == "flushDNSCache" })
        XCTAssertEqual(task.command.arguments, ["-c", "/usr/bin/dscacheutil -flushcache && /usr/bin/sudo -n -u _mdnsresponder "
            + "/usr/bin/killall -u _mdnsresponder -HUP mDNSResponder"])
        XCTAssertTrue(task.admin)
    }
}
