import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// The Shelf: its rules, its store on disk (a temp folder only), the drop
/// path through `PanelState`, its keys, and the tab drawn in every state.
/// Nothing here AirDrops, opens a share sheet or starts a real drag.
final class ShelfTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    @discardableResult
    private func file(_ name: String, bytes: Int = 10) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    private func store() -> FileShelfStore { FileShelfStore(file: dir.appendingPathComponent("data/shelf.json")) }

    private func same(_ a: URL?, _ b: URL) -> Bool {
        a?.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path
    }

    // MARK: Adding

    func testOneFileIsAddedWithItsNameAndSize() throws {
        let s = store()
        let a = try file("a.txt", bytes: 2048)
        XCTAssertEqual(s.add([a]), 1)
        XCTAssertEqual(s.items.map(\.name), ["a.txt"])
        XCTAssertEqual(FileShelf.detail(s.url(s.items[0].id)), ByteCountFormatter.string(fromByteCount: 2048, countStyle: .file))
        XCTAssertTrue(s.missing.isEmpty)
    }

    func testManyFilesKeepTheDropsOrderNewestDropFirst() throws {
        let s = store()
        s.add([try file("1"), try file("2")])
        s.add([try file("3"), try file("4")])
        XCTAssertEqual(s.items.map(\.name), ["3", "4", "1", "2"])
    }

    func testTheSameFileTwiceIsOneEntryInOneDropOrTwo() throws {
        let s = store()
        let a = try file("a")
        XCTAssertEqual(s.add([a, a]), 1)
        XCTAssertEqual(s.add([a]), 0)
        // Another spelling of the same path.
        XCTAssertEqual(s.add([URL(fileURLWithPath: dir.path + "/./x/../a")]), 0)
        XCTAssertEqual(s.items.count, 1)
    }

    func testASymlinkAndItsTargetAreOneFile() throws {
        let s = store()
        let target = try file("target.txt")
        let link = dir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(s.add([link, target]), 1)
    }

    func testFoldersAndAppsAreTakenAndSaySoInsteadOfASize() throws {
        let s = store()
        let folder = dir.appendingPathComponent("Folder")
        let app = dir.appendingPathComponent("Tool.app")
        for d in [folder, app] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        XCTAssertEqual(s.add([folder, app]), 2)
        XCTAssertEqual(FileShelf.detail(folder), "Folder")
        XCTAssertEqual(FileShelf.detail(app), "App")
        XCTAssertEqual(FileShelf.detail(nil), "Missing")
    }

    func testUnicodeAndVeryLongNamesSurviveASaveAndLoad() throws {
        let s = store()
        let thai = try file("ไฟล์ทดสอบ 🎉 é.txt")
        let long = try file(String(repeating: "n", count: 250) + ".txt")
        s.add([thai, long])
        let back = store()
        XCTAssertEqual(Set(back.items.map(\.name)), [thai.lastPathComponent, long.lastPathComponent])
        XCTAssertTrue(back.missing.isEmpty)
    }

    func testWebLinksAndOtherNonFileURLsAreIgnored() throws {
        let s = store()
        XCTAssertEqual(s.add([URL(string: "https://example.com/a.pdf")!, URL(string: "mailto:a@b.c")!]), 0)
        XCTAssertTrue(s.items.isEmpty)
    }

    func testTheCapRefusesTheRestAndSaysSo() throws {
        let s = store()
        let urls = try (0..<(FileShelf.cap + 3)).map { try file("f\($0)") }
        XCTAssertEqual(s.add(urls), FileShelf.cap)
        XCTAssertEqual(s.items.count, FileShelf.cap)
        XCTAssertNotNil(s.notice)
        // Full: one more is refused, a duplicate is not counted as refused.
        XCTAssertEqual(s.add([try file("more")]), 0)
        XCTAssertNotNil(s.notice)
        s.remove([s.items[0].id])
        XCTAssertNil(s.notice)
        XCTAssertEqual(s.add([try file("more")]), 1)
    }

    func testThePureRuleCountsAddedAndRefused() {
        var n = 0
        let r = FileShelf.adding(
            (0..<4).map { URL(fileURLWithPath: "/tmp/x\($0)") }, to: [], cap: 3,
            makeID: {
                n += 1
                return "\(n)"
            }, bookmark: { _ in nil })
        XCTAssertEqual(r.added, 3)
        XCTAssertEqual(r.refused, 1)
        XCTAssertEqual(r.items.map(\.id), ["1", "2", "3"])
    }

    // MARK: Files that move or vanish

    func testAMovedFileIsFollowedAndItsNewPathSaved() throws {
        let s = store()
        let a = try file("a.txt")
        s.add([a])
        let moved = dir.appendingPathComponent("moved/b.txt")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: a, to: moved)
        s.refresh()
        XCTAssertTrue(s.missing.isEmpty)
        XCTAssertTrue(same(s.url(s.items[0].id), moved))
        XCTAssertTrue(same(URL(fileURLWithPath: store().items[0].path), moved), "the new path is saved")
    }

    func testAVanishedFileShowsMissingAndIsLeftOutOfSharing() throws {
        let s = store()
        let a = try file("a")
        let b = try file("b")
        s.add([a, b])
        try FileManager.default.removeItem(at: a)
        s.refresh()
        let gone = try XCTUnwrap(s.items.first { $0.name == "a" })
        XCTAssertEqual(s.missing, [gone.id])
        XCTAssertNil(s.url(gone.id))
        XCTAssertEqual(s.targets.count, 1)
        // Still on the shelf until taken off.
        XCTAssertEqual(s.items.count, 2)
        s.remove([gone.id])
        XCTAssertTrue(s.missing.isEmpty)
    }

    func testAFileInTheTrashCountsAsMissing() {
        let item = ShelfItem(id: "t", path: NSHomeDirectory() + "/.Trash/never-there-\(UUID().uuidString)", bookmark: nil)
        XCTAssertNil(FileShelf.locate(item))
    }

    func testAMissingFileWithABrokenBookmarkFallsBackToItsPath() throws {
        let a = try file("a")
        let item = ShelfItem(id: "x", path: a.path, bookmark: Data("junk".utf8))
        XCTAssertTrue(same(FileShelf.locate(item), a))
    }

    // MARK: The store file

    func testPersistenceRoundTrip() throws {
        let s = store()
        s.add([try file("a"), try file("b")])
        XCTAssertEqual(store().items, s.items)
    }

    func testACorruptOrAbsentStoreIsAnEmptyShelfAndIsReplacedOnTheNextChange() throws {
        let path = dir.appendingPathComponent("data/shelf.json")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: path)
        let s = store()
        XCTAssertTrue(s.items.isEmpty)
        s.add([try file("a")])
        XCTAssertEqual(store().items.count, 1)
        XCTAssertTrue(FileShelf.decode(nil).isEmpty)
        XCTAssertTrue(FileShelf.decode(Data("[]".utf8)).isEmpty)
    }

    func testDecodingDropsRepeatedIdsEmptyPathsAndAnythingPastTheCap() {
        let items = (0..<(FileShelf.cap + 5)).map { ShelfItem(id: "\($0)", path: "/p\($0)", bookmark: nil) }
        let dupe = [ShelfItem(id: "0", path: "/again", bookmark: nil), ShelfItem(id: "e", path: "", bookmark: nil)]
        let back = FileShelf.decode(FileShelf.encode(dupe + items))
        XCTAssertEqual(back.count, FileShelf.cap)
        XCTAssertEqual(back.first?.path, "/again")
        XCTAssertFalse(back.contains { $0.path.isEmpty })
    }

    func testTheDefaultFileIsInTheDataDirectory() {
        XCTAssertEqual(FileShelfStore.file(dataDir: "/tmp/ln").path, "/tmp/ln/shelf.json")
        XCTAssertTrue(FileShelfStore.file(dataDir: nil).path.hasSuffix("Application Support/LiteNotch/shelf.json"))
    }

    // MARK: Remove and clear never touch the files

    func testRemoveAndClearLeaveTheFilesWhereTheyAre() throws {
        let s = store()
        let a = try file("a")
        let b = try file("b")
        s.add([a, b])
        s.remove([s.items[0].id])
        XCTAssertEqual(s.items.count, 1)
        s.clear()
        XCTAssertTrue(s.items.isEmpty)
        XCTAssertTrue(store().items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
        s.remove([])  // nothing picked: nothing happens
        s.clear()
    }

    // MARK: Selection and what Share takes

    func testClicksSelectOneAddWithCommandAndRangeWithShift() {
        let ids = ["a", "b", "c", "d"]
        XCTAssertEqual(FileShelf.select("b", in: ids, current: [], anchor: nil, command: false, shift: false), ["b"])
        XCTAssertEqual(FileShelf.select("b", in: ids, current: ["b"], anchor: "b", command: false, shift: false), [])
        XCTAssertEqual(FileShelf.select("d", in: ids, current: ["b"], anchor: "b", command: true, shift: false), ["b", "d"])
        XCTAssertEqual(FileShelf.select("b", in: ids, current: ["b", "d"], anchor: "d", command: true, shift: false), ["d"])
        XCTAssertEqual(FileShelf.select("d", in: ids, current: ["a"], anchor: "b", command: false, shift: true), ["a", "b", "c", "d"])
        // Shift with no anchor, or an anchor no longer there, picks the one.
        XCTAssertEqual(FileShelf.select("c", in: ids, current: [], anchor: nil, command: false, shift: true), ["c"])
        XCTAssertEqual(FileShelf.select("c", in: ids, current: [], anchor: "gone", command: false, shift: true), ["c"])
    }

    func testShareTakesTheSelectionOrEverythingAndNothingFromAnEmptyShelf() throws {
        let s = store()
        XCTAssertTrue(s.targets.isEmpty, "nothing to share: the buttons are disabled")
        s.add([try file("a"), try file("b")])
        XCTAssertEqual(s.targets.count, 2)
        s.click(s.items[0].id)
        XCTAssertEqual(s.targets.count, 1)
        s.click(s.items[1].id, shift: true)
        XCTAssertEqual(s.selection.count, 2)
        // A drag from a picked tile takes the selection; from another, itself.
        s.click(s.items[0].id)
        XCTAssertEqual(s.dragged(from: s.items[0].id).count, 1)
        XCTAssertEqual(s.dragged(from: s.items[1].id).count, 1)
        s.remove([s.items[0].id])
        XCTAssertTrue(s.selection.isEmpty, "a removed file leaves the selection")
    }

    // MARK: Drops through the panel

    private func panel(shelfOn: Bool) throws -> (AppModel, PanelState) {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("idle")
        vm.settings.shelf.enabled = shelfOn
        model.apply(vm)
        model.shelf = store()
        return (model, model.primary)
    }

    func testFilesOverTheClosedNotchOpenTheShelfAndADropAddsThem() throws {
        let (model, p) = try panel(shelfOn: true)
        XCTAssertTrue(p.fileDragEntered())
        XCTAssertTrue(p.expanded)
        XCTAssertEqual(p.tab, .shelf)
        XCTAssertTrue(p.fileDragging, "the drop zone shows while files are over the notch")
        XCTAssertEqual(p.filesDropped([try file("a"), URL(string: "https://example.com")!]), 1)
        XCTAssertFalse(p.fileDragging)
        XCTAssertEqual(model.shelf?.items.count, 1)
        XCTAssertFalse(p.openedByFileDrag)
    }

    @MainActor func testTheDropZoneDrawsOffscreen() {
        let r = ImageRenderer(content: ShelfDropZone().frame(width: 300, height: 180))
        XCTAssertNotNil(r.nsImage)
    }

    func testWithTheShelfOffADragIsRefusedAndNothingOpens() throws {
        let (model, p) = try panel(shelfOn: false)
        XCTAssertFalse(p.fileDragEntered())
        XCTAssertFalse(p.fileDragging)
        XCTAssertFalse(p.expanded)
        XCTAssertEqual(p.filesDropped([try file("a")]), 0)
        XCTAssertEqual(model.shelf?.items.count, 0)
    }

    func testADragThatLeavesWithoutDroppingLetsThePanelCloseAgain() throws {
        let (model, p) = try panel(shelfOn: true)
        defer { withExtendedLifetime(model) {} }
        p.fileDragEntered()
        XCTAssertTrue(p.openedByFileDrag)
        p.fileDragExited()
        XCTAssertFalse(p.openedByFileDrag)
        XCTAssertFalse(p.fileDragging)
        XCTAssertTrue(p.expanded, "not at once: the pointer may come back")
        let end = Date().addingTimeInterval(5)
        while p.expanded && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(p.expanded)
    }

    func testADragOverAnAlreadyOpenPanelDoesNotCloseItOnLeaving() throws {
        let (model, p) = try panel(shelfOn: true)
        defer { withExtendedLifetime(model) {} }
        p.open()
        p.fileDragEntered()
        XCTAssertFalse(p.openedByFileDrag)
        p.fileDragExited()
        XCTAssertTrue(p.expanded)
    }

    func testOnlyFileURLsAreReadFromADragsPasteboard() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("litenotch-shelf-test-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("just text", forType: .string)
        XCTAssertTrue(FileShelf.fileURLs(from: pb).isEmpty)
        pb.clearContents()
        pb.writeObjects([URL(string: "https://example.com")! as NSURL])
        XCTAssertTrue(FileShelf.fileURLs(from: pb).isEmpty)
        let a = try file("a")
        pb.clearContents()
        pb.writeObjects([a as NSURL, URL(string: "https://example.com")! as NSURL])
        XCTAssertEqual(FileShelf.fileURLs(from: pb), [a])
    }

    // MARK: Keys

    func testKeysWalkTheTilesOpenAndTakeOffWithTwoPresses() throws {
        let (model, p) = try panel(shelfOn: true)
        model.shelf?.add([try file("a"), try file("b")])
        p.open()
        p.selectTab(.shelf)
        let ctx = p.pageContext
        XCTAssertTrue(ctx.list)
        XCTAssertTrue(ctx.deletes)
        XCTAssertEqual(PageKeys.action(.space, ctx), nil)
        XCTAssertTrue(PageKeys.help(ctx).contains { $0.what == "Take off the shelf" })
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.listSelection, model.shelf?.items.first?.id)
        XCTAssertTrue(p.pageKey(.delete))
        XCTAssertEqual(model.shelf?.items.count, 2, "the first press only arms")
        XCTAssertTrue(p.pageKey(.delete))
        XCTAssertEqual(model.shelf?.items.count, 1)
        XCTAssertEqual(p.listSelection, model.shelf?.items.first?.id, "the next tile takes its place")
    }

    // MARK: The tab bar

    func testTheShelfIsAPageOnlyWhileOnAndGoesUnderMoreBesideANotch() throws {
        var s = try fixture("idle").settings
        XCTAssertFalse(TabBar.pages(s).contains(.shelf))
        XCTAssertTrue(TabBar.off(s).contains(.shelf))
        s.shelf.enabled = true
        XCTAssertTrue(TabBar.pages(s).contains(.shelf))
        // Last in the default order: beside a camera notch, with the other
        // pages on, it is in "more".
        s.calendar.enabled = true
        s.notes.enabled = true
        let fits = TabBar.fits(hasNotch: true, island: false)
        XCTAssertFalse(TabBar.left(s, fits: fits).contains(.shelf))
        XCTAssertTrue(TabBar.more(s, fits: fits).contains(.shelf))
        XCTAssertTrue(TabBar.left(s, fits: TabBar.fits(hasNotch: false, island: false)).contains(.shelf))
    }
}
