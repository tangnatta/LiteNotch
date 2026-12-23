import XCTest

@testable import LiteNotchUI

final class SeekTests: XCTestCase {
    func testAClickOnTheBarBecomesSecondsInsideTheTrack() {
        XCTAssertEqual(Format.seekSecs(x: 50, width: 200, durationMs: 180_000), 45)
        XCTAssertEqual(Format.seekSecs(x: -5, width: 200, durationMs: 180_000), 0)
        XCTAssertEqual(Format.seekSecs(x: 900, width: 200, durationMs: 180_001), 180.001)
        XCTAssertEqual(Format.seekSecs(x: 1, width: 0, durationMs: 180_000), 0)
    }
}
