import XCTest

@testable import LiteNotchUI

final class SwipeTrackerTests: XCTestCase {
    private let p = CGPoint(x: 50, y: 60)

    private func run(_ moves: [(CGFloat, CGFloat)]) -> [SwipeTracker.Step] {
        var t = SwipeTracker()
        var steps: [SwipeTracker.Step] = []
        for (i, m) in moves.enumerated() {
            if let s = t.feed(dx: m.0, dy: m.1, phase: i == 0 ? .began : .changed, at: p) { steps.append(s) }
        }
        return steps
    }

    func testOneSwipeIsOneStepHoweverFarItGoes() {
        let steps = run(Array(repeating: (-10, 0), count: 30))
        XCTAssertEqual(steps, [.init(axis: .horizontal, forward: true)])
        XCTAssertEqual(run(Array(repeating: (10, 0), count: 5)), [.init(axis: .horizontal, forward: false)])
    }

    func testTheFirstMovementPicksTheAxis() {
        // Mostly down at first, then drifting sideways: stays vertical.
        let steps = run([(0, -6), (0, -6), (-20, -10), (-40, -20)])
        XCTAssertEqual(steps, [.init(axis: .vertical, forward: true, steep: false)])
    }

    func testAListScrolledDownAskewDoesNotTurnATab() {
        // More across than down at first, but not twice as much.
        XCTAssertEqual(run([(-6, -4), (-20, -15), (-30, -25)]), [.init(axis: .vertical, forward: true, steep: false)])
        XCTAssertEqual(run([(-8, -3), (-40, -5)]), [.init(axis: .horizontal, forward: true)])
    }

    func testASmallMoveDoesNothing() {
        XCTAssertEqual(run([(-5, 0), (-10, 0), (-10, 0)]), [])
    }

    func testLiftingStartsAnew() {
        var t = SwipeTracker()
        _ = t.feed(dx: -50, dy: 0, phase: .began, at: p)
        XCTAssertNil(t.feed(dx: -50, dy: 0, phase: .changed, at: p))
        _ = t.feed(dx: 0, dy: 0, phase: .ended, at: p)
        XCTAssertNotNil(t.feed(dx: -50, dy: 0, phase: .began, at: p))
    }

    func testMomentumAndTheWheelAreIgnored() {
        var t = SwipeTracker()
        XCTAssertNil(t.feed(dx: -100, dy: 0, phase: .ignored, at: p))
        XCTAssertNil(t.start)
    }
}

final class CardSwipeTests: XCTestCase {
    /// The panel holds its app weakly.
    private var models: [AppModel] = []

    private func panel(day: Bool = true, body: Bool = true, calendar: Bool = false, notes: Bool = false) throws -> PanelState {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/body.json")
        var v = try ViewModel.decode(Data(contentsOf: url))
        v.settings.day.homeCard = .auto
        v.day = day ? DayView(startMs: 0, endMs: 1, line: "") : nil
        v.settings.day.enabled = day
        if !body { v.body = nil }
        v.settings.calendar.enabled = calendar
        v.settings.notes.enabled = notes
        let model = AppModel(bridge: MockBridge())
        models.append(model)
        model.apply(v)
        let p = model.primary
        p.open()
        p.selectTab(.home)
        p.homeStackFrames[.day] = CGRect(x: 0, y: 0, width: 236, height: 150)
        return p
    }

    private let down = SwipeTracker.Step(axis: .vertical, forward: true)
    private let up = SwipeTracker.Step(axis: .vertical, forward: false)
    private let onCard = CGPoint(x: 100, y: 80)

    private func pages(_ p: PanelState) -> [TileKind] { StackPick.pages(.cardStack(), shown: p.homeShown) }

    func testPagesAreTheCardsWithSomethingToShow() throws {
        XCTAssertEqual(pages(try panel()), [.day, .body, .nowPlaying])
        XCTAssertEqual(pages(try panel(day: false)), [.body, .nowPlaying])
        XCTAssertEqual(pages(try panel(day: false, body: false)), [.nowPlaying])
    }

    func testUpAndDownOverTheCardMoveOnePageAndStopAtTheEnds() throws {
        let p = try panel()
        XCTAssertEqual(p.view?.settings.home.tiles.first, .cardStack(), "the old big card is the default's first stack")
        p.homeStackHeld[.day] = .day
        p.swiped(down, from: onCard)
        XCTAssertEqual(p.homeStackHeld[.day], .body)
        p.swiped(down, from: onCard)
        p.swiped(down, from: onCard)
        XCTAssertEqual(p.homeStackHeld[.day], .nowPlaying)
        p.swiped(up, from: CGPoint(x: 400, y: 80))
        XCTAssertEqual(p.homeStackHeld[.day], .nowPlaying, "up/down beside the card does nothing")
    }

    /// Reported wish (Dec 2026): every tile a stack; a swipe pages only the tile under it.
    func testASwipePagesOnlyTheStackUnderIt() throws {
        let p = try panel()
        var vm = try XCTUnwrap(p.view)
        vm.settings.home.tiles = [.cardStack(), HomeTile([.timer, .awake], .wide)]
        p.app?.apply(vm)
        p.homeStackFrames[.timer] = CGRect(x: 250, y: 0, width: 236, height: 70)
        p.swiped(down, from: CGPoint(x: 300, y: 30))
        XCTAssertEqual(p.homeStackHeld[.timer], .awake)
        XCTAssertNil(p.homeStackHeld[.day], "the big stack beside it stays")
        p.homeStackHeld[.day] = .day
        p.swiped(down, from: onCard)
        XCTAssertEqual(p.homeStackHeld[.day], .body)
        XCTAssertEqual(p.homeStackHeld[.timer], .awake)
    }

    /// Reported (Dec 2026): after editing a stack it sometimes took no swipe.
    /// The old copy of the stack left after the new one had reported its frame.
    func testAStackLeavingLateKeepsTheNewCopysFrame() throws {
        let p = try panel()
        let old = UUID()
        let new = UUID()
        p.reportStackFrame(.day, CGRect(x: 0, y: 0, width: 236, height: 150), owner: old)
        p.reportStackFrame(.day, CGRect(x: 0, y: 0, width: 236, height: 150), owner: new)
        p.dropStackFrame(.day, owner: old)
        p.homeStackHeld[.day] = .day
        p.swiped(down, from: onCard)
        XCTAssertEqual(p.homeStackHeld[.day], .body)
        p.dropStackFrame(.day, owner: new)
        XCTAssertNil(p.homeStackFrames[.day])
    }

    func testTheSlideFollowsTheDirection() throws {
        let p = try panel()
        p.showStack(.day, .body, forward: true)
        XCTAssertTrue(p.homeCardForward)
        XCTAssertEqual(p.homeStackHeld[.day], .body)
        p.showStack(.day, .day, forward: false)
        XCTAssertFalse(p.homeCardForward, "set first, the change follows a moment later")
        let done = expectation(description: "changed")
        DispatchQueue.main.async {
            XCTAssertEqual(p.homeStackHeld[.day], .day)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testTheChoiceHoldsUntilThePanelCloses() throws {
        let p = try panel()
        p.showStack(.day, .body, forward: true)
        let vm = try XCTUnwrap(p.view)
        // Auto alone would show the day (the gauges are full).
        XCTAssertEqual(bigCard(vm, nowMs: 0), .day)
        XCTAssertEqual(bigCard(vm, nowMs: 0, held: p.homeStackHeld[.day]), .body)
        p.setHome { $0.raise(0, .nowPlaying) }
        XCTAssertTrue(p.homeStackHeld.isEmpty, "an edit can change the stack's first card, its key")
        p.showStack(.day, .body, forward: true)
        p.close()
        XCTAssertTrue(p.homeStackHeld.isEmpty)
    }

    func testALayoutPickCanBeUndoneUntilDone() throws {
        let p = try panel()
        let before = try XCTUnwrap(p.view).settings.home.tiles
        p.editHome()
        p.applyHomeLayout(before == HomeConfig.default.tiles ? .cards : .classic)
        XCTAssertEqual(p.homeUndo, before)
        p.homeStackEdit = .day
        p.endHomeEdit()
        XCTAssertNil(p.homeUndo)
        XCTAssertNil(p.homeStackEdit)
        p.applyHomeLayout(.custom)
        XCTAssertNil(p.homeUndo, "Custom replaces nothing")
    }

    func testAHeldCardWithNothingToShowGivesWay() throws {
        let vm = try XCTUnwrap(try panel(body: false).view)
        XCTAssertEqual(bigCard(vm, nowMs: 0, held: .body), .day)
    }

    func testLeftAndRightMoveOneTabInTheBarsOrder() throws {
        let p = try panel()
        let left = SwipeTracker.Step(axis: .horizontal, forward: false)
        let right = SwipeTracker.Step(axis: .horizontal, forward: true)
        p.swiped(left, from: onCard)
        XCTAssertEqual(p.tab, .settings, "back from Home is Settings, the far right")
        p.swiped(right, from: nil)
        XCTAssertEqual(p.tab, .home)
        p.swiped(right, from: nil)
        XCTAssertEqual(p.tab, .music)
        p.selectTab(.agents)
        p.swiped(right, from: nil)
        XCTAssertEqual(p.tab, .inbox, "past the notch to the right side")
        p.selectTab(.settings)
        p.swiped(right, from: nil)
        XCTAssertEqual(p.tab, .home, "and on from Settings is Home")
    }

    func testASidewaysSwipeOverTheCalendarsScrollingDateStripScrollsItInstead() throws {
        let p = try panel(calendar: true)
        p.selectTab(.calendar)
        p.calendarStripFrame = CGRect(x: 100, y: 10, width: 200, height: 30)
        let right = SwipeTracker.Step(axis: .horizontal, forward: true)
        p.swiped(right, from: CGPoint(x: 150, y: 20))
        XCTAssertEqual(p.tab, .calendar, "over the strip the tab stays")
        p.swiped(right, from: CGPoint(x: 150, y: 100))
        XCTAssertNotEqual(p.tab, .calendar, "below it the tab turns as anywhere else")
        p.selectTab(.home)
        p.swiped(right, from: CGPoint(x: 150, y: 20))
        XCTAssertEqual(p.tab, .music, "a stale strip frame matters on the Calendar tab only")
    }

    func testNothingTurnsWhileTypingOrClosed() throws {
        let p = try panel()
        p.fieldHasKeys = { true }
        p.requestKeyboard(true)
        p.swiped(.init(axis: .horizontal, forward: true), from: nil)
        XCTAssertEqual(p.tab, .home)
        p.requestKeyboard(false)
        p.close()
        p.swiped(.init(axis: .horizontal, forward: true), from: nil)
        XCTAssertEqual(p.tab, .home)
    }

    /// Reported Dec 2026: with the keys taken (shortcut or click) swipes still turn tabs.
    func testSwipesWorkWhileThePanelHasTheKeys() throws {
        let p = try panel()
        p.fieldHasKeys = { false }
        p.openByKeys()
        XCTAssertTrue(p.keyboardRequested)
        p.swiped(.init(axis: .horizontal, forward: true), from: nil)
        XCTAssertNotEqual(p.tab, .home)
    }

    /// Reported wish (Dec 2026): up/down switches Timer's and Agents' panes.
    func testUpAndDownSwitchTimerPanesAndStopAtTheEnds() throws {
        let p = try panel()
        p.selectTab(.timer)
        p.timerPane = .focus
        p.swiped(down, from: nil)
        XCTAssertEqual(p.timerPane, .meeting)
        p.swiped(down, from: nil)
        p.swiped(down, from: nil)
        XCTAssertEqual(p.timerPane, .countdown, "stops at the last")
        XCTAssertTrue(p.paneForward)
    }

    func testAListThatCanStillScrollKeepsThePaneUnlessOverTheDots() throws {
        let p = try panel()
        p.selectTab(.agents)
        p.agentsPane = .sessions
        p.paneFrame = CGRect(x: 0, y: 40, width: 400, height: 170)
        p.swiped(down, from: CGPoint(x: 100, y: 100), room: .init(forward: true))
        XCTAssertEqual(p.agentsPane, .sessions, "the list scrolls on")
        p.swiped(down, from: CGPoint(x: 100, y: 100), room: .init(back: true))
        XCTAssertEqual(p.agentsPane, .usage, "at its end the next gesture switches")
        p.agentsPane = .sessions
        p.swiped(down, from: CGPoint(x: 404, y: 100), room: .init(forward: true))
        XCTAssertEqual(p.agentsPane, .usage, "over the dots it always switches")
    }

    func testAnAskewSwipeOrAnOpenSessionKeepsThePane() throws {
        let p = try panel()
        p.selectTab(.timer)
        p.timerPane = .focus
        p.swiped(.init(axis: .vertical, forward: true, steep: false), from: nil)
        XCTAssertEqual(p.timerPane, .focus)
        XCTAssertNil(PaneRail<TimerPane>.step(TimerPane.allCases, .focus, forward: false))
    }

    func testUtilityPanesFollowWhatThereIsToShow() {
        XCTAssertEqual(UtilityPane.shown(audio: true, builds: true, mixer: true, eq: true), UtilityPane.allCases)
        XCTAssertFalse(UtilityPane.shown(audio: true, builds: true, mixer: true).contains(.eq), "no equalizer, no page")
        XCTAssertFalse(UtilityPane.shown(audio: true, builds: true).contains(.mixer), "no mixer, no page")
        XCTAssertEqual(UtilityPane.shown(audio: false, builds: false), [.overview, .disk, .updates, .clean, .downloads, .ports])
        XCTAssertEqual(UtilityPane.shown(audio: false, builds: true).first, .overview, "Overview always leads")
        XCTAssertEqual(UtilityPane.shown(audio: true, builds: false)[1], .audio, "sound right after Overview")
        XCTAssertEqual(UtilityPane.current(.builds, in: [.overview, .disk]), .overview, "a page turned off gives way to Overview")
        XCTAssertEqual(UtilityPane.current(.updates, in: [.overview, .updates]), .updates)
        XCTAssertEqual(UtilityPane.current(.audio, in: []), .overview, "nothing shown at all")
        XCTAssertEqual(Set(UtilityPane.allCases.map(UtilityPane.title)).count, UtilityPane.allCases.count, "each named apart")
        XCTAssertEqual(Set(UtilityPane.allCases.map(\.symbol)).count, UtilityPane.allCases.count, "each drawn apart")
    }

    /// Utilities steps Overview, then each utility in the sidebar's order; stops at both ends.
    @MainActor func testUpAndDownStepUtilitiesAndStopAtTheEnds() throws {
        let p = try panel()
        var v = try XCTUnwrap(p.view)
        v.settings.mac.enabled = true
        v.settings.mac.buildFolders = false
        p.app?.apply(v)
        p.selectTab(.mac)
        XCTAssertEqual(p.utilityPanes, [.overview, .disk, .updates, .clean, .downloads, .ports], "no audio, no build folders")
        XCTAssertEqual(p.utilityPane, .overview, "opens on Overview")
        XCTAssertFalse(p.stepSubPage(forward: false), "nothing above Overview")
        p.swiped(down, from: nil)
        XCTAssertEqual(p.utilityPane, .disk)
        p.pagePressed(1)
        p.pagePressed(1)
        XCTAssertEqual(p.utilityPane, .clean)
        p.utilityPane = .ports
        XCTAssertFalse(p.stepSubPage(forward: true), "the last stops, no wrap")
        p.swiped(up, from: nil)
        settle()
        XCTAssertEqual(p.utilityPane, .downloads)
        XCTAssertFalse(p.paneForward)
        // Build folders turned on: between Downloads and ports.
        v.settings.mac.buildFolders = true
        p.app?.apply(v)
        XCTAssertTrue(p.stepSubPage(forward: true))
        settle()
        XCTAssertEqual(p.utilityPane, .builds)
        // Turned off again while shown: the step starts from Overview.
        v.settings.mac.buildFolders = false
        p.app?.apply(v)
        XCTAssertTrue(p.stepSubPage(forward: true))
        XCTAssertEqual(p.utilityPane, .disk)
        // Sound devices read: Sound comes right after Overview.
        p.app?.audio = AudioDevices(system: StandInAudio(), report: { _ in })
        XCTAssertEqual(p.utilityPanes[1], .audio)
        p.utilityPane = .disk
        p.pagePressed(-1)
        settle()
        XCTAssertEqual(p.utilityPane, .audio)
        // Closing the panel starts over on Overview.
        p.close()
        XCTAssertEqual(p.utilityPane, .overview)
    }

    /// A swipe that began over the sidebar only scrolls it.
    @MainActor func testASwipeOverTheUtilitiesSidebarOnlyScrolls() throws {
        let p = try panel()
        var v = try XCTUnwrap(p.view)
        v.settings.mac.enabled = true
        p.app?.apply(v)
        p.selectTab(.mac)
        p.utilityPane = .disk
        p.utilitySidebarFrame = CGRect(x: 0, y: 0, width: 146, height: 200)
        p.swiped(down, from: CGPoint(x: 20, y: 20))
        XCTAssertEqual(p.utilityPane, .disk)
        p.swiped(down, from: CGPoint(x: 300, y: 20))
        XCTAssertEqual(p.utilityPane, .updates, "beside it, it steps")
    }

    /// A change of direction slides a run-loop turn later (`PanelState.showPane`).
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    func testUtilitiesDoNotStepWhenOffOrOnHomebrewsPage() throws {
        let p = try panel()
        var v = try XCTUnwrap(p.view)
        v.settings.mac.enabled = false
        p.app?.apply(v)
        p.selectTab(.mac)
        p.utilityPane = .disk
        XCTAssertFalse(p.stepSubPage(forward: true), "Utilities is off")
        v.settings.mac.enabled = true
        p.app?.apply(v)
        p.macPage = .brew
        XCTAssertFalse(p.stepSubPage(forward: true), "a list page opened from a pane")
        XCTAssertEqual(p.utilityPane, .disk)
        p.macPage = .main
        p.swiped(.init(axis: .vertical, forward: true, steep: false), from: nil)
        XCTAssertEqual(p.utilityPane, .disk, "askew")
    }

    /// ⌥↓ ⌥↑ step the same sub-pages as a swipe; plain ← → still change tab.
    func testOptionArrowsStepSubPages() throws {
        let p = try panel()
        p.selectTab(.agents)
        p.agentsPane = .sessions
        p.pagePressed(1)
        XCTAssertEqual(p.agentsPane, .usage)
        XCTAssertEqual(p.tab, .agents)
        p.selectTab(.home)
        XCTAssertFalse(p.stepSubPage(forward: true), "Home has no sub-pages")
        p.selectTab(.wellness)
        p.pagePressed(1)
        XCTAssertTrue(p.wellnessNumbers)
    }

    /// Wellness steps Overview, then each listed topic, like Utilities' panes:
    /// only past a list's end, never from its sidebar, stopping at the ends.
    func testWellnessSwipesStepOverviewThenEachListedTopic() throws {
        let p = try panel()
        p.selectTab(.wellness)
        p.wellnessTopics = [.screen, .breaks, .run]
        p.swiped(up, from: nil)
        XCTAssertFalse(p.wellnessNumbers, "nothing above Overview")
        p.swiped(down, from: nil)
        XCTAssertTrue(p.wellnessNumbers)
        XCTAssertEqual(p.wellnessTopic, .screen, "the first topic listed")
        p.swiped(down, from: nil)
        XCTAssertEqual(p.wellnessTopic, .breaks, "hidden topics (wander) are skipped")
        p.swiped(down, from: nil, room: .init(forward: true))
        XCTAssertEqual(p.wellnessTopic, .breaks, "the page can still scroll down")
        p.wellnessSidebarFrame = CGRect(x: 0, y: 0, width: 100, height: 200)
        p.swiped(down, from: CGPoint(x: 20, y: 20))
        XCTAssertEqual(p.wellnessTopic, .breaks, "over the sidebar it only scrolls")
        p.swiped(down, from: CGPoint(x: 300, y: 20))
        XCTAssertEqual(p.wellnessTopic, .run)
        p.swiped(down, from: nil)
        XCTAssertEqual(p.wellnessTopic, .run, "nothing below the last")
        p.swiped(up, from: nil)
        settle()
        XCTAssertEqual(p.wellnessTopic, .breaks)
        p.pagePressed(-1)
        settle()
        XCTAssertEqual(p.wellnessTopic, .screen, "⌥↑ the same order")
        p.pagePressed(-1)
        XCTAssertFalse(p.wellnessNumbers, "up from the first is Overview")
    }

    /// Settings steps through its sections in the sidebar's order the same way.
    func testSettingsSwipesStepTheSections() throws {
        let p = try panel()
        p.selectTab(.settings)
        let all = SettingsSection.allCases
        p.swiped(up, from: nil)
        XCTAssertEqual(p.settingsSection, all[0], "nothing above the first")
        p.swiped(down, from: nil)
        XCTAssertEqual(p.settingsSection, all[1])
        p.swiped(down, from: nil, room: .init(forward: true))
        XCTAssertEqual(p.settingsSection, all[1], "the pane can still scroll down")
        p.swiped(up, from: nil, room: .init(back: true))
        XCTAssertEqual(p.settingsSection, all[1], "nor up")
        p.settingsSidebarFrame = CGRect(x: 0, y: 0, width: 120, height: 200)
        p.swiped(down, from: CGPoint(x: 20, y: 20))
        XCTAssertEqual(p.settingsSection, all[1], "over the sidebar it only scrolls")
        p.settingsFocus = "x"
        p.swiped(down, from: CGPoint(x: 300, y: 20))
        XCTAssertEqual(p.settingsSection, all[2])
        XCTAssertNil(p.settingsFocus)
        p.swiped(up, from: CGPoint(x: 300, y: 20))
        settle()
        XCTAssertEqual(p.settingsSection, all[1])
        p.pagePressed(1)
        settle()
        XCTAssertEqual(p.settingsSection, all[2], "⌥↓ the same order")
        p.settingsSection = all.last!
        p.swiped(down, from: nil)
        XCTAssertEqual(p.settingsSection, all.last, "nothing below the last")
    }
}
