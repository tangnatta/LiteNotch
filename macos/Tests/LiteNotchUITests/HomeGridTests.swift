import XCTest

@testable import LiteNotchUI

final class HomeGridTests: XCTestCase {
    func testTheDefaultIsTheCardThenFourSmallTiles() {
        let p = HomeGrid.place(HomeConfig.default.tiles)
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [2, 0], [3, 0], [2, 1], [3, 1]])
        XCTAssertTrue(HomeGrid.free(p).isEmpty)
    }

    func testFirstFitRowByRowAndATileWithNoRoomIsLeftOut() {
        let tiles = [HomeTile(.timer, .small), HomeTile(.agents, .big), HomeTile(.event, .small), HomeTile(.day, .big)]
        let p = HomeGrid.place(tiles)
        XCTAssertEqual(p.map(\.tile.kind), [.timer, .agents, .event], "no 2x2 spot is left for day")
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [1, 0], [3, 0]])
        XCTAssertEqual(HomeGrid.free(p).map { [$0.col, $0.row] }, [[0, 1], [3, 1]])
    }

    func testASmallTileFillsAGapLeftEarlier() {
        let p = HomeGrid.place([HomeTile(.usage, .wide), HomeTile(.agents, .big), HomeTile(.timer, .wide), HomeTile(.awake, .small)])
        XCTAssertEqual(p.map { [$0.col, $0.row] }, [[0, 0], [2, 0], [0, 1]])
        XCTAssertEqual(p.count, 3, "the grid is full")
    }

    func testSizesThatDoNotFitAreRefusedAndKindsShowOnce() {
        let tiles = HomeConfig.default.tiles
        XCTAssertFalse(HomeGrid.fits(tiles, shown: { _ in true }, index: 1, size: .wide))
        XCTAssertTrue(HomeGrid.fits(tiles, shown: { $0 != .agents }, index: 1, size: .wide))
        XCTAssertNil(HomeGrid.nextSize(tiles, shown: { _ in true }, index: 1), "the grid is full")
        XCTAssertEqual(HomeGrid.nextSize(tiles, shown: { $0 != .agents }, index: 1), .wide)
        XCTAssertFalse(HomeGrid.room(tiles, shown: { _ in true }, for: .usage))
        var c = HomeConfig.default
        c.add(.timer)
        XCTAssertEqual(c, .default)
        c.move(0, by: 1)
        XCTAssertEqual(c.tiles.prefix(2).map(\.kind), [.timer, .card])
        c.move(0, by: -1)
        XCTAssertEqual(c.tiles.first?.kind, .timer)
    }

    func testTheCatalogueSaysWhyAKindCannotBeAdded() throws {
        var s = try fixture("idle").settings
        s.calendar.enabled = false
        XCTAssertEqual(HomeCatalogue.note(.timer, tiles: s.home.tiles, settings: s, room: true), "On Home")
        XCTAssertEqual(HomeCatalogue.note(.day, tiles: [], settings: s, room: true), "Turn on Day progress to add")
        XCTAssertEqual(HomeCatalogue.note(.usage, tiles: [], settings: s, room: false), "No room")
        XCTAssertNil(HomeCatalogue.note(.usage, tiles: [], settings: s, room: true))
    }
}
