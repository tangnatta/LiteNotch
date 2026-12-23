import AppKit
import XCTest

@testable import LiteNotchUI

final class ReduceMotionTests: XCTestCase {
    func testItFollowsTheSystemNotification() {
        let center = NotificationCenter()
        var reduced = false
        let motion = ReduceMotion(center: center) { reduced }
        XCTAssertFalse(motion.on)
        reduced = true
        center.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertTrue(motion.on)
    }
}
