import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Every wait shows the one `Spinner`: only once it passes the delay, gone
/// the moment the work ends (done, failed or empty), and a button whose own
/// work runs cannot start it twice.
@MainActor
final class LoadingTests: XCTestCase {
    final class Work: ObservableObject {
        @Published var loading = true
        @Published var outcome = ""
    }

    /// What a page does: the spinner where the answer will be, then the answer.
    struct Page: View {
        @ObservedObject var work: Work
        var delay = Spinner.delay
        var body: some View {
            HStack {
                if work.loading { Spinner(delay: delay) } else { Text(verbatim: work.outcome) }
            }
            .frame(width: 200, height: 40)
        }
    }

    private var windows: [NSWindow] = []

    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 200, height: 40)) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    override func tearDown() async throws {
        for w in windows { w.orderOut(nil) }
        windows = []
    }

    private func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: s)) }

    private func spinners(_ window: NSWindow) -> Int {
        func count(_ v: NSView) -> Int { (v is NSProgressIndicator ? 1 : 0) + v.subviews.map(count).reduce(0, +) }
        return window.contentView.map(count) ?? 0
    }

    func testTheSpinnerWaitsOutTheDelayThenShows() {
        let w = host(Page(work: Work()))
        spin(0.05)
        XCTAssertEqual(spinners(w), 0, "nothing before 150 ms")
        spin(0.4)
        XCTAssertEqual(spinners(w), 1)
    }

    func testQuickWorkNeverShowsTheSpinner() {
        let work = Work()
        let w = host(Page(work: work))
        spin(0.05)
        work.outcome = "Up to date"
        work.loading = false
        spin(0.4)
        XCTAssertEqual(spinners(w), 0, "work under the delay never flickers")
    }

    func testTheSpinnerGoesOnSuccessFailureAndEmpty() {
        for outcome in ["Up to date", "Could not check", ""] {
            let work = Work()
            let w = host(Page(work: work))
            spin(0.4)
            XCTAssertEqual(spinners(w), 1, outcome)
            work.outcome = outcome
            work.loading = false
            spin(0.1)
            XCTAssertEqual(spinners(w), 0, "gone once loading ends: \(outcome)")
        }
    }

    func testTheSpinnerIsGoneWhenItsViewLeaves() {
        let w = host(Page(work: Work()))
        spin(0.4)
        XCTAssertEqual(spinners(w), 1)
        w.contentView = NSView()
        spin(0.1)
        XCTAssertEqual(spinners(w), 0, "nothing spins once the panel's content goes")
    }

    final class Presses: ObservableObject { @Published var count = 0 }

    func testALoadingPillShowsTheSpinnerAndCannotBePressedAgain() throws {
        for loading in [false, true] {
            let presses = Presses()
            let size = CGSize(width: 200, height: NControl.small)
            let w = host(
                TextPill(title: "Check for updates", height: NControl.small, loading: loading) { presses.count += 1 }
                    .frame(width: size.width, height: size.height, alignment: .leading), size: size)
            spin(0.4)
            XCTAssertEqual(spinners(w), loading ? 1 : 0)
            for _ in 0..<2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    w.sendEvent(
                        try XCTUnwrap(
                            NSEvent.mouseEvent(
                                with: type, location: NSPoint(x: 20, y: size.height / 2), modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                }
                spin(0.1)
            }
            XCTAssertEqual(presses.count, loading ? 0 : 2, "loading \(loading)")
        }
    }

    final class Lyrics: ObservableObject { @Published var vm: ViewModel; init(_ vm: ViewModel) { self.vm = vm } }

    struct LyricsHost: View {
        @ObservedObject var lyrics: Lyrics
        let model: PanelState
        var body: some View {
            if let m = lyrics.vm.media {
                LyricsPage(vm: lyrics.vm, media: m, model: model).frame(width: 560, height: 220)
            }
        }
    }

    /// lrclib.net is outside our control: the lyrics pane spins while it is
    /// asked and stops on every answer it can give, also when the track changes mid-load.
    func testLyricsSpinWhileLookedUpAndStopOnEveryAnswer() throws {
        let model = AppModel(bridge: MockBridge())
        let base = try fixture("lyrics")
        model.apply(base)
        let synced = try XCTUnwrap(base.lyrics)
        let plain = try XCTUnwrap(fixture("lyrics-plain").lyrics)
        let answers: [LyricsView] = [
            synced, plain, LyricsView(state: .notFound, lines: []), LyricsView(state: .failed, lines: []),
            LyricsView(state: .instrumental, lines: []), LyricsView(state: .noTrack, lines: []),
        ]
        for answer in answers {
            var vm = base
            vm.lyrics = LyricsView(state: .loading, lines: [])
            let lyrics = Lyrics(vm)
            let w = host(LyricsHost(lyrics: lyrics, model: model.primary), size: CGSize(width: 560, height: 220))
            spin(0.4)
            XCTAssertEqual(spinners(w), 1, "loading before \(answer.state)")
            vm.lyrics = answer
            lyrics.vm = vm
            spin(0.1)
            XCTAssertEqual(spinners(w), 0, "answered \(answer.state)")
        }
        // A new track while the last one was still loading: still one spinner, gone on its answer.
        var vm = base
        vm.lyrics = LyricsView(state: .loading, lines: [])
        let lyrics = Lyrics(vm)
        let w = host(LyricsHost(lyrics: lyrics, model: model.primary), size: CGSize(width: 560, height: 220))
        spin(0.4)
        vm.media?.title = "Another song"
        lyrics.vm = vm
        spin(0.4)
        XCTAssertEqual(spinners(w), 1)
        vm.lyrics = synced
        lyrics.vm = vm
        spin(0.1)
        XCTAssertEqual(spinners(w), 0)
        XCTAssertTrue(LyricsText.isLoading(nil), "no answer yet counts as loading")
        XCTAssertFalse(LyricsText.isLoading(.off))
    }

    /// Writes pictures of a few loading states when asked (`LITENOTCH_LOADING_PNG=<dir>`).
    func testPicturesOfLoadingStates() throws {
        guard let dir = ProcessInfo.processInfo.environment["LITENOTCH_LOADING_PNG"] else { throw XCTSkip("no folder") }
        let pages: [(String, AnyView)] = [
            ("pill", AnyView(TextPill(title: "Check for updates", height: NControl.small, loading: true) {})),
            ("row", AnyView(LoadingRow(label: "Loading more days"))),
            (
                "lyrics",
                AnyView(
                    VStack(alignment: .leading, spacing: NSpace.s) {
                        Spinner()
                        Text(verbatim: "Looking up lyrics\u{2026}").nfont(.heading).foregroundStyle(NT.text2)
                        Text(verbatim: "Asking lrclib.net.").nfont(.body).foregroundStyle(NT.text3)
                    })
            ),
            (
                "tile",
                AnyView(
                    HStack(spacing: NSpace.s) {
                        Spinner(size: .mini)
                        Text(verbatim: "Checking\u{2026}").nfont(.emphasis).foregroundStyle(NT.text1)
                    })
            ),
        ]
        for (name, view) in pages {
            let size = CGSize(width: 260, height: 90)
            let w = host(view.padding(NSpace.l).frame(width: size.width, height: size.height).background(NB.panel), size: size)
            w.appearance = NSAppearance(named: .darkAqua)
            spin(0.5)
            let v = try XCTUnwrap(w.contentView)
            let rep = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
