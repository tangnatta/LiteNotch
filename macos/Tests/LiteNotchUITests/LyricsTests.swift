import SwiftUI
import XCTest

@testable import LiteNotchUI

@MainActor
final class LyricsTests: XCTestCase {
    private var savedDefaults = PanelState.lyricsDefaults

    // The Cover | Lyrics choice is saved: never in the real defaults.
    override func setUp() {
        savedDefaults = PanelState.lyricsDefaults
        let store = UserDefaults(suiteName: "lyrics-choice-test") ?? .standard
        store.removePersistentDomain(forName: "lyrics-choice-test")
        PanelState.lyricsDefaults = store
    }

    override func tearDown() { PanelState.lyricsDefaults = savedDefaults }

    private let lines = [10_000, 20_000, 30_000].map { LyricsView.Line(atMs: $0, text: "l\($0)") }

    func testWordsFillFromTheirStartToTheNextAndDecode() throws {
        let json =
            #"{"state":"synced","lines":[{"at_ms":1000,"text":"Never gonna","words":[{"at_ms":1000,"text":"Never "},{"at_ms":1400,"text":"gonna"}]},{"at_ms":5000,"text":"Plain"}]}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let l = try d.decode(LyricsView.self, from: Data(json.utf8))
        XCTAssertEqual(l.lines[0].words.map(\.atMs), [1000, 1400])
        XCTAssertTrue(l.lines[1].words.isEmpty)
        let spans = LyricsText.wordSpans(l.lines[0].words, nextAtMs: l.lines[1].atMs)
        // The last word ends at the next line, at most 1.5 s after it starts.
        XCTAssertEqual(spans.map(\.end), [1400, 2900])
        XCTAssertEqual(LyricsText.wordSpans(l.lines[0].words, nextAtMs: 1600).map(\.end), [1400, 1600])
        XCTAssertEqual(LyricsText.wordFill(spans, posMs: 900), [0, 0])
        XCTAssertEqual(LyricsText.wordFill(spans, posMs: 1200), [0.5, 0])
        XCTAssertEqual(LyricsText.wordFill(spans, posMs: 3000), [1, 1])
    }

    func testTheCurrentLineIsTheLastOneStarted() {
        XCTAssertNil(LyricsText.current(lines, posMs: 9_999))
        XCTAssertEqual(LyricsText.current(lines, posMs: 10_000), 0)
        XCTAssertEqual(LyricsText.current(lines, posMs: 29_999), 1)
        XCTAssertEqual(LyricsText.current(lines, posMs: 99_000), 2)
        XCTAssertNil(LyricsText.current([LyricsView.Line(atMs: nil, text: "plain")], posMs: 5))
    }

    /// Asked for (Dec 2026): a ♪ after the last line when enough song is left.
    func testTheOutroShowsANoteAfterTheLastLine() {
        let l1 = LyricsView.Line(atMs: 1_000, text: "one"), l2 = LyricsView.Line(atMs: 20_000, text: "two")
        // Line by line: a guess 8 s after the last line starts.
        XCTAssertEqual(
            LyricsText.withOutro([l1, l2], durationMs: 60_000).last, LyricsView.Line(atMs: 28_000, text: ""))
        // Exactly 5 s left still gets it; less does not.
        XCTAssertEqual(LyricsText.withOutro([l1, l2], durationMs: 33_000).count, 3)
        XCTAssertEqual(LyricsText.withOutro([l1, l2], durationMs: 32_999), [l1, l2])
        // Unknown length, no lines, plain lyrics, an empty last line already: nothing added.
        XCTAssertEqual(LyricsText.withOutro([l1, l2], durationMs: nil), [l1, l2])
        XCTAssertEqual(LyricsText.withOutro([], durationMs: 60_000), [])
        let plain = [LyricsView.Line(atMs: nil, text: "a")]
        XCTAssertEqual(LyricsText.withOutro(plain, durationMs: 60_000), plain)
        let ended = [l1, LyricsView.Line(atMs: 20_000, text: "")]
        XCTAssertEqual(LyricsText.withOutro(ended, durationMs: 60_000), ended)
        // Word timings: 1 s after the last word's end (start + 1.5 s).
        var worded = l2
        worded.words = [.init(atMs: 20_000, text: "two"), .init(atMs: 21_000, text: "more")]
        XCTAssertEqual(LyricsText.withOutro([l1, worded], durationMs: 60_000).last?.atMs, 23_500)
        // The ♪ becomes current once its time comes, not before.
        let out = LyricsText.withOutro([l1, l2], durationMs: 60_000)
        XCTAssertEqual(LyricsText.current(out, posMs: 27_999), 1)
        XCTAssertEqual(LyricsText.current(out, posMs: 28_000), 2)
        // With the intro too, both notes are there.
        XCTAssertEqual(
            LyricsText.withOutro(LyricsText.withIntro([l1, l2]), durationMs: 60_000).map(\.text), ["", "one", "two", ""])
    }

    /// Asked for (Dec 2026): before the first line a ♪ stands where the
    /// current line goes, so the user sees the lyrics are working.
    func testTheIntroShowsANoteUntilTheFirstLine() throws {
        let intro = LyricsText.withIntro(lines)
        XCTAssertEqual(intro.count, 4)
        XCTAssertEqual(intro[0], LyricsView.Line(atMs: 0, text: ""))
        XCTAssertEqual(LyricsText.current(intro, posMs: 0), 0, "start of the song")
        XCTAssertEqual(LyricsText.current(intro, posMs: 9_999), 0, "just before the first line")
        XCTAssertEqual(LyricsText.current(intro, posMs: 10_000), 1, "exactly at it")
        XCTAssertEqual(LyricsText.current(intro, posMs: 10_001), 1, "after it")
        // Seeking back into the intro brings the note back.
        XCTAssertEqual(LyricsText.current(intro, posMs: 3_000), 0)

        // Paused in the intro: no wake-ups, still the note.
        var m = try XCTUnwrap(fixture("media").media)
        m.positionMs = 4_000
        m.positionAtMs = 1_000_000
        m.playing = false
        XCTAssertEqual(LyricsText.changeTimes(intro, media: m), [])
        XCTAssertEqual(LyricsText.current(intro, posMs: LyricsText.position(m, nowMs: 2_000_000)), 0)
        // Playing: the note adds no wake-up of its own.
        m.playing = true
        XCTAssertEqual(LyricsText.changeTimes(intro, media: m), LyricsText.changeTimes(lines, media: m))

        // A first line at 0 ms, plain lyrics and no lines get no note.
        let atZero = [LyricsView.Line(atMs: 0, text: "go")] + lines
        XCTAssertEqual(LyricsText.withIntro(atZero), atZero)
        let plain = [LyricsView.Line(atMs: nil, text: "plain")]
        XCTAssertEqual(LyricsText.withIntro(plain), plain)
        XCTAssertEqual(LyricsText.withIntro([]), [])

        // Word-synced songs too; the first line keeps its words.
        var worded = LyricsView.Line(atMs: 2_000, text: "Never gonna")
        worded.words = [LyricsView.Word(atMs: 2_000, text: "Never "), LyricsView.Word(atMs: 2_400, text: "gonna")]
        let w = LyricsText.withIntro([worded])
        XCTAssertEqual(w.count, 2)
        XCTAssertEqual(w[1], worded)
        XCTAssertTrue(w[0].words.isEmpty)
    }

    func testTheNoteIsDrawnGreyAndFullSizeThenTheFirstLineGlidesIn() throws {
        let m = try XCTUnwrap(fixture("media").media)
        var worded = LyricsView.Line(atMs: 2_000, text: "Never gonna")
        worded.words = [LyricsView.Word(atMs: 2_000, text: "Never "), LyricsView.Word(atMs: 2_400, text: "gonna")]
        let intro = LyricsText.withIntro([worded, LyricsView.Line(atMs: 6_000, text: "give you up")])
        let v = LyricsStackNSView(frame: CGRect(x: 0, y: 0, width: 300, height: 180))
        let white = CGColor(gray: 1, alpha: 1), grey = CGColor(gray: 0.5, alpha: 1)
        var spec = LyricsStackNSView.Spec(
            lines: intro, current: 0, media: m, nowMs: 0, reduced: false, on: white, off: grey, fill: white)
        v.configure(spec)
        let content = try XCTUnwrap(v.layer?.sublayers?.first)
        let layers = try XCTUnwrap(content.sublayers as? [CATextLayer])
        let note = try XCTUnwrap(layers.first { ($0.string as? String) == "\u{266A}" })
        XCTAssertEqual(note.foregroundColor, white, "lit like any current line, as a gap's ♪ is")
        XCTAssertTrue(CATransform3DIsIdentity(note.transform), "where the current line sits")
        XCTAssertTrue(note.sublayers?.isEmpty ?? true, "no word fill on the note")

        spec.current = 1
        v.configure(spec)
        XCTAssertNotNil(content.animation(forKey: "position"), "the first line glides in")
        XCTAssertEqual(note.transform.m11, SyncedLyrics.dimScale, accuracy: 0.001)
        let first = try XCTUnwrap(layers.first { ($0.string as? String) == "Never gonna" })
        XCTAssertTrue(first.sublayers?.first is WordFillLayer)
    }

    func testTheIntroRendersForTheUser() throws {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("lyrics")
        model.apply(vm)
        var media = try XCTUnwrap(vm.media)
        media.positionMs = 0
        media.playing = false
        let page = LyricsPage(vm: vm, media: media, model: model.primary)
        let r = ImageRenderer(
            content: page.frame(width: 560, height: 220).background(Color.black).environment(\.colorScheme, .dark).environment(
                \.isSnapshot, true))
        r.scale = 2
        let img = try XCTUnwrap(r.nsImage)
        if let dir = ProcessInfo.processInfo.environment["LITENOTCH_LYRIC_PNG"],
            let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
            let png = rep.representation(using: .png, properties: [:])
        {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("lyrics-intro.png"))
        }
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
    }

    /// With two displays, the other panel closing does not turn the core's
    /// lyrics off under the one still showing them (it went back to loading).
    func testAnotherDisplaysPanelDoesNotHideTheLyrics() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        model.apply(try fixture("lyrics"))
        let a = model.primary, b = model.addPanel()
        for p in [a, b] {
            p.open()
            p.selectTab(.music)
            p.setLyrics(true)
        }
        b.close()
        let shows = bridge.sent.filter { $0.contains("lyrics_show") }
        XCTAssertEqual(shows.count, 1, "one on, no off while a still shows: \(shows)")
        a.close()
        XCTAssertEqual(bridge.sent.filter { $0.contains("lyrics_show") }.count, 2)
    }

    func testTheLyricsChoiceStaysUntilCoverIsPicked() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        model.apply(try fixture("lyrics"))
        let p = model.primary
        p.open()
        p.selectTab(.music)
        p.setLyrics(true)
        p.selectTab(.home)
        XCTAssertTrue(p.lyricsOpen, "a tab change keeps it")
        p.close()
        p.open()
        p.selectTab(.music)
        XCTAssertTrue(p.lyricsOpen, "closing the panel keeps it")
        XCTAssertTrue(AppModel(bridge: MockBridge()).primary.lyricsOpen, "a restart keeps it")
        p.setLyrics(false)
        XCTAssertFalse(AppModel(bridge: MockBridge()).primary.lyricsOpen)
    }

    /// The glide is Core Animation: one layer per line near the view, the
    /// current one full size and the rest scaled down, the list moved by its
    /// container so the current line sits 30 % down; a user scroll stays
    /// until the next line and is the swipe's room.
    func testTheLinesAreLayersMovedByOneContainer() throws {
        let m = try XCTUnwrap(fixture("media").media)
        let many = (0..<120).map { LyricsView.Line(atMs: $0 * 4000, text: "Line \($0) of the song") }
        let v = LyricsStackNSView(frame: CGRect(x: 0, y: 0, width: 300, height: 180))
        let white = CGColor(gray: 1, alpha: 1), grey = CGColor(gray: 0.5, alpha: 1)
        var spec = LyricsStackNSView.Spec(
            lines: many, current: 0, media: m, nowMs: 0, reduced: false, on: white, off: grey, fill: white)
        v.configure(spec)
        let content = try XCTUnwrap(v.layer?.sublayers?.first)
        let shown = try XCTUnwrap(content.sublayers as? [CATextLayer])
        XCTAssertLessThan(shown.count, 40, "only the lines near the view: \(shown.count)")
        XCTAssertEqual(v.offset, 0)
        XCTAssertEqual(v.room, SwipeTracker.Room(back: false, forward: true))

        spec.current = 50
        v.configure(spec)
        XCTAssertEqual(v.offset, v.target(50))
        XCTAssertEqual(v.tops[50] + v.heights[50] * 0.3 - v.offset, 180 * 0.3, accuracy: 0.5)
        let layers = try XCTUnwrap(content.sublayers as? [CATextLayer])
        let current = try XCTUnwrap(layers.first { ($0.string as? String) == "Line 50 of the song" })
        XCTAssertTrue(CATransform3DIsIdentity(current.transform))
        XCTAssertEqual(current.foregroundColor, white)
        let other = try XCTUnwrap(layers.first { ($0.string as? String) == "Line 51 of the song" })
        XCTAssertEqual(other.transform.m11, SyncedLyrics.dimScale, accuracy: 0.001)
        XCTAssertEqual(other.foregroundColor, grey)
        XCTAssertNotNil(content.animation(forKey: "position"), "one glide of the container")

        var t = 100.0
        v.now = { t }
        v.offset(by: -200)
        XCTAssertEqual(v.offset, v.target(50) - 200)
        XCTAssertEqual(v.room, SwipeTracker.Room(back: true, forward: true))
        spec.current = 51
        v.configure(spec)
        XCTAssertEqual(v.offset, v.target(50) - 200, "the next line does not take it back while the user reads")
        t += LyricsFollow.holdSecs - 0.1
        v.resumeIfDue()
        XCTAssertEqual(v.offset, v.target(50) - 200, "still held just before the pause is over")
        t += 0.2
        v.resumeIfDue()
        XCTAssertEqual(v.offset, v.target(51), "a few seconds without scrolling bring it back")
    }

    /// Asked for (Dec 2026): scrolling holds the lines for a few seconds
    /// after the last scroll, whatever lines come meanwhile.
    func testFollowPausesWhileScrollingAndResumes() {
        var f = LyricsFollow()
        XCTAssertTrue(f.follows(at: 0))
        f.scrolled(at: 10)
        XCTAssertFalse(f.follows(at: 12))
        f.scrolled(at: 12)
        XCTAssertFalse(f.follows(at: 14.9), "each scroll starts the pause again")
        XCTAssertTrue(f.follows(at: 15))
        f.scrolled(at: 20)
        f.resume()
        XCTAssertTrue(f.follows(at: 20), "a tap resumes at once")
    }

    /// A tap on a line seeks to it and follows again; the edges blur only while following.
    func testATapSeeksToTheLineAndResumes() throws {
        let m = try XCTUnwrap(fixture("media").media)
        let many = (0..<120).map { LyricsView.Line(atMs: $0 * 4000, text: "Line \($0)") }
        let v = LyricsStackNSView(frame: CGRect(x: 0, y: 0, width: 300, height: 180))
        let c = CGColor(gray: 1, alpha: 1)
        var spec = LyricsStackNSView.Spec(
            lines: many, current: 50, media: m, nowMs: 0, reduced: true, on: c, off: c, fill: c)
        v.configure(spec)
        v.layout()
        let blurs = try XCTUnwrap(v.layer?.sublayers?.dropFirst())
        XCTAssertEqual(blurs.count, 1)
        // The blur and the fade are one band: same frame, same stops.
        let blurMask = try XCTUnwrap(blurs.first?.mask as? CAGradientLayer)
        let fade = try XCTUnwrap(v.layer?.mask as? CAGradientLayer)
        XCTAssertEqual(blurMask.frame, fade.frame)
        XCTAssertEqual(blurMask.locations, fade.locations)
        XCTAssertEqual(blurs.first?.frame, v.bounds)
        XCTAssertTrue(blurs.allSatisfy { !$0.isHidden && $0.backgroundFilters?.count == 1 })
        XCTAssertNotNil(v.layer?.mask, "the edges fade")
        var t = 0.0
        v.now = { t }
        v.offset(by: -100)
        XCTAssertTrue(blurs.allSatisfy(\.isHidden), "sharp while scrolling by hand")
        let i = try XCTUnwrap(v.line(atFromTop: 90))
        XCTAssertEqual(v.tops[i] - v.offset <= 90, true)
        var sought: Int?
        v.seek = { sought = $0 }
        let at = v.tops[i] - v.offset + 2
        let e = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: CGPoint(x: 10, y: 180 - at), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        v.mouseDown(with: e)
        XCTAssertEqual(sought, i * 4000)
        XCTAssertNil(v.hold.lastScroll)
        spec.current = i
        v.configure(spec)
        XCTAssertEqual(v.offset, v.target(i))
        XCTAssertTrue(blurs.allSatisfy { !$0.isHidden })
    }

    /// The current line is one type step above the old 15 pt and wraps, never clips.
    func testTheCurrentLineIsAStepLarger() {
        XCTAssertEqual(NType.lyric.size, 17)
        XCTAssertEqual(LyricsStackNSView.font.pointSize, NType.lyric.size)
        let long = String(repeating: "a long line that has to wrap ", count: 4)
        XCTAssertGreaterThan(LyricsStackNSView.height(long, width: 200), LyricsStackNSView.height("short", width: 200) * 2)
    }

    func testWordStampsFillTheCurrentLayer() throws {
        let m = try XCTUnwrap(fixture("media").media)
        let words = [LyricsView.Word(atMs: 0, text: "Never "), LyricsView.Word(atMs: 400, text: "gonna")]
        var line = LyricsView.Line(atMs: 0, text: "Never gonna")
        line.words = words
        let v = LyricsStackNSView(frame: CGRect(x: 0, y: 0, width: 300, height: 180))
        let c = CGColor(gray: 1, alpha: 1)
        v.configure(.init(lines: [line], current: 0, media: m, nowMs: 0, reduced: true, on: c, off: c, fill: c))
        let l = try XCTUnwrap(v.layer?.sublayers?.first?.sublayers?.first as? CATextLayer)
        XCTAssertEqual(l.string as? String, "Never gonna", "the current line keeps its text")
        XCTAssertEqual(l.foregroundColor, CGColor.clear, "the fill layer draws the whole line")
        let fill = try XCTUnwrap(l.sublayers?.first as? WordFillLayer)
        XCTAssertNotNil(fill.baseLayer.contents, "the grey copy is drawn")
        XCTAssertNotNil(fill.fillLayer.contents, "the accent copy is drawn")
        XCTAssertEqual(fill.maskLayer.sublayers?.count, 2, "one bar per word")
    }

    /// Asked for (Dec 2026): words not sung yet are grey like the other
    /// lines. The grey copy and the sung copy come from one layout, so each
    /// word's ink sits inside its bar in both (the base was a `CATextLayer`
    /// before, laid out apart from the bars).
    func testTheGreyAndSungCopiesLineUpWordForWord() throws {
        let m = try XCTUnwrap(fixture("media").media)
        let texts = ["Never ", "gonna ", "give ", "you ", "up, ", "never ", "gonna ", "let ", "you ", "down"]
        var line = LyricsView.Line(atMs: 0, text: texts.joined())
        line.words = texts.enumerated().map { LyricsView.Word(atMs: $0.offset * 400, text: $0.element) }
        let v = LyricsStackNSView(frame: CGRect(x: 0, y: 0, width: 220, height: 180))
        let grey = CGColor(gray: 0.5, alpha: 1), white = CGColor(gray: 1, alpha: 1)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        v.configure(.init(lines: [line], current: 0, media: m, nowMs: 0, reduced: false, on: white, off: grey, fill: red))
        let l = try XCTUnwrap(v.layer?.sublayers?.first?.sublayers?.first as? CATextLayer)
        let fill = try XCTUnwrap(l.sublayers?.first as? WordFillLayer)
        let base = try XCTUnwrap(fill.baseLayer.contents.map { $0 as! CGImage })
        let sung = try XCTUnwrap(fill.fillLayer.contents.map { $0 as! CGImage })
        let bars = try XCTUnwrap(fill.maskLayer.sublayers)
        XCTAssertGreaterThanOrEqual(bars.count, texts.count, "wrapped words give a bar per line piece")
        let scale = CGFloat(base.width) / fill.bounds.width
        for bar in bars {
            // The bar's rect in the image, whose rows run downward.
            let f = bar.frame
            let rect = CGRect(x: f.minX, y: fill.bounds.height - f.maxY, width: bar.bounds.width, height: f.height)
            let a = try XCTUnwrap(Self.ink(base, in: rect, scale: scale), "grey ink in \(rect)")
            let b = try XCTUnwrap(Self.ink(sung, in: rect, scale: scale), "sung ink in \(rect)")
            XCTAssertEqual(a.minX, b.minX, accuracy: 1, "left edges of the word line up")
            XCTAssertEqual(a.maxX, b.maxX, accuracy: 1, "right edges of the word line up")
        }
        XCTAssertGreaterThan(Self.inkCount(sung), Self.inkCount(base), "the sung copy is heavier")
    }

    /// The x extent, in points, of the pixels with ink inside `rect` (points, top-down).
    private static func ink(_ img: CGImage, in rect: CGRect, scale: CGFloat) -> (minX: CGFloat, maxX: CGFloat)? {
        let px = pixels(img)
        var lo = Int.max, hi = Int.min
        let x0 = max(0, Int(rect.minX * scale)), x1 = min(img.width, Int(rect.maxX * scale))
        let y0 = max(0, Int(rect.minY * scale)), y1 = min(img.height, Int(rect.maxY * scale))
        for y in y0..<y1 { for x in x0..<x1 where px[(y * img.width + x) * 4 + 3] > 64 { lo = min(lo, x); hi = max(hi, x) } }
        return lo <= hi ? (CGFloat(lo) / scale, CGFloat(hi) / scale) : nil
    }

    private static func inkCount(_ img: CGImage) -> Int {
        let px = pixels(img)
        return stride(from: 3, to: px.count, by: 4).filter { px[$0] > 64 }.count
    }

    private static func pixels(_ img: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(
            data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return px
    }

    /// Asked for (Dec 2026): Cover and Lyrics are sub-pages like Timer's and
    /// Agents' panes. The lyrics scroll first; over the dots, or once they
    /// cannot scroll that way, the swipe switches. ⌥↑ ⌥↓ too.
    func testMusicCoverAndLyricsAreSubPages() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        model.apply(try fixture("lyrics"))
        let p = model.primary
        p.open()
        p.selectTab(.music)
        let down = SwipeTracker.Step(axis: .vertical, forward: true)
        let up = SwipeTracker.Step(axis: .vertical, forward: false)
        p.swiped(down, from: nil)
        XCTAssertTrue(p.lyricsOpen)
        XCTAssertEqual(bridge.sent.filter { $0.contains("lyrics_show") }.count, 1, "the one owner told the core")
        p.swiped(down, from: nil)
        XCTAssertTrue(p.lyricsOpen, "stops at the last")
        p.paneFrame = CGRect(x: 0, y: 40, width: 400, height: 170)
        p.swiped(up, from: CGPoint(x: 100, y: 100), room: .init(back: true))
        XCTAssertTrue(p.lyricsOpen, "the lyrics scroll on")
        p.swiped(up, from: CGPoint(x: 404, y: 100), room: .init(back: true))
        // A change of direction slides on the next turn of the run loop (`showPane`).
        let turn = { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        turn()
        XCTAssertFalse(p.lyricsOpen, "over the dots it switches")
        p.pagePressed(1)
        turn()
        XCTAssertTrue(p.lyricsOpen)
        p.pagePressed(-1)
        turn()
        XCTAssertFalse(p.lyricsOpen)
        var vm = try fixture("lyrics")
        vm.media = nil
        model.apply(vm)
        XCTAssertFalse(p.stepSubPage(forward: true), "nothing playing: one page")
    }
}
