import XCTest

@testable import LiteNotchUI

final class AntigravityQuotaTests: XCTestCase {
    private func dir(_ files: [String: String]) throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("agq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: d.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return d
    }

    /// Reported: the first try read a file left by a server that had quit.
    func testOnlyALiveServersFileCounts() throws {
        let d = try dir([
            "hub_61441.json": #"{"pid":48175,"httpPort":61441,"csrfToken":"old"}"#,
            "hub_49280.json": #"{"pid":1624,"httpPort":49280,"csrfToken":"live"}"#,
            "other.json": #"{"pid":1624,"httpPort":1,"csrfToken":"no"}"#,
        ])
        XCTAssertEqual(
            AntigravityQuota.liveDaemon(in: d, alive: { $0 == 1624 }),
            AntigravityQuota.Daemon(port: 49280, token: "live"))
        XCTAssertNil(AntigravityQuota.liveDaemon(in: d, alive: { _ in false }), "Antigravity not running")
    }

    func testABadFileIsSkipped() throws {
        let d = try dir([
            "hub_1.json": #"{"pid":1,"httpPort":99999,"csrfToken":"x"}"#,
            "hub_2.json": #"{"pid":1,"httpPort":80,"csrfToken":""}"#,
            "hub_3.json": "not json",
        ])
        XCTAssertNil(AntigravityQuota.liveDaemon(in: d, alive: { _ in true }))
    }

    func testTheRequestStaysOnThisMac() throws {
        let r = try XCTUnwrap(AntigravityQuota.request(.init(port: 49280, token: "t")))
        XCTAssertEqual(r.url?.host, "127.0.0.1")
        XCTAssertEqual(r.url?.port, 49280)
        XCTAssertEqual(r.url?.path, AntigravityQuota.path)
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "X-Codeium-Csrf-Token"), "t")
    }

    @MainActor func testReadsOnlyWhenConnectedAndAtMostOnceAMinute() async throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/approval.json")
        var vm = try ViewModel.decode(Data(contentsOf: url))
        XCTAssertEqual(vm.usage.antigravity?.groups.map(\.name), ["Gemini", "Claude and GPT"])
        var calls = 0
        app.antigravity.fetch = {
            calls += 1
            return .init(quota: "{}", preset: "AGENT_PERMISSION_PRESET_TURBO")
        }
        vm.settings.agent.antigravityUsage = false
        app.apply(vm)
        app.antigravity.refresh(force: true)
        XCTAssertEqual(calls, 0, "not connected")
        vm.settings.agent.antigravityUsage = true
        app.apply(vm)
        let t = Date()
        app.antigravity.appCameForward("com.google.antigravity")
        try await Task.sleep(nanoseconds: 50_000_000)
        app.antigravity.refresh(now: t.addingTimeInterval(30))
        try await Task.sleep(nanoseconds: 50_000_000)
        app.antigravity.appCameForward("com.apple.Terminal")
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(bridge.sent.contains { $0.contains("antigravity_quota") })
        XCTAssertTrue(bridge.sent.contains { $0.contains("AGENT_PERMISSION_PRESET_TURBO") })
    }

    func testTheNotchShowsOneGroupEachSideAndAccountsKeepTheirWindows() {
        let five = LimitGauge(label: "5h", usedPct: 40, windowMins: 300)
        let week = LimitGauge(label: "7d", usedPct: 20, windowMins: 10_080)
        XCTAssertEqual(UsageGauge.sides([week, five]).left, five, "short window left, whatever the order")
        XCTAssertEqual(UsageGauge.sides([week]).left, nil, "a missing window is not drawn in its place")
        let g = LimitGauge(label: "Gemini 5h", usedPct: 15, windowMins: 300, mark: "G")
        let c = LimitGauge(label: "Claude and GPT 7d", usedPct: 50, windowMins: 10_080, mark: "C")
        XCTAssertEqual(UsageGauge.sides([g, c]).left, g)
        XCTAssertEqual(UsageGauge.sides([g, c]).right, c)
        let gTwo = LimitGauge(label: "Gemini 7d", usedPct: 15, windowMins: 10_080, mark: "G")
        XCTAssertEqual(UsageGauge.sides([gTwo, c]).left, gTwo, "both weekly: still one each side")
    }

    func testThePresetIsReadFromThePermissionAnswer() {
        XCTAssertEqual(
            AntigravityQuota.preset(#"{"globalPreset":"AGENT_PERMISSION_PRESET_TURBO"}"#), "AGENT_PERMISSION_PRESET_TURBO")
        XCTAssertNil(AntigravityQuota.preset(nil))
        XCTAssertNil(AntigravityQuota.preset("not json"))
        XCTAssertEqual(
            AntigravityQuota.request(.init(port: 1, token: "t"), path: AntigravityQuota.permissionsPath)?.url?.path,
            AntigravityQuota.permissionsPath)
    }
}
