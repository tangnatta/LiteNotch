import CommonCrypto
import XCTest

@testable import LiteNotchUI

final class ClaudeWebTests: XCTestCase {
    func testOnlyAPlainCookieValueIsTakenAsAKey() {
        let k = "sk-ant-sid01-" + String(repeating: "A", count: 40)
        XCTAssertEqual(ClaudeWeb.cleanKey("  \(k)\n"), k)
        XCTAssertEqual(ClaudeWeb.cleanKey("sessionKey=\(k); Path=/"), k)
        XCTAssertNil(ClaudeWeb.cleanKey("short"))
        XCTAssertNil(ClaudeWeb.cleanKey(k + "\r\nX-Evil: 1"), "nothing that could add a header")
        XCTAssertNil(ClaudeWeb.cleanKey(k + " é"))
    }

    func testOrganizationIdsMustBePlain() {
        let json = #"[{"uuid":"1b2c-3d"},{"uuid":"../admin"},{"name":"no id"},{"uuid":""}]"#
        XCTAssertEqual(ClaudeWeb.orgIds(Data(json.utf8)), ["1b2c-3d"])
        XCTAssertEqual(ClaudeWeb.orgIds(Data("{}".utf8)), [])
    }

    @MainActor
    func testRefreshSendsTheAnswerAndWaitsAMinuteUnlessForced() async throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        var fetched = 0
        let r = app.claudeWeb
        r.loadKey = { id -> (key: String?, org: String?, error: String?) in
            id == "a" ? ("key", nil, nil) : (nil, nil, "No session key saved")
        }
        r.fetch = { _, _ -> (body: String?, error: String?) in
            fetched += 1
            return (#"{"five_hour":{"utilization":1}}"#, nil)
        }
        r.refresh(["a", "b"])
        try await Task.sleep(nanoseconds: 100_000_000)
        r.refresh(["a"])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(fetched, 1, "once a minute")
        r.refresh(["a"], force: true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(fetched, 2)
        let sent = bridge.sentObjects.filter { $0["cmd"] as? String == "claude_web_usage" }
        XCTAssertEqual(sent.count, 3)
        XCTAssertTrue(sent.contains { $0["account"] as? String == "b" && $0["error"] as? String == "No session key saved" })
        XCTAssertFalse(
            bridge.sentObjects.contains { "\($0)".contains("\"key\"") || $0.values.contains { "\($0)" == "key" } }, "the key is never sent")
    }

    func testClaudeCodeLoginIsReadOnlyWhenUsable() {
        let tok = "sk-ant-oat01-" + String(repeating: "x", count: 30)
        func login(_ fields: String) -> Data { Data(#"{"claudeAiOauth":{"accessToken":"\#(tok)"\#(fields)}}"#.utf8) }
        XCTAssertEqual(
            ClaudeCodeLogin.parse(login(#","expiresAt":2000,"scopes":["user:inference","user:profile"]"#), nowMs: 1000).token, tok)
        let expired = ClaudeCodeLogin.parse(login(#","expiresAt":1000"#), nowMs: 1000)
        XCTAssertNil(expired.token, "expired: Claude Code renews it, not us")
        XCTAssertTrue(expired.expired, "so automatic readings keep trying")
        XCTAssertNil(ClaudeCodeLogin.parse(login(#","scopes":["user:inference"]"#), nowMs: 0).token, "a setup token cannot read usage")
        XCTAssertNil(ClaudeCodeLogin.parse(Data("{}".utf8), nowMs: 0).token)
        let odd = Data(#"{"claudeAiOauth":{"accessToken":"\#(tok)\r\nX: y"}}"#.utf8)
        XCTAssertNil(ClaudeCodeLogin.parse(odd, nowMs: 0).token)
    }

    @MainActor
    func testLoginReadingWaitsThreeMinutesAndBacksOffAfterA429() async throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        let r = app.claudeWeb
        var calls = 0
        var answer = OAuthResult(body: nil, error: "Anthropic asked to wait; trying again later", retryAfter: 0)
        r.fetchOAuth = {
            calls += 1; return answer
        }
        let t0 = Date()
        r.refreshOAuth(now: t0)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 1)
        // retry-after 0 still waits the 5-minute minimum, even when forced.
        r.refreshOAuth(force: true, now: t0.addingTimeInterval(200))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 1)
        answer = OAuthResult(body: #"{"five_hour":{"utilization":3}}"#, error: nil)
        r.refreshOAuth(now: t0.addingTimeInterval(301))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 2)
        r.refreshOAuth(now: t0.addingTimeInterval(400))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 2, "3 minutes between readings")
        let sent = bridge.sentObjects.filter { $0["cmd"] as? String == "claude_oauth_usage" }
        XCTAssertEqual(sent.count, 2)
        XCTAssertFalse(sent.contains { "\($0)".contains("sk-ant") }, "the token never leaves the shell")
    }

    @MainActor
    func testAHugeRetryAfterWaitsThirtyMinutesAtMost() async throws {
        let r = AppModel(bridge: MockBridge()).claudeWeb
        var calls = 0
        r.fetchOAuth = {
            calls += 1
            return OAuthResult(body: nil, error: "Anthropic asked to wait; trying again later", retryAfter: 1e12)
        }
        let t0 = Date()
        r.refreshOAuth(now: t0)
        try await Task.sleep(nanoseconds: 100_000_000)
        r.refreshOAuth(force: true, now: t0.addingTimeInterval(1799))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 1, "still waiting")
        r.refreshOAuth(force: true, now: t0.addingTimeInterval(1801))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(calls, 2, "a server cannot stop readings until a restart")
    }

    /// Encrypts like Chromium on macOS, so decryption can be checked.
    private func chromium(_ plain: [UInt8], password: String) -> Data {
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        _ = password.withCString {
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), $0, strlen($0), salt, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        }
        let iv = [UInt8](repeating: 0x20, count: 16)
        var out = [UInt8](repeating: 0, count: plain.count + 16)
        var moved = 0
        _ = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
            key, key.count, iv, plain, plain.count, &out, out.count, &moved)
        return Data("v10".utf8) + Data(out.prefix(moved))
    }

    func testTheClaudeAppCookieIsDecryptedForBothDatabaseVersions() {
        let value = Array("sk-ant-sid01-abc".utf8)
        let old = chromium(value, password: "pw")
        XCTAssertEqual(ClaudeAppSignIn.decrypt(old, password: "pw", version: 23), "sk-ant-sid01-abc")
        let new = chromium([UInt8](repeating: 7, count: 32) + value, password: "pw")
        XCTAssertEqual(ClaudeAppSignIn.decrypt(new, password: "pw", version: 24), "sk-ant-sid01-abc")
        XCTAssertNil(ClaudeAppSignIn.decrypt(old, password: "wrong", version: 23))
        XCTAssertNil(ClaudeAppSignIn.decrypt(Data("v11xx".utf8), password: "pw", version: 24))
    }

    func testRequestsCarryingAKeyNeverFollowARedirect() throws {
        let delegate = try XCTUnwrap(ClaudeWeb.session.delegate as? NoRedirects)
        let from = try XCTUnwrap(URL(string: "https://claude.ai/api/organizations"))
        let response = try XCTUnwrap(HTTPURLResponse(url: from, statusCode: 302, httpVersion: nil, headerFields: nil))
        var followed: URLRequest? = URLRequest(url: from)
        delegate.urlSession(
            ClaudeWeb.session, task: ClaudeWeb.session.dataTask(with: from), willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: try XCTUnwrap(URL(string: "https://elsewhere.example/steal"))),
            completionHandler: { followed = $0 })
        XCTAssertNil(followed)
    }

    @MainActor
    func testADeniedKeychainIsNotAskedAgainUntilTheUserAsks() async throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        let r = app.claudeWeb
        var reads = 0
        r.loadKey = { _ -> (key: String?, org: String?, error: String?) in
            reads += 1
            return (nil, nil, "LiteNotch was not allowed to read Claude Desktop\u{2019}s sign-in")
        }
        r.refresh(["claude-app"])
        try await Task.sleep(nanoseconds: 100_000_000)
        r.refresh(["claude-app"])  // a later coming-forward: skipped, no new macOS question
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(reads, 1)
        r.refresh(["claude-app"], force: true)  // Connect or Refresh
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(reads, 2)

        var logins = 0
        r.fetchOAuth = {
            logins += 1; return OAuthResult(body: nil, error: "denied", noLogin: true)
        }
        let t0 = Date()
        r.refreshOAuth(now: t0)
        try await Task.sleep(nanoseconds: 100_000_000)
        r.refreshOAuth(now: t0.addingTimeInterval(600))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(logins, 1, "paused after a Deny")
        r.refreshOAuth(force: true, now: t0.addingTimeInterval(601))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(logins, 2)
    }

    func testGaugeColoursByUsage() {
        XCTAssertEqual(UsageGauge.usageTint(usedPct: 30, elapsed: 0.5), NT.allow, "behind the reset line")
        XCTAssertEqual(UsageGauge.usageTint(usedPct: 60, elapsed: 0.5), NT.warningFill, "past it")
        XCTAssertEqual(UsageGauge.usageTint(usedPct: 100, elapsed: 0.99), NT.deny, "full")
        XCTAssertEqual(UsageGauge.usageTint(usedPct: 40, elapsed: nil), NT.allow, "reset time unknown")
    }
}
