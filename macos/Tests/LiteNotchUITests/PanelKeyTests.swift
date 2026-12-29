import AppKit
import Carbon.HIToolbox
import XCTest

@testable import LiteNotchUI

final class PanelKeyTests: XCTestCase {
    private func openPanel(_ name: String) throws -> (AppModel, PanelState) {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).json")
        let model = AppModel(bridge: MockBridge())
        model.apply(try ViewModel.decode(Data(contentsOf: url)))
        model.primary.open()
        return (model, model.primary)
    }

    func testEscapeClosesAndDigitsFollowTheTabBar() throws {
        let (model, p) = try openPanel("idle")
        p.pickTab(number: 4)
        XCTAssertEqual(p.tab, .clipboard)
        p.pickTab(number: p.swipeTabs.count - 1)
        XCTAssertEqual(p.tab, .inbox)
        p.pickTab(number: 99)
        XCTAssertEqual(p.tab, .inbox)
        p.escapePressed()
        XCTAssertFalse(p.expanded)
        _ = model
    }

    /// The old page lets go of the keyboard after ⌘N, with the pointer
    /// elsewhere: the panel stays open and keeps the keys, so Escape works.
    func testATabPickedByKeyStaysOpen() async throws {
        let (model, p) = try openPanel("idle")
        p.requestKeyboard(true)
        p.pickTab(number: 2)
        p.requestKeyboard(false)
        try await Task.sleep(for: .seconds(NotchPresentation.collapseDelay + 0.2))
        XCTAssertTrue(p.expanded)
        XCTAssertTrue(p.keyboardRequested)
        // The pointer coming and going closes it as usual.
        p.hoverChanged(true)
        p.hoverChanged(false)
        XCTAssertFalse(p.keyboardRequested)
        try await Task.sleep(for: .seconds(NotchPresentation.collapseDelay + 0.2))
        XCTAssertFalse(p.expanded)
        _ = model
    }

    func testAnApprovalTakesNoKeys() throws {
        let (model, p) = try openPanel("approval")
        let tab = p.tab
        p.pickTab(number: 2)
        p.escapePressed()
        XCTAssertEqual(p.tab, tab)
        XCTAssertTrue(p.expanded)
        _ = model
    }

    func testArrowsStepThroughApprovalsAndAnswerNone() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture("approval")
        let first = try XCTUnwrap(vm.agents.pending.first)
        vm.agents.pending = ["a", "b", "c"].map {
            var r = first
            r.id = $0
            return r
        }
        model.apply(vm)
        let p = model.primary
        p.open()
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100))
        panel.onArrow = { p.stepApproval($0) }
        func press(_ code: Int) throws {
            let key = code == kVK_LeftArrow ? NSLeftArrowFunctionKey : NSRightArrowFunctionKey
            let arrow = String(UnicodeScalar(UInt16(key))!)
            panel.sendEvent(
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                        windowNumber: panel.windowNumber, context: nil, characters: arrow,
                        charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: UInt16(code))))
        }
        func shown() -> String {
            let pending = model.view?.agents.pending ?? []
            return pending[p.approvalIndex(pending)].id
        }
        let sent = bridge.sent

        try press(kVK_RightArrow)
        XCTAssertEqual(shown(), "a", "the panel does not hold the keyboard")
        panel.allowsKey = true
        try press(kVK_RightArrow)
        XCTAssertEqual(shown(), "b")
        try press(kVK_LeftArrow)
        try press(kVK_LeftArrow)
        XCTAssertEqual(shown(), "a")
        try press(kVK_RightArrow)
        XCTAssertEqual(bridge.sent, sent)

        // "b" answered: "c" takes its place, and a new arrival does not move it.
        vm.agents.pending.remove(at: 1)
        model.apply(vm)
        XCTAssertEqual(shown(), "c")
        var d = first
        d.id = "d"
        vm.agents.pending.append(d)
        model.apply(vm)
        XCTAssertEqual(shown(), "c")
        // The last of the old list answered: the one before it, not the newcomer.
        vm.agents.pending.removeAll { $0.id == "c" }
        model.apply(vm)
        XCTAssertEqual(shown(), "a")
    }

    /// A real panel, never shown: Escape and ⌘3 arrive from a focused text
    /// view, and only while the panel holds the keyboard.
    func testThePanelHearsTheKeys() throws {
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100))
        var escapes = 0
        var digits: [Int] = []
        panel.onEscape = { escapes += 1 }
        panel.onDigit = { digits.append($0) }
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        panel.contentView?.addSubview(text)
        panel.makeFirstResponder(text)

        func key(_ code: Int, _ chars: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: chars,
                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code)))
        }
        let esc = try key(kVK_Escape, "\u{1b}")
        let three = try key(kVK_ANSI_3, "3", .command)

        XCTAssertFalse(panel.performKeyEquivalent(with: three))
        panel.sendEvent(esc)
        XCTAssertEqual(escapes, 0)

        panel.allowsKey = true
        XCTAssertTrue(panel.performKeyEquivalent(with: three))
        XCTAssertEqual(digits, [3])
        panel.sendEvent(esc)
        XCTAssertEqual(escapes, 1)

        text.setMarkedText(
            "a", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(text.hasMarkedText())
        XCTAssertFalse(panel.performKeyEquivalent(with: three))
        XCTAssertEqual(digits, [3])

        // The page that had the field is gone: the panel itself hears Escape.
        text.removeFromSuperview()
        panel.sendEvent(esc)
        XCTAssertEqual(escapes, 2)
    }

    /// Pinned, the pointer leaving and a click elsewhere leave it open; Esc
    /// unpins first and closes on the second press.
    func testAPinnedPanelStaysOpenUntilUnpinned() async throws {
        let (model, p) = try openPanel("idle")
        p.togglePin()
        p.hoverChanged(true)
        p.hoverChanged(false)
        p.clickedOutside()
        try await Task.sleep(for: .seconds(NotchPresentation.collapseDelay + 0.2))
        XCTAssertTrue(p.expanded)
        p.escapePressed()
        XCTAssertFalse(p.pinned)
        XCTAssertTrue(p.expanded)
        p.escapePressed()
        XCTAssertFalse(p.expanded)
        p.open()
        XCTAssertFalse(p.pinned, "not kept once closed")
        _ = model
    }

    /// A page opened from the grid does not take a place in the bar.
    func testAPageFromTheMoreMenuStaysOutOfTheBar() throws {
        let (model, p) = try openPanel("idle")
        var s = try XCTUnwrap(p.view?.settings)
        s.mac.enabled = true
        p.moreOpen = true
        p.selectTab(.mac)
        XCTAssertFalse(p.moreOpen)
        XCTAssertEqual(p.tab, .mac)
        XCTAssertEqual(TabBar.left(s, fits: 5), [.home, .music, .timer, .clipboard, .agents])
        XCTAssertEqual(TabBar.more(s, fits: 5), [.mac])
        _ = model
    }

    func testTheTabBarEditorKeepsHomeAndAtMostThreeSwitches() {
        var c = TabBarConfig.default
        c.toggleHidden(.home)
        XCTAssertEqual(c.hidden, [])
        c.toggleHidden(.music)
        XCTAssertEqual(c.hidden, [.music])
        c.move(.music, by: -1)
        XCTAssertEqual(Array(c.pages.prefix(2)), [.music, .home])
        c.move(.music, by: -1)
        XCTAssertEqual(c.pages.first, .music, "nothing before the first")
        c.toggleShown(.focus)
        XCTAssertEqual(c.toggles, [.keepAwake, .focus])
        c.move(BarToggle.focus, by: -1)
        XCTAssertEqual(c.toggles, [.focus, .keepAwake])
        c.toggleShown(.keepAwake)
        XCTAssertEqual(c.toggles, [.focus])
    }

    /// Reported: ⌘A ⌘C ⌘V ⌘X ⌘Z did nothing in the panel's text fields (an
    /// accessory app has no Edit menu to send them). Fails without the fix.
    func testCommandAInAFieldSelectsAll() throws {
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40))
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        text.string = "select me"
        text.setSelectedRange(NSRange(location: 0, length: 0))
        panel.contentView = text
        panel.allowsKey = true
        XCTAssertTrue(panel.makeFirstResponder(text))
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_A)))
        XCTAssertTrue(panel.performKeyEquivalent(with: event))
        XCTAssertEqual(text.selectedRange(), NSRange(location: 0, length: 9))
    }

    /// Copy, paste, cut, undo and redo go the same way (not sent here: the
    /// test must not touch the real pasteboard).
    func testTheEditKeysMapToTheStandardActions() {
        let cmd = NSEvent.ModifierFlags.command
        XCTAssertEqual(NotchPanel.editAction(keyCode: kVK_ANSI_C, flags: cmd), #selector(NSText.copy(_:)))
        XCTAssertEqual(NotchPanel.editAction(keyCode: kVK_ANSI_V, flags: cmd), #selector(NSText.paste(_:)))
        XCTAssertEqual(NotchPanel.editAction(keyCode: kVK_ANSI_X, flags: cmd), #selector(NSText.cut(_:)))
        XCTAssertEqual(NotchPanel.editAction(keyCode: kVK_ANSI_Z, flags: cmd), Selector(("undo:")))
        XCTAssertEqual(NotchPanel.editAction(keyCode: kVK_ANSI_Z, flags: [.command, .shift]), Selector(("redo:")))
        XCTAssertNil(NotchPanel.editAction(keyCode: kVK_ANSI_A, flags: [.command, .option]))
        XCTAssertNil(NotchPanel.editAction(keyCode: kVK_ANSI_1, flags: cmd), "digits still pick tabs")
    }

    /// Drag-select: the keyboard is taken on the press over a field.
    func testAPressOnATextFieldTakesTheKeyboard() {
        XCTAssertTrue(NotchPanel.takesTyping(NSTextField(string: "x")))
        XCTAssertTrue(NotchPanel.takesTyping(NSTextView()))
        XCTAssertFalse(NotchPanel.takesTyping(NSTextField(labelWithString: "label")))
        XCTAssertFalse(NotchPanel.takesTyping(NSButton()))
        XCTAssertFalse(NotchPanel.takesTyping(nil))
    }

    func testNavKeysMapToActions() {
        func k(_ code: Int, _ f: NSEvent.ModifierFlags = [], text: Bool = false, approval: Bool = false, on: Bool = true)
            -> NotchPanel.NavKey
        {
            NotchPanel.navKey(keyCode: code, flags: f, keyboard: on, inText: text, approval: approval)
        }
        XCTAssertEqual(k(kVK_LeftArrow), .arrow(-1))
        XCTAssertEqual(k(kVK_RightArrow, .function), .arrow(1), "arrows carry the function flag")
        XCTAssertEqual(k(kVK_UpArrow), .focus(-1))
        XCTAssertEqual(k(kVK_DownArrow), .focus(1))
        XCTAssertEqual(k(kVK_Return), .press)
        XCTAssertEqual(k(kVK_Escape, text: true), .escape)
        XCTAssertEqual(k(kVK_LeftArrow, text: true), .pass, "a field keeps its arrows")
        XCTAssertEqual(k(kVK_Return, text: true), .pass)
        XCTAssertEqual(k(kVK_LeftArrow, .shift), .pass)
        XCTAssertEqual(k(kVK_LeftArrow, on: false), .pass, "hover-opened: no keys")
        XCTAssertEqual(k(kVK_Tab), .pass, "AppKit moves focus")
        XCTAssertEqual(k(kVK_Return, approval: true), .pass, "no key answers an approval")
        XCTAssertEqual(k(kVK_DownArrow, approval: true), .pass)
        XCTAssertEqual(k(kVK_RightArrow, approval: true), .arrow(1))
        XCTAssertEqual(k(kVK_UpArrow, [.option, .function]), .page(-1), "⌥↑ ⌥↓ change sub-page")
        XCTAssertEqual(k(kVK_DownArrow, .option), .page(1))
        XCTAssertEqual(k(kVK_DownArrow, .option, text: true), .pass, "a field keeps ⌥↓")
        XCTAssertEqual(k(kVK_DownArrow, .option, approval: true), .pass)
        XCTAssertEqual(k(kVK_LeftArrow, .option), .pass, "⌥← is not a tab")
    }

    /// Settings › Keyboard: the user's keys come first; a read-only text view
    /// (selectable notes on a Calendar event) no longer counts as typing.
    func testTheUsersKeysAndWhatCountsAsTyping() {
        var keys = KeyboardConfig.default
        keys.prevTab = "opt+cmd+h"
        keys.nextTab = "l"
        keys.nextPage = "down"
        func k(_ code: Int, _ f: NSEvent.ModifierFlags = [], approval: Bool = false) -> NotchPanel.NavKey {
            NotchPanel.navKey(keyCode: code, flags: f, keyboard: true, inText: false, approval: approval, keys: keys)
        }
        XCTAssertEqual(k(kVK_ANSI_H, [.command, .option]), .arrow(-1))
        XCTAssertEqual(k(kVK_ANSI_L), .arrow(1))
        XCTAssertEqual(k(kVK_LeftArrow), .pass, "← is no longer bound")
        XCTAssertEqual(k(kVK_DownArrow), .page(1), "a bound key wins over focus")
        XCTAssertEqual(k(kVK_DownArrow, approval: true), .pass, "no page under an approval")
        XCTAssertEqual(k(kVK_UpArrow, .option), .page(-1))
        XCTAssertTrue(NotchPanel.takenFirst(.arrow(1)))
        XCTAssertTrue(NotchPanel.takenFirst(.page(-1)))
        XCTAssertFalse(NotchPanel.takenFirst(.focus(1)))
        XCTAssertFalse(NotchPanel.takenFirst(.escape))
        let label = NSTextView()
        label.isEditable = false
        XCTAssertFalse(NotchPanel.takesTyping(label))

        XCTAssertEqual(NavBinding("opt+up")?.display, "\u{2325}\u{2191}")
        XCTAssertEqual(NavBinding("left")?.keyCode, kVK_LeftArrow)
        XCTAssertNil(NavBinding("f5"))
        XCTAssertNil(NavBinding("hyper+k"))
        XCTAssertEqual(NavBinding.text(keyCode: kVK_RightArrow, modifiers: [.function], characters: nil), "right")
        XCTAssertEqual(NavBinding.text(keyCode: kVK_ANSI_K, modifiers: [.command, .shift], characters: "K"), "shift+cmd+k")
        XCTAssertNil(NavBinding.text(keyCode: kVK_F5, modifiers: [], characters: nil))
    }

    /// Reported: ← → stopped on the Calendar tab. Pages let go of the
    /// keyboard as they disappear; a panel opened by the shortcut keeps it.
    func testPagesLettingGoDoNotDropTheShortcutsKeys() throws {
        let (model, p) = try openPanel("idle")
        p.close()
        p.openByKeys()
        p.requestKeyboard(false)
        XCTAssertTrue(p.keyboardRequested, "a page's onDisappear")
        p.clickedOutside()
        XCTAssertFalse(p.keyboardRequested)
        p.open()
        p.requestKeyboard(true)
        p.requestKeyboard(false)
        XCTAssertFalse(p.keyboardRequested, "opened by mouse: a field lets go as before")
        _ = model
    }

    /// With several displays the shortcut opens the one under the pointer,
    /// not always the built-in one; pressed again it closes it.
    func testTheShortcutOpensThePanelUnderThePointer() throws {
        let (model, first) = try openPanel("idle")
        first.close()
        let second = model.addPanel()
        PanelHotKeyController.toggle(model.panels, target: second)
        XCTAssertTrue(second.expanded)
        XCTAssertFalse(first.expanded)
        PanelHotKeyController.toggle(model.panels, target: first)
        XCTAssertFalse(second.expanded, "the same keys close the open one")
        XCTAssertFalse(first.expanded)
    }

    func testTheShortcutOpensWithKeysAndArrowsWalkTheTabs() throws {
        let (model, p) = try openPanel("idle")
        p.close()
        PanelHotKeyController.toggle([p])
        XCTAssertTrue(p.expanded)
        XCTAssertTrue(p.keyboardRequested)
        let tabs = p.swipeTabs
        p.selectTab(tabs[0])
        p.arrowPressed(-1)
        XCTAssertEqual(p.tab, tabs.last, "round the ends")
        p.arrowPressed(1)
        p.arrowPressed(1)
        XCTAssertEqual(p.tab, tabs[1])
        p.hoverChanged(true)
        p.hoverChanged(false)
        XCTAssertTrue(p.keyboardRequested, "the pointer passing does not drop the keys")
        PanelHotKeyController.toggle([p])
        XCTAssertFalse(p.expanded)
        XCTAssertFalse(p.keyboardRequested)
        p.open()
        XCTAssertFalse(p.keyboardRequested, "a plain open takes no keys")
        _ = model
    }

    func testAReorderedTabBarLeadsTheBarMoreSwipesAndNumbers() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/idle.json")
        var vm = try ViewModel.decode(Data(contentsOf: url))
        vm.settings.tabBar.pages = [.home, .agents, .clipboard, .timer, .music] + TabBarConfig.allPages.dropFirst(5)
        vm.settings.tabBar.hidden = [.clipboard]
        let model = AppModel(bridge: MockBridge())
        model.apply(vm)
        let p = model.primary
        p.open()
        let s = vm.settings
        XCTAssertEqual(TabBar.left(s, fits: 3), [.home, .agents, .timer], "the user's order, hidden left out")
        XCTAssertEqual(Array(TabBar.more(s, fits: 3).prefix(2)), [.clipboard, .music])
        XCTAssertEqual(
            Array(p.swipeTabs.prefix(3)), Array(TabBar.left(s, fits: TabBar.fits(hasNotch: p.hasNotch, island: p.layout.island)).prefix(3)))
        XCTAssertEqual(Array(p.swipeTabs.prefix(2)), [.home, .agents])
        p.selectTab(.home)
        p.arrowPressed(1)
        XCTAssertEqual(p.tab, .agents, "the next tab is the user's next")
        p.pickTab(number: 3)
        XCTAssertEqual(p.tab, p.swipeTabs[2], "numbers follow the bar")
        XCTAssertEqual(p.tab, .timer)
    }

    func testKeysOnClickTakesTheKeyboardOnlyWhenOn() throws {
        for on in [false, true] {
            let (model, p) = try openPanel("idle")
            var vm = try XCTUnwrap(model.view)
            vm.settings.keyboard.keysOnClick = on
            model.apply(vm)
            p.close()
            p.clickOpen()
            XCTAssertEqual(p.keyboardRequested, on, "a click on the closed notch, keys on click \(on)")
            p.requestKeyboard(false)
            p.clickedInside()
            XCTAssertEqual(p.keyboardRequested, on, "a click in the open panel, keys on click \(on)")
        }
    }

    /// Reported Dec 2026: with "On click too", a panel the mouse clicked
    /// stayed open after the pointer left. Keys from a click close on leave;
    /// the shortcut, a field with the keys, the pin and an approval stay.
    private func leaves(_ p: PanelState) async throws -> Bool {
        p.hoverChanged(true)
        p.hoverChanged(false)
        try await Task.sleep(for: .seconds(NotchPresentation.collapseDelay + 0.2))
        return !p.expanded
    }

    private func clickPanel(_ fixture: String = "idle") throws -> (AppModel, PanelState) {
        let (model, p) = try openPanel(fixture)
        var vm = try XCTUnwrap(model.view)
        vm.settings.keyboard.keysOnClick = true
        model.apply(vm)
        p.close()
        p.fieldHasKeys = { false }
        return (model, p)
    }

    func testKeysFromAClickLetTheLeavingPointerClose() async throws {
        let (model, p) = try clickPanel()
        p.clickOpen()
        XCTAssertTrue(p.keyboardRequested)
        let closed = try await leaves(p)
        XCTAssertTrue(closed, "click-opened")
        XCTAssertFalse(p.keyboardRequested, "the keys go back")
        p.open()
        p.clickedInside()
        XCTAssertTrue(p.keyboardRequested)
        let closed2 = try await leaves(p)
        XCTAssertTrue(closed2, "hover-opened, clicked inside")
        _ = model
    }

    func testReenteringBeforeTheDelayKeepsAClickedPanel() async throws {
        let (model, p) = try clickPanel()
        p.clickOpen()
        p.hoverChanged(true)
        p.hoverChanged(false)
        p.hoverChanged(true)
        try await Task.sleep(for: .seconds(NotchPresentation.collapseDelay + 0.2))
        XCTAssertTrue(p.expanded)
        XCTAssertTrue(p.keyboardRequested)
        _ = model
    }

    func testTheShortcutAFieldThePinAndAnApprovalStayOpenOnLeave() async throws {
        var (model, p) = try clickPanel()
        p.openByKeys()
        var closed = try await leaves(p)
        XCTAssertFalse(closed, "shortcut-opened")
        p.close()
        p.clickOpen()
        p.requestKeyboard(true)  // the search field took focus after the click
        p.fieldHasKeys = { true }
        closed = try await leaves(p)
        XCTAssertFalse(closed, "a field has the keys")
        p.close()
        p.fieldHasKeys = { false }
        p.clickOpen()
        p.togglePin()
        closed = try await leaves(p)
        XCTAssertFalse(closed, "pinned")
        (model, p) = try clickPanel("approval")
        p.clickOpen()
        closed = try await leaves(p)
        XCTAssertFalse(closed, "an approval waits")
        _ = model
    }
}
