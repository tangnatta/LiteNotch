import SwiftUI
import XCTest

@testable import LiteNotchUI

/// A home folder in a temp directory; the Trash is a record of what went.
final class FakeMacProbe: MacProbe, @unchecked Sendable {
    let home: URL
    var running: Set<String> = []
    var trashed: [URL] = []
    var measures = 0
    var updateAnswer: UpdateState = .upToDate
    var updateCalls = 0
    var brewAnswer: BrewState = .absent
    var brewCalls = 0
    var batteryAnswer: BatteryHealth?
    private let real = SystemMacProbe()

    init() {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mac-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    func disk() -> DiskSpace? { DiskSpace(free: 40_000_000_000, total: 256_000_000_000) }
    func battery() -> BatteryHealth? { batteryAnswer }
    func size(of url: URL) -> Int64? {
        measures += 1
        return real.size(of: url)
    }
    func bigFiles(in dir: URL, min: Int64, limit: Int) -> [BigFile] { real.bigFiles(in: dir, min: min, limit: limit) }
    func systemUpdates() async -> UpdateState {
        updateCalls += 1
        return updateAnswer
    }
    func brewOutdated() async -> BrewState {
        brewCalls += 1
        return brewAnswer
    }
    func trash(_ url: URL) throws {
        trashed.append(url)
        try FileManager.default.removeItem(at: url)
    }
    func isRunning(_ bundleId: String) -> Bool { running.contains(bundleId) }

    @discardableResult
    func file(_ path: String, bytes: Int) -> URL {
        let u = home.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: u.path, contents: Data(count: bytes))
        return u
    }
}

@MainActor
final class MacTests: XCTestCase {
    func testSoftwareUpdateAnswersAreRead() {
        XCTAssertEqual(MacText.parseUpdates("Software Update Tool\n\nFinding available software\nNo new software available.\n"), .upToDate)
        let two = """
            Software Update found the following new or updated software:
            * Label: macOS Tahoe 27.3-25D5
            \tTitle: macOS Tahoe 27.3, Version: 27.3, Size: 3456789KiB, Recommended: YES, Action: restart,
            * Label: Safari
            \tTitle: Safari, Version: 20.1, Size: 1000KiB, Recommended: YES,
            """
        XCTAssertEqual(MacText.parseUpdates(two), .available(["macOS Tahoe 27.3", "Safari 20.1"]))
        XCTAssertEqual(MacText.parseUpdates("Can\u{2019}t connect to the Apple Software Update server."), .failed)
    }

    func testBrewsAnswerIsReadAndItsNamesCannotDisguiseThemselves() {
        let json = """
            {"formulae": [
              {"name": "cmake", "installed_versions": ["4.4.0", "4.4.5"], "current_version": "4.5.2", "pinned": false},
              {"name": "node", "installed_versions": ["1"], "current_version": "2", "pinned": true}],
             "casks": [{"name": "evil\\u202Eppa\\n", "installed_versions": "1.0", "current_version": "1.1"}]}
            """
        XCTAssertEqual(
            MacText.parseBrew(Data(json.utf8)),
            .outdated([
                BrewPackage(name: "cmake", installed: "4.4.5", current: "4.5.2"),
                BrewPackage(name: "evil\u{FFFD}ppa ", installed: "1.0", current: "1.1"),
            ]))
        XCTAssertEqual(MacText.parseBrew(Data(#"{"formulae": [], "casks": []}"#.utf8)), .outdated([]))
        XCTAssertEqual(MacText.parseBrew(Data("Error: nope".utf8)), .failed)
        XCTAssertEqual(MacText.brewUpgradeCommand, "brew upgrade")
    }

    func testBrewIsAskedOnlyWhenOnAndAsOftenAsMacOS() async {
        let probe = FakeMacProbe()
        probe.brewAnswer = .outdated([])
        let store = MacStore(probe: probe)
        let t0 = Date()
        await store.refresh(now: t0)
        XCTAssertEqual(probe.brewCalls, 0)
        // Turned on later: asked at once, whenever macOS was last asked.
        await store.refresh(brew: true, now: t0.addingTimeInterval(60))
        await store.refresh(brew: true, now: t0.addingTimeInterval(120))
        XCTAssertEqual(probe.brewCalls, 1)
        XCTAssertEqual(store.brew, .outdated([]))
        XCTAssertEqual(store.brewCheckedAt, t0.addingTimeInterval(60))
        await store.refresh(brew: true, now: t0.addingTimeInterval(60 + MacText.updateSecs))
        XCTAssertEqual(probe.brewCalls, 2)
    }

    func testBatteryHealthIsReadFromEitherPlaceAndSaidPlainly() {
        let new: [String: Any] = [
            "CycleCount": 203, "MaxCapacity": 100,
            "BatteryData": ["DesignCapacity": 6249, "NominalChargeCapacity": 5680, "AppleRawMaxCapacity": 5528],
        ]
        XCTAssertEqual(MacText.batteryHealth(new), BatteryHealth(percent: 91, cycles: 203))
        let old: [String: Any] = ["CycleCount": 1, "DesignCapacity": 1000, "AppleRawMaxCapacity": 870]
        XCTAssertEqual(MacText.batteryHealth(old).map(MacText.battery), "Battery: 87 % capacity, 1 cycle")
        XCTAssertNil(MacText.batteryHealth(["CycleCount": 3, "MaxCapacity": 100]))
        XCTAssertNil(MacText.batteryHealth(["CycleCount": 3, "DesignCapacity": 0, "AppleRawMaxCapacity": 1]))
        XCTAssertEqual(MacText.battery(BatteryHealth(percent: 87, cycles: 312)), "Battery: 87 % capacity, 312 cycles")
    }

    func testMacOSsOwnCapacityFigureWinsOverTheRawReadings() {
        let properties: [String: Any] = [
            "CycleCount": 203, "MaxCapacity": 100,
            "BatteryData": ["DesignCapacity": 6249, "NominalChargeCapacity": 5680],
        ]
        let json =
            #"{"SPPowerDataType":[{"_name":"spbattery_information","sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"93%"}}]}"#
        let reported = MacText.reportedCapacity(Data(json.utf8))
        XCTAssertEqual(MacText.batteryHealth(properties, reported: reported), BatteryHealth(percent: 93, cycles: 203))
        XCTAssertNil(MacText.reportedCapacity(Data(json.replacingOccurrences(of: "93%", with: "930%").utf8)))
        XCTAssertNil(MacText.reportedCapacity(Data("nope".utf8)))
        XCTAssertEqual(MacText.batteryHealth(properties, reported: nil)?.percent, 91, "falls back")
    }

    func testADownloadsNameCannotDisguiseItself() {
        let url = URL(fileURLWithPath: "/d/photo\u{202E}gpj.app\u{200B}\nx")
        XCTAssertEqual(MacText.name(url), "photo\u{FFFD}gpj.app\u{FFFD} x")
    }

    func testCleaningMovesTheContentsOfACacheToTheTrash() async throws {
        let probe = FakeMacProbe()
        let a = probe.file("Library/Caches/com.example.a/blob", bytes: 2000)
        probe.file("Library/Caches/com.example.b", bytes: 1000)
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertGreaterThan(store.sizes["caches"] ?? 0, 0)
        XCTAssertNil(store.sizes["npm"], "not on this Mac")
        let caches = try XCTUnwrap(CacheSpot.all.first { $0.id == "caches" })
        await store.clean(caches)
        XCTAssertEqual(Set(probe.trashed.map(\.lastPathComponent)), ["com.example.a", "com.example.b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: probe.home.appendingPathComponent("Library/Caches").path), "the folder stays")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path))
        XCTAssertEqual(store.sizes["caches"], 0)
    }

    func testXcodesFoldersWaitWhileXcodeRunsThenOnlyTheirContentsGo() async throws {
        let spots = CacheSpot.all.filter { $0.app != nil }
        XCTAssertEqual(
            spots.map(\.path),
            [
                "Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches",
                "Library/Developer/Xcode/iOS DeviceSupport",
            ])
        for spot in spots {
            let probe = FakeMacProbe()
            probe.file("\(spot.path)/item/x", bytes: 100)
            probe.running = ["com.apple.dt.Xcode"]
            let store = MacStore(probe: probe)
            XCTAssertEqual(store.blocked(spot), "Quit Xcode first", spot.id)
            await store.clean(spot)
            XCTAssertTrue(probe.trashed.isEmpty, spot.id)
            probe.running = []
            await store.clean(spot)
            XCTAssertEqual(probe.trashed.map(\.lastPathComponent), ["item"], spot.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(spot).path), "the folder stays")
        }
    }

    func testALinkedCacheFolderIsNeverFollowed() async throws {
        let probe = FakeMacProbe()
        let elsewhere = probe.file("Documents/precious", bytes: 10).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: probe.home.appendingPathComponent(".npm"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: probe.home.appendingPathComponent(".npm/_cacache"), withDestinationURL: elsewhere)
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertNil(store.sizes["npm"])
        await store.clean(try XCTUnwrap(CacheSpot.all.first { $0.id == "npm" }))
        XCTAssertTrue(probe.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("precious").path))
    }

    func testNothingIsCleanedThroughALinkedParentOrChild() async throws {
        let probe = FakeMacProbe()
        let precious = probe.file("Documents/_cacache/precious", bytes: 10)
        try FileManager.default.createSymbolicLink(
            at: probe.home.appendingPathComponent(".npm"),
            withDestinationURL: probe.home.appendingPathComponent("Documents"))
        probe.file("Library/Caches/blob", bytes: 10)
        let link = probe.home.appendingPathComponent("Library/Caches/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: precious)
        let store = MacStore(probe: probe)
        await store.clean(try XCTUnwrap(CacheSpot.all.first { $0.id == "npm" }))
        XCTAssertTrue(probe.trashed.isEmpty)
        XCTAssertNotNil(store.problem)
        await store.clean(try XCTUnwrap(CacheSpot.all.first { $0.id == "caches" }))
        XCTAssertEqual(probe.trashed.map(\.lastPathComponent), ["blob"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))
    }

    func testOnlyFilesTheScanFoundInDownloadsCanBeMoved() async throws {
        let probe = FakeMacProbe()
        let big = probe.file("Downloads/movie.mov", bytes: Int(MacText.bigFileMin) + 1)
        probe.file("Downloads/small.txt", bytes: 10)
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertEqual(store.bigFiles.map(\.url.lastPathComponent), ["movie.mov"])
        let outside = BigFile(url: probe.file("Documents/thesis.pdf", bytes: 10), bytes: 10)
        await store.trash(outside)
        XCTAssertTrue(probe.trashed.isEmpty, "not from the scan")
        await store.trash(try XCTUnwrap(store.bigFiles.first))
        XCTAssertEqual(probe.trashed.map(\.lastPathComponent), [big.lastPathComponent])
        XCTAssertTrue(store.bigFiles.isEmpty)
    }

    func testOpeningTheTabAgainSoonReadsNothingAgain() async {
        let probe = FakeMacProbe()
        let store = MacStore(probe: probe)
        let t0 = Date()
        await store.refresh(now: t0)
        let measured = probe.measures
        await store.refresh(now: t0.addingTimeInterval(60))
        XCTAssertEqual(probe.measures, measured)
        XCTAssertEqual(probe.updateCalls, 1)
        await store.refresh(now: t0.addingTimeInterval(MacText.staleSecs))
        XCTAssertGreaterThan(probe.measures, measured)
        XCTAssertEqual(probe.updateCalls, 1, "macOS updates are asked for at most every 6 hours")
        XCTAssertEqual(store.update, .upToDate)
    }

    func testCheckedSaysHowLongAgoTheUpdatesWereAsked() async {
        let store = MacStore(probe: FakeMacProbe())
        XCTAssertNil(store.checkedAt)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        await store.refresh(now: t0)
        XCTAssertEqual(store.checkedAt, t0)
        XCTAssertEqual(MacText.checked(t0, now: t0.addingTimeInterval(3 * 3600)), "Checked 3h ago")
    }

    func testThePaneDrawsAndFitsThePanel() async {
        let probe = FakeMacProbe()
        probe.file("Library/Caches/x/y", bytes: 5000)
        probe.file(".cargo/registry/cache/z", bytes: 5000)
        probe.file("Downloads/a.dmg", bytes: Int(MacText.bigFileMin) + 5)
        probe.updateAnswer = .available(["macOS Tahoe 27.3"])
        probe.brewAnswer = .outdated([BrewPackage(name: "oven-sh/bun/bun", installed: "1.4.4", current: "1.5.0")])
        let store = MacStore(probe: probe)
        probe.batteryAnswer = BatteryHealth(percent: 87, cycles: 312)
        await store.refresh(brew: true, battery: true)
        let shown = MacPane(store: store, brew: true, battery: true)
        let pane = VStack {
            shown.frame(height: 40, alignment: .top).clipped(); shown.list
        }
        .frame(width: 540).padding(NSpace.l).background(Color.black)
        .environment(\.colorScheme, .dark)
        let image = ImageRenderer(content: pane)
        image.scale = 2
        XCTAssertNotNil(image.nsImage)
        if let dir = ProcessInfo.processInfo.environment["LITENOTCH_SHOT_DIR"], let tiff = image.nsImage?.tiffRepresentation,
            let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mac-tab.png"))
        }
        let host = NSHostingController(rootView: shown.frame(width: 540))
        XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: 540, height: 188)).height, 188)
        XCTAssertEqual(MacText.free(DiskSpace(free: 1_000_000_000, total: 2_000_000_000)), "1 GB free of 2 GB")
    }
}
