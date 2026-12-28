import SwiftUI
import XCTest

@testable import LiteNotchUI

final class ClipboardPopupTests: XCTestCase {
    private func clip(_ id: Int, _ text: String, app: String? = nil) -> ClipView {
        ClipView(
            id: id, kind: .text, preview: text, sourceApp: app, createdMs: 0, pinned: false, imagePath: nil,
            files: [], rich: false)
    }

    /// The popup hosted in an off-screen window, so its search field can take keys.
    @MainActor private func popup(_ app: AppModel, copied: @escaping () -> Void = {}) -> (NSWindow, NSView) {
        let host = NSHostingView(
            rootView: ClipboardPopupView(model: app, panel: PanelState(app: app), copied: copied, close: {}))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: ClipboardPopupView.size), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = host
        return (window, host)
    }

    private func spin(_ seconds: Double = 0.05) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func field(in view: NSView) -> NSTextField? {
        view as? NSTextField ?? view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    func testArrowsStayInsideTheListAndReturnPicksTheSelection() {
        XCTAssertEqual(ClipPick.move(0, by: -1, count: 3), 0)
        XCTAssertEqual(ClipPick.move(1, by: 1, count: 3), 2)
        XCTAssertEqual(ClipPick.move(2, by: 1, count: 3), 2)
        XCTAssertEqual(ClipPick.move(0, by: 1, count: 0), 0)
        let items = [clip(1, "a"), clip(2, "b")]
        XCTAssertEqual(ClipPick.picked(items, 1)?.id, 2)
        XCTAssertNil(ClipPick.picked(items, 2))
        XCTAssertNil(ClipPick.picked([], 0))
    }

    func testShortcutKeysParseShowAndRecord() {
        let k = ShortcutKey("shift+cmd+v")
        XCTAssertEqual(k?.display, "\u{21E7}\u{2318}V")
        XCTAssertEqual(k?.keyCode, 9)  // kVK_ANSI_V
        XCTAssertEqual(ShortcutKey("ctrl+opt+1")?.display, "\u{2303}\u{2325}1")
        for bad in ["v", "shift+v", "cmd+;", "cmd+vv", ""] { XCTAssertNil(ShortcutKey(bad), bad) }
        XCTAssertEqual(ShortcutKey.text(modifiers: [.command, .shift], characters: "V"), "shift+cmd+v")
        XCTAssertEqual(ShortcutKey.text(modifiers: [.control, .option], characters: "k"), "ctrl+opt+k")
        XCTAssertNil(ShortcutKey.text(modifiers: [.shift], characters: "v"), "needs a real modifier")
        XCTAssertNil(ShortcutKey.text(modifiers: [.command], characters: ";"))
    }

    /// Return inside the search's 150 ms debounce picked from the old list.
    @MainActor func testReturnBeforeTheSearchRanPicksFromTheNewResults() throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        var vm = try fixture("idle")
        vm.clipboard.items = [clip(1, "alpha"), clip(2, "beta")]
        app.apply(vm)
        var copied = false
        let (window, host) = popup(app) { copied = true }
        spin()
        window.makeFirstResponder(try XCTUnwrap(field(in: host)))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("bet", replacementRange: editor.selectedRange())
        spin(0.02)  // the debounce is pending
        XCTAssertTrue(bridge.sentObjects.isEmpty)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        func commands(_ name: String) -> [[String: Any]] { bridge.sentObjects.filter { $0["cmd"] as? String == name } }
        XCTAssertEqual(commands("clip_query").last?["query"] as? String, "bet", "the search goes at once")
        XCTAssertTrue(commands("clip_copy").isEmpty, "nothing is picked from the old list")
        vm.clipboard.items = [clip(2, "beta")]
        vm.clipboard.query = "bet"
        app.apply(vm)
        spin(0.3)
        XCTAssertEqual(commands("clip_copy").map { $0["id"] as? Int }, [2])
        XCTAssertEqual(commands("clip_query").count, 1, "the debounce was cancelled")
        XCTAssertTrue(copied)
    }

    /// The pending search went out after `close()` had cleared it, leaving
    /// the notch's Clipboard tab filtered.
    @MainActor func testClosingBeforeTheSearchRanLeavesNoFilter() throws {
        let bridge = MockBridge()
        let app = AppModel(bridge: bridge)
        app.apply(try fixture("idle"))
        let (window, host) = popup(app)
        spin()
        window.makeFirstResponder(try XCTUnwrap(field(in: host)))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("bet", replacementRange: editor.selectedRange())
        spin(0.02)  // the debounce is pending
        // What `ClipboardPopupController.close()` does.
        app.send(.clipQuery(""))
        window.contentView = nil
        spin(0.3)
        let queries = bridge.sentObjects.filter { $0["cmd"] as? String == "clip_query" }
        XCTAssertEqual(queries.last?["query"] as? String, "")
    }

    /// ↓ moved the selection below the visible rows without scrolling.
    @MainActor func testArrowingPastTheVisibleRowsScrollsTheList() throws {
        let app = AppModel(bridge: MockBridge())
        var vm = try fixture("idle")
        vm.clipboard.items = (1...30).map { clip($0, "item \($0)") }
        app.apply(vm)
        let (window, host) = popup(app)
        func scroll(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap { scroll(in: $0) }.first
        }
        spin()
        window.makeFirstResponder(try XCTUnwrap(field(in: host)))
        spin()
        let list = try XCTUnwrap(scroll(in: host))
        let top = list.documentVisibleRect.minY
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        for _ in 0..<20 {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: down,
                    charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125))
            window.sendEvent(event)
            spin(0.02)
        }
        spin(0.3)
        XCTAssertGreaterThan(list.documentVisibleRect.minY, top + 100)
    }

    @MainActor func testThePopupDrawsWithAndWithoutHistory() throws {
        let app = AppModel(bridge: MockBridge())
        for empty in [true, false] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Fixtures/idle.json")
            var vm = try ViewModel.decode(Data(contentsOf: url))
            vm.clipboard.items = empty ? [] : [clip(1, "Hello world")]
            app.apply(vm)
            let r = ImageRenderer(
                content: ClipboardPopupView(model: app, panel: PanelState(app: app), copied: {}, close: {})
                    .environment(\.isSnapshot, true))
            XCTAssertNotNil(r.nsImage)
            let untrusted = ImageRenderer(
                content: ClipboardPopupView(
                    model: app, panel: PanelState(app: app), copied: {}, canPaste: false, close: {}
                ).environment(\.isSnapshot, true))
            XCTAssertNotNil(untrusted.nsImage)
        }
    }

    /// Reported: ⇧⌘V, ↓, Return over images copied from Discord opened the
    /// colour picker instead of pasting. With the search not holding the
    /// focus, ↓ moved it to the first control, the eyedropper, and Return
    /// pressed it. Now no control in the window takes the focus, and a key
    /// nothing took goes to the search.
    @MainActor func testDownAndReturnWithTheFocusOffTheSearchPastesNotThePicker() throws {
        final class Sampler: ColorSampling {
            var calls = 0
            func sample(_ done: @escaping (String?) -> Void) { calls += 1 }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 216, pixelsHigh: 288, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )?.representation(using: .png, properties: [:]))
        let items = (1...3).map { id -> ClipView in
            let path = dir.appendingPathComponent("img-\(id).png").path
            FileManager.default.createFile(atPath: path, contents: png)
            return ClipView(
                id: id, kind: .image, preview: "PNG image", sourceApp: "Discord", createdMs: 0, pinned: false,
                imagePath: path, files: [], rich: false)
        }
        let bridge = MockBridge()
        let sampler = Sampler()
        let app = AppModel(bridge: bridge, sampler: sampler)
        var vm = try fixture("idle")
        vm.clipboard.items = items
        app.apply(vm)
        var copied = false
        // The controller's own panel; `copied` stands in for its close and ⌘V.
        let window = KeyPanel(
            contentRect: NSRect(origin: CGPoint(x: 200, y: 200), size: ClipboardPopupView.size),
            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(
            rootView: ClipboardPopupView(
                model: app, panel: PanelState(app: app), copied: { copied = true }, close: {}))
        window.makeKeyAndOrderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        spin(0.5)  // the thumbnails load
        if !window.isKeyWindow {
            let why = "the test window never became key"
            if ProcessInfo.processInfo.environment["CI"] != nil { return XCTFail(why) }
            throw XCTSkip(why)
        }
        window.makeFirstResponder(nil)  // the search lost the focus
        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            window.sendEvent(
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: chars,
                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
            spin(0.3)
        }
        try key(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, [.numericPad, .function])
        XCTAssertTrue(window.firstResponder is NSTextView, "the search has the keys again")
        try key("\r", 36)
        XCTAssertEqual(sampler.calls, 0, "Return opened the colour picker")
        let copies = bridge.sentObjects.filter { $0["cmd"] as? String == "clip_copy" }
        XCTAssertEqual(copies.map { $0["id"] as? Int }, [2])
        XCTAssertTrue(copied)
    }
}
