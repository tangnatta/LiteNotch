import SwiftUI
import XCTest

@testable import LiteNotchUI

@MainActor
final class LyricsTests: XCTestCase {
    private let lines = [10_000, 20_000, 30_000].map { LyricsView.Line(atMs: $0, text: "l\($0)") }

    func testTheCurrentLineIsTheLastOneStarted() {
        XCTAssertNil(LyricsText.current(lines, posMs: 9_999))
        XCTAssertEqual(LyricsText.current(lines, posMs: 10_000), 0)
        XCTAssertEqual(LyricsText.current(lines, posMs: 29_999), 1)
        XCTAssertEqual(LyricsText.current(lines, posMs: 99_000), 2)
        XCTAssertNil(LyricsText.current([LyricsView.Line(atMs: nil, text: "plain")], posMs: 5))
    }

    func testOnlyTheNextLinesWakeTheViewAndNothingWhilePaused() throws {
        var m = try XCTUnwrap(fixture("media").media)
        m.positionMs = 15_000
        m.positionAtMs = 1_000_000
        m.playing = true
        XCTAssertEqual(LyricsText.changeTimes(lines, media: m), [1_005_000, 1_015_000])
        XCTAssertEqual(LyricsText.position(m, nowMs: 1_002_000), 17_000)
        m.playing = false
        XCTAssertEqual(LyricsText.changeTimes(lines, media: m), [])
        XCTAssertEqual(LyricsText.position(m, nowMs: 1_002_000), 15_000)
    }

    func testEveryStateDrawsAndPlainAndSyncedDecode() throws {
        let synced = try XCTUnwrap(fixture("lyrics").lyrics)
        XCTAssertEqual(synced.state, .synced)
        XCTAssertNotNil(synced.lines.first?.atMs)
        let plain = try XCTUnwrap(fixture("lyrics-plain").lyrics)
        XCTAssertEqual(plain.state, .plain)
        XCTAssertNil(plain.lines.first?.atMs)
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("lyrics")
        model.apply(vm)
        for state in LyricsView.State.allCases {
            vm.lyrics = LyricsView(state: state, lines: state == .plain ? plain.lines : synced.lines)
            let page = LyricsPage(vm: vm, media: try XCTUnwrap(vm.media), model: model.primary)
            let r = ImageRenderer(content: page.frame(width: 560, height: 220))
            XCTAssertEqual(r.nsImage?.size, CGSize(width: 560, height: 220), "\(state)")
            for (title, line) in [LyricsText.message(state)] {
                XCTAssertFalse(title.isEmpty || line.isEmpty)
            }
        }
    }

    /// Reported: switching to lyrics made the tab bar disappear.
    func testTheTabBarStaysWhileLyricsShow() throws {
        let model = AppModel(bridge: MockBridge())
        model.apply(try fixture("lyrics"))
        let p = model.primary
        p.open()
        p.selectTab(.music)
        func header() throws -> Data {
            let r = ImageRenderer(
                content: ExpandedView(model: p, ear: NotchGeometry.expandedEar)
                    .environment(\.isSnapshot, true)
                    .frame(width: NotchGeometry.expandedSize.width, height: NotchGeometry.expandedSize.height))
            let top = CGRect(x: 0, y: 0, width: NotchGeometry.expandedSize.width, height: 24)
            return try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(r.cgImage?.cropping(to: top))).tiffRepresentation)
        }
        let cover = try header()
        p.setLyrics(true)
        XCTAssertEqual(try header(), cover)
    }

    func testEscAndLeavingThePageEndTheLyricsView() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        model.apply(try fixture("lyrics"))
        let p = model.primary
        p.open()
        p.selectTab(.music)
        p.setLyrics(true)
        XCTAssertTrue(p.lyricsOpen)
        p.escapePressed()
        XCTAssertFalse(p.lyricsOpen)
        XCTAssertTrue(p.expanded, "the first Esc only goes back to the cover")
        p.setLyrics(true)
        p.selectTab(.home)
        XCTAssertFalse(p.lyricsOpen)
    }
}
