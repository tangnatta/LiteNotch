import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

final class WellnessModelTests: XCTestCase {
    func testScreenTimeNeverPassesTheDayAndTheWeekEndsOnTodayLive() {
        let day = 1_000_000_000
        var w = WellnessView(
            dayMs: day, screenMs: 3_600_000, screenSinceMs: day, presence: [],
            series: [WellnessSeries(metric: "screen", values: [nil, 100, 200, 300, 400, 500, 600, 700, 0])])
        // Counting since the day began, read 3 days later: one day at most.
        XCTAssertEqual(WellnessText.screenMs(w, nowMs: day + 3 * 86_400_000), 86_400_000)
        // Ten minutes in: the counted hour cannot pass the ten minutes.
        XCTAssertEqual(WellnessText.screenMs(w, nowMs: day + 600_000), 600_000)
        w.screenSinceMs = nil
        let week = WellnessText.screenWeek(w, nowMs: day + 7_200_000)
        XCTAssertEqual(week, [200, 300, 400, 500, 600, 700, 60])
    }

    func testHomesWellnessTileShowsOnlyWhileWellnessIsOn() throws {
        var vm = try fixture("wellness")
        XCTAssertTrue(TileKind.wellness.shows(vm))
        XCTAssertEqual(HomeConfig.sizes(.wellness), [.small, .wide, .strip])
        vm.settings.wellness.enabled = false
        XCTAssertEqual(TileKind.wellness.needs(vm.settings), "Wellness")
        vm.wellness = nil
        XCTAssertFalse(TileKind.wellness.shows(vm))
    }

    func testTheCoresWellnessDecodes() throws {
        let vm = try fixture("wellness")
        let w = try XCTUnwrap(vm.wellness)
        XCTAssertEqual(
            w.series.map(\.metric),
            [
                "screen", "breaks", "water", "stretch", "switches", "decisions", "agent_run", "agent_alone", "agent_time",
                "agent_output", "agent_commits",
            ])
        XCTAssertTrue(w.series.allSatisfy { $0.values.count == 14 })
        XCTAssertNil(w.series[0].values[3], "a day not seen is not 0")
        XCTAssertEqual(vm.wellnessKept, 13)
        XCTAssertTrue(vm.settings.wellness.enabled)
        let off = try fixture("idle")
        XCTAssertNil(off.wellness)
        XCTAssertFalse(off.settings.wellness.enabled)
        let day = try XCTUnwrap(try fixture("wellness-wander").wellness).presence
        XCTAssertEqual(day.map(\.state), [.here, .here, .away, .here, .here, .away, .here], "ran empty twice")
        XCTAssertEqual(w.presence, [], "wander off")
    }
}

/// The wellness views drawn off-screen, as `OffscreenViewTests` does:
/// each must come out the size it was given.
@MainActor
final class WellnessViewTests: XCTestCase {
    private var keep: [AppModel] = []

    private func draw<V: View>(_ view: V, _ what: String, size: CGSize, file: StaticString = #filePath, line: UInt = #line) {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        XCTAssertEqual(renderer.nsImage?.size, size, what, file: file, line: line)
    }

    private func panel(_ name: String) throws -> (ViewModel, PanelState, MockBridge) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        let vm = try fixture(name)
        model.apply(vm)
        keep.append(model)
        return (vm, model.primary, bridge)
    }

    func testTheWellnessPageIsInTheBarOnlyWhileWellnessIsOn() throws {
        let (_, p, _) = try panel("wellness")
        XCTAssertEqual(TabBar.pages(p.view?.settings).last, .wellness, "appended, so nobody's bar order changes")
        let (_, off, _) = try panel("idle")
        XCTAssertFalse(off.swipeTabs.contains(.wellness))
    }

    func testSwipeDownOpensAllNumbersAndUpComesBack() throws {
        let (_, p, _) = try panel("wellness")
        let down = SwipeTracker.Step(axis: .vertical, forward: true)
        let up = SwipeTracker.Step(axis: .vertical, forward: false)
        p.open()
        p.selectTab(.wellness)
        p.swiped(up, from: nil)
        XCTAssertFalse(p.wellnessNumbers, "nothing above Overview")
        p.swiped(SwipeTracker.Step(axis: .vertical, forward: true, steep: false), from: nil)
        XCTAssertFalse(p.wellnessNumbers, "a sideways swipe gone askew")
        p.swiped(down, from: nil)
        XCTAssertTrue(p.wellnessNumbers)
        p.wellnessSidebarFrame = CGRect(x: 0, y: 0, width: 100, height: 100)
        p.swiped(up, from: CGPoint(x: 50, y: 50))
        XCTAssertTrue(p.wellnessNumbers, "over the sidebar a swipe only scrolls the list")
        p.swiped(up, from: CGPoint(x: 300, y: 50))
        XCTAssertFalse(p.wellnessNumbers)
        p.showWellness(numbers: true, topic: .commits)
        XCTAssertEqual(p.wellnessTopic, .commits)
        p.close()
        XCTAssertFalse(p.wellnessNumbers, "closing the panel starts over on Overview")
    }

    func testBothPagesDraw() throws {
        let size = CGSize(width: 552, height: 220)
        for connected in [true, false] {
            for few in [false, true] {
                for snapshot in [false, true] {
                    var (vm, p, _) = try panel(few ? "wellness" : "wellness-wander")
                    if !connected { vm.agents.hooksInstalled = false; vm.agents.connectors = [] }
                    if few { vm.body = nil }
                    let tab = {
                        WellnessTab(vm: vm, model: p).environment(\.isSnapshot, snapshot)
                    }
                    draw(tab(), "Overview, \(connected) \(few)", size: size)
                    p.wellnessNumbers = true
                    for t in WellnessTopic.allCases {
                        p.wellnessTopic = t
                        draw(tab(), "\(t), \(connected) \(few)", size: size)
                    }
                }
            }
        }
        var off = try fixture("idle")
        off.wellness = nil
        let (_, p, _) = try panel("idle")
        draw(WellnessTab(vm: off, model: p).environment(\.isSnapshot, true), "off", size: size)
    }

}

/// The rules and words of the two pages.
final class WellnessPagesTests: XCTestCase {
    private func fact(_ t: WellnessTopic, _ today: Double?, usual: Double? = 10, days: Int = 6) -> WellnessFact {
        WellnessFact(topic: t, values: [usual, today], usual: usual, days: days)
    }
    private func badge(_ f: WellnessFact, at part: WellnessPages.Part = .late) -> String { WellnessPages.say(f, at: part).badge }

    func testABadgeFollowsTheDistanceFromTheUsual() {
        XCTAssertEqual(badge(fact(.breaks, 13)), "Break champion")
        XCTAssertEqual(badge(fact(.breaks, 12.9)), "Nice pacing")
        XCTAssertEqual(badge(fact(.breaks, 7)), "+3 for the set")
        XCTAssertEqual(badge(fact(.breaks, 0)), "First one\u{2019}s on us")
        XCTAssertEqual(
            WellnessPages.say(fact(.decisions, 51), at: .late).line, "51 calls today! Batch the next few and treat your brain.")
        XCTAssertEqual(WellnessPages.say(fact(.screen, 5), at: .late).delta, -50)
    }

    func testEarlyInTheDayAndTheFirstDaysCompareNothing() {
        XCTAssertEqual(badge(fact(.breaks, 1), at: .early), "Warming up")
        XCTAssertEqual(badge(fact(.breaks, 20), at: .early), "Break champion", "good news is never early")
        XCTAssertEqual(badge(fact(.breaks, 20, days: 4)), "Nice to meet you")
        XCTAssertEqual(badge(fact(.wander, 10, usual: nil, days: 0), at: .early), "Wander o\u{2019}clock")
        let h = 3_600_000
        XCTAssertEqual(WellnessPages.part(12 * h - 1, dayMs: 0), .early, "14:59")
        XCTAssertEqual(WellnessPages.part(18 * h - 1, dayMs: 0), .day, "20:59")
        XCTAssertEqual(WellnessPages.part(23 * h, dayMs: 0), .late, "02:00 is late, not early")
        // The day is not over: no praise for a low count yet, but a nudge.
        XCTAssertEqual(badge(fact(.screen, 6), at: .day), "So far, so good")
        XCTAssertEqual(badge(fact(.screen, 6)), "Hello, sunshine")
        XCTAssertEqual(badge(fact(.breaks, 7), at: .day), "+3 for the set")
    }

    func testAnIdleAgentIsQuietNews() {
        let t = WellnessPages.say(fact(.run, nil), at: .late)
        XCTAssertEqual(t.badge, "All quiet", "no reading is not zero")
        XCTAssertEqual(badge(fact(.decisions, 0)), "All quiet", "no agents today is not good news")
        XCTAssertEqual(WellnessPages.say(fact(.alone, 0), at: .late).badge, "Team huddle", "asked, never 5 min alone")
        XCTAssertEqual(t.rank, 0)
        XCTAssertNil(t.delta)
    }

    func testFewTopicsEachGetAWideCard() {
        let p = WellnessPages.pick([fact(.screen, 25), fact(.breaks, 1), fact(.switches, 23), fact(.water, 1)], at: .late)
        XCTAssertEqual(p.wide.count, 4)
        XCTAssertNil(p.small)
        XCTAssertTrue(p.rest.isEmpty)
    }

    func testOverviewLeadsWithGoodNewsAndShowsBothSides() {
        let p = WellnessPages.pick(
            [
                fact(.screen, 25), fact(.decisions, 24), fact(.switches, 23), fact(.breaks, 10), fact(.water, 20),
                fact(.alone, 14), fact(.output, 10), fact(.commits, 11),
            ], at: .late)
        XCTAssertEqual(p.wide.map(\.fact.topic), [.alone, .screen, .decisions])
        XCTAssertEqual(p.small?.fact.topic, .water)
        XCTAssertEqual(p.rest.map(\.fact.topic), [.switches, .commits, .breaks])
        // Without agents the three wide cards are all about the user.
        let alone = WellnessPages.pick([fact(.screen, 25), fact(.decisions, 24), fact(.switches, 23)], at: .late)
        XCTAssertEqual(alone.wide.count, 3)
        XCTAssertNil(alone.small)
    }

    func testFactsComeFromTheCoreAndADayUnseenIsNoData() throws {
        let vm = try fixture("wellness")
        var w = try XCTUnwrap(vm.wellness)
        let now = try XCTUnwrap(w.screenSinceMs) + 30 * 60_000
        let facts = WellnessPages.facts(w, body: vm.body, agents: true, nowMs: now)
        XCTAssertEqual(facts.first?.today, 218, "188 min counted, 30 since")
        let decisions = try XCTUnwrap(facts.first { $0.topic == .decisions })
        XCTAssertEqual(decisions.values, [52, 36, 4, 0, 44, 33, 18])
        XCTAssertEqual(decisions.days, 12, "one day was never seen")
        XCTAssertEqual(try XCTUnwrap(decisions.usual), 169.0 / 6, accuracy: 0.01)
        w.series = [WellnessSeries(metric: "agent_alone", values: [50, nil, 60, 70, 40, 50, 60, 90])]
        let alone = try XCTUnwrap(WellnessPages.facts(w, body: nil, agents: true, nowMs: now).first { $0.topic == .alone })
        XCTAssertEqual(alone.values, [nil, 60, 70, 40, 50, 60, 90])
        XCTAssertEqual(alone.usual, 56)
    }

    func testWaterAndStretchAreTwoTopicsEachShownWhileItsGaugeIsOn() throws {
        let vm = try fixture("wellness")
        let w = try XCTUnwrap(vm.wellness)
        let g = try XCTUnwrap(vm.body?.water ?? vm.body?.stretch)
        let topics = { (b: BodyView?) in
            WellnessPages.facts(w, body: b, agents: false, nowMs: w.dayMs).map(\.topic).filter { $0 == .water || $0 == .stretch }
        }
        XCTAssertEqual(topics(BodyView(water: g, stretch: g, wander: nil)), [.water, .stretch])
        XCTAssertEqual(topics(BodyView(water: g, stretch: nil, wander: nil)), [.water], "stretch off")
        XCTAssertEqual(topics(BodyView(water: nil, stretch: g, wander: nil)), [.stretch], "water off")
        XCTAssertEqual(topics(BodyView(water: nil, stretch: nil, wander: nil)), [], "both off")
        XCTAssertEqual(topics(nil), [], "no gauges at all")
        let facts = WellnessPages.facts(w, body: BodyView(water: g, stretch: g, wander: nil), agents: false, nowMs: w.dayMs)
        let water = try XCTUnwrap(facts.first { $0.topic == .water }).values
        let stretch = try XCTUnwrap(facts.first { $0.topic == .stretch }).values
        XCTAssertNotEqual(water, stretch, "each from its own series")
        XCTAssertNotEqual(WellnessTopic.water.name, WellnessTopic.stretch.name)
    }

    func testAgentTopicsNeedAConnectedAgentAndSomethingToShow() throws {
        let vm = try fixture("wellness")
        var w = try XCTUnwrap(vm.wellness)
        let topics = { (w: WellnessView, on: Bool) in
            WellnessPages.facts(w, body: vm.body, agents: on, nowMs: w.dayMs).map(\.topic)
        }
        XCTAssertTrue(topics(w, true).contains(.decisions) && topics(w, true).contains { $0.isAgents })
        XCTAssertFalse(topics(w, false).contains { $0.isAgents || $0 == .decisions })
        w.series = w.series.map { s in
            s.metric.hasPrefix("agent_") ? WellnessSeries(metric: s.metric, values: s.values.map { _ in nil }) : s
        }
        XCTAssertFalse(topics(w, true).contains { $0.isAgents }, "connected, no session yet")
        let pick = WellnessPages.pick(WellnessPages.facts(w, body: nil, agents: false, nowMs: w.dayMs), at: .late)
        XCTAssertEqual(pick.wide.map(\.fact.topic.isAgents), [false, false, false], "each on a wide card")
    }

    func testValuesReadInTheirUnit() {
        XCTAssertEqual(WellnessTopic.screen.text(250), "4.2 h")
        XCTAssertEqual(WellnessTopic.screen.shortText(48), "48m")
        XCTAssertEqual(WellnessTopic.alone.text(77.6), "78%")
        XCTAssertEqual(WellnessTopic.output.text(8100), "8.1k")
        XCTAssertEqual(WellnessTopic.commits.text(9), "9")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.locale = Locale(identifier: "en_US")
        XCTAssertEqual(WellnessText.weekdayShort(1_794_798_000_000, calendar: cal), "Mon")
    }

    func testTheWordsNeverScoldAndStayShort() {
        for t in WellnessTopic.allCases {
            for s in [WellnessPages.State.up, .usual, .down, .zero] {
                let (badge, line, _) = WellnessPages.copy(t, s)
                XCTAssertLessThanOrEqual(badge.count, 18, badge)
                for word in ["too ", "should", "must", "don\u{2019}t", "bad", "fail", "less", "slow down"] {
                    XCTAssertFalse((badge + " " + line).lowercased().contains(word), "\(line): \(word)")
                }
            }
        }
    }

    func testWanderThroughTheDay() {
        let q = 900_000
        let points = [
            WellnessPresencePoint(atMs: 4 * q, state: .here, levelPct: 50), WellnessPresencePoint(atMs: 8 * q, state: .away, levelPct: 10),
            WellnessPresencePoint(atMs: 10 * q, state: .unknown, levelPct: 90),
            WellnessPresencePoint(atMs: 12 * q, state: .here, levelPct: 50),
        ]
        let bins = WanderDay.bins(points, live: 30, dayMs: 0, nowMs: 14 * q)
        XCTAssertEqual(bins.count, 15)
        XCTAssertNil(bins[0].level, "before the first point nothing is known")
        XCTAssertEqual(bins[4].level, 45)
        XCTAssertEqual(bins[8], WanderDay.Bin(level: 30, away: true))
        XCTAssertEqual(bins[10], WanderDay.Bin(), "LiteNotch was closed: not time away")
        XCTAssertEqual(bins[12].level, 45)
        XCTAssertEqual(bins[14].level, 30, "now is the live gauge")
        // Away 0:08 to 0:18: over neither bar's middle, still shown.
        let short = [
            WellnessPresencePoint(atMs: 0, state: .here, levelPct: 50),
            WellnessPresencePoint(atMs: 8 * 60_000, state: .away, levelPct: 40),
            WellnessPresencePoint(atMs: 18 * 60_000, state: .here, levelPct: 80),
        ]
        XCTAssertEqual(WanderDay.bins(short, live: 60, dayMs: 0, nowMs: 3 * q).map(\.away), [true, true, false, false])
        // A core that keeps no times: the level now, nothing made up.
        XCTAssertEqual(WanderDay.bins([], live: 30, dayMs: 0, nowMs: 14 * q).compactMap(\.level), [30])
    }
}
