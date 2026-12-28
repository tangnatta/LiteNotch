import AppKit
import SwiftUI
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

    /// The progress ring and the day icon host no layer of their own.
    @MainActor
    func testTheRingAndDayIconDrawStill() throws {
        let real = ReduceMotion.shared
        defer { ReduceMotion.shared = real }
        let media = try XCTUnwrap(try fixture("media").media)
        for reduced in [false, true] {
            ReduceMotion.shared = ReduceMotion(center: NotificationCenter()) { reduced }
            let host = NSHostingView(
                rootView: VStack {
                    ProgressRing(media: media, radius: 6, line: 1.5).frame(width: 20, height: 20)
                    DayGlyph(
                        icons: .sun, startMs: 0, endMs: 3_600_000, nowMs: 1_800_000, symbolFont: .body, plantSize: 13,
                        color: .white, motion: true)
                })
            host.frame = NSRect(x: 0, y: 0, width: 60, height: 60)
            host.layoutSubtreeIfNeeded()
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let moving = all(host).filter { $0 is ProgressRingNSView || $0 is MovingNSView }
            XCTAssertEqual(moving.count, reduced ? 0 : 2, "reduced: \(reduced)")
        }
    }

    func testAUsageGaugeOverItsLineIsSaidByShapeToo() {
        XCTAssertFalse(UsageGauge.flagged(usedPct: 89, elapsed: 0.1, colors: .accent))
        XCTAssertTrue(UsageGauge.flagged(usedPct: 90, elapsed: nil, colors: .accent))
        XCTAssertFalse(UsageGauge.flagged(usedPct: 40, elapsed: 0.5, colors: .usage))
        XCTAssertFalse(UsageGauge.flagged(usedPct: 60, elapsed: 0.5, colors: .usage))
        XCTAssertTrue(UsageGauge.flagged(usedPct: 100, elapsed: nil, colors: .usage))
    }
}
