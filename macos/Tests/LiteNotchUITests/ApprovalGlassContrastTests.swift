import SwiftUI
import XCTest

@testable import LiteNotchUI

/// An approval on Liquid Glass: every colour its pages draw text in must
/// read on the scrimmed glass over the worst wallpaper, white or black,
/// in both schemes. The glass itself is not counted (it can only help).
final class ApprovalGlassContrastTests: XCTestCase {
    private func grey(_ v: Double) -> ColorMath.RGB { ColorMath.RGB(r: v, g: v, b: v) }

    private func rgb(_ c: Color, dark: Bool) throws -> ColorMath.RGB {
        try XCTUnwrap(ColorMath.parse(try XCTUnwrap(ColorMath.hex(of: NSColor(c).in(dark: dark)))))
    }

    /// Both schemes keep the glass: the scrim is see-through, light too.
    func testTheScrimLeavesTheGlassSeeThroughInBothSchemes() {
        XCTAssertEqual(NT.approvalScrim(dark: true), 0.9)
        XCTAssertEqual(NT.approvalScrim(dark: false), 0.92)
    }

    func testApprovalTextReadsOnScrimmedGlassOverAnyWallpaper() throws {
        defer { _ = NT.setAccent(AppearanceConfig.defaultAccent) }
        for hex in AccentPresets.all {
            _ = NT.setAccent(hex)
            for dark in [true, false] {
                for backdrop in [grey(1), grey(0)] {
                    let page = NT.Tone.panel.resolved(dark: dark, over: backdrop)
                    let scrimmed = ColorMath.over(page, alpha: NT.approvalScrim(dark: dark), backdrop)
                    // Option rows and the Pass button sit on a control; the light tile
                    // under glass is translucent white.
                    let control = dark ? NB.darkControlRGB : ColorMath.over(grey(0), alpha: 0.10, scrimmed)
                    let tile = dark ? try XCTUnwrap(ColorMath.parse("#1C1C1E")) : ColorMath.over(grey(1), alpha: 0.3, scrimmed)
                    let deny = dark ? NT.denyRGB.dark : NT.denyRGB.light
                    let warning = dark ? NT.warningRGB.dark : NT.warningRGB.light
                    for bg in [scrimmed, control, tile] {
                        let texts: [(String, ColorMath.RGB)] = [
                            ("text1", NT.Tone.text1.resolved(dark: dark, over: bg)),
                            ("text2", NT.Tone.text2.resolved(dark: dark, over: bg)),
                            ("text3", NT.Tone.text3.resolved(dark: dark, over: bg)),
                            ("accent", try rgb(NT.accentText, dark: dark)),
                            ("deny", deny), ("warning", warning),
                        ]
                        for (name, text) in texts {
                            // The hex round trip costs up to a hundredth.
                            XCTAssertGreaterThanOrEqual(
                                ColorMath.contrast(text, bg), 4.45,
                                "\(name) \(hex) \(dark ? "dark" : "light") backdrop \(backdrop.r)")
                        }
                    }
                }
            }
        }
    }
}
