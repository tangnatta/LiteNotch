import AppKit
import XCTest

@testable import LiteNotchUI

/// The panel claims the active appearance through AppKit's private hook
/// while open or showing a toast, so Liquid Glass looks active there; the closed notch stays inactive.
/// AppKit asks by selector, so a rename of either method breaks it silently.
@MainActor
final class NotchPanelTests: XCTestCase {
    func testActiveAppearanceOnlyWhileOpenOrToast() {
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertFalse(panel.isKeyWindow)
        for name in ["_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus"] {
            XCTAssertTrue(panel.responds(to: NSSelectorFromString(name)), name)
        }
        // Closed: the grey inactive frost.
        XCTAssertFalse(panel._hasActiveAppearance())
        XCTAssertFalse(panel._hasActiveAppearanceIgnoringKeyFocus())
        panel.looksActive = true
        XCTAssertTrue(panel._hasActiveAppearance())
        XCTAssertTrue(panel._hasActiveAppearanceIgnoringKeyFocus())
    }
}
