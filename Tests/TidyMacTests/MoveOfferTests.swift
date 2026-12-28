import AppKit
import XCTest
@testable import TidyMac

final class MoveOfferTests: XCTestCase {
    /// The older copy is already in the Trash by then, and the new one is not whole.
    @MainActor
    func testQuittingWaitsForTheMoveToApplications() {
        let delegate = AppDelegate()
        defer { MoveOffer.inProgress = false }
        MoveOffer.inProgress = true
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
        MoveOffer.inProgress = false
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
    }
}
