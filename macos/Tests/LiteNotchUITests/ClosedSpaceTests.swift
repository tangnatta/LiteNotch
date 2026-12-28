import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Reported: in the Island style the icon and time were drawn outside the
/// black shape. The shape was sized by one rule and the content laid out by
/// another.
///
/// A Mac has a camera housing or it does not, and the user picks Attached or
/// Island on either, so there are four layouts. In each, whatever the
/// closed notch shows must fit inside the shape the layout gives it.
@MainActor
final class ClosedSpaceTests: XCTestCase {
    private struct Machine {
        let name: String
        let layout: NotchLayout
    }

    private var machines: [Machine] {
        let notch = CGSize(width: 185, height: 32)
        return [
            Machine(name: "notch, attached", layout: NotchLayout(style: .attached, notch: notch, hasNotch: true, menuBarHeight: 32)),
            Machine(name: "notch, island", layout: NotchLayout(style: .island, notch: notch, hasNotch: true, menuBarHeight: 32)),
            Machine(
                name: "no notch, attached",
                layout: NotchLayout(
                    style: .attached, notch: NotchGeometry.fallbackSize,
                    hasNotch: false, menuBarHeight: 24)),
            Machine(
                name: "no notch, island",
                layout: NotchLayout(
                    style: .island, notch: NotchGeometry.fallbackSize,
                    hasNotch: false, menuBarHeight: 24)),
        ]
    }

    /// Running activities with the widest values they show: an hour-long
    /// countdown, a meeting item far over time, several agents.
    private var activities: [CompactView] {
        let now = Int(Date().timeIntervalSince1970 * 1000)
        func c(_ kind: ActivityKind, _ title: String, _ value: String = "", ends: Int? = nil, count: Int = 1) -> CompactView {
            CompactView(kind: kind, title: title, value: value, endsAtMs: ends, totalSecs: nil, count: count)
        }
        return [
            c(.meeting, "Stand-up", ends: now - 754_000),
            c(.meeting, "Stand-up", "Paused"),
            c(.calendar, "Design review", ends: now + 3_590_000),
            c(.timer, "Timer", ends: now + 3_590_000),
            c(.timer, "Timer", "59:59"),
            c(.pomodoro, "Focus", ends: now + 3_590_000),
            c(.pomodoro, "Break", "4:59"),
            c(.media, "Weightless", "Marconi Union"),
            c(.caffeine, "Awake", ends: now + 3_590_000),
            c(.caffeine, "Awake", "lid"),
            c(.agent, "api", "working", count: 3),
            c(.mic, "Microphone"),
            c(.camera, "Camera"),
            CompactView(
                kind: .mic, title: "Microphone and camera", value: "", endsAtMs: nil, totalSecs: nil, count: 0,
                cameraToo: true),
            // Midnight before a 10:00 start, and two hours over.
            CompactView(
                kind: .day, title: "Day", value: "", endsAtMs: now + 18 * 3_600_000,
                totalSecs: 8 * 3600, count: 1),
            CompactView(
                kind: .day, title: "Day", value: "", endsAtMs: now - 2 * 3_600_000,
                totalSecs: 8 * 3600, count: 1),
            // A full gauge counting down, and one standing still.
            CompactView(kind: .body, title: "Water", value: "", endsAtMs: now + 5_400_000, totalSecs: 5400, count: 1),
            c(.body, "Stretch", "100%"),
            c(.body, "Wander", "100%"),
            // Both limits full: the widest percentages.
            CompactView(
                kind: .usage, title: "Claude", value: "", endsAtMs: nil, totalSecs: nil, count: 0,
                gauges: [LimitGauge(label: "5h", usedPct: 100), LimitGauge(label: "7d", usedPct: 100, windowMins: 10_080)]),
            // Only the week reported: it keeps the right side.
            CompactView(
                kind: .usage, title: "Claude", value: "", endsAtMs: nil, totalSecs: nil, count: 0,
                gauges: [LimitGauge(label: "7d", usedPct: 100, windowMins: 10_080)]),
        ]
    }

    /// The wider of the two day icon styles (sun or plant).
    private func width<V: View>(_ view: V, ring: Bool = false) -> CGFloat {
        DayIcons.allCases.map { icons in
            NSHostingController(
                rootView: view.fixedSize().environment(\.colorScheme, .dark).environment(\.dayIcons, icons)
                    .environment(\.approvalRing, ring)
            )
            .sizeThatFits(in: CGSize(width: 2000, height: 100)).width
        }.max() ?? 0
    }

    private func view(_ content: ClosedContent, _ layout: NotchLayout) -> ClosedActivityView {
        if layout.island {
            return ClosedActivityView(
                content: content, notchWidth: layout.centerWidth, ear: 0,
                wing: layout.wingWidth(for: content),
                edgePadding: NotchGeometry.islandWingPadding,
                artworkSize: layout.artworkSize,
                artworkInset: layout.artworkInset,
                oneRow: layout.oneRow)
        }
        let w = layout.wings(for: content)
        return ClosedActivityView(
            content: content, notchWidth: layout.notch.width, ear: 0,
            wing: w.left, rightWing: w.right, oneRow: layout.oneRow, mediaEdge: layout.mediaEdge)
    }

    /// Fails when what is drawn is wider than the room the layout gives it.
    private func check(_ content: ClosedContent, on m: Machine, _ what: String) {
        let v = view(content, m.layout)
        let shape = m.layout.size(for: .closed, content: content).width - (m.layout.island ? 0 : 2 * NotchGeometry.closedEar)
        if m.layout.oneRow, content.primary != nil {
            XCTAssertLessThanOrEqual(width(v.row), shape + 0.5, "\(m.name): \(what) in one row")
        } else {
            let w = m.layout.wings(for: content)
            XCTAssertLessThanOrEqual(width(v.left), w.left + 0.5, "\(m.name): left side of \(what)")
            XCTAssertLessThanOrEqual(width(v.right), w.right + 0.5, "\(m.name): right side of \(what)")
            XCTAssertEqual(
                shape, m.layout.centerWidth + w.left + w.right, accuracy: 0.5,
                "\(m.name): the shape is the middle plus both sides for \(what)")
        }
    }

    /// Reported: the approval row was wider than the shape in the Island
    /// style without a notch: the tool's name was estimated, not measured.
    func testTheApprovalRowFitsItsShapeForAnyToolName() {
        // Beside a camera housing the wings are another rule, and stay as they are.
        for m in machines where m.layout.oneRow {
            for tool in [
                "Bash", "Write", "WebFetch", "WebSearch", "AskUserQuestion", "mcp__Gmail__WWWW",
                "mcp__claude_ai_Google_Drive__get_shared_drive_metadata_and_every_file_permission",
            ] {
                for count in [1, 2, 12] {
                    let a = CompactView(kind: .approval, title: "api", value: tool, endsAtMs: nil, totalSecs: nil, count: count)
                    check(ClosedContent(primary: a), on: m, "approval \(tool) x\(count)")
                    check(ClosedContent(primary: a, waiting: true), on: m, "approval \(tool) x\(count) with the dot")
                }
            }
        }
    }

    func testALongToolNamesWidthIsCapped() {
        func row(_ tool: String) -> CGFloat {
            NotchGeometry.rowValueWidth(
                CompactView(kind: .approval, title: "api", value: tool, endsAtMs: nil, totalSecs: nil, count: 1))
        }
        XCTAssertLessThan(row("Bash"), NotchGeometry.approvalNameMax)
        XCTAssertEqual(row(String(repeating: "mcp__tool", count: 20)), NotchGeometry.approvalNameMax)
    }

    /// The dot with its countdown ring takes a wider frame than the dot
    /// alone, and still fits: a row's icon slot and a wing both hold it.
    func testTheApprovalRingFitsInEveryLayout() {
        let ends = Int(Date().timeIntervalSince1970 * 1000) + 90_000
        let approval = CompactView(kind: .approval, title: "api", value: "Bash", endsAtMs: ends, totalSecs: 120, count: 1)
        for m in machines {
            let v = view(ClosedContent(primary: approval), m.layout)
            if m.layout.oneRow {
                XCTAssertEqual(width(v.row, ring: true), width(v.row), accuracy: 0.5, m.name)
            } else {
                XCTAssertGreaterThan(width(v.left, ring: true), width(v.left), m.name)
                XCTAssertLessThanOrEqual(width(v.left, ring: true), m.layout.wings(for: v.content).left + 0.5, m.name)
            }
        }
    }

    /// Music sharing the notch keeps the ordinary padding, as the other
    /// side does; the tighter `mediaEdge` is for music alone. With it the
    /// artwork sat 6 pt from its end and the other activity 12 pt.
    func testMusicPairedHasTheSamePaddingAtBothEnds() {
        let media = CompactView(kind: .media, title: "Song", value: "", endsAtMs: nil, totalSecs: nil, count: 0)
        let agent = CompactView(kind: .agent, title: "Fix CI", value: "", endsAtMs: nil, totalSecs: nil, count: 1)
        let pair = ClosedContent(primary: media, secondary: agent)
        func left(_ edge: CGFloat?) -> CGFloat {
            width(ClosedActivityView(content: pair, notchWidth: 185, ear: 0, wing: 80, mediaEdge: edge).left)
        }
        XCTAssertEqual(left(6), left(nil), accuracy: 0.5)
        let alone = ClosedContent(primary: media)
        XCTAssertEqual(
            width(ClosedActivityView(content: alone, notchWidth: 185, ear: 0, wing: 40, mediaEdge: 6).left)
                + 6,
            width(ClosedActivityView(content: alone, notchWidth: 185, ear: 0, wing: 40).left), accuracy: 0.5)
    }

    /// Two activities beside a notch: each side as wide as its own. An
    /// agent's icon beside the stretch gauge once had the gauge's width,
    /// most of it empty; day progress alone had an empty right side as wide
    /// as its left.
    func testEachSideOfANotchFitsItsOwnActivity() {
        let agent = CompactView(kind: .agent, title: "Fix CI", value: "", endsAtMs: nil, totalSecs: nil, count: 1)
        let gauge = CompactView(kind: .body, title: "Stretch", value: "0%", endsAtMs: nil, totalSecs: 3600, count: 0)
        for island in [false, true] {
            let layout = NotchLayout(
                style: island ? .island : .attached, notch: CGSize(width: 185, height: 32), hasNotch: true,
                menuBarHeight: 32)
            let pair = layout.wings(for: ClosedContent(primary: agent, secondary: gauge))
            XCTAssertLessThan(pair.left, pair.right - 30, "island \(island)")
            let day = layout.wings(for: ClosedContent(primary: gauge))
            XCTAssertLessThanOrEqual(day.right, 12, "island \(island)")
            XCTAssertEqual(layout.shift(for: .closed, content: ClosedContent(primary: gauge)), (day.right - day.left) / 2)
        }
    }

    /// The camera is in the middle of the screen, the shape `shift` from it:
    /// what a peek draws on either side stays the island's padding clear.
    func testEveryPeekClearsTheCameraBesideAnIsland() throws {
        let peeks = [
            "peek-battery", "peek-eye-break", "peek-move", "peek-quote", "peek-sound", "peek-still-working",
            "peek-thermal", "peek-track", "peek-warning", "peek-level", "peek-level-muted", "peek-level-brightness",
        ]
        for height: CGFloat in [32, 38] {
            let layout = NotchLayout(
                style: .island, notch: CGSize(width: 185, height: height), hasNotch: true, menuBarHeight: height)
            for name in peeks {
                let shown = ClosedContent(view: try fixture(name))
                for waiting in [false, true] {
                    let content = ClosedContent(primary: shown.primary, waiting: waiting)
                    let w = layout.wings(for: content)
                    let v = ClosedActivityView(
                        content: content, notchWidth: layout.centerWidth, ear: 0, wing: w.left, rightWing: w.right,
                        edgePadding: NotchGeometry.islandWingPadding, artworkSize: layout.artworkSize,
                        artworkInset: layout.artworkInset)
                    let size = layout.size(for: .closed, content: content)
                    let minX = layout.shift(for: .closed, content: content) - size.width / 2
                    let cameraLeft = -layout.notch.width / 2
                    let what = "\(name) on a \(height) pt notch, dot \(waiting)"
                    XCTAssertGreaterThanOrEqual(
                        cameraLeft - (minX + width(v.left)), NotchGeometry.islandWingPadding - 0.5, "left of \(what)")
                    // Fitted text starts `peekNotchGap` from the camera;
                    // otherwise it ends at the outer edge.
                    let right = w.left != w.right ? NotchGeometry.peekNotchGap : w.right - width(v.right)
                    XCTAssertGreaterThanOrEqual(right, NotchGeometry.islandWingPadding - 0.5, "right of \(what)")
                }
            }
        }
    }

    /// Music beside an island: artwork and equaliser keep off the camera,
    /// alone or sharing, on either notch height.
    func testMusicKeepsOffTheCameraBesideAnIsland() {
        let music = CompactView(kind: .media, title: "Song", value: "Artist", endsAtMs: nil, totalSecs: nil, count: 0)
        for height: CGFloat in [32, 38] {
            let layout = NotchLayout(
                style: .island, notch: CGSize(width: 185, height: height), hasNotch: true, menuBarHeight: height)
            for content in [ClosedContent(primary: music), ClosedContent(primary: music, secondary: music)] {
                let w = layout.wings(for: content)
                let v = ClosedActivityView(
                    content: content, notchWidth: layout.centerWidth, ear: 0, wing: w.left, rightWing: w.right,
                    edgePadding: NotchGeometry.islandWingPadding, artworkSize: layout.artworkSize,
                    artworkInset: layout.artworkInset)
                XCTAssertGreaterThanOrEqual(w.left - width(v.left), 4, "\(height), pair \(content.secondary != nil)")
            }
        }
    }

    func testOneActivityFitsItsShapeOnEveryMachineAndStyle() {
        for m in machines {
            for a in activities {
                check(ClosedContent(primary: a), on: m, "\(a.kind) \(a.value)")
                check(ClosedContent(primary: a, waiting: true), on: m, "\(a.kind) \(a.value) with the dot")
            }
            check(ClosedContent(primary: nil, waiting: true), on: m, "the dot alone")
        }
    }

    /// Volume and brightness: the widest level, muted and brightness fit
    /// every layout, with and without the dot, and the shape does not
    /// change with the level.
    func testTheLevelPeekFitsEveryLayoutAndKeepsItsSize() throws {
        for m in machines {
            var sizes: Set<CGFloat> = []
            for name in ["peek-level", "peek-level-muted", "peek-level-brightness"] {
                let c = try fixture(name).compact
                check(ClosedContent(primary: c), on: m, name)
                check(ClosedContent(primary: c, waiting: true), on: m, "\(name) with the dot")
                sizes.insert(m.layout.size(for: .closed, content: ClosedContent(primary: c)).width)
            }
            XCTAssertEqual(sizes.count, 1, "\(m.name): one size for every level")
        }
    }

    func testTwoActivitiesFitTheirShapeOnEveryMachineAndStyle() {
        for m in machines {
            for a in activities {
                for b in activities where a.kind != b.kind && a.kind != .usage && b.kind != .usage {  // the gauges never share
                    check(
                        ClosedContent(primary: a, secondary: b, waiting: true), on: m,
                        "\(a.kind) \(a.value) + \(b.kind) \(b.value) with the dot")
                }
            }
        }
    }

    /// The count after the dot: fits without a notch in both styles, and
    /// changes nothing beside a camera housing.
    func testTheWaitingCountFitsWithoutANotchAndLeavesTheNotchAlone() {
        for m in machines {
            for a in activities.map(Optional.some) + [nil] {
                let plain = ClosedContent(primary: a, waiting: true)
                let counted = ClosedContent(primary: a, waiting: true, waitingCount: 12)
                check(counted, on: m, "\(a.map { "\($0.kind) \($0.value)" } ?? "the dot alone") with 12 waiting")
                let before = m.layout.size(for: .closed, content: plain).width
                let after = m.layout.size(for: .closed, content: counted).width
                if m.layout.hasNotch {
                    XCTAssertEqual(before, after, m.name)
                    XCTAssertEqual(width(view(plain, m.layout)), width(view(counted, m.layout)), m.name)
                } else if a != nil {
                    XCTAssertGreaterThan(width(view(counted, m.layout).row), width(view(plain, m.layout).row), m.name)
                }
            }
        }
        XCTAssertEqual(ClosedContent(primary: nil, waiting: true, waitingCount: 1).waitingCount, 0)
        XCTAssertEqual(ClosedContent(primary: nil, waiting: false, waitingCount: 3).waitingCount, 0)
    }

    /// Paused digits are dimmed; running ones and the preview's stand-ins are not.
    func testOnlyAPausedCountdownIsPaused() {
        func c(_ kind: ActivityKind, ends: Int? = nil, total: Int? = 1500) -> CompactView {
            CompactView(kind: kind, title: "", value: "9:59", endsAtMs: ends, totalSecs: total, count: 1)
        }
        XCTAssertTrue(ClosedActivityView.isPaused(c(.pomodoro)))
        XCTAssertTrue(ClosedActivityView.isPaused(c(.timer)))
        XCTAssertFalse(ClosedActivityView.isPaused(c(.timer, ends: 1)))
        XCTAssertFalse(ClosedActivityView.isPaused(c(.timer, total: nil)))
        XCTAssertFalse(ClosedActivityView.isPaused(c(.meeting)))
    }

    func testTheSettingsPreviewDrawsInsideItsShapeInEveryLayout() {
        for hasNotch in [true, false] {
            for island in [false, true] {
                let layout = NotchPreview.layout(island: island, hasNotch: hasNotch)
                XCTAssertEqual(layout.oneRow, !hasNotch)
                for s in NotchPriority.situations {
                    let content = NotchPriority.content(for: s, config: .default)
                    let shape = NotchPreview.shapeWidth(layout, content: content)
                    let v = view(content, layout)
                    let name = "\(hasNotch ? "notch" : "no notch"), \(island ? "island" : "attached"), \(s.title)"
                    if layout.oneRow, content.primary != nil {
                        XCTAssertLessThanOrEqual(width(v.row), shape + 0.5, name)
                    } else {
                        let w = layout.wings(for: content)
                        XCTAssertLessThanOrEqual(width(v.left), w.left + 0.5, name)
                        XCTAssertLessThanOrEqual(width(v.right), w.right + 0.5, name)
                        XCTAssertEqual(shape, layout.centerWidth + w.left + w.right, accuracy: 0.5, name)
                    }
                    // Room for it inside the Settings pane.
                    XCTAssertLessThanOrEqual(shape, 400, name)
                }
            }
        }
    }

    // MARK: Shrink

    func testShrinkWithACameraHousingOnlyHasAlways() {
        let busy = ClosedContent(primary: activities[5])
        let empty = ClosedContent(primary: nil)
        // Without a notch: unchanged.
        XCTAssertTrue(NotchLayout.shrinks(.whenEmpty, content: empty, peek: false, hasNotch: false))
        XCTAssertFalse(NotchLayout.shrinks(.whenEmpty, content: busy, peek: false, hasNotch: false))
        XCTAssertTrue(NotchLayout.shrinks(.always, content: busy, peek: false, hasNotch: false))
        // With one: "when empty" means nothing (an empty notch already is
        // just the notch); "always" keeps the sides clear, except for a peek.
        XCTAssertFalse(NotchLayout.shrinks(.whenEmpty, content: empty, peek: false, hasNotch: true))
        XCTAssertFalse(NotchLayout.shrinks(.whenEmpty, content: busy, peek: false, hasNotch: true))
        XCTAssertTrue(NotchLayout.shrinks(.always, content: busy, peek: false, hasNotch: true))
        XCTAssertFalse(NotchLayout.shrinks(.always, content: busy, peek: true, hasNotch: true))
        XCTAssertFalse(NotchLayout.shrinks(.off, content: busy, peek: false, hasNotch: true))

        // Shrunk beside a housing, the shape is the bare notch: full height,
        // so the pointer finds it, and nothing beside it.
        let notch = CGSize(width: 185, height: 32)
        for style in [NotchStyle.attached, .island] {
            let shrunk = NotchLayout(style: style, notch: notch, hasNotch: true, menuBarHeight: 32, minimized: true)
            let plain = NotchLayout(style: style, notch: notch, hasNotch: true, menuBarHeight: 32)
            XCTAssertEqual(shrunk.size(for: .closed, content: busy), plain.size(for: .closed, content: empty), "\(style)")
            XCTAssertGreaterThan(shrunk.size(for: .closed, content: busy).height, NotchGeometry.minimizedSize.height)
            // Open and as a toast it is the full shape.
            XCTAssertEqual(shrunk.size(for: .expanded, content: busy), plain.size(for: .expanded, content: busy))
            XCTAssertEqual(shrunk.size(for: .toast, content: busy), plain.size(for: .toast, content: busy))
        }
        // Without a housing it is still the thin strip.
        let strip = NotchLayout(
            style: .attached, notch: NotchGeometry.fallbackSize, hasNotch: false, menuBarHeight: 24,
            minimized: true)
        XCTAssertEqual(strip.size(for: .closed, content: busy), NotchGeometry.minimizedSize)
    }

    // MARK: Smaller things from the same round

    /// Reported: the number in a `− 12 +` control could not be edited. The
    /// typing was ended by "not focused" before the field ever had focus.
    func testStepperTypingEndsOnlyWhenAFocusItHadIsLost() {
        XCTAssertFalse(MiniStepper.endsTyping(focused: false, hadFocus: false), "just opened")
        XCTAssertFalse(MiniStepper.endsTyping(focused: true, hadFocus: true))
        XCTAssertTrue(MiniStepper.endsTyping(focused: false, hadFocus: true), "the user clicked or tabbed away")
    }

    func testFocusAndBreakHaveDifferentIcons() {
        XCTAssertEqual(ClosedActivityView.pomodoroSymbol(title: "Focus"), "tomato")
        XCTAssertEqual(ClosedActivityView.pomodoroSymbol(title: "Pomodoro"), "tomato")
        XCTAssertEqual(ClosedActivityView.pomodoroSymbol(title: "Break"), "leaf.fill")
        XCTAssertEqual(ClosedActivityView.pomodoroSymbol(title: "Long break"), "leaf.fill")
    }

    func testTheSoundSettingAndItsPicker() throws {
        XCTAssertEqual(SoundConfig.default, SoundConfig(enabled: true, name: "Glass"))
        XCTAssertTrue(SoundConfig.sounds.contains(SoundConfig.defaultName))
        XCTAssertEqual(SoundPicker.next(after: "Glass", step: 1), "Hero")
        XCTAssertEqual(SoundPicker.next(after: "Glass", step: -1), "Funk")
        XCTAssertEqual(SoundPicker.next(after: "Tink", step: 1), "Basso", "wraps round")
        XCTAssertEqual(SoundPicker.next(after: "Basso", step: -1), "Tink")
        XCTAssertEqual(SoundPicker.next(after: "not a sound", step: 1), "Glass")
        XCTAssertEqual(ShellCommand.soundPreview(name: "Ping").encode(), #"{"cmd":"sound_preview","name":"Ping"}"#)

        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/idle.json")
        var settings = try ViewModel.decode(Data(contentsOf: url)).settings
        XCTAssertEqual(settings.sound, .default, "what the core sends by default")
        settings.sound = SoundConfig(enabled: false, name: "Hero")
        let sent = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(ShellCommand.setSettings(settings).encode().utf8)) as? [String: Any])
        let sound = try XCTUnwrap((sent["settings"] as? [String: Any])?["sound"] as? [String: Any])
        XCTAssertEqual(sound as NSDictionary, ["enabled": false, "name": "Hero"] as NSDictionary)
    }
}
