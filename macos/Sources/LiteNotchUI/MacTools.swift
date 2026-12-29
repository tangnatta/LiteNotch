import AppKit
import Foundation
import IOKit

// The Mac tab (persona review, Dec 2026: of eight candidates from other
// notch and utility apps, these four were wanted by three or more and
// opposed by none): free disk space, caches to clean, large downloads, and
// whether macOS has an update. Nothing is ever deleted: cleaning moves to
// the Trash, and only fixed places in the home folder or files found by
// the scan of Downloads can be moved. Read when the tab opens, never on a
// timer.

public struct DiskSpace: Equatable {
    public var free: Int64
    public var total: Int64
}

/// A place whose contents can be rebuilt, and so moved to the Trash.
public struct CacheSpot: Identifiable, Equatable {
    public var id: String
    public var title: String
    /// Plain words on what goes and what happens after.
    public var hint: String
    /// Relative to the home folder.
    public var path: String
    /// Its children go, not the folder itself (a running app keeps its
    /// own folder open).
    public var contentsOnly = false
    /// Apps that must not be running while it is cleaned.
    public var apps: [String] = []

    /// The places, fixed. `~/Library/Caches` is listed per app (`AppCache`);
    /// it covers pip, Homebrew and Yarn, so they are not listed apart.
    public static let all: [CacheSpot] = [
        CacheSpot(
            id: "derived", title: "Xcode build data", hint: "Xcode rebuilds it on the next build.",
            path: "Library/Developer/Xcode/DerivedData", contentsOnly: true, apps: ["com.apple.dt.Xcode"]),
        CacheSpot(
            id: "simulator", title: "Simulator caches", hint: "The Simulator rebuilds them.",
            path: "Library/Developer/CoreSimulator/Caches", contentsOnly: true,
            apps: ["com.apple.dt.Xcode", "com.apple.iphonesimulator"]),
        CacheSpot(
            id: "devicesupport", title: "iOS device support", hint: "Xcode copies it from a device again.",
            path: "Library/Developer/Xcode/iOS DeviceSupport", contentsOnly: true, apps: ["com.apple.dt.Xcode"]),
        CacheSpot(id: "npm", title: "npm cache", hint: "npm downloads packages again.", path: ".npm/_cacache"),
        CacheSpot(
            id: "cargo", title: "Cargo downloads", hint: "Cargo downloads crates again.", path: ".cargo/registry/cache"),
        CacheSpot(id: "gradle", title: "Gradle caches", hint: "Gradle downloads them again.", path: ".gradle/caches"),
    ]
}

/// One app's folders directly inside `~/Library/Caches`, found by the scan.
public struct AppCache: Identifiable, Equatable, Sendable {
    /// The bundle id (lowercased) when an app owns it, else the folder's name.
    public var id: String
    /// The app's name, or the folder's, shown with bidi and invisible marks as U+FFFD.
    public var name: String
    /// Names one level inside `~/Library/Caches`.
    public var folders: [String]
    public var bytes: Int64
    /// The installed app it belongs to: it must not be running while it is cleaned.
    public var bundleId: String?
}

public struct BigFile: Identifiable, Equatable {
    public var url: URL
    public var bytes: Int64
    public var id: String { url.path }
}

public enum UpdateState: Equatable {
    case unknown, checking, upToDate
    case available([String])
    case failed
}

public struct BatteryHealth: Equatable {
    /// Full charge now, as a percentage of the design capacity.
    public var percent: Int
    public var cycles: Int
}

public struct BrewPackage: Equatable, Identifiable {
    public var name: String
    public var installed: String
    public var current: String
    /// A formula and a cask may share a name.
    public var id: String { "\(name) \(installed) \(current)" }
}

public enum BrewState: Equatable {
    /// Also before the first answer: nothing is shown.
    case absent
    case checking, failed
    case outdated([BrewPackage])
}

/// What the tab reads and does; the real one touches the disk.
public protocol MacProbe: Sendable {
    var home: URL { get }
    func disk() -> DiskSpace?
    /// nil on a Mac without a battery.
    func battery() -> BatteryHealth?
    /// Bytes on disk under `url`; nil when it is missing or unreadable.
    func size(of url: URL) -> Int64?
    /// Files at least `min` bytes under `dir`, largest first.
    func bigFiles(in dir: URL, min: Int64, limit: Int) -> [BigFile]
    /// Folders a build made, under `root`, largest first.
    func buildFolders(in root: URL, limit: Int) -> [BigFile]
    func systemUpdates() async -> UpdateState
    /// `.absent` when Homebrew is not installed.
    func brewOutdated() async -> BrewState
    func trash(_ url: URL) throws
    func isRunning(_ bundleId: String) -> Bool
    /// The installed app's name for a bundle id; nil when no app has it.
    func appName(_ bundleId: String) -> String?
    /// The TCP ports in LISTEN state (`PortsText`).
    func listeningPorts() async -> PortsState
}

public enum MacText {
    public static let bigFileMin: Int64 = 100_000_000
    public static let bigFileLimit = 5
    public static let buildLimit = 20
    public static let buildDepth = 6
    /// What a build makes, and the file that must sit beside it.
    static let buildManifests = ["node_modules": "package.json", "target": "Cargo.toml", ".build": "Package.swift"]

    static func isBuildFolder(_ url: URL) -> Bool {
        guard let manifest = buildManifests[url.lastPathComponent] else { return false }
        return MacStore.isPlainFolder(url)
            && FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent(manifest).path)
    }

    /// Whether a session works in `folder`, above it or below it. Compared
    /// without case, as the disk usually is: that only refuses more.
    public static func inUse(_ folder: URL, by cwds: [String]) -> Bool {
        func parts(_ url: URL) -> [String] { url.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() } }
        let mine = parts(folder)
        return cwds.contains { cwd in
            guard cwd.hasPrefix("/") else { return false }
            let theirs = parts(URL(fileURLWithPath: cwd))
            return theirs.starts(with: mine) || mine.starts(with: theirs)
        }
    }

    public static let cachesPath = "Library/Caches"
    /// Smaller app caches are summed in one line, not listed.
    public static let appCacheMin: Int64 = 1_000_000
    public static let appCacheLimit = 30
    /// Never listed: Apple's own (`com.apple.*` and the services below keep
    /// state in Caches that is slow or risky to rebuild, and macOS holds many
    /// of them open), LiteNotch's own, and hidden names.
    static let keptCaches: Set<String> = [
        "cloudkit", "geoservices", "familycircle", "metadata", "passkit", "siritts", "com.crashreporter", "dev.litenotch.app",
    ]

    /// A name the scan may list and the cleaner may move: one level, not kept.
    static func isCleanableCache(_ name: String) -> Bool {
        let n = name.lowercased()
        return !n.isEmpty && !n.contains("/") && !n.hasPrefix(".") && !n.hasPrefix("com.apple.") && !keptCaches.contains(n)
    }

    /// One entry per app, largest first. A folder named like an app's bundle id
    /// takes its name; a plain folder with exactly that name (`Spotify` beside
    /// `com.spotify.client`) joins it. The rest go by their folder's name.
    static func groupCaches(_ found: [(name: String, bytes: Int64)], appName: (String) -> String?) -> [AppCache] {
        var groups: [String: AppCache] = [:]
        var plain: [(String, Int64)] = []
        for (folder, bytes) in found where isCleanableCache(folder) {
            guard folder.contains("."), let app = appName(folder) else {
                plain.append((folder, bytes))
                continue
            }
            let id = folder.lowercased()
            groups[id] = AppCache(id: id, name: visible(app), folders: [folder], bytes: bytes, bundleId: folder)
        }
        for (folder, bytes) in plain {
            if let key = groups.first(where: { $0.value.bundleId != nil && $0.value.name.lowercased() == folder.lowercased() })?.key {
                groups[key]?.folders.append(folder)
                groups[key]?.bytes += bytes
            } else {
                let id = "folder:" + folder.lowercased()
                if groups[id] != nil {
                    groups[id]?.folders.append(folder)
                    groups[id]?.bytes += bytes
                } else {
                    groups[id] = AppCache(id: id, name: visible(folder), folders: [folder], bytes: bytes)
                }
            }
        }
        return groups.values.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }

    /// What the list shows, and the count and bytes summed in "N smaller".
    public static func shownCaches(_ all: [AppCache]) -> (shown: [AppCache], rest: Int, restBytes: Int64) {
        let shown = Array(all.filter { $0.bytes >= appCacheMin }.prefix(appCacheLimit))
        let ids = Set(shown.map(\.id))
        let rest = all.filter { !ids.contains($0.id) && $0.bytes > 0 }
        return (shown, rest.count, rest.reduce(0) { $0 + $1.bytes })
    }

    /// Read again on opening the tab only after this long.
    public static let staleSecs: TimeInterval = 300
    /// macOS updates are asked for at most this often (it needs the network).
    public static let updateSecs: TimeInterval = 6 * 3600

    public static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    /// A file names itself (any download), so the name shown beside Move to
    /// Trash has bidi and invisible marks as U+FFFD and control characters as spaces.
    public static func name(_ url: URL) -> String { visible(url.lastPathComponent) }

    static func visible(_ s: String) -> String {
        String(
            String.UnicodeScalarView(
                ApprovalPresentation.visible(s).unicodeScalars.map {
                    CharacterSet.controlCharacters.contains($0) ? " " : $0
                }))
    }

    /// `system_profiler SPPowerDataType -json`'s "Maximum Capacity" (`93%`),
    /// the figure System Settings shows.
    public static func reportedCapacity(_ data: Data) -> Int? {
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let info = (root?["SPPowerDataType"] as? [[String: Any]])?.lazy
            .compactMap { $0["sppower_battery_health_info"] as? [String: Any] }.first
        guard let text = info?["sppower_battery_health_maximum_capacity"] as? String, text.hasSuffix("%"),
            let n = Int(text.dropLast()), (1...100).contains(n)
        else { return nil }
        return n
    }

    /// From `AppleSmartBattery`'s properties, with macOS's own percentage
    /// when it gave one. The capacities are inside `BatteryData` on macOS 27
    /// and beside it on older ones. `MaxCapacity` is not read: on Apple
    /// silicon it is the scale of `CurrentCapacity`, always 100, not health.
    public static func batteryHealth(_ properties: [String: Any], reported: Int? = nil) -> BatteryHealth? {
        let inner = properties["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { properties[key] as? Int ?? inner[key] as? Int }
        guard let cycles = number("CycleCount") else { return nil }
        if let reported { return BatteryHealth(percent: reported, cycles: cycles) }
        guard let design = number("DesignCapacity"), design > 0,
            let full = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity"), full > 0
        else { return nil }
        return BatteryHealth(percent: Int((Double(full) * 100 / Double(design)).rounded()), cycles: cycles)
    }

    public static func battery(_ b: BatteryHealth) -> String {
        "Battery: \(b.percent) % capacity, \(b.cycles) cycle\(b.cycles == 1 ? "" : "s")"
    }

    /// What Copy puts on the pasteboard: fixed text, never anything brew said.
    public static let brewUpgradeCommand = "brew upgrade"
    public static let brewRows = 50

    /// `brew outdated --json=v2`. Pinned formulae are left out, since
    /// `brew upgrade` leaves them too. A third-party tap names its packages.
    public static func parseBrew(_ data: Data) -> BrewState {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let formulae = root["formulae"] as? [[String: Any]], let casks = root["casks"] as? [[String: Any]]
        else { return .failed }
        func text(_ v: Any?) -> String { String(visible(v as? String ?? "").prefix(80)) }
        return .outdated(
            (formulae + casks).compactMap { p in
                let name = text(p["name"])
                guard !name.isEmpty, p["pinned"] as? Bool != true else { return nil }
                let installed = (p["installed_versions"] as? [String])?.last ?? p["installed_versions"] as? String
                return BrewPackage(name: name, installed: text(installed), current: text(p["current_version"]))
            })
    }

    /// `38 GB free of 256 GB`.
    public static func free(_ d: DiskSpace) -> String { "\(bytes(d.free)) free of \(bytes(d.total))" }

    /// `Checked 3h ago`, worked out when drawn (no timer).
    public static func checked(_ at: Date, now: Date) -> String {
        "Checked \(Format.relative(from: Int(at.timeIntervalSince1970 * 1000), nowMs: Int(now.timeIntervalSince1970 * 1000)))"
    }

    /// The titles in `softwareupdate -l`'s answer (`Title: …, Version: …`).
    public static func parseUpdates(_ out: String) -> UpdateState {
        if out.contains("No new software available") { return .upToDate }
        let titles = out.split(separator: "\n").compactMap { line -> String? in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("Title: ") else { return nil }
            let rest = t.dropFirst("Title: ".count)
            let title = rest.components(separatedBy: ", Version:").first ?? String(rest)
            let version = rest.components(separatedBy: "Version: ").dropFirst().first?.components(separatedBy: ",").first
            return version.map { title.hasSuffix($0) ? title : "\(title) \($0)" } ?? title
        }
        return titles.isEmpty ? .failed : .available(titles)
    }

    /// The Software Update pane of System Settings.
    public static let softwareUpdateURL = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!
}

@MainActor
public final class MacStore: ObservableObject {
    @Published public private(set) var disk: DiskSpace?
    @Published public private(set) var battery: BatteryHealth?
    /// Measured size per spot id; a missing id is not on this Mac.
    @Published public private(set) var sizes: [String: Int64] = [:]
    /// `~/Library/Caches` per app, largest first.
    @Published public private(set) var appCaches: [AppCache] = []
    @Published public private(set) var bigFiles: [BigFile] = []
    @Published public private(set) var builds: [BigFile] = []
    @Published public private(set) var findingBuilds = false
    @Published public private(set) var update: UpdateState = .unknown
    /// When `update` was last answered.
    @Published public private(set) var checkedAt: Date?
    @Published public private(set) var brew: BrewState = .absent
    @Published public private(set) var brewCheckedAt: Date?
    @Published public private(set) var measuring = false
    /// The last thing that could not be moved, in plain words.
    @Published public private(set) var problem: String?
    @Published public private(set) var ports: PortsState = .unknown
    @Published public private(set) var readingPorts = false
    private var portsAt: Date?

    let probe: MacProbe
    private var measuredAt: Date?
    private var updateAt: Date?
    private var brewAt: Date?
    private var buildRoot = ""
    private var buildsAt: Date?

    public init(probe: MacProbe) { self.probe = probe }

    /// Stand-in readings for snapshots, previews and the video; nothing on
    /// this Mac is read, and every reading is settled (dated now), so no
    /// "Checking" shows and a refresh only reads the stand-ins again.
    static func sample(now: Date = Date()) -> MacStore {
        let probe = StandInMacProbe()
        let s = MacStore(probe: probe)
        s.disk = probe.disk()
        s.battery = probe.battery()
        s.sizes = probe.sizes
        s.appCaches = probe.appCaches
        s.bigFiles = probe.bigFiles(in: s.downloads, min: 0, limit: MacText.bigFileLimit)
        s.builds = probe.builds
        s.update = probe.updates
        s.ports = probe.ports
        s.brew = probe.brew
        (s.measuredAt, s.updateAt, s.checkedAt, s.portsAt, s.brewAt, s.brewCheckedAt) = (now, now, now, now, now, now)
        return s
    }

    public func url(_ spot: CacheSpot) -> URL { probe.home.appendingPathComponent(spot.path) }
    public var downloads: URL { probe.home.appendingPathComponent("Downloads") }

    /// Why a spot cannot be cleaned right now; nil when it can.
    public func blocked(_ spot: CacheSpot) -> String? {
        guard let app = spot.apps.first(where: probe.isRunning) else { return nil }
        return app == "com.apple.iphonesimulator" ? "Quit Simulator first" : "Quit Xcode first"
    }

    /// Why an app's cache cannot be cleaned right now; nil when it can.
    public func blocked(_ cache: AppCache) -> String? {
        guard let id = cache.bundleId, probe.isRunning(id) else { return nil }
        return "Quit \(cache.name) first"
    }

    /// `~/Library/Caches`, when neither it nor a folder on the way is a link.
    private var cachesRoot: URL? {
        let root = probe.home.appendingPathComponent(MacText.cachesPath)
        guard Self.isPlainFolder(root),
            root.resolvingSymlinksInPath().path
                == probe.home.resolvingSymlinksInPath().appendingPathComponent(MacText.cachesPath).path
        else { return nil }
        return root
    }

    /// On opening the tab: measure again when older than `staleSecs`, ask
    /// for macOS updates (and Homebrew's, when on) when older than `updateSecs`.
    public func refresh(
        force: Bool = false, brew: Bool = false, battery: Bool = false, builds: String = "", now: Date = Date()
    ) async {
        // Quick (a registry read and ~60 ms of system_profiler), so no staleness rule.
        if battery {
            let probe = probe
            self.battery = await Task.detached(priority: .utility) { probe.battery() }.value
        }
        if force || measuredAt.map({ now.timeIntervalSince($0) >= MacText.staleSecs }) ?? true {
            measuredAt = now
            await measure()
        }
        async let found: Void = findBuilds(in: builds, force: force, now: now)
        // Beside the macOS check, not after it: that one can take a minute.
        async let homebrew: Void = checkBrew(wanted: brew, force: force, now: now)
        if force || updateAt.map({ now.timeIntervalSince($0) >= MacText.updateSecs }) ?? true {
            await checkUpdates(now: now)
        }
        await homebrew
        await found
    }

    /// Walks `root` (empty: off) as often as the disk is measured, and at
    /// once when the folder changes.
    private func findBuilds(in root: String, force: Bool, now: Date) async {
        guard !root.isEmpty,
            force || root != buildRoot || buildsAt.map({ now.timeIntervalSince($0) >= MacText.staleSecs }) ?? true
        else { return }
        if root != buildRoot { builds = [] }
        buildRoot = root
        buildsAt = now
        findingBuilds = true
        let probe = probe
        let found = await Task.detached(priority: .utility) {
            probe.buildFolders(in: URL(fileURLWithPath: root), limit: MacText.buildLimit)
        }.value
        // Another folder was chosen meanwhile: its own walk will answer.
        guard buildRoot == root else { return }
        builds = found
        findingBuilds = false
    }

    private func checkBrew(wanted: Bool, force: Bool, now: Date) async {
        guard wanted, brew != .checking,
            force || brewAt.map({ now.timeIntervalSince($0) >= MacText.updateSecs }) ?? true
        else { return }
        brewAt = now
        brew = .checking
        brew = await probe.brewOutdated()
        brewCheckedAt = now
    }

    /// Listening ports, when the page or its card shows: at most every
    /// `PortsText.minSecs`, and not twice at once.
    public func readPorts(force: Bool = false, now: Date = Date()) async {
        guard !readingPorts, force || portsAt.map({ now.timeIntervalSince($0) >= PortsText.minSecs }) ?? true else { return }
        portsAt = now
        readingPorts = true
        ports = await probe.listeningPorts()
        readingPorts = false
    }

    /// The update check alone: a failed check is tried again without
    /// walking the disk once more.
    public func checkUpdates(now: Date = Date()) async {
        updateAt = now
        update = .checking
        update = await probe.systemUpdates()
        checkedAt = now
    }

    private func measure() async {
        measuring = true
        let probe = probe
        let urls = CacheSpot.all.map { ($0.id, url($0)) }
        let downloads = downloads
        let caches = cachesRoot
        let (disk, sizes, apps, files) = await Task.detached(priority: .utility) {
            var sizes: [String: Int64] = [:]
            for (id, u) in urls { sizes[id] = probe.size(of: u) }
            var found: [(name: String, bytes: Int64)] = []
            for u in caches.flatMap({ try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }) ?? [] {
                let name = u.lastPathComponent
                // size(of:) refuses links and files.
                if MacText.isCleanableCache(name), let n = probe.size(of: u) { found.append((name, n)) }
            }
            return (
                probe.disk(), sizes, MacText.groupCaches(found, appName: probe.appName),
                probe.bigFiles(in: downloads, min: MacText.bigFileMin, limit: MacText.bigFileLimit)
            )
        }.value
        self.disk = disk
        self.sizes = sizes
        self.appCaches = apps
        self.bigFiles = files
        measuring = false
    }

    /// Moves a spot's contents (or the spot) to the Trash, then measures again.
    public func clean(_ spot: CacheSpot) async {
        guard CacheSpot.all.contains(spot), blocked(spot) == nil else { return }
        let root = url(spot)
        guard Self.isPlainFolder(root) else { return }
        // Right before listing: no part of the path under home may be a link either.
        // shortcut: a swap between this and the listing is not caught; open the folder with O_NOFOLLOW if it ever matters.
        guard root.resolvingSymlinksInPath().path == probe.home.resolvingSymlinksInPath().appendingPathComponent(spot.path).path
        else {
            problem = "\(spot.title) is reached through a link, so it was left alone."
            return
        }
        var failed = 0
        let keys: [URLResourceKey] = [.isSymbolicLinkKey]
        let targets =
            spot.contentsOnly
            ? ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: Set(keys)).isSymbolicLink) != true }
            : [root]
        for t in targets {
            do { try probe.trash(t) } catch { failed += 1 }
        }
        problem =
            failed > 0 ? "\(failed) item\(failed == 1 ? "" : "s") in \(spot.title) could not be moved; an app may be using them." : nil
        await refresh(force: true)
    }

    /// Moves one app's folders in `~/Library/Caches` to the Trash (Caches
    /// itself stays), then measures again. Only what the scan found.
    public func clean(_ cache: AppCache) async {
        guard appCaches.contains(cache), blocked(cache) == nil else { return }
        // Right before moving: no part of the path under home may be a link.
        guard let root = cachesRoot else {
            problem = "Caches is reached through a link, so it was left alone."
            return
        }
        var failed = 0
        for name in cache.folders {
            let u = root.appendingPathComponent(name)
            guard MacText.isCleanableCache(name), u.deletingLastPathComponent() == root, Self.isPlainFolder(u) else { continue }
            do { try probe.trash(u) } catch { failed += 1 }
        }
        problem = failed > 0 ? "\(cache.name) could not be moved; it may be in use." : nil
        await refresh(force: true)
    }

    /// Moves one of the files the scan found to the Trash.
    public func trash(_ file: BigFile) async {
        guard bigFiles.contains(file), file.url.resolvingSymlinksInPath().path.hasPrefix(downloads.resolvingSymlinksInPath().path + "/"),
            (try? file.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        else { return }
        do {
            try probe.trash(file.url)
            problem = nil
        } catch {
            problem = "\(MacText.name(file.url)) could not be moved to the Trash."
        }
        await refresh(force: true)
    }

    /// Why a found folder cannot be moved right now; nil when it can.
    public func blocked(_ folder: BigFile, sessions cwds: [String]) -> String? {
        MacText.inUse(folder.url, by: cwds) ? "An agent is working there" : nil
    }

    /// Moves one of the folders the walk found to the Trash. `cwds` are the
    /// live agent sessions' folders, as of the click.
    public func trashBuild(_ folder: BigFile, sessions cwds: [String]) async {
        let root = buildRoot
        guard builds.contains(folder), blocked(folder, sessions: cwds) == nil, MacText.isBuildFolder(folder.url) else { return }
        // No part of the way down from the chosen folder may have become a link.
        // shortcut: a parent swapped between this and the move is not caught; open the folder with O_NOFOLLOW if it ever matters.
        let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().pathComponents
        let real = folder.url.resolvingSymlinksInPath().pathComponents
        let depth = real.count - base.count
        guard depth > 0, real.starts(with: base),
            folder.url.standardizedFileURL.pathComponents.suffix(depth) == real.suffix(depth)
        else { return }
        do {
            try probe.trash(folder.url)
            problem = nil
        } catch {
            problem = "\(MacText.name(folder.url)) could not be moved to the Trash."
        }
        await refresh(force: true, builds: root)
    }

    /// A real folder, not a link to somewhere else.
    nonisolated static func isPlainFolder(_ url: URL) -> Bool {
        guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return v.isDirectory == true && v.isSymbolicLink != true
    }
}

/// Fixed answers for `MacStore.sample`: never the disk, `lsof` or `softwareupdate`.
struct StandInMacProbe: MacProbe {
    let home = URL(fileURLWithPath: "/Users/me")
    static let gb: Int64 = 1_000_000_000
    let sizes: [String: Int64] = [
        "derived": 1_600_000_000, "npm": 420_000_000, "cargo": 210_000_000, "gradle": 90_000_000,
    ]
    let appCaches: [AppCache] = [
        AppCache(
            id: "com.spotify.client", name: "Spotify", folders: ["com.spotify.client"], bytes: 1_800_000_000, bundleId: "com.spotify.client"
        ),
        AppCache(
            id: "com.google.chrome", name: "Google Chrome", folders: ["com.google.Chrome"], bytes: 1_100_000_000,
            bundleId: "com.google.Chrome"),
        AppCache(id: "folder:homebrew", name: "Homebrew", folders: ["Homebrew"], bytes: 640_000_000),
        AppCache(
            id: "com.tinyspeck.slackmacgap", name: "Slack", folders: ["com.tinyspeck.slackmacgap"], bytes: 380_000_000,
            bundleId: "com.tinyspeck.slackmacgap"),
        AppCache(id: "folder:pip", name: "pip", folders: ["pip"], bytes: 120_000_000),
        AppCache(id: "folder:a", name: "a", folders: ["a"], bytes: 300_000),
        AppCache(id: "folder:b", name: "b", folders: ["b"], bytes: 200_000),
    ]
    var builds: [BigFile] {
        [
            BigFile(url: home.appendingPathComponent("code/litenotch/target"), bytes: 1_500_000_000),
            BigFile(url: home.appendingPathComponent("code/site/node_modules"), bytes: 500_000_000),
        ]
    }
    var updates: UpdateState { .available(["macOS Tahoe 26.3", "Safari 26.3", "Command Line Tools 26.3"]) }
    let ports = PortsState.listed([
        ListeningPort(pid: 4120, name: "node", port: 3000, local: true),
        ListeningPort(pid: 812, name: "postgres", port: 5432, local: true),
        ListeningPort(pid: 985, name: "ControlCenter", port: 7000, local: false),
    ])
    var brew: BrewState {
        .outdated([
            BrewPackage(name: "node", installed: "24.1.0", current: "24.2.0"),
            BrewPackage(name: "ripgrep", installed: "14.1.1", current: "15.0.0"),
            BrewPackage(name: "oven-sh/bun/bun", installed: "1.4.4", current: "1.5.0"),
        ])
    }

    func disk() -> DiskSpace? { DiskSpace(free: 312 * Self.gb, total: 1000 * Self.gb) }
    func battery() -> BatteryHealth? { BatteryHealth(percent: 92, cycles: 214) }
    func size(of url: URL) -> Int64? { sizes.first { home.appendingPathComponent(spotPath($0.key)) == url }?.value }
    private func spotPath(_ id: String) -> String { CacheSpot.all.first { $0.id == id }?.path ?? "" }
    func bigFiles(in dir: URL, min: Int64, limit: Int) -> [BigFile] {
        [
            BigFile(url: home.appendingPathComponent("Downloads/Xcode_27.xip"), bytes: 2_400_000_000),
            BigFile(url: home.appendingPathComponent("Downloads/recording.mov"), bytes: 700_000_000),
        ]
    }
    func buildFolders(in root: URL, limit: Int) -> [BigFile] { builds }
    func systemUpdates() async -> UpdateState { updates }
    func brewOutdated() async -> BrewState { brew }
    func trash(_ url: URL) throws { throw CocoaError(.featureUnsupported) }
    func isRunning(_ bundleId: String) -> Bool { false }
    func appName(_ bundleId: String) -> String? { nil }
    func listeningPorts() async -> PortsState { ports }
}

/// The real disk and `softwareupdate`.
public struct SystemMacProbe: MacProbe {
    public let home: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// The system's and apps' own places, where no project of the user's is.
    func isOffLimits(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path.lowercased() + "/"
        return [home.appendingPathComponent("Library").resolvingSymlinksInPath().path, "/System", "/Library", "/Applications"]
            .contains { path.hasPrefix($0.lowercased() + "/") }
    }

    public func disk() -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
            let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity
        else { return nil }
        return DiskSpace(free: free, total: Int64(total))
    }

    public func battery() -> BatteryHealth? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
            let dictionary = properties?.takeRetainedValue() as? [String: Any]
        else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPPowerDataType", "-json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let reported = Self.output(of: p, out, seconds: 5, cap: 1_000_000).flatMap(MacText.reportedCapacity)
        return MacText.batteryHealth(dictionary, reported: reported)
    }

    public func size(of url: URL) -> Int64? {
        guard MacStore.isPlainFolder(url) else { return nil }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return nil }
        var total: Int64 = 0
        // Each file's URL and values are autoreleased: without a pool per file a
        // walk of ~/Library/Caches held them all until it ended (130 MB peaks).
        while let f = autoreleasepool(invoking: { e.nextObject() as? URL }) {
            autoreleasepool {
                if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
                    total += Int64(v.totalFileAllocatedSize ?? 0)
                }
            }
        }
        return total
    }

    public func bigFiles(in dir: URL, min: Int64, limit: Int) -> [BigFile] {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard
            let e = FileManager.default.enumerator(
                at: dir, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants, .skipsHiddenFiles],
                errorHandler: { _, _ in true })
        else { return [] }
        var found: [BigFile] = []
        while let f = autoreleasepool(invoking: { e.nextObject() as? URL }) {
            autoreleasepool {
                guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true,
                    let n = v.totalFileAllocatedSize, Int64(n) >= min
                else { return }
                found.append(BigFile(url: f, bytes: Int64(n)))
            }
        }
        return Array(found.sorted { $0.bytes > $1.bytes }.prefix(limit))
    }

    public func buildFolders(in root: URL, limit: Int) -> [BigFile] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard MacStore.isPlainFolder(root), !isOffLimits(root),
            let e = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
                errorHandler: { _, _ in true })
        else { return [] }
        var found: [BigFile] = []
        while let f = autoreleasepool(invoking: { e.nextObject() as? URL }) {
            autoreleasepool {
                guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isDirectory == true, v.isSymbolicLink != true else { return }
                if isOffLimits(f) {
                    e.skipDescendants()
                } else if MacText.isBuildFolder(f) {
                    e.skipDescendants()
                    if let n = size(of: f) { found.append(BigFile(url: f, bytes: n)) }
                } else if f.lastPathComponent.hasPrefix(".") || e.level >= MacText.buildDepth {
                    // Hidden folders are passed over, as in the Downloads scan.
                    e.skipDescendants()
                }
            }
        }
        return Array(found.sorted { $0.bytes > $1.bytes }.prefix(limit))
    }

    public func systemUpdates() async -> UpdateState {
        await Task.detached(priority: .utility) { () -> UpdateState in
            // It can wait on the network for a long time; give up after a minute.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
            p.arguments = ["-l"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = out
            guard let data = Self.output(of: p, out, seconds: 60, cap: 64_000) else { return .failed }
            return MacText.parseUpdates(String(decoding: data, as: UTF8.self))
        }.value
    }

    /// Fixed places only: no `PATH` lookup.
    static let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// Built from scratch: nothing of LiteNotch's own environment reaches brew.
    static func brewEnvironment(home: String) -> [String: String] {
        [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home,
            "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1",
        ]
    }

    public func brewOutdated() async -> BrewState {
        guard let path = Self.brewPaths.first(where: FileManager.default.isExecutableFile(atPath:)) else { return .absent }
        return await Task.detached(priority: .utility) { [home] () -> BrewState in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["outdated", "--json=v2"]
            p.environment = Self.brewEnvironment(home: home.path)
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            // Cut-off JSON cannot be read, so the cap is wider than softwareupdate's.
            guard let data = Self.output(of: p, out, seconds: 20, cap: 512_000), p.terminationStatus == 0 else {
                return .failed
            }
            return MacText.parseBrew(data)
        }.value
    }

    /// Runs `p` to its end; nil when it cannot start, takes over `seconds`
    /// (something else holding its output counts) or says more than `cap`
    /// bytes. Its whole process group is killed then: `Process` starts each
    /// child in a group of its own.
    static func output(of p: Process, _ out: Pipe, seconds: Double, cap: Int) -> Data? {
        do { try p.run() } catch { return nil }
        let fd = out.fileHandleForReading.fileDescriptor
        let end = DispatchTime.now() + seconds
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var closed = false
        while !closed, data.count <= cap, DispatchTime.now() < end {
            var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 100) > 0 else { continue }
            let n = read(fd, &buffer, buffer.count)
            if n > 0 { data.append(contentsOf: buffer[0..<n]) }
            closed = n == 0
        }
        // It may close its output and keep running.
        while closed, p.isRunning, DispatchTime.now() < end { usleep(10_000) }
        let done = closed && data.count <= cap && !p.isRunning
        if !done { killpg(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
        return done ? data : nil
    }

    public func listeningPorts() async -> PortsState {
        await Task.detached(priority: .utility) { () -> PortsState in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: PortsText.lsof)
            p.arguments = PortsText.arguments
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            // lsof exits 1 when nothing listens, so only a hang or no start fails.
            guard let data = Self.output(of: p, out, seconds: 5, cap: 512_000) else { return .failed }
            return .listed(PortsText.parse(String(decoding: data, as: UTF8.self)))
        }.value
    }

    public func trash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

    public func isRunning(_ bundleId: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty
    }

    public func appName(_ bundleId: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)?.deletingPathExtension().lastPathComponent
    }
}
