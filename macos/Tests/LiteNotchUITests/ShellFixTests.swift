import XCTest

@testable import LiteNotchUI

@MainActor
final class ShellFixTests: XCTestCase {
    /// There is no Dock icon, so Quit must be the first thing in General.
    /// The pane is a view builder, so the order is read from the source.
    func testSettingsGeneralStartsWithQuit() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/LiteNotchUI/SettingsTab.swift").standardized
        let source = try String(contentsOf: file, encoding: .utf8)
        let general = source.components(separatedBy: "private var general: some View {")[1]
        let first = try XCTUnwrap(general.range(of: #"(row|toggle|LaunchAtLoginRow)\(.*"#, options: .regularExpression))
        XCTAssertTrue(general[first].hasPrefix("row(\"Quit LiteNotch\""), String(general[first]))
    }

    /// A feature that is off stays findable: listed in "more", not in the bar.
    func testPagesThatAreOffAreListedApart() throws {
        var s = try fixture("idle").settings
        s.calendar.enabled = false
        s.notes.enabled = true
        XCTAssertTrue(TabBar.off(s).contains(.calendar))
        XCTAssertFalse(TabBar.off(s).contains(.notes))
        XCTAssertFalse(TabBar.pages(s).contains(.calendar))
        XCTAssertFalse(TabBar.off(s).contains(.inbox))
    }
}
