import XCTest

@testable import LiteNotchUI

final class DayHoursTests: XCTestCase {
    /// 496 pt wide: a 480 pt track, 20 pt an hour.
    private let h = DayHours(start: 600, end: 1080, width: 496)

    func testDragSnapsToHalfHours() {
        XCTAssertEqual(h.x(0), 8)
        XCTAssertEqual(h.x(1440), 488)
        XCTAssertEqual(h.minute(from: 600, draggedBy: 0), 600)
        XCTAssertEqual(h.minute(from: 600, draggedBy: 4), 600)
        XCTAssertEqual(h.minute(from: 600, draggedBy: 6), 630)
        XCTAssertEqual(h.minute(from: 600, draggedBy: -40), 480)
    }

    func testHandlesStayAnHourApartAndInsideTheDay() {
        XCTAssertEqual(h.clampedStart(-90), 0)
        XCTAssertEqual(h.clampedStart(1200), 1020)
        XCTAssertEqual(h.clampedEnd(0), 660)
        XCTAssertEqual(h.clampedEnd(2000), 1440)
        XCTAssertEqual(DayHours(start: 1410, end: 1440, width: 496).clampedStart(1410), 1380)
    }

    func testBoldTimesNeverOverlapOrLeaveTheStrip() {
        for (start, end) in [(0, 60), (600, 660), (1380, 1440), (0, 1440)] {
            let c = DayHours(start: start, end: end, width: 496).labelCentres(gap: 40)
            XCTAssertGreaterThanOrEqual(c.end - c.start, 40)
            XCTAssertGreaterThanOrEqual(c.start, 20)
            XCTAssertLessThanOrEqual(c.end, 476)
        }
    }
}
