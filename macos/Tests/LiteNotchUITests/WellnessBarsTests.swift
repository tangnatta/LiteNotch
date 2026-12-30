import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

@MainActor
final class WellnessBarsTests: XCTestCase {
    func testTheBarsRunToTheCardsBottomEdge() throws {
        let model = AppModel(bridge: MockBridge())
        let vm = try fixture("wellness")
        model.apply(vm)
        let page = WellnessTab(vm: vm, model: model.primary).frame(width: 552, height: 220)
            .background(Color.black).environment(\.colorScheme, .dark).environment(\.isSnapshot, true)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 1
        let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        // Today's bar of the first card (0 to 334, 129 high), 2 pt over the edge.
        let c = try XCTUnwrap(image.colorAt(x: 305, y: 127)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(c.saturationComponent, 0.3, "the card shows under the bar: \(c)")
    }
}
