import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// The guided tour: its steps, what moves it on, what it keeps, and that it
/// fits and draws in all four layouts.
@MainActor
final class TourTests: XCTestCase {
    private var suites: [String] = []
    private var keep: [AppModel] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        keep.removeAll()
    }

    private func defaults() throws -> UserDefaults {
        let name = "litenotch-tour-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func app(_ fixtureName: String = "idle", _ change: (inout ViewModel) -> Void = { _ in }) throws -> (
        AppModel, MockBridge
    ) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture(fixtureName)
        change(&vm)
        model.apply(vm)
        keep.append(model)
        return (model, bridge)
    }

    private func spin(until done: () -> Bool, timeout: TimeInterval = 5) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: The state machine

    /// The event that finishes each step, in order.
    private let detections: [(TourStep, TourEvent)] = [
        (.open, .opened), (.tabs, .tab(.music)), (.subPages, .subPage), (.keys, .keysShown),
        (.focus, .focusRunning), (.shelf, .fileDropped), (.music, .lyrics), (.agents, .demoAnswered),
        (.settings, .tab(.settings)),
    ]

    func testEachDetectionMovesToTheNextStepAndTheLastNeedsFinish() {
        var t = Tour()
        for (step, event) in detections {
            XCTAssertEqual(t.step, step)
            XCTAssertTrue(t.handle(event), "\(step)")
        }
        XCTAssertEqual(t.step, .done)
        XCTAssertFalse(t.handle(.opened), "nothing is detected on the last card")
        XCTAssertFalse(t.next(), "Next on the last card ends the tour")
    }

    func testEventsOutOfOrderOrTwiceChangeNothing() {
        var t = Tour(step: .keys)
        for e in [TourEvent.opened, .tab(.timer), .subPage, .focusRunning, .lyrics, .demoAnswered, .fileDropped] {
            XCTAssertFalse(t.handle(e), "\(e)")
            XCTAssertEqual(t.step, .keys)
        }
        XCTAssertTrue(t.handle(.keysShown))
        XCTAssertFalse(t.handle(.keysShown), "the same event twice moves once")
        XCTAssertEqual(t.step, .focus)
        // Settings asks for Settings itself, not any tab.
        var s = Tour(step: .settings)
        XCTAssertFalse(s.handle(.tab(.timer)))
        XCTAssertTrue(s.handle(.tab(.settings)))
    }

    func testBackStopsAtTheFirstStep() {
        var t = Tour(step: .tabs)
        t.back()
        XCTAssertEqual(t.step, .open)
        t.back()
        XCTAssertEqual(t.step, .open)
    }

    func testAFeatureThatIsOffOffersTurnOnOrSkipAndNoNext() throws {
        var vm = try fixture("idle")
        vm.settings.shelf.enabled = false
        vm.settings.media.enabled = false
        XCTAssertTrue(Tour.featureOff(.shelf, vm))
        XCTAssertTrue(Tour.featureOff(.music, vm))
        XCTAssertFalse(Tour.offersNext(.music, vm))
        XCTAssertTrue(Tour.line(.shelf, hasNotch: true, vm: vm).contains("It is off"))
        vm.settings.shelf.enabled = true
        XCTAssertFalse(Tour.featureOff(.shelf, vm))
        XCTAssertFalse(Tour.offersNext(.shelf, vm), "a drop can be seen, so no Next")
        XCTAssertFalse(Tour.featureOff(.focus, vm))
    }

    func testOnlyUndetectableStepsOfferNext() throws {
        let idle = try fixture("idle")
        let media = try fixture("media")
        for step in TourStep.allCases where step != .done && step != .music {
            XCTAssertFalse(Tour.offersNext(step, idle), "\(step)")
        }
        XCTAssertTrue(Tour.offersNext(.done, idle))
        XCTAssertTrue(Tour.offersNext(.music, idle), "nothing plays, so lyrics cannot be opened")
        XCTAssertFalse(Tour.offersNext(.music, media))
    }

    // MARK: AppModel: first run, resume, skip, restart

    func testTheFirstLaunchOpensThePanelAndStartsTheTourOnce() throws {
        let d = try defaults()
        let (a, _) = try app()
        a.primary.selectTab(.timer)
        a.welcomeIfFirstRun(defaults: d, after: 0)
        spin { a.tour != nil }
        XCTAssertEqual(a.tour?.step, .open, "the launch's own open is not step one")
        XCTAssertTrue(a.primary.expanded)
        XCTAssertEqual(a.primary.tab, .home)

        // Second launch after finishing: nothing.
        a.tourSkip()
        let (b, _) = try app()
        b.welcomeIfFirstRun(defaults: d, after: 0)
        spin(until: { false }, timeout: 0.1)
        XCTAssertNil(b.tour)
        XCTAssertFalse(b.primary.expanded)
    }

    func testATourLeftMidwayResumesOnItsStepWithoutOpening() throws {
        let d = try defaults()
        let (a, _) = try app()
        a.startTour(on: a.primary, defaults: d)
        a.tourEvent(.opened)
        a.tourEvent(.tab(.timer))
        XCTAssertEqual(a.tour?.step, .subPages)

        let (b, _) = try app()
        b.welcomeIfFirstRun(defaults: d, after: 0)
        XCTAssertEqual(b.tour?.step, .subPages)
        spin(until: { false }, timeout: 0.1)
        XCTAssertFalse(b.primary.expanded, "resuming does not open the panel")
    }

    func testClosingThePanelPausesAndReopeningResumes() throws {
        let d = try defaults()
        let (a, _) = try app()
        let p = a.primary
        a.startTour(on: p, defaults: d)
        XCTAssertTrue(p.expanded)
        XCTAssertEqual(a.tour?.step, .open)
        p.close()
        XCTAssertEqual(a.tour?.step, .open, "closing alone is not done")
        p.open()
        XCTAssertEqual(a.tour?.step, .tabs)
        p.close()
        p.open()
        XCTAssertEqual(a.tour?.step, .tabs, "a later open does not skip a step")
    }

    func testSkipEndsItForGoodAndSettingsStartsItAgain() throws {
        let d = try defaults()
        let (a, _) = try app()
        a.startTour(on: a.primary, defaults: d)
        a.tourSkip()
        XCTAssertNil(a.tour)
        XCTAssertTrue(d.bool(forKey: AppModel.tourOverKey))
        XCTAssertNil(d.string(forKey: AppModel.tourStepKey))

        let (b, _) = try app()
        b.welcomeIfFirstRun(defaults: d, after: 0)
        XCTAssertNil(b.tour, "skipped is remembered")
        b.startTour(on: b.primary, defaults: d)
        XCTAssertEqual(b.tour?.step, .open)
        XCTAssertFalse(d.bool(forKey: AppModel.tourOverKey))
    }

    func testFinishingIsRemembered() throws {
        let d = try defaults()
        let (a, _) = try app()
        a.startTour(on: a.primary, defaults: d)
        for _ in 0..<(Tour.steps.count - 1) { a.tourNext() }
        XCTAssertEqual(a.tour?.step, .done)
        a.tourBack()
        XCTAssertEqual(a.tour?.step, .settings)
        a.tourNext()
        a.tourNext()
        XCTAssertNil(a.tour)
        XCTAssertTrue(d.bool(forKey: AppModel.tourOverKey))
    }

    func testABenchmarkRunNeverStartsTheTour() throws {
        // The app starts it only outside a benchmark run.
        let main = fixtureDir.deletingLastPathComponent().appendingPathComponent("Sources/LiteNotch/main.swift")
        let text = try String(contentsOf: main, encoding: .utf8)
        XCTAssertTrue(text.contains("if !Bench.enabled { model.welcomeIfFirstRun() }"))
        XCTAssertEqual(text.components(separatedBy: "welcomeIfFirstRun").count, 2, "called in one place only")
        XCTAssertFalse(text.contains("startTour"))
    }

    // MARK: Detection through the panel

    func testThePanelDetectsEachStep() throws {
        let d = try defaults()
        let (a, _) = try app("idle") { $0.settings.shelf.enabled = true }
        let p = a.primary
        a.startTour(on: p, defaults: d)
        p.close()
        p.open()
        XCTAssertEqual(a.tour?.step, .tabs)
        p.arrowPressed(1)
        XCTAssertEqual(a.tour?.step, .subPages)
        p.selectTab(.timer)
        p.timerPane = .countdown
        XCTAssertEqual(a.tour?.step, .keys)
        XCTAssertTrue(p.pageKey(.help), "? shows the keys")
        XCTAssertEqual(a.tour?.step, .focus)
        a.apply(try fixture("pomodoro"))
        XCTAssertEqual(a.tour?.step, .shelf)
        a.tourEvent(.fileDropped)
        XCTAssertEqual(a.tour?.step, .music)
        p.setLyrics(true)
        XCTAssertEqual(a.tour?.step, .agents)
        a.tourEvent(.demoAnswered)
        XCTAssertEqual(a.tour?.step, .settings)
        p.selectTab(.settings)
        XCTAssertEqual(a.tour?.step, .done)
        p.setLyrics(false)
    }

    func testTheDemoApprovalNeverReachesTheCoreOrDisk() throws {
        let d = try defaults()
        let (a, bridge) = try app()
        let before = bridge.sent.count
        a.startTour(on: a.primary, defaults: d)
        while a.tour?.step != .agents { a.tourNext() }
        a.tourEvent(.demoAnswered)
        XCTAssertEqual(a.tour?.step, .settings)
        let sent = bridge.sentObjects.dropFirst(before).compactMap { $0["cmd"] as? String }
        XCTAssertFalse(sent.contains { $0.hasPrefix("agent") }, "\(sent)")
        XCTAssertTrue(a.view?.agents.pending.isEmpty ?? true)
        XCTAssertTrue(a.view?.agents.sessions.isEmpty ?? true)
        // Only the tour's own two keys and the first-run flag are written.
        let keys = Set(d.dictionaryRepresentation().keys).intersection([
            AppModel.tourStepKey, AppModel.tourOverKey, AppModel.welcomedKey,
        ])
        XCTAssertEqual(keys, [AppModel.tourStepKey, AppModel.welcomedKey])
    }

    // MARK: Fits and draws

    /// The room a tab has (`OverflowTests.room`).
    private var room: CGSize {
        let header = max(
            NotchGeometry.fallbackSize.height, NotchGeometry.islandHeaderHeight - NotchGeometry.islandHeaderTop)
        return CGSize(
            width: NotchGeometry.expandedSize.width - 2 * (NotchGeometry.expandedEar + 14),
            height: NotchGeometry.expandedSize.height - header - 8 - 20)
    }

    func testEveryCardFitsThePanel() throws {
        for name in ["idle", "media"] {
            for off in [false, true] {
                let (a, _) = try app(name) {
                    $0.settings.shelf.enabled = !off
                    $0.settings.media.enabled = !off
                }
                for step in TourStep.allCases {
                    for hasNotch in [true, false] {
                        a.primary.hasNotch = hasNotch
                        let card = TourCard(tour: Tour(step: step), vm: a.view, model: a.primary)
                        let size = NSHostingController(rootView: card.fixedSize()).sizeThatFits(in: room)
                        XCTAssertLessThanOrEqual(size.height, room.height, "\(name) \(step) off \(off)")
                        XCTAssertLessThanOrEqual(size.width, TourCard.width + 0.5, "\(name) \(step) off \(off)")
                    }
                }
            }
        }
    }

    /// Every step over the open panel in Attached and Island, with and
    /// without a notch. With `LITENOTCH_TOUR_PNG=<dir>` each is also written there.
    func testEveryStepDrawsInAllFourLayouts() throws {
        let out = ProcessInfo.processInfo.environment["LITENOTCH_TOUR_PNG"].map { URL(fileURLWithPath: $0) }
        let size = CGSize(width: 700, height: 330)
        for island in [false, true] {
            for hasNotch in [true, false] {
                let d = try defaults()
                let (a, bridge) = try app("media") {
                    $0.settings.appearance.notchStyle = island ? .island : .attached
                    $0.settings.shelf.enabled = false
                }
                let p = a.primary
                p.hasNotch = hasNotch
                a.startTour(on: p, defaults: d)
                let sentBefore = bridge.sent.count
                for step in TourStep.allCases {
                    // On the page the step is about, where no tab change answers it.
                    p.tab = [.subPages: .timer, .focus: .timer, .music: .music][step] ?? .home
                    XCTAssertEqual(a.tour?.step, step)
                    let renderer = ImageRenderer(content: NotchRootView(model: p).frame(width: size.width, height: size.height))
                    renderer.scale = out == nil ? 1 : 2
                    let image = try XCTUnwrap(renderer.nsImage, "\(step)")
                    if let out, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                        let png = rep.representation(using: .png, properties: [:])
                    {
                        let name = "\(island ? "island" : "attached")-\(hasNotch ? "notch" : "nonotch")-\(step.rawValue).png"
                        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                        try png.write(to: out.appendingPathComponent(name))
                    }
                    a.tourNext()
                }
                XCTAssertEqual(bridge.sent.count, sentBefore, "drawing the tour sends nothing")
            }
        }
    }
}
