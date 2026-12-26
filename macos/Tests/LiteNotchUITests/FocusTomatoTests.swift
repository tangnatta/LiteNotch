import XCTest

@testable import LiteNotchUI

final class FocusTomatoTests: XCTestCase {
    func testLevelFollowsTheSession() {
        // 25 min session ending at 1_500_000: start at 0.
        XCTAssertEqual(TomatoMath.level(endsAtMs: 1_500_000, totalSecs: 1500, remainingSecs: 0, nowMs: 0), 0)
        XCTAssertEqual(TomatoMath.level(endsAtMs: 1_500_000, totalSecs: 1500, remainingSecs: 0, nowMs: 750_000), 0.5)
        XCTAssertEqual(TomatoMath.level(endsAtMs: 1_500_000, totalSecs: 1500, remainingSecs: 0, nowMs: 2_000_000), 1)
        // Paused: from what is left.
        XCTAssertEqual(TomatoMath.level(endsAtMs: nil, totalSecs: 1500, remainingSecs: 375, nowMs: 0), 0.75)
        XCTAssertEqual(TomatoMath.level(endsAtMs: nil, totalSecs: 0, remainingSecs: 10, nowMs: 0), 0)
    }

    func testRedrawsOncePerWholePercent() {
        // 1 % of 1500 s is 15 s.
        XCTAssertEqual(TomatoMath.nextPercentMs(endsAtMs: 1_500_000, totalSecs: 1500, nowMs: 0), 15_000)
        XCTAssertEqual(TomatoMath.nextPercentMs(endsAtMs: 1_500_000, totalSecs: 1500, nowMs: 15_000), 30_000)
        XCTAssertNil(TomatoMath.nextPercentMs(endsAtMs: 1_500_000, totalSecs: 1500, nowMs: 1_500_000))
    }

    func testPausedValueParses() {
        XCTAssertEqual(TomatoMath.seconds("12:34"), 754)
        XCTAssertEqual(TomatoMath.seconds(""), 0)
    }
}
