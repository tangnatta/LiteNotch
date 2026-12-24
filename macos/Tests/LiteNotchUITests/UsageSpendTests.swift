import SwiftUI
import XCTest

@testable import LiteNotchUI

final class UsageSpendTests: XCTestCase {
    func testHoverDetailShowsWhatTheRowCutsShort() {
        let s = AgentSession(
            id: "codex:1", project: "app", cwd: "/Users/me/src/app", status: .working, lastEventMs: 0,
            lastMessage: "Running the tests", tty: "ttys003")
        let d = Format.sessionDetail(s)
        XCTAssertTrue(d.contains("/Users/me/src/app") && d.contains("ttys003") && d.contains("Running the tests"))
        let share = Format.shareDetail(UsageShare(name: "claude-opus", tokens: 1200, costMicros: 12_404_000))
        XCTAssertTrue(share.contains("claude-opus") && share.contains("$12.40"))
    }

    func testCostReadsLikeMoney() {
        XCTAssertEqual(Format.cost(micros: 0), "$0")
        XCTAssertEqual(Format.cost(micros: 4_000), "<$0.01")
        XCTAssertEqual(Format.cost(micros: 12_404_000), "$12.40")
        XCTAssertEqual(Format.cost(micros: 1_250_000_000), "$1.2k")
    }

    func testSharesFollowTheChosenUnit() {
        XCTAssertEqual(Format.spend(tokens: 140_000, costMicros: 2_000_000, cost: false), "140k")
        XCTAssertEqual(Format.spend(tokens: 140_000, costMicros: 2_000_000, cost: true), "$2.00")
        XCTAssertEqual(Format.spend(tokens: 140_000, costMicros: 0, cost: true), "\u{2013}", "no price known")
        XCTAssertEqual(Format.spend(tokens: 0, costMicros: 0, cost: true), "$0")
    }

    func testCostInBahtAtTheUsersRate() {
        XCTAssertEqual(Format.cost(micros: 12_400_000, thbPerUsd: 33), "\u{0E3F}409")
        XCTAssertEqual(Format.cost(micros: 1_000_000_000, thbPerUsd: 33), "\u{0E3F}33,000")
        XCTAssertEqual(Format.cost(micros: 10_000, thbPerUsd: 33), "<\u{0E3F}1")
        XCTAssertEqual(Format.cost(micros: 0, thbPerUsd: 33), "\u{0E3F}0")
        XCTAssertEqual(Format.cost(micros: 4_000_000_000, thbPerUsd: 33), "\u{0E3F}132k")
        XCTAssertEqual(Format.spend(tokens: 9, costMicros: 0, cost: true, thbPerUsd: 33), "\u{2013}", "no price known")
        XCTAssertFalse(Format.usageDay(dayStartMs: 0).isEmpty)
    }

    @MainActor func testTheChartSpeaksBahtWhenTheRateIsSet() {
        let d = UsageDay(dayStartMs: 0, tokens: 2_000, messages: 1, costMicros: 1_000_000)
        XCTAssertTrue(WeekChart.spoken(d, thbPerUsd: 33).contains("about \u{0E3F}33"))
    }

    @MainActor func testHomeDoesNotCallYesterdaysTokensToday() throws {
        var u = try loadFixtureUsage()
        u.today = TokenTotals(input: 500, output: 0, cacheRead: 0, cacheWrite: 0, messages: 1)
        u.week = [UsageDay(dayStartMs: 0, tokens: 90, messages: 1)]
        XCTAssertEqual(Format.agentsDetail(u, nowMs: 86_399_999).tokens, "90 tokens today")
        XCTAssertEqual(Format.agentsDetail(u, nowMs: 86_400_000).tokens, "0 tokens today")
    }

    func testTodayIsNotYesterdaysFigure() {
        let start = 1_700_000_000_000
        let week = [UsageDay(dayStartMs: start, tokens: 90, messages: 1, costMicros: 7)]
        XCTAssertEqual(UsagePane.today(week, nowMs: start + 86_399_999).tokens, 90)
        XCTAssertEqual(UsagePane.today(week, nowMs: start + 86_400_000).tokens, 0, "a new day with no use yet")
        XCTAssertEqual(UsagePane.today(week, nowMs: start + 86_400_000).costMicros, 0)
    }

    func testThirtyDaysSaysWhenOnlyAWeekIsThere() throws {
        var u = try loadFixtureUsage()
        XCTAssertFalse(UsagePane.shown(.month, usage: u).fallback)
        u.month = []
        let s = UsagePane.shown(.month, usage: u)
        XCTAssertTrue(s.fallback && !s.month && s.days == u.week)
        u.week = u.week.map { UsageDay(dayStartMs: $0.dayStartMs, tokens: 0, messages: 0) }
        XCTAssertFalse(UsagePane.shown(.month, usage: u).fallback, "nothing recorded at all")
    }

    func testHistoryRowsAreMostExpensiveFirst() throws {
        var u = try loadFixtureUsage()
        u.monthProjects = [
            UsageShare(name: "cheap", tokens: 900, costMicros: 1), UsageShare(name: "dear", tokens: 10, costMicros: 50),
        ]
        XCTAssertEqual(UsagePane.rows(.projects, usage: u, month: true).map(\.name), ["dear", "cheap"])
    }

    @MainActor func testTheSummaryFollowsTheAgentPickedInTheLegend() {
        let days = [
            UsageDay(
                dayStartMs: 0, tokens: 30, messages: 2, costMicros: 5,
                agents: [AgentDay(agent: .claude, tokens: 20, costMicros: 3), AgentDay(agent: .codex, tokens: 10, costMicros: 2)]),
            UsageDay(dayStartMs: 1, tokens: 5, messages: 1, costMicros: 1, agents: [AgentDay(agent: .claude, tokens: 5, costMicros: 1)]),
        ]
        let all = UsagePane.totals(days, agent: nil)
        XCTAssertTrue(all.tokens == 35 && all.costMicros == 6)
        let codex = UsagePane.totals(days, agent: .codex)
        XCTAssertTrue(codex.tokens == 10 && codex.costMicros == 2)
        XCTAssertEqual(UsagePane.totals(days, agent: .antigravity).tokens, 0)
    }

    @MainActor func testPickingAnAgentChangesTheBars() {
        let days = [
            UsageDay(
                dayStartMs: 0, tokens: 10, messages: 1, costMicros: 9,
                agents: [AgentDay(agent: .claude, tokens: 5, costMicros: 5), AgentDay(agent: .codex, tokens: 5, costMicros: 4)])
        ]
        func png(_ focus: UsageAgent?) -> Data? {
            ImageRenderer(content: WeekChart(days: days, cost: true, focus: focus).frame(width: 300)).nsImage?.tiffRepresentation
        }
        XCTAssertNotEqual(png(nil), png(.codex))
    }

    func testThirtyDayBarsAreDatedEverySeventhDayFromToday() throws {
        let u = try loadFixtureUsage()
        XCTAssertEqual(u.month.count, 30)
        let labels = u.month.indices.map { WeekChart.label($0, of: u.month) }
        XCTAssertEqual(labels.compactMap { $0 }.count, 5, "today and four weeks back")
        XCTAssertNotNil(labels[29])
        XCTAssertNil(labels[28])
        XCTAssertEqual(WeekChart.label(0, of: u.week)?.count, 1, "a week keeps the weekday initials")
    }

    private func loadFixtureUsage() throws -> UsageSnapshot {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Fixtures/media.json")
        let data = try Data(contentsOf: url)
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(ViewModel.self, from: data).usage
    }

    func testAgentTotalsAddUpTheWeekInChartOrder() {
        let days = [
            UsageDay(
                dayStartMs: 0, tokens: 30, messages: 2, costMicros: 5,
                agents: [
                    AgentDay(agent: .codex, tokens: 10, costMicros: 2), AgentDay(agent: .claude, tokens: 20, costMicros: 3),
                ]),
            UsageDay(dayStartMs: 1, tokens: 5, messages: 1, agents: [AgentDay(agent: .claude, tokens: 5, costMicros: 1)]),
        ]
        let t = Format.agentTotals(days)
        XCTAssertEqual(t.map(\.agent), [.claude, .codex])
        XCTAssertEqual(t.map(\.tokens), [25, 10])
        XCTAssertEqual(t.map(\.costMicros), [4, 2])
    }

    func testADayFromAnOlderCoreStillDecodes() throws {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let day = try d.decode(UsageDay.self, from: Data(#"{"day_start_ms":1,"tokens":2,"messages":3}"#.utf8))
        XCTAssertEqual(day, UsageDay(dayStartMs: 1, tokens: 2, messages: 3))
    }

    func testTheSpokenDayNamesEachAgent() {
        let d = UsageDay(
            dayStartMs: 0, tokens: 2000, messages: 1, costMicros: 1_500_000,
            agents: [AgentDay(agent: .antigravity, tokens: 2000, costMicros: 0)])
        XCTAssertEqual(WeekChart.spoken(d), "2k tokens, 1 messages, about $1.50, Antigravity 2k")
    }

    @MainActor func testTheChartDrawsInEitherUnit() {
        let days = [
            UsageDay(
                dayStartMs: 0, tokens: 10, messages: 1, costMicros: 0, agents: [AgentDay(agent: .antigravity, tokens: 10, costMicros: 0)]),
            UsageDay(dayStartMs: 1, tokens: 5, messages: 1, costMicros: 9, agents: [AgentDay(agent: .claude, tokens: 5, costMicros: 9)]),
        ]
        for cost in [false, true] {
            XCTAssertNotNil(ImageRenderer(content: WeekChart(days: days, cost: cost).frame(width: 300)).nsImage)
        }
    }
}
