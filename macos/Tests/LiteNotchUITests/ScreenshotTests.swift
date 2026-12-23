import AppKit
import XCTest

@testable import LiteNotchUI

final class ScreenshotTests: XCTestCase {
    func testTheFolderIsMacOSsOwnSettingElseTheDesktop() {
        let home = URL(fileURLWithPath: "/Users/me")
        XCTAssertEqual(ScreenshotText.folder(setting: nil, home: home).path, "/Users/me/Desktop")
        XCTAssertEqual(ScreenshotText.folder(setting: "", home: home).path, "/Users/me/Desktop")
        XCTAssertEqual(ScreenshotText.folder(setting: "/tmp/shots", home: home).path, "/tmp/shots")
    }

    func testOnlyRecentScreenshotsCount() {
        let now = Date()
        func f(_ name: String, _ ago: TimeInterval) -> (url: URL, created: Date) {
            (URL(fileURLWithPath: "/d/\(name)"), now.addingTimeInterval(-ago))
        }
        let files = [
            f("Screenshot 2026-12-23 at 01.00.00.png", 120), f("Screenshot 2026-12-23 at 01.05.00.png", 30),
            f("report.png", 1), f(".Screenshot hidden.png", 1), f("Screenshot notes.txt", 1),
            f("Screen Recording 2026-12-22.mov", 3600),
        ]
        XCTAssertEqual(ScreenshotText.newest(files, now: now)?.lastPathComponent, "Screenshot 2026-12-23 at 01.05.00.png")
        XCTAssertNil(ScreenshotText.newest([f("Screen Shot old.png", 601)], now: now), "older than 10 minutes")
    }

    @MainActor func testTheWatcherFindsANewScreenshotAndStops() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let w = ScreenshotWatcher()
        w.set(on: true, folder: dir)
        XCTAssertNil(w.latest)
        let shot = dir.appendingPathComponent("Screenshot 2026-12-23 at 02.00.00.png")
        try Data([0x89, 0x50]).write(to: shot)
        w.scan()
        XCTAssertEqual(w.latest?.lastPathComponent, shot.lastPathComponent)
        w.set(on: false, folder: dir)
        XCTAssertNil(w.latest)
        XCTAssertFalse(w.isOn)
    }

    @MainActor func testCopyPutsTheFileOnThePasteboard() throws {
        let pb = NSPasteboard(name: .init("litenotch-test-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let url = URL(fileURLWithPath: "/tmp/Screenshot x.png")
        ScreenshotWatcher.copy(url, to: pb)
        XCTAssertEqual(pb.readObjects(forClasses: [NSURL.self])?.first as? URL, url)
    }
}
