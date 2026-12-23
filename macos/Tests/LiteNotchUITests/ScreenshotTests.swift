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

    func testOnlySmallPicturesAndRecordingsCount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ name: String, _ bytes: Int) throws -> URL {
            let url = dir.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let h = try FileHandle(forWritingTo: url)
            try h.truncate(atOffset: UInt64(bytes))
            try h.close()
            return url
        }
        let big = try file("Screenshot big.png", ScreenshotText.maxImageBytes + 1)
        XCTAssertFalse(ScreenshotText.isScreenshot(big))
        let link = dir.appendingPathComponent("Screenshot link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: big)
        XCTAssertFalse(ScreenshotText.isScreenshot(link), "the size of what it points to")
        XCTAssertTrue(ScreenshotText.isScreenshot(try file("Screenshot ok.png", ScreenshotText.maxImageBytes)))
        XCTAssertTrue(ScreenshotText.isScreenshot(try file("Screen Recording long.mov", ScreenshotText.maxImageBytes + 1)))
        XCTAssertFalse(ScreenshotText.isScreenshot(try file("Screenshot x.pdf", 10)))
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

    @MainActor func testCopyPutsThePicturesOwnBytesOnThePasteboard() throws {
        let pb = NSPasteboard(name: .init("litenotch-test-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Screenshot \(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        ScreenshotWatcher.copy(url, to: pb)
        XCTAssertEqual(pb.data(forType: .png), Data([1, 2, 3]))
        XCTAssertEqual(pb.readObjects(forClasses: [NSURL.self])?.first as? URL, url)
    }
}

final class ScreenshotThumbnailTests: XCTestCase {
    @MainActor func testTheThumbnailIsSmallAndAnOldShotLeavesOnRefresh() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let big = NSImage(size: NSSize(width: 2000, height: 1200), flipped: false) { r in
            NSColor.red.setFill()
            r.fill()
            return true
        }
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(big.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let shot = dir.appendingPathComponent("Screenshot 2026-12-23 at 03.00.00.png")
        try png.write(to: shot)
        let w = ScreenshotWatcher()
        w.set(on: true, folder: dir)
        let t = try XCTUnwrap(w.thumbnail)
        XCTAssertLessThanOrEqual(max(t.size.width, t.size.height), 80)
        w.scan(now: Date().addingTimeInterval(ScreenshotText.keepSecs + 1))
        XCTAssertNil(w.latest)
        XCTAssertNil(w.thumbnail)
    }
}

final class ScreenshotMarkTests: XCTestCase {
    func testACaptureInAnyLanguageIsKnownByItsMark() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let thai = dir.appendingPathComponent("ภาพหน้าจอ 2569-12-23 เวลา 21.30.00.png")
        try Data([1]).write(to: thai)
        XCTAssertFalse(ScreenshotText.isScreenshot(thai), "no mark, not an English name")
        var yes: UInt8 = 1
        XCTAssertEqual(setxattr(thai.path, ScreenshotText.marks[0], &yes, 1, 0, 0), 0)
        XCTAssertTrue(ScreenshotText.isScreenshot(thai))
    }
}
