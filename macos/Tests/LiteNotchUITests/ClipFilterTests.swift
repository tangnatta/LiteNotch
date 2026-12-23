import XCTest

@testable import LiteNotchUI

final class ClipFilterTests: XCTestCase {
    func testEachKindKeepsItsOwnAndAllKeepsEverything() {
        let items = [ClipKind.text, .files, .image, .unknown].enumerated().map { i, k in
            ClipView(id: i, kind: k, preview: "", sourceApp: nil, createdMs: 0, pinned: false)
        }
        XCTAssertEqual(ClipFilter.all.apply(items).map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(ClipFilter.text.apply(items).map(\.id), [0])
        XCTAssertEqual(ClipFilter.files.apply(items).map(\.id), [1])
        XCTAssertEqual(ClipFilter.image.apply(items).map(\.id), [2])
    }
}
