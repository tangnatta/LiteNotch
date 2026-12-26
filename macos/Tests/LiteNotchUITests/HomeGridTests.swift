import XCTest

@testable import LiteNotchUI

final class HomeGridTests: XCTestCase {
    private let general = HomeConfig(tiles: HomeConfig.presets[0].tiles)

    func testTheDefaultIsTheOldHomeCardAndList() {
        XCTAssertEqual(HomeGrid.place(HomeConfig.default.tiles).map { [$0.col, $0.row] }, [[0, 0], [2, 0]])
    }

    func testGeneralIsTheCardThenFourSmallTiles() {
        let p = HomeGrid.place(general.tiles)
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [2, 0], [3, 0], [2, 1], [3, 1]])
        XCTAssertTrue(HomeGrid.free(p).isEmpty)
    }

    func testFirstFitRowByRowAndATileWithNoRoomIsLeftOut() {
        let tiles = [HomeTile(.timer, .small), HomeTile(.agents, .big), HomeTile(.event, .small), HomeTile(.day, .big)]
        let p = HomeGrid.place(tiles)
        XCTAssertEqual(p.map(\.tile.kind), [.timer, .agents, .event], "no 2x2 spot is left for day")
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [1, 0], [3, 0]])
        XCTAssertEqual(HomeGrid.free(p).map { [$0.col, $0.row] }, [[0, 1], [3, 1]])
    }

    func testASmallTileFillsAGapLeftEarlier() {
        let p = HomeGrid.place([HomeTile(.usage, .wide), HomeTile(.agents, .big), HomeTile(.timer, .wide), HomeTile(.awake, .small)])
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [2, 0], [0, 1]])
        XCTAssertEqual(p.count, 3, "the grid is full")
    }

    func testSizesThatDoNotFitAreRefusedAndKindsShowOnce() {
        let tiles = general.tiles
        XCTAssertFalse(HomeGrid.fits(tiles, shown: { _ in true }, index: 1, size: .wide))
        XCTAssertTrue(HomeGrid.fits(tiles, shown: { $0 != .agents }, index: 1, size: .wide))
        XCTAssertEqual(HomeGrid.sizes(tiles, shown: { _ in true }, index: 1), [.small], "the grid is full")
        XCTAssertEqual(HomeGrid.sizes(tiles, shown: { $0 != .agents }, index: 1), [.small, .wide])
        XCTAssertFalse(HomeGrid.room(tiles, shown: { _ in true }, for: .usage))
        var c = general
        c.add(.timer)
        XCTAssertEqual(c, general)
        c.move(0, by: 1)
        XCTAssertEqual(c.tiles.prefix(2).map(\.kind), [.timer, .day])
        c.move(0, by: -1)
        XCTAssertEqual(c.tiles.first?.kind, .timer)
    }

    func testTheCatalogueSaysWhyAKindCannotBeAdded() throws {
        var s = try fixture("idle").settings
        s.calendar.enabled = false
        s.home = general
        XCTAssertEqual(HomeCatalogue.note(.timer, tiles: s.home.tiles, settings: s, room: true), "On Home")
        XCTAssertEqual(HomeCatalogue.note(.day, tiles: [], settings: s, room: true), "Turn on Day progress to add")
        XCTAssertEqual(HomeCatalogue.note(.usage, tiles: [], settings: s, room: false), "No room")
        XCTAssertNil(HomeCatalogue.note(.usage, tiles: [], settings: s, room: true))
    }

    func testAStackOffersKindsOfItsSizeAndLosesAutoWithOneLeft() {
        var c = HomeConfig(tiles: [HomeTile([.timer, .agents], .small, auto: true), HomeTile(.list, .big)])
        XCTAssertFalse(c.stackable(0).contains(.timer), "already on Home")
        XCTAssertFalse(c.stackable(0).contains(.list), "the list stays alone")
        XCTAssertTrue(c.stackable(0).contains(.awake))
        XCTAssertEqual(c.stackable(1), [], "the list takes no stack")
        c.unstack(0, .timer)
        XCTAssertEqual(c.tiles[0], HomeTile([.agents], .small))
        c.unstack(0, .agents)
        XCTAssertEqual(c.tiles.map(\.kind), [.list])
    }

    func testTheBigCardIsAStackWhoseCardsCanBeReordered() {
        var c = HomeConfig.default
        XCTAssertEqual(c.tiles[0], HomeTile([.day, .body, .nowPlaying], .big, auto: true))
        XCTAssertFalse(TileKind.built.contains(.card), "no longer offered on its own")
        c.raise(0, .nowPlaying)
        XCTAssertEqual(c.tiles[0].kinds, [.day, .nowPlaying, .body])
        c.raise(0, .day)
        XCTAssertEqual(c.tiles[0].kinds, [.day, .nowPlaying, .body], "the first stays first")
        XCTAssertEqual(HomeTile.cardStack(.media).kinds.first, .nowPlaying)
    }

    func testAStackSizesToWhatAllItsKindsOffer() {
        let tiles = [HomeTile([.timer, .awake], .small)]
        XCTAssertEqual(HomeGrid.sizes(tiles, shown: { _ in true }, index: 0), [.small, .wide], "awake has no big")
    }

    func testAutoUsesTheBigCardsOrderAmongTheStacksKinds() throws {
        let vm = try fixture("day")
        XCTAssertNotNil(vm.day)
        XCTAssertEqual(StackPick.auto([.nowPlaying, .day], vm, nowMs: 0), .day)
        XCTAssertEqual(StackPick.auto([.timer, .agents], vm, nowMs: 0), .timer, "none of the rule's kinds: the first")
        XCTAssertEqual(StackPick.pick([.timer, .agents], auto: false, vm, nowMs: 0, held: .agents), .agents)
        XCTAssertEqual(StackPick.pick([.timer, .agents], auto: false, vm, nowMs: 0, held: .day), .timer, "held but not in the stack")
    }

    func testABigAgentsTileListsWhoNeedsTheUserFirst() {
        func s(_ id: String, _ st: AgentStatus, _ t: Int) -> AgentSession {
            AgentSession(id: id, project: id, cwd: "/", status: st, lastEventMs: t)
        }
        let all = [
            s("old", .idle, 1), s("done", .ended, 9), s("work", .working, 5), s("ask", .waitingInput, 2),
            s("idle", .idle, 8), s("perm", .waitingApproval, 1),
        ]
        XCTAssertEqual(Format.tileSessions(all).map(\.id), ["perm", "ask", "work", "idle"])
        XCTAssertEqual(Format.tileSessions(all, max: 10).map(\.id), ["perm", "ask", "work", "idle", "old"], "never an ended one")
    }

    func testEditModeSaysWhyATileIsHidden() throws {
        var vm = try fixture("idle")
        vm.settings.day.enabled = false
        let shown: (TileKind) -> Bool = { $0.shows(vm) }
        XCTAssertEqual(HomeTile.hiddenReason(.init(.day, .small), vm, shown: shown), "Day progress is off")
        XCTAssertNil(HomeTile.hiddenReason(.init(.timer, .small), vm, shown: shown))
        vm.settings.day.enabled = true
        vm.day = nil
        XCTAssertEqual(HomeTile.hiddenReason(.init(.day, .small), vm, shown: { $0.shows(vm) }), "Nothing to show now")
    }

    func testHomesListDropsOldNoticesButKeepsUnreadOnes() throws {
        var i = try fixture("banner").inbox
        i.banner = nil
        guard let n = i.history.first else { return XCTFail("fixture has a notice") }
        i.unread = 0
        XCTAssertNotNil(HomeList.freshNotice(i, nowMs: n.createdMs + HomeList.freshMs - 1))
        XCTAssertNil(HomeList.freshNotice(i, nowMs: n.createdMs + HomeList.freshMs), "a day old: not news")
        i.unread = 1
        XCTAssertNotNil(HomeList.freshNotice(i, nowMs: n.createdMs + 50 * HomeList.freshMs), "unread stays")
    }

    func testTheMoreMenuLeavesNoPageAloneOnARowWhenItCan() {
        XCTAssertEqual(MoreMenu.columns(2), 2)
        XCTAssertEqual(MoreMenu.columns(3), 3)
        XCTAssertEqual(MoreMenu.columns(4), 2)
        XCTAssertEqual(MoreMenu.columns(9), 3)
    }

    func testTheLayoutMenuKnowsClassicCardsAndCustom() {
        XCTAssertEqual(HomeLayout.of(HomeConfig.default.tiles), .classic)
        XCTAssertEqual(HomeLayout.of(general.tiles), .cards)
        XCTAssertEqual(HomeLayout.of([HomeTile(.timer, .big)]), .custom)
        XCTAssertNil(HomeLayout.custom.tiles)
    }

    func testDroppingOntoATileOfTheSameSizeStacksElseMoves() {
        var c = HomeConfig(tiles: [HomeTile(.timer, .small), HomeTile(.agents, .small), HomeTile(.usage, .wide)])
        XCTAssertTrue(c.stacks(0, onto: 1))
        XCTAssertFalse(c.stacks(0, onto: 2), "sizes differ")
        c.drop(2, onto: 0)
        XCTAssertEqual(c.tiles.map(\.kind), [.usage, .timer, .agents], "a different size takes the place")
        c.drop(1, onto: 2)
        XCTAssertEqual(c.tiles, [HomeTile(.usage, .wide), HomeTile([.agents, .timer], .small)])
        XCTAssertFalse(HomeConfig.default.stacks(0, onto: 1), "the Overview list never stacks")
    }

    func testEditStackReordersAndAddsAtASize() {
        var c = HomeConfig(tiles: [HomeTile([.day, .body, .nowPlaying], .big)])
        c.reorder(0, .nowPlaying, to: 0)
        XCTAssertEqual(c.tiles[0].kinds, [.nowPlaying, .day, .body])
        c.reorder(0, .nowPlaying, to: 9)
        XCTAssertEqual(c.tiles[0].kinds, [.day, .body, .nowPlaying])
        c.add(.timer, .wide)
        c.add(.awake, .big)
        XCTAssertEqual(c.tiles.last, HomeTile(.timer, .wide), "awake has no big")
    }

    private func idle() throws -> ViewModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/idle.json")
        return try ViewModel.decode(Data(contentsOf: url))
    }

    func testMusicHasNoWideStripAndEachWellnessFeatureIsATile() throws {
        XCTAssertEqual(HomeConfig.sizes(.nowPlaying), [.small, .wide, .big])
        var s = try idle().settings
        s.peek.eyeBreakMins = 0
        s.body.waterMins = 0
        s.body.stretchMins = 0
        XCTAssertEqual(TileKind.eyeBreak.needs(s), "Eye break")
        s.peek.eyeBreakMins = 20
        s.body.waterMins = 90
        XCTAssertNil(TileKind.eyeBreak.needs(s))
        XCTAssertNil(TileKind.water.needs(s))
        XCTAssertEqual(TileKind.stretch.needs(s), "Stretch", "each gauge is its own feature")
        XCTAssertTrue(TileKind.built.contains(.water))
    }

    func testTheBigTimerSaysWhatComesNextAndToday() {
        var p = PomodoroView(
            phase: .focus, runState: .running, remainingSecs: 60, totalSecs: 1500, endsAtMs: nil, round: 1, roundsBeforeLong: 4,
            completedToday: 0, focusSecsToday: 0)
        let c = PomodoroConfig(
            focusSecs: 1500, shortBreakSecs: 300, longBreakSecs: 900, roundsBeforeLong: 4, autoStartBreaks: false, autoStartFocus: false,
            utcOffsetSecs: 0)
        XCTAssertEqual(Format.pomodoroNext(p, c), "Then a 5 min break")
        p.round = 4
        XCTAssertEqual(Format.pomodoroNext(p, c), "Then a 15 min long break")
        p.phase = .shortBreak
        XCTAssertEqual(Format.pomodoroNext(p, c), "Then 25 min of focus")
        XCTAssertEqual(Format.pomodoroToday(p), "None yet today")
        p.completedToday = 3
        p.focusSecsToday = 4500
        XCTAssertEqual(Format.pomodoroToday(p), "3 sessions, 1h 15m today")
    }

    func testUsageListsEveryPlatformWithAKnownLimit() throws {
        var u = try idle().usage
        u.fiveHour = RateWindow(usedPct: 42, resetsAtMs: 2_000)
        u.web = [
            WebUsage(
                id: ClaudeAppSignIn.accountId, label: "Claude Desktop", fiveHour: RateWindow(usedPct: 70, resetsAtMs: 500), sevenDay: nil,
                updatedMs: 0, error: nil)
        ]
        u.codex = AgentLimits(primary: LimitWindow(usedPct: 10, windowMins: 300, resetsAtMs: nil), secondary: nil, updatedMs: 0)
        u.antigravity = GroupedLimits(
            groups: [QuotaGroup(name: "Gemini", primary: LimitWindow(usedPct: 5, windowMins: 300, resetsAtMs: nil), secondary: nil)],
            updatedMs: 0)
        let rows = Format.homeLimits(u, nowMs: 1_000)
        XCTAssertEqual(rows.map(\.name), ["Claude Code", "Claude Desktop", "Codex", "Gemini"])
        XCTAssertEqual(rows.map(\.pct), [42, 0, 10, 5], "a window past its reset reads 0")
    }

    func testKeepAwakeSaysWhatTheLidDoes() {
        XCTAssertEqual(Format.awakeLid(.on, saved: true), "Lid closed: on")
        XCTAssertEqual(Format.awakeLid(.pending, saved: true), "Lid closed: asking")
        XCTAssertEqual(Format.awakeLid(.off, saved: true), "Lid closed: with keep awake")
        XCTAssertEqual(Format.awakeLid(.off, saved: false), "Lid closed: off")
    }
}
