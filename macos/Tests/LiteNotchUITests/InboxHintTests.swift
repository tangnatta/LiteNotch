import XCTest

@testable import LiteNotchUI

final class InboxHintTests: XCTestCase {
    func testTheEmptyInboxNamesWhatIsConnected() {
        let codex = ConnectorView(agent: "codex", name: "Codex", present: true, installed: true, approvals: true)
        var off = codex
        off.name = "Antigravity"
        off.installed = false
        XCTAssertEqual(
            InboxTab.emptyHint([codex, off], otherApps: false),
            "Notifications from LiteNotch, Claude Code and Codex appear here.")
        XCTAssertEqual(
            InboxTab.emptyHint([codex], otherApps: true),
            "Notifications from LiteNotch, Claude Code, Codex and other apps appear here.")
        XCTAssertEqual(InboxTab.emptyHint([], otherApps: false), "Notifications from LiteNotch and Claude Code appear here.")
    }
}
