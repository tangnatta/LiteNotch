import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Every component follows Settings' theme and material; these check the
/// ones that once drew themselves black or solid regardless.
@MainActor
final class ThemeFollowTests: XCTestCase {
    /// Opaque near-black pixels along the top row of the preview's notch.
    private func blackOnTopRow(_ appearance: AppearanceConfig, scheme: ColorScheme, hasNotch: Bool) throws -> Int {
        let view = NotchPreview(
            content: NotchPriority.content(for: NotchPriority.situations[0], config: .default),
            island: false, hasNotch: hasNotch, appearance: appearance
        )
        .frame(width: 400)
        .environment(\.colorScheme, scheme)
        let r = ImageRenderer(content: view)
        r.scale = 1
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
        return (0..<rep.pixelsWide).filter { x in
            guard let c = rep.colorAt(x: x, y: 2)?.usingColorSpace(.sRGB) else { return false }
            return c.alphaComponent > 0.9 && c.redComponent < 0.1 && c.greenComponent < 0.1 && c.blueComponent < 0.1
        }.count
    }

    func testSettingsNotchPreviewFollowsClosedNotchTheme() throws {
        var light = AppearanceConfig(theme: .light, accent: AppearanceConfig.defaultAccent, closedNotch: .theme)
        // Match theme, no camera: drawn in the light panel colour, no black.
        XCTAssertEqual(try blackOnTopRow(light, scheme: .light, hasNotch: false), 0)
        // Always dark, or beside a camera housing: black, as the real notch.
        XCTAssertGreaterThan(try blackOnTopRow(light, scheme: .light, hasNotch: true), 20)
        light.closedNotch = .dark
        XCTAssertGreaterThan(try blackOnTopRow(light, scheme: .light, hasNotch: false), 20)
    }

    func testSettingsNotchPreviewUsesGlassWhenTheClosedNotchDoes() {
        let glass = AppearanceConfig(
            theme: .light, accent: AppearanceConfig.defaultAccent, closedNotch: .theme, material: .glass)
        XCTAssertEqual(glass.closedDrawsGlass(hardwareNotch: false, minimized: false), GlassSupport.available)
        XCTAssertFalse(glass.closedDrawsGlass(hardwareNotch: true, minimized: false))
        let src = try? String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/LiteNotchUI/NotchPriority.swift"), encoding: .utf8)
        XCTAssertTrue(src?.contains("if appearance.closedDrawsGlass(hardwareNotch: hasNotch, minimized: false) {") ?? false)
    }

    /// The ⇧⌘V popup is drawn like the panel: Glass when chosen.
    func testClipboardPopupFollowsTheMaterial() throws {
        let src = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/LiteNotchUI/ClipboardPopup.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("PanelFill(shape: squircle(NB.radiusTile), glass: appearance.usesGlass)"))
        XCTAssertTrue(src.contains(".environment(\\.colorScheme, appearance.theme.scheme(system: systemScheme))"))
    }

    /// Popovers, the tour and diff rows sit on `NB.tile`, which turns
    /// translucent with Glass.
    func testTilesFollowTheMaterial() {
        defer { NB.setGlass(false) }
        NB.setGlass(true)
        let glass = NB.tile
        NB.setGlass(false)
        XCTAssertNotEqual(glass, NB.tile)
    }
}
