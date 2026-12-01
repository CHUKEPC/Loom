import Foundation
@testable import LoomAssetServer
import XCTest

final class AssetWatchdogTests: XCTestCase {
    func testFinishedRequestsLeaveNothingScheduled() {
        let fired = expectation(description: "The watchdog stays quiet")
        fired.isInverted = true
        let watchdog = LoomAssetWatchdog(queue: DispatchQueue(label: "test.watchdog")) { fired.fulfill() }
        for _ in 0..<1_000 {
            let id = watchdog.begin(until: .now() + 0.05)
            watchdog.end(id)
        }
        XCTAssertEqual(watchdog.pending, 0)
        wait(for: [fired], timeout: 0.3)
    }

    func testOverdueRequestTerminatesAfterEarlierOneFinished() {
        let fired = expectation(description: "The watchdog terminates the overdue request")
        let watchdog = LoomAssetWatchdog(queue: DispatchQueue(label: "test.watchdog")) { fired.fulfill() }
        let early = watchdog.begin(until: .now() + 0.05)
        _ = watchdog.begin(until: .now() + 0.15)
        watchdog.end(early)
        wait(for: [fired], timeout: 2)
        XCTAssertEqual(watchdog.pending, 1)
    }
}
