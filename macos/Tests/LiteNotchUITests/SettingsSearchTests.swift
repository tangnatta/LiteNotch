import XCTest

@testable import LiteNotchUI

final class SettingsSearchTests: XCTestCase {
    func testMatching() {
        XCTAssertEqual(SettingsSearch.matches(""), SettingsSection.allCases)
        XCTAssertEqual(SettingsSearch.matches("  "), SettingsSection.allCases)
        XCTAssertEqual(SettingsSearch.matches("keep awake").first, .keepAwake, "by section name")
        XCTAssertEqual(SettingsSearch.matches("LID"), [.keepAwake], "by row label, any case")
        XCTAssertEqual(SettingsSearch.matches("history"), [.clipboard])
        XCTAssertEqual(SettingsSearch.matches("zzz"), [])
    }
}
