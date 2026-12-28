import AppKit
import SwiftUI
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

    /// Area below the line, from the same table, as a share of the whole.
    private func areaBelow(_ y: Double) -> Double {
        let cum = TomatoMath.areaTable
        let rows = (24 - y) / TomatoMath.areaStep, i = Int(rows)
        let part = i < cum.count - 1 ? (cum[i + 1] - cum[i]) * (rows - Double(i)) : 0
        return (cum[min(i, cum.count - 1)] + part) / cum.last!
    }

    func testRevealLineSplitsTheAreaNotTheHeight() {
        // Nothing ripe at 0 (line at or below the bottom, 22.5), all at 1 (at or above the stem, 1.8).
        XCTAssertGreaterThanOrEqual(TomatoMath.revealY(0), 22.5 - TomatoMath.areaStep)
        XCTAssertLessThanOrEqual(TomatoMath.revealY(1), 1.8 + TomatoMath.areaStep)
        let half = TomatoMath.revealY(0.5)
        XCTAssertEqual(areaBelow(half), 0.5, accuracy: 0.01)
        // Half the height (1.8 to 22.5) would be 12.15; the round body puts half the area lower.
        XCTAssertGreaterThan(half - 12.15, 1)
        XCTAssertEqual(areaBelow(TomatoMath.revealY(0.25)), 0.25, accuracy: 0.01)
    }

    func testRevealLineIsMonotonicAndClamped() {
        var last = Double.infinity
        for k in 0...100 {
            let y = TomatoMath.revealY(Double(k) / 100)
            XCTAssertLessThanOrEqual(y, last)
            last = y
        }
        XCTAssertEqual(TomatoMath.revealY(-3), TomatoMath.revealY(0))
        XCTAssertEqual(TomatoMath.revealY(7), TomatoMath.revealY(1))
        XCTAssertEqual(TomatoMath.revealY(.nan).isNaN, false)
    }

    func testLevelEdges() {
        // Past the end, an end in the past and an unknown length.
        XCTAssertEqual(TomatoMath.level(endsAtMs: 0, totalSecs: 1500, remainingSecs: 0, nowMs: 9_000_000), 1)
        XCTAssertEqual(TomatoMath.level(endsAtMs: 1_500_000, totalSecs: 0, remainingSecs: 0, nowMs: 0), 0)
        XCTAssertEqual(TomatoMath.level(endsAtMs: nil, totalSecs: 1500, remainingSecs: 1500, nowMs: 0), 0)
        // A remaining time longer than the session (changed lengths) is clamped.
        XCTAssertEqual(TomatoMath.level(endsAtMs: nil, totalSecs: 1500, remainingSecs: 3000, nowMs: 0), 0)
    }

    func testRedrawTimesAreBoundedAndInTheFuture() {
        let start = Date(timeIntervalSince1970: 0)
        let dates = Array(TomatoSchedule(endsAtMs: 1_500_000, totalSecs: 1500).entries(from: start, mode: .normal))
        XCTAssertLessThanOrEqual(dates.count, 101)
        XCTAssertGreaterThan(dates.count, 90)
        for (a, b) in zip(dates, dates.dropFirst()) { XCTAssertLessThan(a, b) }
        // Started late: nothing before now, and none once the session is over.
        let late = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(TomatoSchedule(endsAtMs: 1_500_000, totalSecs: 1500).entries(from: late, mode: .normal).allSatisfy { $0 >= late })
        XCTAssertEqual(
            Array(TomatoSchedule(endsAtMs: 1_500_000, totalSecs: 1500).entries(from: Date(timeIntervalSince1970: 1_600), mode: .normal))
                .count, 1)
    }

    /// The tomato at 0, 25, 50 and 100 %: in the closed notch (Attached and
    /// Island, with and without a notch) and on the Timer tab's Focus page.
    /// A paused session (no end time) fixes the level. PNGs go to
    /// `LITENOTCH_TOMATO_PNG` when set.
    @MainActor
    func testTheTomatoRipensInEveryPlace() throws {
        let out = ProcessInfo.processInfo.environment["LITENOTCH_TOMATO_PNG"].map { URL(fileURLWithPath: $0) }
        var keep: [AppModel] = []
        var closed: [Data] = []
        for pct in [0, 25, 50, 100] {
            let left = 1500 * (100 - pct) / 100
            for (style, notch) in [(NotchStyle.attached, true), (.attached, false), (.island, true), (.island, false)] {
                for open in [false, true] {
                    let model = AppModel(bridge: MockBridge())
                    var vm = try fixture("pomodoro")
                    vm.settings.appearance.notchStyle = style
                    vm.pomodoro.runState = .paused
                    vm.pomodoro.endsAtMs = nil
                    vm.pomodoro.remainingSecs = left
                    vm.compact.endsAtMs = nil
                    vm.compact.value = Format.countdown(seconds: left)
                    model.apply(vm)
                    keep.append(model)
                    let p = model.primary
                    p.hasNotch = notch
                    if open {
                        guard style == .attached && notch else { continue }
                        p.open()
                        p.tab = .timer
                        p.timerPane = .focus
                    }
                    let size = open ? CGSize(width: 700, height: 300) : CGSize(width: 400, height: 40)
                    let r = ImageRenderer(content: NotchRootView(model: p).frame(width: size.width, height: size.height))
                    r.scale = 2
                    let png = try XCTUnwrap(
                        r.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
                    if !open && style == .attached && notch { closed.append(png) }
                    let name = open ? "focus-page-\(pct).png" : "closed-\(style)-\(notch ? "notch" : "nonotch")-\(pct).png"
                    if let out { try png.write(to: out.appendingPathComponent(name)) }
                }
            }
        }
        XCTAssertEqual(Set(closed).count, 4, "each level draws differently")
    }
}
