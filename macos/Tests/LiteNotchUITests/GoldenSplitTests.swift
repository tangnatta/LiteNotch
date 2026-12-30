import SwiftUI
import XCTest

@testable import LiteNotchUI

@MainActor
final class GoldenSplitTests: XCTestCase {
    func testTheTwoPartsFillThePageInTheGoldenRatio() {
        for (page, big, small) in [(598.0, 362.0, 224.0), (552, 334, 206), (220, 129, 79)] {
            let p = GoldenSplit.parts(page)
            XCTAssertEqual(p.big, big)
            XCTAssertEqual(p.small, small)
        }
    }

    func testAPartThatIsTooWideIsReported() {
        let view = GoldenSplit {
            Color.clear.frame(width: 300)
            Color.clear
        }
        let size = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 552, height: 220))
        XCTAssertGreaterThan(size.width, 552)
    }

    /// Only a big tile beside the Overview list divides Home; the list gets the big part.
    func testHomeDividesOnlyBesideTheList() {
        let classic = HomeGrid.place(HomeConfig.default.tiles)
        XCTAssertEqual(HomeGrid.split(classic, width: 552)?.map(\.width), [206, 334])
        XCTAssertEqual(HomeGrid.split(HomeGrid.place(HomeConfig.default.tiles.reversed()), width: 552)?.map(\.width), [334, 206])
        XCTAssertNil(HomeGrid.split(HomeGrid.place(HomeConfig.presets[0].tiles), width: 552))
    }
}
