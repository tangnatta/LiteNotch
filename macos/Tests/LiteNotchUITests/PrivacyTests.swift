import Carbon
import XCTest

@testable import LiteNotchUI

final class PrivacyTests: XCTestCase {
    func testAutomationAnswersMeanWhatMacOSSays() {
        XCTAssertEqual(PrivacyText.state(noErr), .allowed)
        XCTAssertEqual(PrivacyText.state(OSStatus(errAEEventNotPermitted)), .refused)
        XCTAssertEqual(PrivacyText.state(OSStatus(errAEEventWouldRequireUserConsent)), .notAsked)
        XCTAssertEqual(PrivacyText.state(OSStatus(procNotFound)), .unknown, "not running: macOS cannot say")
    }

    func testOnlyOptionsThatAreOnAreListedAsTalkingToTheInternet() throws {
        var s = try fixture("idle").settings
        s.general.checkUpdates = false
        s.media.lyrics = false
        s.agent.webAccounts = []
        s.agent.oauthUsage = false
        s.agent.antigravityUsage = false
        s.mac.enabled = false
        s.mac.brew = true
        XCTAssertEqual(PrivacyText.online(s), [], "brew counts only with the tab on")

        s.general.checkUpdates = true
        s.media.lyrics = true
        s.agent.webAccounts = [WebAccount(id: ClaudeAppSignIn.accountId, label: "Claude")]
        s.agent.oauthUsage = true
        s.agent.antigravityUsage = true
        s.mac.enabled = true
        let rows = PrivacyText.online(s)
        XCTAssertEqual(
            rows.map(\.host),
            [
                "GitHub", "lrclib.net", "claude.ai", "api.anthropic.com", "Apple software update", "formulae.brew.sh",
                "Antigravity on this Mac",
            ])
        XCTAssertEqual(rows.filter(\.local).map(\.host), ["Antigravity on this Mac"])
        // Each can be turned off from the row, or names where.
        XCTAssertTrue(rows.allSatisfy { $0.toggle != nil || $0.section != nil })
        let lyrics = try XCTUnwrap(rows.first { $0.host == "lrclib.net" }?.toggle)
        s[keyPath: lyrics] = false
        XCTAssertFalse(s.media.lyrics)
    }

    func testPermissionRowsSayWhatIsKnown() throws {
        var s = try fixture("idle").settings
        s.agent.oauthUsage = true
        s.agent.webAccounts = []
        let snap = PermissionSnapshot(
            accessibility: true, automation: ["com.apple.Terminal": .allowed, "com.apple.Notes": .refused])
        let rows = PrivacyText.permissions(snap, calendar: .denied, login: .on, settings: s)
        let by = Dictionary(uniqueKeysWithValues: rows.map { ($0.title, $0) })
        XCTAssertEqual(by["Accessibility"]?.state, "Allowed")
        XCTAssertEqual(by["Calendars"]?.state, "Not allowed")
        XCTAssertEqual(
            by["Automation"]?.state, "Terminal: allowed, iTerm2: asks when first used, Notes: not allowed")
        XCTAssertEqual(by["Keychain"]?.state, "Read for Claude Code")
        XCTAssertEqual(by[LoginItemStatus.title]?.state, "On")
        XCTAssertEqual(by["Accessibility"]?.pane, "Privacy_Accessibility")
        // Nothing read yet (tests, before the first read) is not "refused".
        let blank = PrivacyText.permissions(PermissionSnapshot(), calendar: .unknown, login: .off, settings: s)
        XCTAssertEqual(blank.first?.state, "Unknown")
    }
}
