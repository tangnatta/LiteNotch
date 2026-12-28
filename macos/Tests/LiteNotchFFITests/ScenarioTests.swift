import AppKit
import CLiteNotch
import Carbon.HIToolbox
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Sends the shell's commands to the real core, as the app's bridge does.
private final class FFIBridge: CoreBridge {
    private(set) var refused: [String] = []
    private(set) var sent: [String] = []
    func send(_ commandJSON: String) {
        sent.append(commandJSON)
        if !commandJSON.withCString({ ln_send($0) }) { refused.append(commandJSON) }
    }
}

private let deliver: @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void = { json, context in
    guard let json, let context else { return }
    Unmanaged<AppModel>.fromOpaque(context).takeUnretainedValue()
        .receive(viewJSON: Data(bytes: json, count: strlen(json)))
}

/// The app's `AppModel` and panels (one per display) on top of the real
/// core through `ln_start`, each panel's `NotchRootView` hosted in a
/// window nobody can see or click (alpha 0, ignores the mouse), so views
/// appear and disappear as in the app. User actions go through the
/// shell's own entry points; no event is posted.
private final class Harness {
    let model: AppModel
    let bridge = FFIBridge()
    private let home: URL
    private var windows: [ObjectIdentifier: NSWindow] = [:]
    private let defaults: UserDefaults
    private let savedDefaults = PanelState.lyricsDefaults

    /// `playing`: a stand-in track (scripts/bench/nowplaying-fake.c), built here.
    init(displays: Int, playing: Bool = false) throws {
        home = URL(fileURLWithPath: "/tmp/ln-e2e-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let suite = "dev.litenotch.tests.e2e"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        PanelState.lyricsDefaults = defaults
        model = AppModel(bridge: bridge)
        var config: [String: String] = [
            "home": home.path,
            "cli_path": "/usr/bin/true",
            "data_dir": home.appendingPathComponent("data").path,
            // Never lrclib.net: any lyrics request is answered from this file.
            "lyrics_file": home.appendingPathComponent("no-lyrics").path,
        ]
        if playing {
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../scripts/bench/nowplaying-fake.c").standardized.path
            let lib = home.appendingPathComponent("np.dylib").path
            let cc = try Process.run(URL(fileURLWithPath: "/usr/bin/clang"), arguments: ["-dynamiclib", "-o", lib, source])
            cc.waitUntilExit()
            guard cc.terminationStatus == 0 else { throw XCTSkip("could not build the stand-in player") }
            config["nowplaying_lib"] = lib
        }
        let json = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: config), encoding: .utf8))
        let context = Unmanaged.passUnretained(model).toOpaque()
        guard json.withCString({ ln_start($0, deliver, context) }) else {
            throw XCTSkip("ln_start refused (another runtime running?)")
        }
        try XCTUnwrap(wait { $0.view != nil }, "no view model after ln_start")
        // No sounds from the test run.
        if var s = model.view?.settings {
            s.sound.enabled = false
            model.send(.setSettings(s))
            try XCTUnwrap(wait { $0.view?.settings.sound.enabled == false })
        }
        host(model.primary)
        for _ in 1..<displays { addDisplay() }
    }

    func stop() {
        windows.values.forEach { $0.orderOut(nil) }
        windows = [:]
        ln_stop()
        PanelState.lyricsDefaults = savedDefaults
        try? FileManager.default.removeItem(at: home)
    }

    var panels: [PanelState] { model.panels }

    @discardableResult func addDisplay() -> PanelState {
        let p = model.addPanel()
        host(p)
        return p
    }

    func removeDisplay(_ p: PanelState) {
        windows.removeValue(forKey: ObjectIdentifier(p))?.orderOut(nil)
        model.removePanel(p)
    }

    private func host(_ p: PanelState) {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 320), styleMask: [.borderless], backing: .buffered,
            defer: false)
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: NotchRootView(model: p))
        w.orderFront(nil)
        windows[ObjectIdentifier(p)] = w
    }

    func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Runs the main loop (core deliveries, hover timers, view updates)
    /// until `test` holds; nil after `timeout`.
    @discardableResult func wait(timeout: TimeInterval = 3, _ test: (AppModel) -> Bool) -> Bool? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while Date() < deadline {
            if test(model) { return true }
            spin(0.01)
        }
        return test(model) ? true : nil
    }

    /// The rules that must hold whatever the user did. Empty when all hold.
    func violations() -> [String] {
        var out: [String] = []
        let vm = model.view
        // The core has one lyrics switch; several panels drive it.
        let showing = panels.contains { $0.lyricsOpen && $0.expanded && $0.tab == .music }
        if (vm?.lyrics != nil) != showing {
            out.append("lyrics: a panel shows them \(showing), the core shows them \(vm?.lyrics != nil)")
        }
        // A pinned panel ignores clicks elsewhere, so it may keep its field.
        if panels.filter({ $0.keyboardRequested && !$0.pinned }).count > 1 {
            out.append("more than one panel holds the keyboard")
        }
        for (i, p) in panels.enumerated() {
            if p.expanded {
                if !p.swipeTabs.contains(p.tab), p.tab != .inbox, p.tab != .settings {
                    out.append("panel \(i) shows \(p.tab), not in its bar \(p.swipeTabs)")
                }
            } else {
                if p.keyboardRequested { out.append("panel \(i) closed but holds the keyboard") }
                if p.pinned { out.append("panel \(i) closed but pinned") }
                if p.moreOpen { out.append("panel \(i) closed with the more menu open") }
                if p.homeEditing { out.append("panel \(i) closed while editing Home") }
                if !p.homeStackHeld.isEmpty { out.append("panel \(i) closed but holds a stack page") }
            }
        }
        if !bridge.refused.isEmpty { out.append("the core refused \(bridge.refused)") }
        // No key ever answers an approval; this harness clicks no button.
        if bridge.sent.contains(where: { $0.contains("agent_decide") || $0.contains("agent_answer") }) {
            out.append("a request was answered")
        }
        for (i, p) in panels.enumerated() {
            if let sel = p.selection, !p.listIDs().contains(sel) {
                out.append("panel \(i) selects \(sel), not in its list")
            }
            if !p.expanded && p.keysHelp { out.append("panel \(i) closed with the keys sheet up") }
        }
        return out
    }

    private var barrier = 0

    /// Lets the views react, then waits until the core has handled every
    /// command sent so far (it handles them in order: a marker sent last
    /// comes back last), then checks every rule. Checking without the
    /// marker passed on a view model from before the step.
    func settle(_ context: @autoclosure () -> String, file: StaticString = #filePath, line: UInt = #line) {
        spin(0.02)
        barrier = barrier % 3600 + 1
        let mark = barrier
        model.send(.setUtcOffset(secs: mark))
        if wait(timeout: 3, { $0.view?.settings.pomodoro.utcOffsetSecs == mark }) == nil {
            return XCTFail("\(context()): the core did not answer", file: file, line: line)
        }
        let broken = violations()
        if !broken.isEmpty { XCTFail("\(context()): \(broken.joined(separator: "; "))", file: file, line: line) }
    }
}

/// Opening, closing and switching through the shell's own code on top of
/// the real core, with one to three displays.
final class ScenarioTests: XCTestCase {
    private var h: Harness!

    override func tearDown() {
        h?.stop()
        h = nil
    }

    /// Reported: closing one display's panel sent `lyrics_show` off and the
    /// other display's panel showed "Looking up lyrics" again.
    func testLyricsStayOnWhileAnyDisplayShowsThem() throws {
        h = try Harness(displays: 2)
        let (a, b) = (h.panels[0], h.panels[1])
        for p in [a, b] {
            p.open()
            p.selectTab(.music)
            p.setLyrics(true)
        }
        h.settle("both show lyrics")
        XCTAssertNotNil(h.model.view?.lyrics)
        a.close()
        h.settle("one closed")
        XCTAssertNotNil(h.model.view?.lyrics, "the other display still shows them")
        b.selectTab(.home)
        h.settle("the other left Music")
        XCTAssertNil(h.model.view?.lyrics)
        // A display going away while it shows them.
        b.selectTab(.music)
        h.settle("back on Music")
        h.removeDisplay(b)
        h.settle("display removed")
        XCTAssertNil(h.model.view?.lyrics)
    }

    /// Music's Cover | Lyrics as sub-pages (swipe, ⌥↑ ⌥↓) on two displays:
    /// the core shows lyrics exactly while a panel shows the Lyrics page
    /// (`settle` checks it after every step).
    func testMusicSubPagesKeepTheCoreInStep() throws {
        h = try Harness(displays: 2, playing: true)
        try XCTUnwrap(h.wait(timeout: 10) { $0.view?.media != nil }, "the stand-in track never played")
        let (a, b) = (h.panels[0], h.panels[1])
        a.open()
        a.selectTab(.music)
        h.settle("a on Music")
        a.swiped(SwipeTracker.Step(axis: .vertical, forward: true), from: nil)
        h.settle("a swiped to Lyrics")
        XCTAssertTrue(a.lyricsOpen)
        XCTAssertNotNil(h.model.view?.lyrics)
        b.open()
        b.selectTab(.music)
        h.settle("b on Music")
        a.pagePressed(-1)
        h.spin(0.1)
        h.settle("a back to Cover with ⌥↑")
        XCTAssertFalse(a.lyricsOpen)
        XCTAssertNil(h.model.view?.lyrics, "the choice is one, so b shows the cover too")
        b.stepSubPage(forward: true)
        h.spin(0.1)
        h.settle("b to Lyrics")
        a.close()
        h.settle("a closed")
        XCTAssertNotNil(h.model.view?.lyrics, "b still shows them")
        b.selectTab(.home)
        h.settle("b left Music")
        XCTAssertNil(h.model.view?.lyrics)
    }

    /// Reported: the shortcut opened the built-in display's panel, not the
    /// one under the pointer.
    func testTheShortcutOpensThePanelUnderThePointer() throws {
        h = try Harness(displays: 3)
        let under = h.panels[2]
        PanelHotKeyController.toggle(h.panels, target: under)
        h.settle("shortcut")
        XCTAssertEqual(h.panels.map(\.expanded), [false, false, true])
        XCTAssertTrue(under.keyboardRequested, "opened with the keyboard")
        PanelHotKeyController.toggle(h.panels, target: h.panels[0])
        h.settle("shortcut again")
        XCTAssertEqual(h.panels.map(\.expanded), [false, false, false], "a second press closes")
    }

    /// Reported: ← → stopped changing tabs on the Calendar tab. A view there
    /// held the keyboard (the event page's selectable text, the date strip's
    /// scroll view) and ate the arrows, or counted as a text field. Real core,
    /// real `NotchPanel` (never shown), real key events; also the user's own
    /// keys from Settings › Keyboard, saved through the core.
    func testArrowsChangeTabsOnEveryTabEvenWhenAViewHoldsTheKeyboard() throws {
        h = try Harness(displays: 1)
        let p = h.panels[0]
        var s = try XCTUnwrap(h.model.view?.settings)
        s.calendar.enabled = true
        s.notes.enabled = true
        h.model.send(.setSettings(s))
        XCTAssertNotNil(h.wait { $0.view?.settings.calendar.enabled == true })
        PanelHotKeyController.toggle(h.panels, target: p)
        h.settle("opened by the shortcut")
        XCTAssertTrue(p.keyboardRequested)

        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 320))
        panel.allowsKey = true
        panel.onArrow = { p.arrowPressed($0) }
        panel.keys = { [weak p] in p?.view?.settings.keyboard ?? .default }
        panel.contentView = NSHostingView(rootView: NotchRootView(model: p))
        // A read-only text view with the keyboard: it moves its own caret on ← →.
        let label = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        label.isEditable = false
        label.string = "Selectable event notes"
        panel.contentView?.addSubview(label)
        func press(_ code: Int, _ flags: NSEvent.ModifierFlags = []) throws {
            let ch = String(
                UnicodeScalar(UInt16(code == kVK_LeftArrow ? NSLeftArrowFunctionKey : NSRightArrowFunctionKey))!)
            panel.sendEvent(
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags.union([.function, .numericPad]),
                        timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: ch,
                        charactersIgnoringModifiers: ch, isARepeat: false, keyCode: UInt16(code))))
            h.spin(0.05)
        }
        let tabs = p.swipeTabs
        XCTAssertTrue(tabs.contains(.calendar))
        for (i, tab) in tabs.enumerated() {
            p.selectTab(tab)
            h.spin(0.1)
            XCTAssertTrue(panel.makeFirstResponder(label))
            try press(kVK_RightArrow)
            XCTAssertEqual(p.tab, tabs[(i + 1) % tabs.count], "→ on \(tab)")
            try press(kVK_LeftArrow)
            XCTAssertEqual(p.tab, tab, "← back to \(tab)")
        }
        h.settle("walked every tab")

        // An editable field keeps its arrows.
        p.selectTab(.calendar)
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        panel.contentView?.addSubview(field)
        XCTAssertTrue(panel.makeFirstResponder(field))
        try press(kVK_RightArrow)
        XCTAssertEqual(p.tab, .calendar, "typing keeps ← →")

        // The user's keys: ⌥← ⌥→ for tabs; plain arrows then do nothing.
        s = try XCTUnwrap(h.model.view?.settings)
        s.keyboard.prevTab = "opt+left"
        s.keyboard.nextTab = "opt+right"
        h.model.send(.setSettings(s))
        XCTAssertNotNil(h.wait { $0.view?.settings.keyboard.nextTab == "opt+right" })
        XCTAssertTrue(panel.makeFirstResponder(label))
        try press(kVK_RightArrow)
        XCTAssertEqual(p.tab, .calendar)
        try press(kVK_RightArrow, .option)
        XCTAssertNotEqual(p.tab, .calendar, "⌥→ is the next tab now")
        h.settle("own keys")
        panel.contentView = nil
    }

    /// Keys inside the pages, as real key events into a real `NotchPanel`
    /// (never shown) wired like the app's: lists, Space, search, "?", Esc's
    /// order, and no key answering an approval.
    func testKeysWorkInsideEveryPage() throws {
        h = try Harness(displays: 1)
        let p = h.panels[0]
        var s = try XCTUnwrap(h.model.view?.settings)
        s.calendar.enabled = true
        s.notify.system = true
        h.model.send(.setSettings(s))
        XCTAssertNotNil(h.wait { $0.view?.settings.notify.system == true })
        let now = Int(Date().timeIntervalSince1970 * 1000)
        h.model.send(
            .calendarEvents(
                (1...3).map {
                    CalendarEventInput(
                        id: "e\($0)", title: "Event \($0)", startMs: now + $0 * 3_600_000, endMs: now + $0 * 3_600_000 + 1_800_000)
                }))
        for i in 1...3 { h.model.send(.notifySystem(app: "Mail", title: "Hello \(i)", body: "body")) }
        XCTAssertNotNil(h.wait { $0.view?.calendar.events.count == 3 }, "events")
        XCTAssertNotNil(h.wait { ($0.view?.inbox.history.count ?? 0) + ($0.view?.inbox.banner == nil ? 0 : 1) >= 3 }, "notices")
        PanelHotKeyController.toggle(h.panels, target: p)
        h.settle("opened by the shortcut")

        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 320))
        panel.allowsKey = true
        panel.attach(p)
        panel.contentView = NSHostingView(rootView: NotchRootView(model: p))
        func press(_ code: Int, _ chars: String, _ flags: NSEvent.ModifierFlags = []) throws {
            panel.sendEvent(
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                        windowNumber: panel.windowNumber, context: nil, characters: chars,
                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code))))
            h.spin(0.05)
        }
        let up = String(UnicodeScalar(UInt16(NSUpArrowFunctionKey))!)
        let down = String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)

        // Inbox: ↑ ↓ walk the rows and stop at the ends.
        p.selectTab(.inbox)
        h.settle("inbox")
        XCTAssertNotNil(h.wait { _ in p.listIDs().count == 3 })
        let rows = p.listIDs()
        try press(kVK_UpArrow, up)
        XCTAssertEqual(p.selection, rows.last, "↑ with none selected starts at the end")
        for _ in 0..<5 { try press(kVK_UpArrow, up) }
        XCTAssertEqual(p.selection, rows.first, "↑ stops at the top")
        for _ in 0..<5 { try press(kVK_DownArrow, down) }
        XCTAssertEqual(p.selection, rows.last, "↓ stops at the end")
        try press(kVK_UpArrow, up)
        XCTAssertEqual(p.selection, rows[rows.count - 2])
        // ⌫ deletes nothing in the inbox (its ✕ only marks a notice read).
        let before = h.bridge.sent.count
        try press(kVK_Delete, "\u{7f}")
        XCTAssertNil(p.deleteArmed)
        XCTAssertEqual(h.bridge.sent.count, before)
        h.settle("inbox keys")

        // Calendar: Return opens the selected event, Esc comes back, then closes.
        p.selectTab(.calendar)
        h.spin(0.1)
        try press(kVK_DownArrow, down)
        try press(kVK_DownArrow, down)
        try press(kVK_Return, "\r")
        XCTAssertEqual(p.calendarPage, CalendarText.row(p.listIDs()[1]).map { .event($0.key) })
        try press(kVK_Escape, "\u{1b}")
        XCTAssertEqual(p.calendarPage, .list)
        XCTAssertTrue(p.expanded, "Esc went back, not closed")

        // Timer: Space starts focus.
        p.selectTab(.timer)
        p.timerPane = .focus
        h.spin(0.1)
        try press(kVK_Space, " ")
        h.settle("space on timer")
        XCTAssertEqual(h.model.view?.pomodoro.runState, .running)

        // Settings: a letter goes to the search.
        p.selectTab(.settings)
        h.spin(0.1)
        try press(kVK_ANSI_K, "k")
        XCTAssertEqual(p.searchRequest?.text, "k")

        // "?" shows the sheet; Esc hides it, the next Esc closes.
        p.selectTab(.music)
        h.spin(0.1)
        try press(kVK_ANSI_Slash, "?", .shift)
        XCTAssertTrue(p.keysHelp)
        try press(kVK_Escape, "\u{1b}")
        XCTAssertFalse(p.keysHelp)
        XCTAssertTrue(p.expanded)
        h.settle("keys sheet")
        try press(kVK_Escape, "\u{1b}")
        XCTAssertFalse(p.expanded)
        h.settle("closed by Esc")

        // An approval: no key answers it, whatever is pressed.
        PanelHotKeyController.toggle(h.panels, target: p)
        let approval = try Data(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../Fixtures/approval.json").standardized)
        let keys: [(Int, String)] = [
            (kVK_Tab, "\t"), (kVK_Space, " "), (kVK_Return, "\r"), (kVK_Delete, "\u{7f}"), (kVK_DownArrow, down),
            (kVK_ANSI_A, "a"),
        ]
        for _ in 0..<3 {
            for (code, chars) in keys {
                h.model.receive(viewJSON: approval)
                XCTAssertFalse(h.model.view?.agents.pending.isEmpty ?? true)
                try press(code, chars)
            }
        }
        XCTAssertFalse(h.bridge.sent.contains { $0.contains("agent_decide") || $0.contains("agent_answer") })
        h.settle("keys under an approval")
        panel.contentView = nil
    }

    /// Settings › Keyboard › Use keys in the panel: "On click too" lets a click-open take
    /// the keys; hover never does, either way.
    func testAClickOpenTakesTheKeysOnlyWhenChosen() throws {
        h = try Harness(displays: 1)
        let p = h.panels[0]
        p.clickOpen()
        h.settle("click, shortcut only")
        XCTAssertFalse(p.keyboardRequested)
        p.close()
        var s = try XCTUnwrap(h.model.view?.settings)
        s.keyboard.keysOnClick = true
        h.model.send(.setSettings(s))
        XCTAssertNotNil(h.wait { $0.view?.settings.keyboard.keysOnClick == true })
        p.clickOpen()
        h.settle("click, also on click")
        XCTAssertTrue(p.keyboardRequested)
        p.close()
        p.hoverChanged(true)
        XCTAssertNotNil(h.wait(timeout: NotchPresentation.hoverDelay + 2) { _ in p.expanded })
        h.settle("hover")
        XCTAssertFalse(p.keyboardRequested, "hover never takes the keys")
        p.clickedInside()
        XCTAssertTrue(p.keyboardRequested, "a click in a panel hover opened takes the keys")
        p.close()
        s.keyboard.keysOnClick = false
        h.model.send(.setSettings(s))
        XCTAssertNotNil(h.wait { $0.view?.settings.keyboard.keysOnClick == false })
        p.open()
        p.clickedInside()
        XCTAssertFalse(p.keyboardRequested, "shortcut only: a click does not")
        p.hoverChanged(false)
    }

    /// CI, seed 1 step 129: a letter typed into a second panel's Clipboard
    /// search took the keys while the first panel still held them.
    func testTypingIntoASecondPanelTakesTheKeysFromTheFirst() throws {
        h = try Harness(displays: 2)
        let (a, b) = (h.panels[0], h.panels[1])
        a.openByKeys()
        b.open()
        b.selectTab(.clipboard)
        h.settle("both open, the first with the keys")
        XCTAssertTrue(a.keyboardRequested)
        XCTAssertTrue(b.pageKey(.type("a")))
        h.settle("typed into the second")
        XCTAssertTrue(b.keyboardRequested, "the search takes the keys")
        XCTAssertFalse(a.keyboardRequested, "one panel holds the keyboard")
        a.close()
        b.close()
    }

    /// Reported: after editing Home a stack took no swipe: the old copy of
    /// the stack left after the new one had said where it is.
    func testAStackStillSwipesAfterEditingHome() throws {
        h = try Harness(displays: 1)
        let p = h.panels[0]
        var s = try XCTUnwrap(h.model.view?.settings)
        s.home.tiles = [HomeTile([.timer, .awake], .wide), HomeTile(.list, .big)]
        h.model.send(.setSettings(s))
        XCTAssertNotNil(
            h.wait { $0.view?.settings.home.tiles.first?.kinds == [.timer, .awake] },
            "\(String(describing: h.model.view?.settings.home.tiles))")
        p.open()
        p.selectTab(.home)
        h.settle("open on Home")
        for round in 0..<3 {
            p.editHome()
            h.spin(0.2)
            // Move the stack (it ends first again every second round).
            p.setHome { $0.tiles.swapAt(0, 1) }
            let first: TileKind = round % 2 == 0 ? .list : .timer
            XCTAssertNotNil(h.wait { $0.view?.settings.home.tiles.first?.kind == first }, "round \(round): the edit saved")
            h.spin(0.2)
            p.endHomeEdit()
            h.spin(0.6)
            let frame = try XCTUnwrap(p.homeStackFrames[.timer], "round \(round): the stack's frame is gone")
            p.homeStackHeld = [:]
            p.swiped(.init(axis: .vertical, forward: true), from: CGPoint(x: frame.midX, y: frame.midY))
            XCTAssertEqual(p.homeStackHeld[.timer], .awake, "round \(round): the stack took the swipe")
            h.settle("round \(round)")
        }
    }

    /// Random user sequences over one to three displays; the seed is in the
    /// failure message: put it in `seeds` to replay.
    func testRandomSequencesKeepEveryRule() throws {
        for seed: UInt64 in [1, 2, 3] {
            try run(seed: seed, steps: 150)
        }
    }

    private func run(seed: UInt64, steps: Int) throws {
        h = try Harness(displays: Int(seed % 3) + 1)
        defer {
            h.stop()
            h = nil
        }
        var rng = SplitMix(seed: seed)
        var log: [String] = []
        for step in 0..<steps {
            let panels = h.panels
            let i = rng.below(panels.count)
            let p = panels[i]
            let action = rng.below(20)
            switch action {
            case 0:
                p.hoverChanged(true)
                h.spin(NotchPresentation.hoverDelay + 0.05)
            case 1:
                p.hoverChanged(false)
                h.spin(NotchPresentation.collapseDelay + 0.05)
            case 2:
                // A click on one display is a click outside the others.
                panels.filter { $0 !== p }.forEach { $0.clickedOutside() }
                p.stripClicked()
            case 3: PanelHotKeyController.toggle(panels, target: p)
            case 4: p.escapePressed()
            case 5: p.arrowPressed(rng.below(2) == 0 ? -1 : 1)
            case 6: p.swiped(.init(axis: .horizontal, forward: rng.below(2) == 0), from: nil)
            case 7:
                let tabs = p.swipeTabs + [.inbox, .settings]
                p.selectTab(tabs[rng.below(tabs.count)])
            case 8: p.setLyrics(!p.lyricsOpen)
            case 9: p.expanded ? p.editHome() : p.open()
            case 10: p.endHomeEdit()
            case 11:
                if let (kind, frame) = p.homeStackFrames.first {
                    p.swiped(.init(axis: .vertical, forward: rng.below(2) == 0), from: CGPoint(x: frame.midX, y: frame.midY))
                    log.append("stack \(kind)")
                }
            case 12: p.send(rng.below(2) == 0 ? .pomodoroToggle : .pomodoroSkip)
            case 13: p.send(.notifySystem(app: "Mail", title: "Hello \(step)", body: "body"))
            case 14: p.send(rng.below(2) == 0 ? .timerSet(secs: 300) : .timerToggle)
            case 15: if p.expanded { p.togglePin() }
            case 16: p.openTimer([TimerPane.focus, .meeting, .countdown][rng.below(3)])
            case 18:
                // Not Return on the inbox: it would bring the notice's app forward.
                let keys: [PageKey] = [.up, .down, .space, .delete, .help, .type("a")]
                let k = keys[rng.below(keys.count)]
                _ = p.pageKey(k)
                log.append("key \(k) on \(p.tab)")
            case 17:
                if panels.count < 3 { h.addDisplay() } else { h.removeDisplay(panels[1 + rng.below(2)]) }
            default:
                // A text field asks for the keyboard only in an open panel,
                // and focusing it is a click there: outside the others.
                guard p.expanded else { break }
                panels.filter { $0 !== p }.forEach { $0.clickedOutside() }
                p.requestKeyboard(rng.below(2) == 0)
            }
            log.append("\(step): panel \(i) action \(action)")
            h.settle("seed \(seed) step \(step) (\(log.suffix(4).joined(separator: ", ")))")
            if !h.violations().isEmpty { return }
        }
        // Everything closed: nothing left on.
        h.panels.forEach { $0.close() }
        h.settle("seed \(seed): all closed")
        XCTAssertNil(h.model.view?.lyrics, "seed \(seed): lyrics left on with every panel closed")
    }
}

/// A small seeded generator, so a failing sequence can be replayed.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
