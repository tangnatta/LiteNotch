import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// The README previews, snapshots, social card and video draw the Utilities
/// tab from stand-ins and their glass in the theme's appearance.
@MainActor
final class PreviewDataTests: XCTestCase {
    /// The real cause of light glass in dark previews: the capture window
    /// had no appearance, so it followed the system's.
    func testCaptureWindowTakesTheTheme() {
        let dark = WindowShot.window(Color.clear, size: CGSize(width: 10, height: 10), theme: .dark)
        XCTAssertEqual(dark.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
        let system = WindowShot.window(Color.clear, size: CGSize(width: 10, height: 10), theme: .system)
        XCTAssertEqual(system.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
        let light = WindowShot.window(Color.clear, size: CGSize(width: 10, height: 10), theme: .light)
        XCTAssertEqual(light.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .aqua)
    }

    /// Glass drew inactive grey frost in the capture (lighter than the app's
    /// open panel); the window claims the active look but never the keys.
    func testCaptureWindowLooksActiveWithoutTakingTheKeys() {
        let win = WindowShot.window(Color.clear, size: CGSize(width: 10, height: 10), theme: .dark)
        XCTAssertFalse(win.canBecomeKey)
        XCTAssertFalse(win.canBecomeMain)
        XCTAssertEqual((win as? ShotWindow)?._hasActiveAppearance(), true)
        XCTAssertEqual((win as? ShotWindow)?._hasActiveAppearanceIgnoringKeyFocus(), true)
        XCTAssertFalse(win.isKeyWindow)
    }

    func testSnapshotUtilitiesUseOnlyStandIns() async {
        let model = AppModel(bridge: MockBridge())
        SnapshotRenderer.standInUtilities(model)
        XCTAssertTrue(model.mac?.probe is StandInMacProbe)
        XCTAssertTrue(model.audio?.system is StandInAudio)
        XCTAssertTrue(model.mixer?.system is StandInMixer)
        XCTAssertTrue(model.equalizer?.system is StandInEqualizer)

        // Settled from the start, and a forced refresh reads the stand-ins again.
        guard let mac = model.mac else { return XCTFail("no store") }
        let before = (mac.disk, mac.bigFiles, mac.update, mac.ports, mac.sizes)
        XCTAssertNotEqual(mac.update, .checking)
        await mac.refresh(force: true, brew: true, battery: true, builds: "/Users/me/code")
        await mac.readPorts(force: true)
        XCTAssertEqual(mac.disk, DiskSpace(free: 312_000_000_000, total: 1_000_000_000_000))
        XCTAssertEqual(mac.disk, before.0)
        XCTAssertEqual(mac.bigFiles, before.1)
        XCTAssertEqual(mac.update, before.2)
        XCTAssertEqual(mac.ports, before.3)
        XCTAssertEqual(mac.sizes, before.4)
        XCTAssertEqual(mac.builds.count, 2)
        XCTAssertEqual(model.audio?.system.devices().first?.name, "Studio Display Speakers")
    }
}
