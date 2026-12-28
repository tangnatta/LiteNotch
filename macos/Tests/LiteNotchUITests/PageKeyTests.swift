import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Keys inside a page (`PageKeys`): the mapping, the lists, Esc's order,
/// the "?" sheet and the focus ring.
@MainActor
final class PageKeyTests: XCTestCase {
    private var keep: [AppModel] = []

    private func panel(_ name: String, _ change: (inout ViewModel) -> Void = { _ in }) throws -> (MockBridge, PanelState) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture(name)
        change(&vm)
        model.apply(vm)
        keep.append(model)
        model.primary.open()
        return (bridge, model.primary)
    }

    /// Reported (Dec 2026): clicking Next left the focus ring around it.
    func testTheFocusRingShowsOnlyWhenAKeyMovedFocus() {
        XCTAssertTrue(FocusRing.shows(focused: true, by: .keyDown))
        XCTAssertFalse(FocusRing.shows(focused: true, by: .leftMouseDown))
        XCTAssertFalse(FocusRing.shows(focused: true, by: .leftMouseUp))
        XCTAssertFalse(FocusRing.shows(focused: true, by: nil))
        XCTAssertFalse(FocusRing.shows(focused: false, by: .keyDown))
    }

    func testKeysMapByCodeAndCharacter() {
        XCTAssertEqual(PageKeys.key(keyCode: kVK_UpArrow, characters: nil, flags: []), .up)
        XCTAssertEqual(PageKeys.key(keyCode: kVK_Return, characters: "\r", flags: []), .enter)
        XCTAssertEqual(PageKeys.key(keyCode: kVK_Delete, characters: nil, flags: []), .delete)
        XCTAssertEqual(PageKeys.key(keyCode: kVK_Space, characters: " ", flags: []), .space)
        XCTAssertEqual(PageKeys.key(keyCode: kVK_ANSI_Slash, characters: "?", flags: .shift), .help)
        XCTAssertEqual(PageKeys.key(keyCode: kVK_ANSI_Slash, characters: "/", flags: []), .type(""))
        XCTAssertEqual(PageKeys.key(keyCode: kVK_ANSI_K, characters: "K", flags: .shift), .type("K"))
        // Thai is a letter too.
        XCTAssertEqual(PageKeys.key(keyCode: kVK_ANSI_D, characters: "ก", flags: []), .type("ก"))
        XCTAssertNil(PageKeys.key(keyCode: kVK_ANSI_K, characters: "k", flags: .command))
        XCTAssertNil(PageKeys.key(keyCode: kVK_UpArrow, characters: nil, flags: .option))
        XCTAssertNil(PageKeys.key(keyCode: kVK_ANSI_Minus, characters: "-", flags: []))
    }

    func testEachPageUsesOnlyItsOwnKeys() {
        typealias C = PageKeys.Context
        XCTAssertEqual(PageKeys.action(.down, C(tab: .clipboard)), .select(1))
        XCTAssertEqual(PageKeys.action(.delete, C(tab: .clipboard)), .delete)
        XCTAssertNil(PageKeys.action(.delete, C(tab: .inbox)), "the inbox deletes nothing")
        XCTAssertNil(PageKeys.action(.delete, C(tab: .agents)))
        XCTAssertNil(PageKeys.action(.down, C(tab: .agents, agentsPane: .usage)))
        XCTAssertNil(PageKeys.action(.down, C(tab: .clipboard, deeper: true)), "a preview has no list")
        XCTAssertNil(PageKeys.action(.enter, C(tab: .calendar, calendarList: false)))
        XCTAssertNil(PageKeys.action(.down, C(tab: .home)), "↑ ↓ stay the key view loop")
        XCTAssertEqual(PageKeys.action(.space, C(tab: .music)), .playPause)
        XCTAssertEqual(PageKeys.action(.space, C(tab: .timer)), .focusToggle)
        XCTAssertEqual(PageKeys.action(.space, C(tab: .timer, timerPane: .countdown)), .timerToggle)
        XCTAssertNil(PageKeys.action(.space, C(tab: .timer, timerPane: .meeting)))
        XCTAssertEqual(PageKeys.action(.space, C(tab: .wellness)), .drink)
        XCTAssertEqual(PageKeys.action(.type("a"), C(tab: .settings)), .search("a"))
        XCTAssertNil(PageKeys.action(.type("a"), C(tab: .music)))
        XCTAssertNil(PageKeys.action(.type("a"), C(tab: .notes, deeper: true)), "the open note is not searched")
        for tab in Tab.allCases { XCTAssertEqual(PageKeys.action(.help, C(tab: tab)), .help) }
    }

    func testTheSelectionStaysInTheList() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(PanelState.step(ids, from: nil, by: 1), "a")
        XCTAssertEqual(PanelState.step(ids, from: nil, by: -1), "c")
        XCTAssertEqual(PanelState.step(ids, from: "c", by: 1), "c")
        XCTAssertEqual(PanelState.step(ids, from: "a", by: -1), "a")
        XCTAssertEqual(PanelState.step(ids, from: "gone", by: 1), "a")
        XCTAssertNil(PanelState.step([], from: "a", by: 1))
    }

    func testArrowsWalkTheClipboardAndReturnCopies() throws {
        let (bridge, p) = try panel("media")
        p.selectTab(.clipboard)
        let ids = p.listIDs()
        XCTAssertGreaterThan(ids.count, 1)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.listSelection, ids[0])
        for _ in 0..<10 { _ = p.pageKey(.down) }
        XCTAssertEqual(p.listSelection, ids.last)
        XCTAssertTrue(p.pageKey(.enter))
        XCTAssertTrue(bridge.sent.last?.contains("clip_copy") == true)
        // ⌫ arms, the second deletes, the row before takes its place.
        XCTAssertTrue(p.pageKey(.delete))
        XCTAssertEqual(p.deleteArmed, ids.last)
        XCTAssertFalse(bridge.sent.last?.contains("clip_remove") == true)
        XCTAssertTrue(p.pageKey(.delete))
        XCTAssertTrue(bridge.sent.last?.contains("clip_remove") == true)
        XCTAssertEqual(p.listSelection, ids[ids.count - 2])
        // Another tab starts with no row.
        p.selectTab(.inbox)
        XCTAssertNil(p.listSelection)
    }

    func testSpaceIsThePageMainAction() throws {
        let (bridge, p) = try panel("media")
        p.selectTab(.music)
        XCTAssertTrue(p.pageKey(.space))
        XCTAssertTrue(bridge.sent.last?.contains("play_pause") == true)
        p.selectTab(.timer)
        p.timerPane = .focus
        XCTAssertTrue(p.pageKey(.space))
        XCTAssertTrue(bridge.sent.last?.contains("pomodoro_toggle") == true)
        p.selectTab(.home)
        XCTAssertFalse(p.pageKey(.space), "Home has no main action: Space goes to AppKit")
    }

    func testTypingFocusesTheSearch() throws {
        let (_, p) = try panel("idle")
        p.selectTab(.settings)
        XCTAssertTrue(p.pageKey(.type("k")))
        XCTAssertEqual(p.searchRequest?.text, "k")
        XCTAssertTrue(p.keyboardRequested)
    }

    /// No key answers an approval: the page keys do nothing under one.
    func testAnApprovalTakesNoPageKey() throws {
        let (bridge, p) = try panel("approval")
        p.selectTab(.clipboard)
        let before = bridge.sent.count
        for k in [PageKey.down, .enter, .space, .delete, .delete, .help, .type("a")] {
            XCTAssertFalse(p.pageKey(k), "\(k)")
        }
        XCTAssertEqual(bridge.sent.count, before)
        XCTAssertFalse(p.keysHelp)
    }

    /// Utilities: ↑ ↓ walk the sidebar's pages, Esc goes back to Overview, then closes.
    func testUtilitiesKeysWalkTheSidebarAndEscGoesToOverview() throws {
        let (_, p) = try panel("idle") {
            $0.settings.mac.enabled = true
            $0.settings.mac.buildFolders = false
        }
        p.selectTab(.mac)
        XCTAssertEqual(p.utilityPane, .overview)
        XCTAssertEqual(p.backStep, .close)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.utilityPane, .disk)
        XCTAssertEqual(p.backStep, .utilityOverview)
        XCTAssertTrue(PageKeys.help(p.pageContext).contains { $0.what == "Other utilities" })
        XCTAssertEqual(PageKeys.help(p.pageContext).last?.what, "Back")
        XCTAssertTrue(p.pageKey(.up))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))  // a change of direction slides a turn later
        XCTAssertEqual(p.utilityPane, .overview)
        XCTAssertFalse(p.pageKey(.up), "nothing above Overview")
        p.utilityPane = .ports
        XCTAssertFalse(p.pageKey(.down), "nothing below the last")
        XCTAssertNil(PageKeys.action(.enter, p.pageContext), "Return is the focused control's")
        XCTAssertNil(PageKeys.action(.space, p.pageContext))
        p.escapePressed()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.utilityPane, .overview)
        XCTAssertTrue(p.expanded)
        // Homebrew's list: Esc to the page first, and ↑ ↓ do nothing there.
        p.utilityPane = .updates
        p.macPage = .brew
        XCTAssertNil(PageKeys.action(.down, p.pageContext))
        p.escapePressed()
        XCTAssertEqual(p.macPage, .main)
        XCTAssertEqual(p.utilityPane, .updates)
        p.escapePressed()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.utilityPane, .overview)
        p.escapePressed()
        XCTAssertFalse(p.expanded)
    }

    /// Volume mixer: ↑ ↓ walk the output and the apps, then on to the next page; Space mutes.
    func testMixerKeysWalkItsRowsAndSpaceMutes() throws {
        let (_, p) = try panel("idle") {
            $0.settings.mac.enabled = true
            $0.settings.mac.buildFolders = false
        }
        let fake = FakeMixer()
        fake.app(10, "com.apple.Music", "Music")
        fake.procs = [AudioProcess(object: 1, pid: 10, bundleID: "com.apple.Music", playing: true)]
        let mixer = VolumeMixer(system: fake, defaults: MixerTests.defaults())
        mixer.show()
        p.app?.mixer = mixer
        p.selectTab(.mac)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.utilityPane, .mixer, "right after Overview without sound devices")
        XCTAssertTrue(p.pageContext.mixer)
        XCTAssertEqual(PageKeys.help(p.pageContext).first?.what, "Move through the apps")
        XCTAssertTrue(PageKeys.help(p.pageContext).contains { $0.what == "Mute or unmute" })
        XCTAssertTrue(p.pageKey(.space), "nothing selected: the output")
        XCTAssertEqual(fake.outMuted, true)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.listSelection, MixerText.inputRow, "the microphone first")
        XCTAssertTrue(p.pageKey(.space), "Space mutes the microphone")
        XCTAssertEqual(fake.micMuted, true)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.listSelection, MixerText.outputRow, "then the speaker")
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.listSelection, "com.apple.Music")
        XCTAssertTrue(p.pageKey(.space))
        XCTAssertEqual(mixer.muted, ["com.apple.Music"])
        XCTAssertTrue(p.pageKey(.space))
        XCTAssertTrue(mixer.muted.isEmpty, "Space again unmutes")
        XCTAssertNil(PageKeys.action(.enter, p.pageContext), "Return is the focused control's")
        XCTAssertTrue(p.pageKey(.down), "past the last app: the next page")
        XCTAssertEqual(p.utilityPane, .disk)
        XCTAssertFalse(p.pageContext.mixer)
        XCTAssertNil(PageKeys.action(.space, p.pageContext))
        p.utilityPane = .mixer
        p.listSelection = MixerText.inputRow
        XCTAssertTrue(p.pageKey(.up), "above the microphone: the page before")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.utilityPane, .overview)
        // Nothing playing: ↑ ↓ still have the output row.
        fake.procs = []
        mixer.read()
        p.utilityPane = .mixer
        XCTAssertEqual(p.listIDs(), [MixerText.inputRow, MixerText.outputRow])
    }

    /// A mixer row's Edit opens the Equalizer on that preset, with a Back to the mixer; none without an equalizer.
    func testEditFromTheMixerOpensThatPreset() throws {
        let (_, p) = try panel("idle") { $0.settings.mac.enabled = true }
        let fake = FakeMixer()
        fake.app(10, "com.apple.Music", "Music")
        fake.procs = [AudioProcess(object: 1, pid: 10, bundleID: "com.apple.Music", playing: true)]
        let mixer = VolumeMixer(system: fake, defaults: MixerTests.defaults())
        p.app?.mixer = mixer
        p.selectTab(.mac)
        p.utilityPane = .mixer
        p.openEQ(preset: "vocal")
        XCTAssertEqual(p.utilityPane, .mixer, "no equalizer: nothing happens")
        XCTAssertNil(p.eqPreset)
        p.app?.equalizer = Equalizer(system: StandInEqualizer())
        p.eqDraft = [1]
        p.openEQ(preset: "vocal")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.utilityPane, .eq)
        XCTAssertEqual(p.eqShown, "vocal")
        XCTAssertNil(p.eqDraft, "an old edit does not follow")
        XCTAssertTrue(p.eqFromMixer, "Back goes to the mixer")
        p.utilityPane = .mixer
        XCTAssertFalse(p.eqFromMixer, "left the page: no Back next time")
    }

    func testUtilitiesKeysAreOffWhileUtilitiesIs() throws {
        let (_, p) = try panel("idle") { $0.settings.mac.enabled = false }
        p.selectTab(.mac)
        XCTAssertNil(PageKeys.action(.down, p.pageContext))
        p.utilityPane = .disk
        XCTAssertEqual(p.backStep, .close, "no Overview to go back to while off")
    }

    /// Esc goes back one level at a time before it closes.
    func testEscapeGoesBackBeforeClosing() throws {
        let (_, p) = try panel("calendar-detail")
        p.selectTab(.calendar)
        p.calendarPage = .edit("x")
        p.keysHelp = true
        XCTAssertEqual(p.backStep, .help)
        p.escapePressed()
        XCTAssertEqual(p.backStep, .calendar(.event("x")))
        p.escapePressed()
        XCTAssertEqual(p.calendarPage, .event("x"))
        p.escapePressed()
        XCTAssertEqual(p.calendarPage, .list)
        XCTAssertTrue(p.expanded)
        p.selectTab(.mac)
        p.macPage = .brew
        p.escapePressed()
        XCTAssertEqual(p.macPage, .main)
        p.selectTab(.clipboard)
        p.clipPreview = 1
        p.escapePressed()
        XCTAssertNil(p.clipPreview)
        XCTAssertTrue(p.expanded)
        p.escapePressed()
        XCTAssertFalse(p.expanded)
    }

    func testTheKeysSheetFitsEveryPage() {
        let room = CGSize(width: NotchGeometry.expandedSize.width - 2 * (NotchGeometry.expandedEar + 14), height: 220)
        for tab in Tab.allCases {
            for deeper in [false, true] {
                let lines = PageKeys.help(.init(tab: tab, deeper: deeper))
                XCTAssertLessThanOrEqual(lines.count, 8, "\(tab)")
                let size = NSHostingController(rootView: KeysSheet(lines: lines)).sizeThatFits(in: room)
                XCTAssertLessThanOrEqual(size.height, room.height, "\(tab)")
                XCTAssertLessThanOrEqual(size.width, room.width, "\(tab)")
            }
        }
    }

    /// The selected row's ring and the "?" sheet draw in the four layouts.
    func testTheRingAndSheetDrawInEveryLayout() throws {
        for style in [NotchStyle.attached, .island] {
            for notch in [true, false] {
                let (_, p) = try panel("media") { $0.settings.appearance.notchStyle = style }
                p.hasNotch = notch
                p.selectTab(.clipboard)
                _ = p.pageKey(.down)
                _ = p.pageKey(.delete)
                for help in [false, true] {
                    p.keysHelp = help
                    let r = ImageRenderer(content: NotchRootView(model: p).frame(width: 700, height: 300))
                    r.scale = 1
                    XCTAssertEqual(r.nsImage?.size, CGSize(width: 700, height: 300), "\(style), notch \(notch)")
                }
            }
        }
    }
}
