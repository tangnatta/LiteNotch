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

    /// The lower row is 81 pt high beside a big tile. A tile taller than its
    /// place grows both ways, so it paints on the gap above it.
    func testNoTileGrowsOutOfTheLowerRow() throws {
        for name in ["media", "day", "body", "wellness"] {
            let model = AppModel(bridge: MockBridge())
            var vm = try fixture(name)
            vm.settings.calendar.enabled = true
            vm.settings.peek.eyeBreakMins = 20
            for kind in TileKind.built where !kind.solo && kind != .agents && kind != .usage {
                for size in HomeConfig.sizes(kind) where size == .small || size == .wide {
                    vm.settings.home.tiles = [.init(.agents, .big), .init(.usage, .wide), .init(kind, size)]
                    model.apply(vm)
                    let home = HomeTab(vm: vm, model: model.primary).frame(width: 552, height: 220)
                        .background(Color.black).environment(\.colorScheme, .dark).environment(\.isSnapshot, true)
                    let renderer = ImageRenderer(content: home)
                    renderer.scale = 1
                    let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    // The gap is y 131 to 139; the big tile ends at x 208.
                    for y in 132...137 {
                        for x in stride(from: 230, to: 550, by: 8) {
                            let c = try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            guard c.redComponent + c.greenComponent + c.blueComponent > 0.03 else { continue }
                            return XCTFail("\(kind) \(size), \(name): painted at \(x), \(y)")
                        }
                    }
                }
            }
        }
    }
}
