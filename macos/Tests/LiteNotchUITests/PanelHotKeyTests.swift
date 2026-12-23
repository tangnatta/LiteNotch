import XCTest

@testable import LiteNotchUI

final class PanelHotKeyTests: XCTestCase {
    func testEachHotKeyHasItsOwnIdAndNoEventIsNone() {
        XCTAssertNotEqual(HotKeyID.clipboard, HotKeyID.panel)
        XCTAssertNil(HotKeyID.of(nil))
        PanelHotKeyController.toggle([])  // no panel yet: nothing happens
    }

    func testTheDefaultKeysAreReadable() throws {
        let key = try XCTUnwrap(ShortcutKey(GeneralSettings.defaultPanelKey))
        XCTAssertEqual(key.display, "\u{2303}\u{2325}N")
    }
}
