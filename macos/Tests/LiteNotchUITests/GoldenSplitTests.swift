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

    /// One big tile gives the other half the big part, whatever is in it.
    func testHomeDividesBesideOneBigTile() {
        func widths(_ tiles: [HomeTile]) -> [CGFloat] {
            let placed = HomeGrid.place(tiles)
            let columns = HomeGrid.columns(placed, width: 552, gap: 8)
            return placed.map {
                HomeGrid.rect($0.col, $0.row, $0.tile.size, columns: columns, rows: HomeGrid.rows(placed, height: 220, gap: 8)).width
            }
        }
        XCTAssertEqual(widths(HomeConfig.default.tiles), [206, 334])
        XCTAssertEqual(widths(HomeConfig.default.tiles.reversed()), [334, 206])
        XCTAssertEqual(widths(HomeConfig.presets[0].tiles), [208, 164, 164, 164, 164])
        // Two big tiles, or a big one across the middle: even columns.
        XCTAssertEqual(widths([.init(.timer, .big), .init(.agents, .big)]), [272, 272])
        XCTAssertEqual(widths([.init(.timer, .small), .init(.agents, .big)]), [132, 272])
    }

    func testHomesUpperRowIsTallerOnlyBesideOneBigTile() {
        XCTAssertEqual(HomeGrid.rows(HomeGrid.place(HomeConfig.presets[0].tiles), height: 220, gap: 8).map(\.height), [131, 81])
        XCTAssertEqual(HomeGrid.rows([], height: 220, gap: 8).map(\.height), [106, 106])
    }
}
