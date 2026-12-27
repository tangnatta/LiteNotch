import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Builds and draws views that no other test reaches, in each state they
/// have, without a window: `ImageRenderer` draws off-screen, so nothing
/// appears on the developer's screen, takes focus or opens a menu. Each
/// drawing must come out the size it was given, which fails if a view
/// never finishes building or lays out to nothing.
@MainActor
final class OffscreenViewTests: XCTestCase {
    private static let size = CGSize(width: 560, height: 220)
    private var keep: [AppModel] = []

    private func draw<V: View>(_ view: V, _ what: String, size: CGSize = size, file: StaticString = #filePath, line: UInt = #line) {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        let image = renderer.nsImage
        XCTAssertEqual(image?.size, size, what, file: file, line: line)
    }

    private func panel(_ name: String, _ change: (inout ViewModel) -> Void = { _ in }) throws -> (ViewModel, PanelState, MockBridge) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture(name)
        change(&vm)
        model.apply(vm)
        keep.append(model)
        return (vm, model.primary, bridge)
    }

    private func request(_ questions: [AgentQuestion], truncated: Bool = false) -> PermissionRequest {
        let now = Int(Date().timeIntervalSince1970 * 1000)
        return PermissionRequest(
            id: "req-q", sessionId: "s1", project: "LiteNotch", toolName: questions.isEmpty ? "Bash" : "AskUserQuestion",
            summary: "cargo test", detail: String(repeating: "line\n", count: truncated ? 80 : 3), truncated: truncated,
            createdMs: now, expiresMs: now + 120_000, questions: questions)
    }

    private let single = AgentQuestion(
        header: "Branch", question: "Which branch should the release come from?",
        options: [QuestionOption(label: "main", description: "The protected branch"), QuestionOption(label: "beta")])
    private let multi = AgentQuestion(
        header: "Checks", question: String(repeating: "Which checks should run before the tag is pushed? ", count: 8),
        multiSelect: true,
        options: [
            QuestionOption(label: "Rust", description: String(repeating: "cargo test and clippy. ", count: 20)),
            QuestionOption(label: "Swift"), QuestionOption(label: "Bench"),
        ])
    private let open = AgentQuestion(header: "Name", question: "What should the tag be called?", options: [])

    func testApprovalsDrawInEveryForm() {
        var sent: [ShellCommand] = []
        for r in [request([]), request([], truncated: true)] {
            draw(ApprovalView(request: r, send: { sent.append($0) }), "approval, truncated \(r.truncated)")
        }
        for qs in [[single], [multi], [open], [single, multi, open]] {
            let r = request(qs)
            draw(ApprovalView(request: r, send: { sent.append($0) }), "question form via the approval, \(qs.count)")
            for armed in [false, true] {
                draw(QuestionForm(request: r, armed: armed, send: { sent.append($0) }), "question form, armed \(armed)")
            }
        }
        XCTAssertTrue(sent.isEmpty, "drawing alone never answers anything")
    }

    /// Shrunk to the strip, a waiting agent still shows as a dot.
    func testTheShrunkStripShowsTheWaitingDot() throws {
        func strip(waiting: Bool) throws -> Data {
            let (_, p, _) = try panel("idle") {
                $0.settings.appearance.shrink = .always
                $0.waiting = waiting
            }
            p.hasNotch = false
            XCTAssertTrue(p.layout.minimized)
            let renderer = ImageRenderer(content: NotchRootView(model: p).frame(width: 200, height: 40))
            return try XCTUnwrap(renderer.nsImage?.tiffRepresentation)
        }
        XCTAssertNotEqual(try strip(waiting: true), try strip(waiting: false))
    }

    func testAHalfAnsweredQuestionFormDraws() {
        let r = request([single, multi, open])
        var draft = QuestionDraft(r.questions)
        draft.toggle("main", in: 0)
        draft.next()
        draft.toggle("Swift", in: 1)
        draft.toggleNote(1, 0)
        QuestionForm.previewDraft = draft
        defer { QuestionForm.previewDraft = nil }
        draw(QuestionForm(request: r, armed: true, send: { _ in }), "half-answered")
    }

    func testTheMeetingPaneDrawsInEveryState() throws {
        let states: [(MeetingRunState, Int?)] = [(.stopped, nil), (.running, 1), (.paused, 2), (.finished, nil)]
        for (state, current) in states {
            let (vm, p, _) = try panel("idle") { vm in
                vm.meeting.runState = state
                vm.meeting.current = current
                let now = Int(Date().timeIntervalSince1970 * 1000)
                vm.meeting.endsAtMs = state == .running ? now + 300_000 : nil
                vm.meeting.runningSinceMs = state == .running ? now - 60_000 : nil
                vm.meeting.remainingSecs = 240
                vm.meeting.totalElapsedSecs = state == .finished ? vm.meeting.totalPlannedSecs + 120 : 600
                for i in vm.meeting.items.indices {
                    vm.meeting.items[i].state = current.map { i < $0 ? .done : i == $0 ? .running : .pending } ?? .done
                }
            }
            let m = vm.meeting
            draw(MeetingPane(vm: vm, model: p), "meeting pane, \(state)")
            draw(MeetingPresets(m: m, send: { _ in }), "presets, \(state)")
            draw(MeetingStartCard(m: m, send: { _ in }), "start card, \(state)")
            draw(MeetingRunCard(m: m, send: { _ in }), "run card, \(state)")
            draw(MeetingSummaryCard(m: m, send: { _ in }), "summary, \(state)")
            draw(AgendaList(m: m), "agenda, \(state)")
            draw(AgendaEditor(meeting: m, model: p), "agenda editor, \(state)")
        }
        for left in [600, 0, -90] { draw(OverrunText(left: left), "overrun \(left)", size: CGSize(width: 120, height: 40)) }
    }

    /// The whole notch, closed and open on every tab, for every fixture:
    /// the closed shapes, toasts, peeks and each tab's states.
    func testTheWholeNotchDrawsForEveryFixtureAndTab() throws {
        let names = try FileManager.default.contentsOfDirectory(
            atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Fixtures").path
        ).filter { $0.hasSuffix(".json") && $0 != "schema.json" }.map { String($0.dropLast(5)) }.sorted()
        XCTAssertGreaterThan(names.count, 20)
        for name in names {
            for style in [NotchStyle.attached, .island] {
                let (_, p, bridge) = try panel(name) {
                    $0.settings.appearance.notchStyle = style
                    OverflowTests.everythingOn(&$0, icons: .tree)
                }
                draw(NotchRootView(model: p), "\(name), \(style), closed", size: CGSize(width: 700, height: 300))
                p.open()
                for tab in Tab.allCases {
                    p.selectTab(tab)
                    draw(NotchRootView(model: p), "\(name), \(style), \(tab)", size: CGSize(width: 700, height: 300))
                }
                XCTAssertFalse(
                    bridge.sentObjects.contains { ["agent_decide", "agent_answer", "hooks_install"].contains($0["cmd"] as? String) },
                    "\(name): drawing sends no decision and installs nothing")
            }
        }
    }

    /// A temp PNG for image clips; never the user's own files.
    private func pngFile() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("offscreen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let url = dir.appendingPathComponent("img-test.png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return url.path
    }

    /// Everything on at once: a running timer and meeting, picked colours,
    /// a player without controls, image, file and rich clips, every pane.
    func testABusyPanelDrawsEveryTabAndPane() throws {
        let png = try pngFile()
        let images = try XCTUnwrap(Thumbnails.downsample(png, px: Thumbnails.rowPixels))
        XCTAssertEqual(images.width, 40, "a small image is not scaled up")
        let now = Int(Date().timeIntervalSince1970 * 1000)
        for (controllable, running) in [(false, true), (true, false)] {
            let (_, p, _) = try panel("media") { vm in
                OverflowTests.everythingOn(&vm, icons: .sun)
                vm.media?.controllable = controllable
                vm.media?.playing = running
                vm.timer.runState = running ? .running : .paused
                vm.timer.endsAtMs = running ? now + 90_000 : nil
                vm.timer.remainingSecs = 90
                vm.meeting.runState = running ? .running : .paused
                vm.meeting.current = 1
                vm.meeting.endsAtMs = running ? now + 60_000 : nil
                vm.colors = ["#FF8800", "#3366ff", "nonsense"]
                vm.clipboard.items = [
                    ClipView(id: 1, kind: .image, preview: "Image", sourceApp: "Preview", createdMs: now, pinned: true, imagePath: png),
                    ClipView(
                        id: 2, kind: .files, preview: "2 files", sourceApp: "Finder", createdMs: now - 60_000, pinned: false,
                        files: ["/tmp/a.txt", "/tmp/b.pdf"]),
                    ClipView(
                        id: 3, kind: .text, preview: "Formatted", sourceApp: nil, createdMs: now - 7_200_000, pinned: false, rich: true),
                ]
                vm.clipboard.total = 3
            }
            p.app?.shelf = .sample(count: 6, pick: 2)
            p.open()
            for tab in Tab.allCases {
                p.selectTab(tab)
                draw(NotchRootView(model: p), "busy, \(tab)", size: CGSize(width: 700, height: 300))
            }
            p.selectTab(.timer)
            for pane in TimerPane.allCases {
                p.timerPane = pane
                draw(NotchRootView(model: p), "busy, timer \(pane)", size: CGSize(width: 700, height: 300))
            }
            p.selectTab(.agents)
            for pane in AgentsPane.allCases {
                p.agentsPane = pane
                draw(NotchRootView(model: p), "busy, agents \(pane)", size: CGSize(width: 700, height: 300))
            }
            p.selectTab(.mac)
            p.app?.mac = .sample()
            for pane in UtilityPane.allCases {
                p.utilityPane = pane
                draw(NotchRootView(model: p), "busy, utilities \(pane)", size: CGSize(width: 700, height: 300))
            }
            p.selectTab(.clipboard)
            for id in [1, 2, 3] {
                p.clipPreview = id
                draw(NotchRootView(model: p), "busy, clip preview \(id)", size: CGSize(width: 700, height: 300))
            }
        }
    }

    private func decode<T: Decodable>(_ json: String) throws -> T {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(T.self, from: Data(json.utf8))
    }

    /// Settings › Agents with every agent connected and its limits read:
    /// the row bars come from `AccountsText.reading`.
    func testAgentLimitsReadAndDrawForEveryAccount() throws {
        var u: UsageSnapshot = try decode(
            """
            {"five_hour":{"used_pct":42,"resets_at_ms":\(Int(Date().timeIntervalSince1970 * 1000) + 3_600_000)},
             "seven_day":{"used_pct":18,"resets_at_ms":null},"updated_ms":1,
             "today":{"input":0,"output":0,"cache_read":0,"cache_write":0,"messages":0},"models":[],"projects":[],"week":[]}
            """)
        XCTAssertEqual(AccountsText.reading(.claudeCode, u).gauges.map(\.label), ["5h", "7d"])
        XCTAssertNil(AccountsText.reading(.claudeCode, u).error)
        XCTAssertEqual(AccountsText.reading(.claudeApp, u).gauges.count, 0, "the desktop app never borrows the terminal's")
        XCTAssertEqual(AccountsText.reading(.codex, u).error, "Shows after Codex\u{2019}s next reply")
        u.web = [try decode(#"{"id":"\#(ClaudeAppSignIn.accountId)","label":"Claude","updated_ms":1,"error":"Sign in to Claude"}"#)]
        XCTAssertEqual(AccountsText.reading(.claudeApp, u).error, "Sign in to Claude", "nothing read: the reason shows")
        u.web[0].fiveHour = try decode(#"{"used_pct":91}"#)
        XCTAssertEqual(AccountsText.reading(.claudeApp, u).gauges.first?.usedPct, 91)
        u.codex = try decode(
            #"{"primary":{"used_pct":70,"window_mins":10080},"secondary":{"used_pct":5,"window_mins":300},"updated_ms":1}"#)
        XCTAssertEqual(AccountsText.reading(.codex, u).gauges.map(\.windowMins), [300, 10_080], "short window first")
        u.fiveHour = nil
        u.sevenDay = nil
        XCTAssertEqual(AccountsText.reading(.claudeCode, u).error, "Shows after your next Claude Code message")

        let (_, p, _) = try panel("usage-gauges") { vm in
            vm.usage = u
            vm.settings.agent.oauthUsage = true
            vm.settings.agent.codexUsage = true
            vm.settings.agent.webAccounts = [WebAccount(id: ClaudeAppSignIn.accountId, label: "Claude")]
            vm.settings.appearance.accent = "#33AAFF"
        }
        p.open()
        for section in [SettingsSection.agents, .general] {
            p.selectTab(.settings)
            p.settingsSection = section
            draw(NotchRootView(model: p), "Settings › \(section.title) with limits", size: CGSize(width: 700, height: 300))
        }
    }

    /// Home's day card with the sun icons sits on the sky; an opaque tile
    /// fill once hid it (reported: a flat dark card where 0.2.10 had the sky).
    func testTheDayCardWithSunIconsDrawsTheSky() throws {
        func pixel(_ icons: DayIcons) throws -> NSColor? {
            let (_, p, _) = try panel("day") { vm in
                let now = Int(Date().timeIntervalSince1970 * 1000)
                vm.day?.startMs = now - 3 * 3_600_000
                vm.day?.endMs = now + 5 * 3_600_000
                vm.settings.day.icons = icons
                vm.settings.day.homeCard = .day
                vm.settings.appearance.theme = .dark
            }
            p.open()
            p.tab = .home
            let renderer = ImageRenderer(content: NotchRootView(model: p).frame(width: 700, height: 300))
            renderer.scale = 1
            guard let cg = renderer.cgImage else { return nil }
            return NSBitmapImageRep(cgImage: cg).colorAt(x: 70, y: 100)?.usingColorSpace(.sRGB)
        }
        let sky = try XCTUnwrap(pixel(.sun))
        let tile = try XCTUnwrap(pixel(.tree))
        XCTAssertGreaterThan(sky.blueComponent - sky.redComponent, 0.1, "the day sky is blue: \(sky)")
        XCTAssertNotEqual(sky, tile)
    }

    /// Every Home tile kind at every size it offers, in every fixture's
    /// state (music, timer, agents, wellness…), light and dark, so no tile
    /// view is left unbuilt.
    func testEveryHomeTileKindAndSizeDraws() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: fixtureDir.path)
            .filter { $0.hasSuffix(".json") && $0 != "schema.json" }.map { String($0.dropLast(5)) }.sorted()
        for name in names {
            for kind in TileKind.allCases where kind != .card {
                for size in HomeConfig.sizes(kind) {
                    let (_, p, _) = try panel(name) { vm in
                        vm.settings.home.tiles = [HomeTile(kind, size)]
                        vm.settings.appearance.theme = name.count % 2 == 0 ? .dark : .light
                    }
                    p.open()
                    p.tab = .home
                    draw(NotchRootView(model: p), "\(name) \(kind) \(size)", size: CGSize(width: 700, height: 300))
                }
            }
            keep.removeAll()
        }
        // Edit mode (stand-ins, edit chrome, the free "+" cells) and the welcome, for each preset.
        for preset in HomeConfig.presets {
            for editing in [true, false] {
                let (_, p, _) = try panel("media") { $0.settings.home.tiles = preset.tiles }
                p.open()
                p.tab = .home
                p.homeEditing = editing
                p.welcome = !editing
                draw(NotchRootView(model: p), "\(preset.name) editing \(editing)", size: CGSize(width: 700, height: 300))
            }
        }
    }
}
