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
        XCTAssertEqual(p.tab, TabBar.left[3])
        p.pickTab(number: TabBar.left.count + 1)
        XCTAssertEqual(p.tab, TabBar.right(p.view?.settings)[0])
        p.pickTab(number: 99)
        XCTAssertEqual(p.tab, TabBar.right(p.view?.settings)[0])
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
}
