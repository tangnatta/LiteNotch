import SwiftUI
import XCTest

@testable import LiteNotchUI

final class ClipboardPopupTests: XCTestCase {
    private func clip(_ id: Int, _ text: String, app: String? = nil) -> ClipView {
        ClipView(
            id: id, kind: .text, preview: text, sourceApp: app, createdMs: 0, pinned: false, imagePath: nil,
            files: [], rich: false)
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
}
