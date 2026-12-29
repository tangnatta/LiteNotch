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
    var portsAnswer: PortsState = .listed([])
    var portsCalls = 0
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
    func buildFolders(in root: URL, limit: Int) -> [BigFile] { SystemMacProbe(home: home).buildFolders(in: root, limit: limit) }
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
    var apps: [String: String] = [:]
    func appName(_ bundleId: String) -> String? { apps[bundleId] }
    func listeningPorts() async -> PortsState {
        portsCalls += 1
        return portsAnswer
    }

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

    func testAppCachesAreListedPerAppLargestFirstAndOneGoesAlone() async throws {
        let probe = FakeMacProbe()
        probe.apps = ["com.spotify.client": "Spotify", "com.example.b": "Bee"]
        probe.file("Library/Caches/com.spotify.client/blob", bytes: 3000)
        probe.file("Library/Caches/Spotify/more", bytes: 2000)
        let b = probe.file("Library/Caches/com.example.b/x", bytes: 8000)
        probe.file("Library/Caches/com.unknown.thing/x", bytes: 100)
        probe.file("Library/Caches/loose-file", bytes: 100)
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertNil(store.sizes["npm"], "not on this Mac")
        XCTAssertEqual(store.appCaches.map(\.name), ["Bee", "Spotify", "com.unknown.thing"], "a loose file is not listed")
        let spotify = try XCTUnwrap(store.appCaches.first { $0.name == "Spotify" })
        XCTAssertEqual(Set(spotify.folders), ["com.spotify.client", "Spotify"])
        XCTAssertNil(store.appCaches.first { $0.name == "com.unknown.thing" }?.bundleId, "no app: never asked about running")
        await store.clean(spotify)
        XCTAssertEqual(Set(probe.trashed.map(\.lastPathComponent)), ["com.spotify.client", "Spotify"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "the others stay")
        XCTAssertTrue(FileManager.default.fileExists(atPath: probe.home.appendingPathComponent("Library/Caches").path), "Caches stays")
        XCTAssertEqual(store.appCaches.map(\.name), ["Bee", "com.unknown.thing"])
    }

    func testARunningAppsCacheWaits() async throws {
        let probe = FakeMacProbe()
        probe.apps = ["com.spotify.client": "Spotify"]
        probe.file("Library/Caches/com.spotify.client/blob", bytes: 3000)
        let store = MacStore(probe: probe)
        await store.refresh()
        let c = try XCTUnwrap(store.appCaches.first)
        probe.running = ["com.spotify.client"]
        XCTAssertEqual(store.blocked(c), "Quit Spotify first")
        await store.clean(c)
        XCTAssertTrue(probe.trashed.isEmpty)
        probe.running = []
        await store.clean(c)
        XCTAssertEqual(probe.trashed.count, 1)
    }

    func testAppleAndLiteNotchCachesAreNeverListed() async {
        let probe = FakeMacProbe()
        for n in ["com.apple.Safari", "COM.APPLE.x", "CloudKit", "GeoServices", "dev.litenotch.app", ".hidden", "ok"] {
            probe.file("Library/Caches/\(n)/x", bytes: 100)
        }
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertEqual(store.appCaches.map(\.name), ["ok"])
    }

    func testOnlyWhatTheScanFoundOneLevelInsideCachesCanBeMoved() async throws {
        let probe = FakeMacProbe()
        let precious = probe.file("Documents/precious", bytes: 10)
        probe.file("Library/Caches/a/x", bytes: 10)
        let store = MacStore(probe: probe)
        await store.refresh()
        for folders in [["../../Documents"], ["a/x"], ["com.apple.Safari"], ["missing"]] {
            await store.clean(AppCache(id: "forged", name: "f", folders: folders, bytes: 1))
            var listed = try XCTUnwrap(store.appCaches.first)
            listed.folders = folders
            await store.clean(listed)
        }
        XCTAssertTrue(probe.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: precious.path))
        for bad in ["", "..", "../x", "a/b", "com.apple.Safari", ".Trash", "dev.litenotch.app"] {
            XCTAssertFalse(MacText.isCleanableCache(bad), bad)
        }
    }

    func testALinkedCachesFolderOrAppFolderIsNeverFollowed() async throws {
        let probe = FakeMacProbe()
        let precious = probe.file("Documents/app/precious", bytes: 10).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: probe.home.appendingPathComponent("Library/Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: probe.home.appendingPathComponent("Library/Caches/link"), withDestinationURL: precious)
        let store = MacStore(probe: probe)
        await store.refresh()
        XCTAssertTrue(store.appCaches.isEmpty, "a linked app folder is not listed")
        // Caches itself becomes a link after the scan: nothing moves.
        probe.file("Library/Caches/real/x", bytes: 10)
        await store.refresh(force: true)
        let real = try XCTUnwrap(store.appCaches.first)
        let caches = probe.home.appendingPathComponent("Library/Caches")
        try FileManager.default.moveItem(at: caches, to: probe.home.appendingPathComponent("Documents/caches"))
        try FileManager.default.createSymbolicLink(at: caches, withDestinationURL: probe.home.appendingPathComponent("Documents/caches"))
        await store.clean(real)
        XCTAssertTrue(probe.trashed.isEmpty)
        XCTAssertNotNil(store.problem)
    }

    func testCacheNamesCannotDisguiseThemselves() {
        let found = [("photo\u{202E}gpj\u{200B}", Int64(10)), ("com.x.y", 20)]
        let groups = MacText.groupCaches(found) { $0 == "com.x.y" ? "Evil\u{202E}ppA" : nil }
        XCTAssertEqual(groups.map(\.name), ["Evil\u{FFFD}ppA", "photo\u{FFFD}gpj\u{FFFD}"])
    }

    func testEmptyAndHugeCachesLists() {
        XCTAssertTrue(MacText.groupCaches([]) { _ in nil }.isEmpty)
        XCTAssertEqual(MacText.shownCaches([]).rest, 0)
        let found = (0..<5000).map { ("f\($0)", Int64($0) * 1000) }
        let groups = MacText.groupCaches(found) { _ in nil }
        XCTAssertEqual(groups.count, 5000)
        XCTAssertEqual(groups.first?.name, "f4999")
        let shown = MacText.shownCaches(groups)
        XCTAssertEqual(shown.shown.count, MacText.appCacheLimit)
        XCTAssertTrue(shown.shown.allSatisfy { $0.bytes >= MacText.appCacheMin })
        XCTAssertEqual(shown.rest, 4999 - MacText.appCacheLimit, "f0 is empty and not counted")
        XCTAssertEqual(shown.restBytes, groups.dropFirst(MacText.appCacheLimit).reduce(0) { $0 + $1.bytes })
    }

    func testXcodesFoldersWaitWhileXcodeRunsThenOnlyTheirContentsGo() async throws {
        let spots = CacheSpot.all.filter { !$0.apps.isEmpty }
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
        let store = MacStore(probe: probe)
        await store.clean(try XCTUnwrap(CacheSpot.all.first { $0.id == "npm" }))
        XCTAssertTrue(probe.trashed.isEmpty)
        XCTAssertNotNil(store.problem)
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

    /// The walks drain an autorelease pool per file (a whole ~/Library/Caches
    /// held at once peaked at 130 MB); they must still count every file.
    func testTheWalksCountEveryFileAndKeepTheLargest() {
        let probe = FakeMacProbe()
        for i in 0..<300 { probe.file("c/\(i % 7)/f\(i)", bytes: 10) }
        probe.file("d/big", bytes: 300_000)
        probe.file("d/sub/bigger", bytes: 600_000)
        probe.file("d/small", bytes: 10)
        let real = SystemMacProbe()
        XCTAssertGreaterThanOrEqual(real.size(of: probe.home.appendingPathComponent("c")) ?? 0, 300 * 10)
        let big = real.bigFiles(in: probe.home.appendingPathComponent("d"), min: 100_000, limit: 9)
        XCTAssertEqual(big.map(\.url.lastPathComponent), ["bigger", "big"])
        XCTAssertEqual(real.bigFiles(in: probe.home.appendingPathComponent("d"), min: 100_000, limit: 1).count, 1)
    }

    func testBuildFoldersNeedTheirManifestAndAreNeverReachedThroughALink() async throws {
        let probe = FakeMacProbe()
        probe.file("code/web/package.json", bytes: 1)
        probe.file("code/web/node_modules/a/package.json", bytes: 1)
        probe.file("code/web/node_modules/a/node_modules/b", bytes: 1)
        probe.file("code/rs/Cargo.toml", bytes: 1)
        probe.file("code/rs/target/debug/bin", bytes: 90_000)
        probe.file("code/swift/Package.swift", bytes: 1)
        probe.file("code/swift/.build/out", bytes: 40_000)
        probe.file("code/notes/target/photo", bytes: 1)
        probe.file("code/.hidden/Cargo.toml", bytes: 1)
        probe.file("code/.hidden/target/x", bytes: 1)
        probe.file("code/1/2/3/4/5/Cargo.toml", bytes: 1)
        probe.file("code/1/2/3/4/5/target/x", bytes: 1)
        probe.file("code/1/2/3/4/5/6/Cargo.toml", bytes: 1)
        probe.file("code/1/2/3/4/5/6/target/x", bytes: 1)
        probe.file("Elsewhere/p/Cargo.toml", bytes: 1)
        probe.file("Elsewhere/p/target/x", bytes: 1)
        probe.file("code/linked/Cargo.toml", bytes: 1)
        let code = probe.home.appendingPathComponent("code")
        try FileManager.default.createSymbolicLink(
            at: code.appendingPathComponent("away"), withDestinationURL: probe.home.appendingPathComponent("Elsewhere"))
        try FileManager.default.createSymbolicLink(
            at: code.appendingPathComponent("linked/target"), withDestinationURL: probe.home.appendingPathComponent("Elsewhere/p/target"))

        let store = MacStore(probe: probe)
        await store.refresh(builds: code.path)
        let names = store.builds.map { "\($0.url.deletingLastPathComponent().lastPathComponent)/\($0.url.lastPathComponent)" }
        XCTAssertEqual(Array(names.prefix(2)), ["rs/target", "swift/.build"], "largest first")
        XCTAssertEqual(Set(names), ["rs/target", "swift/.build", "web/node_modules", "5/target"])
        XCTAssertEqual(SystemMacProbe().buildFolders(in: code, limit: 1).count, 1)
    }

    func testABuildFolderAnAgentWorksInOrAroundStays() async throws {
        let probe = FakeMacProbe()
        probe.file("code/rs/Cargo.toml", bytes: 1)
        probe.file("code/rs/target/debug/bin", bytes: 100)
        let code = probe.home.appendingPathComponent("code")
        let store = MacStore(probe: probe)
        await store.refresh(builds: code.path)
        let target = try XCTUnwrap(store.builds.first)
        let rs = code.appendingPathComponent("rs").path
        for cwd in [rs, rs + "/target", rs + "/target/debug", code.path, rs.uppercased()] {
            XCTAssertEqual(store.blocked(target, sessions: [cwd]), "An agent is working there", cwd)
            await store.trashBuild(target, sessions: [cwd])
            XCTAssertTrue(probe.trashed.isEmpty, cwd)
        }
        XCTAssertNil(store.blocked(target, sessions: ["", rs + "-other", code.path + "/web"]))
        await store.trashBuild(BigFile(url: code, bytes: 1), sessions: [])
        XCTAssertTrue(probe.trashed.isEmpty, "not from the walk")
        await store.trashBuild(target, sessions: [rs + "-other"])
        XCTAssertEqual(probe.trashed.map(\.lastPathComponent), ["target"])
        XCTAssertTrue(store.builds.isEmpty)
    }

    func testABuildFolderBehindALinkMadeAfterTheWalkStays() async throws {
        let probe = FakeMacProbe()
        probe.file("code/rs/Cargo.toml", bytes: 1)
        probe.file("code/rs/target/x", bytes: 1)
        probe.file("Elsewhere/Cargo.toml", bytes: 1)
        probe.file("Elsewhere/target/precious", bytes: 1)
        let code = probe.home.appendingPathComponent("code")
        let store = MacStore(probe: probe)
        await store.refresh(builds: code.path)
        let target = try XCTUnwrap(store.builds.first)
        try FileManager.default.removeItem(at: code.appendingPathComponent("rs"))
        try FileManager.default.createSymbolicLink(
            at: code.appendingPathComponent("rs"), withDestinationURL: probe.home.appendingPathComponent("Elsewhere"))
        await store.trashBuild(target, sessions: [])
        XCTAssertTrue(probe.trashed.isEmpty)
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

    func testBrewInheritsNoneOfOurEnvironment() {
        XCTAssertEqual(
            SystemMacProbe.brewEnvironment(home: "/Users/x"),
            [
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/Users/x",
                "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1",
            ])
    }

    func testAChildThatTalksForeverOrLeavesItsOutputOpenIsKilledInTime() throws {
        let probe = FakeMacProbe()
        let pidFile = probe.home.appendingPathComponent("pid").path
        func run(_ script: String, seconds: Double = 1) -> Data? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script, "sh", pidFile]
            let out = Pipe()
            p.standardOutput = out
            let start = Date()
            let data = SystemMacProbe.output(of: p, out, seconds: seconds, cap: 10_000)
            XCTAssertLessThan(Date().timeIntervalSince(start), seconds + 1, script)
            return data
        }
        XCTAssertEqual(run("echo hi").map { String(decoding: $0, as: UTF8.self) }, "hi\n")
        XCTAssertNil(run("yes", seconds: 5), "over the cap")
        XCTAssertNil(run("exec >&-; sleep 30"), "closed its output, still running")
        // A grandchild holding stdout, with the child gone and with it waiting.
        for script in ["sleep 30 & echo $! > \"$1\"", "sleep 30 & echo $! > \"$1\"; wait"] {
            XCTAssertNil(run(script), script)
            let pid = try XCTUnwrap(pid_t(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
            let end = Date().addingTimeInterval(1)
            while kill(pid, 0) == 0, Date() < end { usleep(10_000) }
            XCTAssertNotEqual(kill(pid, 0), 0, "the whole group is killed")
        }
    }

    func testTheBuildWalkStaysOutOfTheSystemsAndAppsFolders() {
        let probe = FakeMacProbe()
        for dir in ["Library/p", "code/p", "code/Library"] {
            probe.file("\(dir)/Cargo.toml", bytes: 1)
            probe.file("\(dir)/target/x", bytes: 1)
        }
        let real = SystemMacProbe(home: probe.home)
        let found = real.buildFolders(in: probe.home, limit: 9).map { $0.url.deletingLastPathComponent().lastPathComponent }
        XCTAssertEqual(Set(found), ["p", "Library"], "only ~/Library itself is left out, not any folder of that name")
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(real.buildFolders(in: probe.home.appendingPathComponent("Library"), limit: 9).isEmpty)
        for path in ["/System", "/Library/Developer", "/Applications/A.app"] {
            XCTAssertTrue(real.isOffLimits(URL(fileURLWithPath: path)), path)
        }
        XCTAssertFalse(real.isOffLimits(URL(fileURLWithPath: "/Users/Shared/Library")))
    }

    func testSimulatorCachesAlsoWaitForTheSimulator() async throws {
        let spot = try XCTUnwrap(CacheSpot.all.first { $0.id == "simulator" })
        let probe = FakeMacProbe()
        probe.file("\(spot.path)/item/x", bytes: 100)
        probe.running = ["com.apple.iphonesimulator"]
        let store = MacStore(probe: probe)
        XCTAssertEqual(store.blocked(spot), "Quit Simulator first")
        await store.clean(spot)
        XCTAssertTrue(probe.trashed.isEmpty)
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
        probe.file("code/litenotch/Cargo.toml", bytes: 1)
        probe.file("code/litenotch/target/x", bytes: 5000)
        probe.file("code/site/package.json", bytes: 1)
        probe.file("code/site/node_modules/x", bytes: 100)
        let code = probe.home.appendingPathComponent("code").path
        await store.refresh(brew: true, battery: true, builds: code)
        let panes = UtilityPane.allCases.filter { $0 != .audio }.map {
            MacPane(
                store: store, brew: true, battery: true, buildRoot: code, sessions: [code + "/site"], page: .constant(.main), pane: $0)
        }
        let brewPage = MacPane(store: store, brew: true, battery: true, buildRoot: code, page: .constant(.brew))
        let pane = VStack {
            ForEach(0..<panes.count, id: \.self) { panes[$0].frame(height: 220) }
            brewPage.frame(height: 220)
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
        for (p, shown) in zip(UtilityPane.allCases.filter { $0 != .audio }, panes) {
            let host = NSHostingController(rootView: shown.frame(width: 540))
            XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: 540, height: 220)).height, 220, "\(p)")
        }
        XCTAssertEqual(MacText.free(DiskSpace(free: 1_000_000_000, total: 2_000_000_000)), "1 GB free of 2 GB")
    }
}
