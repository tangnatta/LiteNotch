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

    @MainActor func testTheHoveredDayDrawsInEitherUnit() {
        let d = UsageDay(
            dayStartMs: 0, tokens: 5, messages: 1, costMicros: 9, agents: [AgentDay(agent: .claude, tokens: 5, costMicros: 9)])
        for cost in [false, true] {
            XCTAssertNotNil(ImageRenderer(content: DayDetail(day: d, cost: cost)).nsImage)
        }
        XCTAssertFalse(Format.usageDay(dayStartMs: 0).isEmpty)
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
