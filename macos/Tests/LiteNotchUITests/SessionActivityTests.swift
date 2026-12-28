import XCTest

@testable import LiteNotchUI

final class SessionActivityTests: XCTestCase {
    func testRepliesAreCutIntoBlocksAndLinksAreNeverLive() {
        let blocks = ReplyMarkdown.blocks("## Done\nline one\nline two\n\n- a\n2. b\n```sh\ncargo test\n```\nend")
        XCTAssertEqual(
            blocks,
            [
                .heading("Done"), .paragraph("line one line two"), .item(marker: "\u{2022}", text: "a"),
                .item(marker: "2.", text: "b"), .code("cargo test"), .paragraph("end"),
            ])
        let inline = ReplyMarkdown.inline("see [docs](https://example.com) and **bold**")
        XCTAssertEqual(String(inline.characters), "see docs and bold")
        XCTAssertTrue(inline.runs.allSatisfy { $0.link == nil }, "a link is text only")
    }

    func testTheRowLineAndQuietComeFromTheLastRead() {
        let step = ActivityStep(tool: "Bash", text: "cargo test", atMs: 0)
        var s = AgentSession(id: "s1", project: "p", cwd: "/p", status: .working, lastEventMs: 0, lastMessage: "hi")
        var a = SessionActivity(steps: [step], reply: nil, lastMs: 0, readMs: 9 * 60_000)
        XCTAssertEqual(SessionActivityText.rowLine(s, a), "Bash \u{00B7} cargo test")
        XCTAssertNil(SessionActivityText.quiet(s, a))
        a.readMs = 12 * 60_000
        XCTAssertEqual(SessionActivityText.quiet(s, a), "No activity for 12m")
        s.status = .idle
        XCTAssertEqual(SessionActivityText.rowLine(s, a), "hi", "an idle row keeps its last words")
        XCTAssertNil(SessionActivityText.quiet(s, a))
        XCTAssertFalse(SessionActivityText.readable(AgentSession(id: "codex:1", project: "", cwd: "", status: .idle, lastEventMs: 0)))
    }

    func testOpeningAPageReadsItAndBackReadsTheList() {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        let p = PanelState(app: app)
        let reads = { bridge.sentObjects.filter { $0["cmd"] as? String == "agent_activity" }.map { $0["session_id"] as? String } }
        p.openSessionPage("s1")
        XCTAssertEqual(p.tab, .agents)
        XCTAssertEqual(p.sessionPage, "s1")
        XCTAssertEqual(reads(), ["s1"])
        p.closeSessionPage()
        XCTAssertNil(p.sessionPage)
        XCTAssertEqual(reads(), ["s1", nil])
    }

    func testTheHistoryCopiesAsMarkdownWithoutToolCalls() {
        let h = [
            HistoryTurn(role: .user, text: "Add a greeting"),
            HistoryTurn(role: .tool, text: "Bash \u{00B7} cargo test"),
            HistoryTurn(role: .agent, text: "Done:\n\n```rust\ngreet();\n```"),
        ]
        XCTAssertEqual(
            SessionActivityText.markdown(h, agent: "Claude"),
            "## You\n\nAdd a greeting\n\n## Claude\n\nDone:\n\n```rust\ngreet();\n```\n")
        XCTAssertEqual(SessionActivityText.markdown([], agent: "Claude"), "\n")
        let codex = AgentSession(id: "codex:1", project: "", cwd: "", status: .idle, lastEventMs: 0)
        XCTAssertEqual(SessionActivityText.unavailable(codex), "History not available for Codex")
        XCTAssertEqual(SessionActivityText.speaker(codex), "Codex")
        let claude = AgentSession(id: "s1", project: "", cwd: "", status: .idle, lastEventMs: 0)
        XCTAssertEqual(SessionActivityText.speaker(claude), "Claude")
    }

    func testTheHistoryDecodesAndAnUnknownRoleIsKept() throws {
        let json = #"{"steps":[],"read_ms":0,"history":[{"role":"user","text":"hi"},{"role":"robot","text":"x"}],"history_cut":true}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        let a = try d.decode(SessionActivity.self, from: Data(json.utf8))
        XCTAssertEqual(a.history?.map(\.role), [.user, .unknown])
        XCTAssertEqual(a.historyCut, true)
    }
}
