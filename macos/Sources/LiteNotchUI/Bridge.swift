import AppKit
import Combine
import Foundation
import SwiftUI

/// The shell's only way to reach the core. The app's `main` implements this on
/// top of the Rust FFI; tests use `MockBridge`.
public protocol CoreBridge: AnyObject {
    /// `commandJSON` is one `Command` serialized as `{"cmd": "...", ...}`.
    func send(_ commandJSON: String)
}

/// Records everything sent to it.
public final class MockBridge: CoreBridge {
    private let lock = NSLock()
    private var storage: [String] = []

    public init() {}

    public func send(_ commandJSON: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(commandJSON)
    }

    public var sent: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    /// Sent commands parsed to dictionaries.
    public var sentObjects: [[String: Any]] {
        sent.compactMap { s in
            (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
        }
    }
}

/// One agenda line as `meeting_set` takes it.
public struct AgendaLine: Equatable {
    public var name: String
    public var minutes: Int
    public init(name: String, minutes: Int) {
        self.name = name
        self.minutes = minutes
    }
}

/// Every command the UI sends, typed. `encode()` produces the exact JSON the
/// Rust `Command` enum deserializes.
public enum ShellCommand: Equatable {
    case pomodoroToggle, pomodoroSkip, pomodoroReset
    /// Pauses a running focus session; does nothing otherwise.
    case pomodoroPause
    /// Plays a sound once, while the user is choosing one.
    case soundPreview(name: String)
    /// A cup of water; one stretching movement (`body` gauges).
    case bodyDrink, bodyStretch
    case clipCopy(id: Int)
    /// Copy without the formatting it was copied with.
    case clipCopyPlain(id: Int)
    case clipPin(id: Int, pinned: Bool)
    case clipRemove(id: Int)
    case clipClear
    case clipQuery(String)
    case notifyDismissBanner
    case notifyDismiss(id: Int)
    case notifyMarkRead
    /// A notification was clicked, so it counts as read.
    case notifyOpened(id: Int)
    case notifyClear
    case media(MediaAction)
    case mediaSeek(secs: Double)
    /// The Music page's lyrics view is on screen or not (`lyrics_show`).
    case lyricsShow(on: Bool)
    case lyricsRetry
    /// Another app's notification, captured by `SystemNotificationObserver`.
    case notifySystem(app: String, title: String, body: String)
    /// The upcoming events, read by `CalendarObserver`; replaces the last list.
    case calendarEvents([CalendarEventInput])
    /// One event in full, read when the user opened it in the Calendar tab.
    case calendarDetail(EventDetailInput)
    case calendarDetailClose
    /// Every event of the days the Calendar tab is browsing, past ones too.
    case calendarRange(fromMs: Int, toMs: Int, events: [CalendarEventInput])
    case calendarRangeClose
    case agentDecide(requestId: String, decision: Decision)
    /// The answers to a question: one list per question, the chosen labels or typed text.
    case agentAnswer(requestId: String, answers: [[String]])
    /// The user went to this session: it no longer needs the waiting dot.
    case agentSeen(sessionId: String)
    /// Read sessions' steps and replies: one (its page) or, with nil, all (the list).
    case agentActivity(sessionId: String?)
    /// The session page closed.
    case agentActivityClose
    /// The app now in front, so the closed notch can show its usage gauges.
    /// `tty`: the front tab's device, when the terminal could be asked.
    /// `window`: the folder an editor's front window names (`""`: none).
    case frontApp(bundleId: String?, tty: String? = nil, window: String? = nil)
    /// Antigravity's quota summary, read from its local process.
    case antigravityQuota(body: String)
    /// Antigravity's permission preset; on Turbo its commands are not held.
    case antigravityPermissions(preset: String)
    /// What claude.ai answered for an account: the body, or why none.
    case claudeWebUsage(account: String, body: String?, error: String?)
    /// What Anthropic's usage endpoint answered for Claude Code's login.
    case claudeOauthUsage(body: String?, error: String?)
    /// Ask whether a newer version exists.
    case updateCheck
    case caffeineToggle
    case caffeineActivate(mode: AwakeMode, durationSecs: Int?)
    case caffeineLid(on: Bool)
    case setSettings(Settings)
    case panelOpened
    case tabOpened(Tab)
    case analyticsClear
    case wellnessClear
    case setUtcOffset(secs: Int)
    case refresh
    /// The screen locked or slept, or the user is back (`ScreenPresence`).
    case screenAway(Bool)
    /// The battery's charge and whether the charger is in (`PowerObserver`).
    case powerStatus(percent: Int, plugged: Bool)
    /// macOS's thermal state (`ThermalObserver`).
    case thermal(level: String)
    /// The default output device's name (`AudioDevices`).
    case audioOutput(name: String)
    /// Volume or brightness is now `pct` (`LevelHUD`); `kind` is `volume` or `brightness`.
    case level(kind: String, pct: Int, muted: Bool)
    /// Some input device is running (`AudioDevices`).
    case micInUse(Bool)
    /// Some camera is running (`CameraUse`).
    case cameraInUse(Bool)
    case meetingLoad(preset: String)
    /// The whole agenda; the core honours it only while no meeting runs.
    case meetingSet(title: String, items: [AgendaLine])
    case meetingToggle, meetingNext, meetingReset
    /// The plain countdown timer.
    case timerSet(secs: Int)
    case timerToggle, timerReset
    case timerAdd(secs: Int)
    /// A colour from the screen sampler: the core copies and remembers it.
    case colorPicked(hex: String)
    /// Not part of the Rust `Command` enum: the app's bridge handles these
    /// (writing/removing the Claude Code hook entries) itself.
    case hooksInstall, hooksUninstall
    /// Removes the hooks of other copies of LiteNotch from Claude Code's settings.
    case hooksClean
    case restoreSleep
    /// Makes LiteNotch Claude Code's status line (wrapping the one there),
    /// which is where usage limits come from; and the reverse.
    case statuslineInstall, statuslineUninstall
    /// Registers LiteNotch with (or removes it from) Codex or
    /// Antigravity; `agent` is `ConnectorView.agent`.
    case connectorInstall(agent: String)
    case connectorUninstall(agent: String)

    var object: [String: Any] {
        func c(_ name: String, _ extra: [String: Any] = [:]) -> [String: Any] {
            var d = extra
            d["cmd"] = name
            return d
        }
        switch self {
        case .pomodoroToggle: return c("pomodoro_toggle")
        case .pomodoroSkip: return c("pomodoro_skip")
        case .pomodoroPause: return c("pomodoro_pause")
        case .soundPreview(let name): return c("sound_preview", ["name": name])
        case .bodyDrink: return c("body_drink")
        case .bodyStretch: return c("body_stretch")
        case .pomodoroReset: return c("pomodoro_reset")
        case .clipCopy(let id): return c("clip_copy", ["id": id])
        case .clipCopyPlain(let id): return c("clip_copy_plain", ["id": id])
        case .timerSet(let secs): return c("timer_set", ["secs": secs])
        case .timerToggle: return c("timer_toggle")
        case .timerReset: return c("timer_reset")
        case .timerAdd(let secs): return c("timer_add", ["secs": secs])
        case .clipPin(let id, let pinned): return c("clip_pin", ["id": id, "pinned": pinned])
        case .clipRemove(let id): return c("clip_remove", ["id": id])
        case .clipClear: return c("clip_clear")
        case .clipQuery(let q): return c("clip_query", ["query": q])
        case .notifyDismissBanner: return c("notify_dismiss_banner")
        case .notifyDismiss(let id): return c("notify_dismiss", ["id": id])
        case .notifyMarkRead: return c("notify_mark_read")
        case .notifyOpened(let id): return c("notify_opened", ["id": id])
        case .notifyClear: return c("notify_clear")
        case .media(let a): return c("media", ["action": a.rawValue])
        case .mediaSeek(let secs): return c("media_seek", ["secs": secs])
        case .lyricsShow(let on): return c("lyrics_show", ["on": on])
        case .lyricsRetry: return c("lyrics_retry")
        case .notifySystem(let app, let title, let body):
            return c("notify_system", ["app": app, "title": title, "body": body])
        case .calendarEvents(let events): return c("calendar_events", ["events": events.map(\.object)])
        case .calendarDetail(let d): return c("calendar_detail", ["detail": d.object])
        case .calendarDetailClose: return c("calendar_detail_close")
        case .calendarRange(let from, let to, let events):
            return c("calendar_range", ["from_ms": from, "to_ms": to, "events": events.map(\.object)])
        case .calendarRangeClose: return c("calendar_range_close")
        case .agentSeen(let id): return c("agent_seen", ["session_id": id])
        case .agentActivity(let id): return c("agent_activity", ["session_id": id ?? NSNull()])
        case .agentActivityClose: return c("agent_activity_close")
        case .frontApp(let id, let tty, let window):
            return c(
                "front_app", ["bundle_id": id ?? NSNull(), "tty": tty ?? NSNull(), "window": window ?? NSNull()])
        case .antigravityQuota(let body): return c("antigravity_quota", ["body": body])
        case .antigravityPermissions(let preset): return c("antigravity_permissions", ["preset": preset])
        case .claudeWebUsage(let account, let body, let error):
            return c("claude_web_usage", ["account": account, "body": body ?? NSNull(), "error": error ?? NSNull()])
        case .claudeOauthUsage(let body, let error):
            return c("claude_oauth_usage", ["body": body ?? NSNull(), "error": error ?? NSNull()])
        case .updateCheck: return c("update_check")
        case .agentDecide(let id, let d): return c("agent_decide", ["request_id": id, "decision": d.rawValue])
        case .agentAnswer(let id, let answers): return c("agent_answer", ["request_id": id, "answers": answers])
        case .caffeineToggle: return c("caffeine_toggle")
        case .caffeineActivate(let mode, let secs):
            return c("caffeine_activate", ["mode": mode.rawValue, "duration_secs": secs.map { $0 as Any } ?? NSNull()])
        case .caffeineLid(let on): return c("caffeine_lid", ["on": on])
        case .setSettings(let s):
            let e = JSONEncoder()
            e.keyEncodingStrategy = .convertToSnakeCase
            let data = (try? e.encode(s)) ?? Data("{}".utf8)
            let obj = (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
            return c("set_settings", ["settings": obj])
        case .panelOpened: return c("panel_opened")
        case .tabOpened(let t): return c("tab_opened", ["tab": t.rawValue])
        case .analyticsClear: return c("analytics_clear")
        case .wellnessClear: return c("wellness_clear")
        case .setUtcOffset(let s): return c("set_utc_offset", ["secs": s])
        case .refresh: return c("refresh")
        case .screenAway(let away): return c("screen_away", ["away": away])
        case .powerStatus(let p, let plugged): return c("power_status", ["percent": p, "plugged": plugged])
        case .thermal(let level): return c("thermal", ["level": level])
        case .audioOutput(let name): return c("audio_output", ["name": name])
        case .level(let kind, let pct, let muted):
            return c("level", ["kind": kind, "pct": min(max(pct, 0), 100), "muted": muted])
        case .micInUse(let on): return c("mic_in_use", ["on": on])
        case .cameraInUse(let on): return c("camera_in_use", ["on": on])
        case .meetingLoad(let id): return c("meeting_load", ["preset": id])
        case .meetingSet(let title, let items):
            return c(
                "meeting_set",
                [
                    "title": title,
                    "items": items.map { ["name": $0.name, "minutes": $0.minutes] as [String: Any] },
                ])
        case .meetingToggle: return c("meeting_toggle")
        case .meetingNext: return c("meeting_next")
        case .meetingReset: return c("meeting_reset")
        case .colorPicked(let hex): return c("color_picked", ["hex": hex])
        case .hooksInstall: return c("hooks_install")
        case .hooksUninstall: return c("hooks_uninstall")
        case .hooksClean: return c("hooks_clean")
        case .restoreSleep: return c("restore_sleep")
        case .statuslineInstall: return c("statusline_install")
        case .statuslineUninstall: return c("statusline_uninstall")
        case .connectorInstall(let agent): return c("connector_install", ["agent": agent])
        case .connectorUninstall(let agent): return c("connector_uninstall", ["agent": agent])
        }
    }

    public func encode() -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let s = String(data: data, encoding: .utf8)
        else { return "{}" }
        return s
    }
}

/// Categories of the Settings tab.
public enum SettingsSection: String, CaseIterable, Equatable {
    // Grouped by task, most used first: with more sections than the panel's
    // height, the last ones sit below the fold. Raw values are deep-link
    // names (`OpenTarget`), so renaming a title does not rename a case.
    case general, look, notch, agents, notifications, timer, wellness, music, calendar, clipboard, keepAwake
    case notes, utilities, keyboard, privacy

    /// Day was a section of its own; its links land in Wellness.
    static var day: SettingsSection { .wellness }
}

/// What the Calendar tab shows.
public enum CalendarPage: Equatable {
    case list
    /// One event in full, by `CalendarEvent.key` (`<start>-<id>`).
    case event(String)
    /// The form for changing that event.
    case edit(String)
    /// The form for a new event.
    case new
}

/// The two halves of the Agents tab.
public enum AgentsPane: String, CaseIterable, Equatable {
    case sessions, usage

    static func title(_ p: AgentsPane) -> String { p == .sessions ? "Sessions" : "Usage" }
}

/// Agents › Usage shows one at a time: the limits and today, or a history.
public enum UsagePeriod: Int, CaseIterable, Equatable {
    case now = 0, week = 7, month = 30
}

/// The two halves of the Timer tab.
public enum TimerPane: String, CaseIterable, Equatable {
    case focus, meeting, countdown

    static func title(_ p: TimerPane) -> String { ["Focus", "Meeting", "Timer"][p.index] }
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// The Utilities tab's pages: Overview (a card per utility), then one page
/// per utility, listed in the sidebar in this order. A new utility (a volume
/// mixer, say) is a case here, its title and symbol below, its page in
/// `MacPane.utility` and its card in `MacPane.card`; nothing else.
public enum UtilityPane: String, CaseIterable, Equatable {
    case overview, audio, mixer, eq, disk, updates, clean, downloads, builds, ports

    static func title(_ p: UtilityPane) -> String {
        switch p {
        case .overview: return "Overview"
        case .audio: return "Sound"
        case .mixer: return "Volume mixer"
        case .eq: return "Equalizer"
        case .disk: return "Startup disk"
        case .updates: return "Updates"
        case .clean: return "Can be cleaned"
        case .downloads: return "Downloads"
        case .builds: return "Build folders"
        case .ports: return "Listening ports"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .audio: return "speaker.wave.2"
        case .mixer: return "slider.vertical.3"
        case .eq: return "slider.horizontal.3"
        case .disk: return "internaldrive"
        case .updates: return "arrow.down.circle"
        case .clean: return "sparkles"
        case .downloads: return "arrow.down.doc"
        case .builds: return "hammer"
        case .ports: return "network"
        }
    }

    /// The pages there is something for: Sound only with the audio devices
    /// read, Build folders only while that setting is on.
    static func shown(audio: Bool, builds: Bool, mixer: Bool = false, eq: Bool = false) -> [UtilityPane] {
        allCases.filter { ($0 != .audio || audio) && ($0 != .builds || builds) && ($0 != .mixer || mixer) && ($0 != .eq || eq) }
    }

    /// `p`, or Overview when `p` has gone (its setting turned off).
    static func current(_ p: UtilityPane, in panes: [UtilityPane]) -> UtilityPane {
        panes.contains(p) ? p : .overview
    }
}

/// Music's two sub-pages; which one shows is `PanelState.lyricsOpen`.
public enum MusicPane: CaseIterable, Equatable {
    case cover, lyrics

    static func title(_ p: MusicPane) -> String { p == .cover ? "Cover" : "Lyrics" }
}

// MARK: - Screen colour sampler

/// Picks one colour from the screen; `done` gets upper-case sRGB `#RRGGBB`,
/// or nil when the user cancelled. Injected so `AppModel` is testable.
public protocol ColorSampling: AnyObject {
    func sample(_ done: @escaping (String?) -> Void)
}

/// `NSColorSampler`: the system loupe, the same one the colour panel uses.
public final class SystemColorSampler: ColorSampling {
    private var sampler: NSColorSampler?

    public init() {}

    public func sample(_ done: @escaping (String?) -> Void) {
        guard sampler == nil else { return }
        let s = NSColorSampler()
        sampler = s
        s.show { [weak self] color in
            DispatchQueue.main.async {
                self?.sampler = nil
                done(color.flatMap(ColorMath.hex(of:)))
            }
        }
    }
}

// MARK: - Shared model

/// State shared by every notch panel: the latest view model, the bridge to
/// the core and app-level actions. What each panel shows (open or not,
/// which tab, its notch size) lives in its `PanelState`.
public final class AppModel: ObservableObject {
    @Published public private(set) var view: ViewModel?
    /// Reads Claude.ai accounts' limits (`ClaudeWeb`).
    public private(set) lazy var claudeWeb = ClaudeWebRefresher(model: self)
    /// Reads Antigravity's limits from its local process (`AntigravityQuota`).
    public private(set) lazy var antigravity = AntigravityQuotaReader(model: self)
    /// True while "show other apps' notifications" is on but LiteNotch has
    /// not been allowed under Privacy & Security › Accessibility.
    @Published public var accessibilityNeeded = false
    /// True while volume and brightness in the notch is on but the keys
    /// cannot be taken without Accessibility (`LevelHUD`).
    @Published public var levelHudNeedsAccess = false
    /// Whether the calendars may be read; set by `CalendarObserver`.
    @Published public var calendarAccess: CalendarAccess = .unknown
    /// Reads one event in full and writes events for the Calendar tab;
    /// set by `CalendarObserver.start`, nil in tests and snapshots.
    public weak var calendarEditor: CalendarEditing?
    /// The Notes tab's notes; set by the app, nil in tests and snapshots.
    public var notes: NotesStore?
    /// Settings › Privacy's permission states (`PrivacyText.readSystem`);
    /// the reader is set by the app only, so tests read nothing real.
    @Published public var permissions = PermissionSnapshot()
    public var readPermissions: (() -> PermissionSnapshot)?

    /// Never asks: only reads what macOS already knows.
    public func refreshPermissions() {
        guard let read = readPermissions else { return }
        DispatchQueue.global(qos: .utility).async {
            let snap = read()
            DispatchQueue.main.async { [weak self] in if self?.permissions != snap { self?.permissions = snap } }
        }
    }
    /// The Mac tab's readings; set by the app, nil in tests and snapshots.
    public var mac: MacStore?
    /// The Shelf tab's files (`FileShelfStore`); set by the app, nil in tests and snapshots.
    public var shelf: FileShelfStore?
    /// The screenshot shelf's watcher, set by the app (`clipboard.screenshots`).
    public var screenshots: ScreenshotWatcher?
    /// Speaker and microphone, set by the app.
    public var audio: AudioDevices?
    /// The volume mixer, set by the app.
    public var mixer: VolumeMixer?
    /// The equalizer, set by the app; follows `settings.eq`.
    public var equalizer: Equalizer?
    /// One per notch; the first always exists (tests and snapshots use it).
    @Published public private(set) var panels: [PanelState] = []
    /// Fires whenever any panel goes from closed to open.
    public let panelOpened = PassthroughSubject<Void, Never>()

    static let welcomedKey = "welcomed"
    /// The step a tour was paused on (`TourStep` raw value), kept across a quit.
    static let tourStepKey = "tour.step"
    /// Skipped or finished: never shown again by itself.
    static let tourOverKey = "tour.over"

    /// The guided tour while it runs; drawn over every open panel (`TourCard`).
    @Published public private(set) var tour: Tour?
    private var tourDefaults: UserDefaults = .standard

    /// The first launch opens the panel once and starts the tour, since a
    /// black notch alone does not say it can be opened. Remembered as soon as
    /// it shows; a tour left mid-way resumes on that step at the next launch,
    /// without opening the panel. Never in a benchmark run (`main.swift`).
    public func welcomeIfFirstRun(
        on panel: PanelState? = nil, defaults: UserDefaults = .standard, after delay: TimeInterval = 1
    ) {
        tourDefaults = defaults
        guard !defaults.bool(forKey: Self.tourOverKey) else { return }
        if let raw = defaults.string(forKey: Self.tourStepKey), let step = TourStep(rawValue: raw) {
            tour = Tour(step: step)
            return
        }
        guard !defaults.bool(forKey: Self.welcomedKey) else { return }
        defaults.set(true, forKey: Self.welcomedKey)
        let p = panel ?? primary
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak p] in
            guard let self, let p else { return }
            p.selectTab(.home)
            p.open()
            // After the open, so that open does not count as step one.
            self.setTour(Tour())
        }
    }

    /// Settings › General › Start tour again, on the panel it was clicked in.
    public func startTour(on panel: PanelState, defaults: UserDefaults = .standard) {
        tourDefaults = defaults
        defaults.removeObject(forKey: Self.tourOverKey)
        defaults.set(true, forKey: Self.welcomedKey)
        panel.open()
        setTour(Tour())
    }

    /// Something the user did; moves the tour on if its step asked for it.
    public func tourEvent(_ e: TourEvent) {
        guard var t = tour, t.handle(e) else { return }
        setTour(t)
    }

    public func tourBack() {
        guard var t = tour else { return }
        t.back()
        setTour(t)
    }

    /// Next, or Finish on the last card.
    public func tourNext() {
        guard var t = tour else { return }
        setTour(t.next() ? t : nil)
    }

    /// Ends it for good.
    public func tourSkip() { setTour(nil) }

    private func setTour(_ t: Tour?) {
        tour = t
        if let t {
            tourDefaults.set(t.step.rawValue, forKey: Self.tourStepKey)
        } else {
            tourDefaults.removeObject(forKey: Self.tourStepKey)
            tourDefaults.set(true, forKey: Self.tourOverKey)
        }
    }

    /// What "Quit" does. Defaults to `NSApplication.terminate`.
    public var onQuit: () -> Void = { NSApplication.shared.terminate(nil) }
    /// Opens a web page (a release page). Tests replace it.
    public var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Puts text on the pasteboard (the update command). Tests replace it.
    public var copyText: (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
    }
    /// Brings another app forward. Tests replace it.
    public var activateApp: (OpenTarget) -> Void = AppModel.activate
    /// "Reset and ask again": clears a stale Accessibility entry and asks
    /// again. Set by the app, which owns the permission check.
    public var onResetAccessibility: () -> Void = {}

    /// What "Open Settings" (Accessibility permission) does.
    public var onOpenAccessibilitySettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// What "Open Settings" (calendar permission) does.
    public var onOpenCalendarSettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Start at login (`SMAppService`); replaced in tests.
    public var loginItem: LoginItemService = SystemLoginItem()
    /// Read from the system, not the core: the user can change it in System
    /// Settings, so Settings re-reads it whenever it appears.
    @Published public private(set) var launchAtLogin: LoginItemStatus = .off

    public func refreshLaunchAtLogin() {
        let now = loginItem.status
        if now != launchAtLogin { launchAtLogin = now }
    }

    /// Registers or removes the login item. A failure leaves whatever the
    /// system reports, so the toggle never shows a state that is not real.
    public func setLaunchAtLogin(_ enabled: Bool) {
        try? loginItem.set(enabled)
        refreshLaunchAtLogin()
    }

    /// Monotonic seconds; replaced in tests. Panels read the same clock.
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The newest banner and when it first showed; a panel opened soon
    /// after lands on its page (`PanelState.landing`).
    private(set) var latestBanner: (item: NotificationItem, at: TimeInterval)?

    private let bridge: CoreBridge
    private let sampler: ColorSampling
    private var openPanels: Set<ObjectIdentifier> = []
    private var systemColors: NSObjectProtocol?

    /// Brings the app a target names to the front. A bundle id that is not
    /// running is launched only from the standard application folders, so a
    /// notification cannot start an arbitrary program by naming its id.
    public static func activate(_ target: OpenTarget) {
        let ws = NSWorkspace.shared
        switch target {
        case .app(let id, let tty):
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                // The session's own window where the terminal can be asked
                // for it; otherwise (or if that fails) just the app.
                if let tty, TerminalWindow.focus(bundleId: id, tty: tty, fallback: { running.activate() }) {
                    return
                }
                running.activate()
            } else if let url = ws.urlForApplication(withBundleIdentifier: id), mayLaunch(url) {
                ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .appNamed(let name):
            if let running = ws.runningApplications.first(where: { $0.localizedName == name }) {
                running.activate()
            }
        case .tab:
            break
        }
    }

    /// True for an app bundle in /Applications, /System/Applications or
    /// ~/Applications (symlinks resolved, no `..` tricks).
    public static func mayLaunch(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let roots = [
            "/Applications", "/System/Applications",
            home.standardizedFileURL.resolvingSymlinksInPath().appendingPathComponent("Applications").path,
        ]
        return roots.contains { path.hasPrefix($0 + "/") } && path.hasSuffix(".app")
    }

    public init(bridge: CoreBridge, sampler: ColorSampling = SystemColorSampler()) {
        self.bridge = bridge
        self.sampler = sampler
        panels = [PanelState(app: self)]
        // The `system` accent follows System Settings › Appearance live.
        systemColors = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.systemAccentChanged() }
    }

    deinit {
        if let systemColors { NotificationCenter.default.removeObserver(systemColors) }
    }

    /// Re-reads the accent; redraws only if it is the system's and changed.
    func systemAccentChanged() {
        guard let vm = view, NT.setAccent(vm.settings.appearance.accent) else { return }
        view = vm
    }

    /// The panel of the display the pointer is on; set by the panel controller.
    public var panelUnderPointer: (() -> PanelState?)?

    /// The first panel: the built-in (or main) display's.
    public var primary: PanelState { panels[0] }

    /// A panel for one more display.
    public func addPanel() -> PanelState {
        let p = PanelState(app: self)
        panels.append(p)
        return p
    }

    /// Removes a panel added with `addPanel`; the primary one stays.
    public func removePanel(_ p: PanelState) {
        guard p !== primary else { return }
        p.detach()
        panels.removeAll { $0 === p }
        openPanels.remove(ObjectIdentifier(p))
        lyricsShown(by: p, false)
    }

    // MARK: Core to UI

    /// Decodes a view model. Callable from any thread; publishes on main.
    public func receive(viewJSON: Data) {
        guard let vm = try? ViewModel.decode(viewJSON) else { return }
        if Thread.isMainThread {
            apply(vm)
        } else {
            DispatchQueue.main.async { [weak self] in self?.apply(vm) }
        }
    }

    func apply(_ vm: ViewModel) {
        let before = panels.map(\.mode)
        let after = panels.map { NotchPresentation.mode(expanded: $0.expanded, view: vm) }
        NT.setAccent(vm.settings.appearance.accent)
        NB.setGlass(vm.settings.appearance.usesGlass)
        if let w = screenshots, w.isOn != vm.settings.clipboard.screenshots {
            MainActor.assumeIsolated { w.set(on: vm.settings.clipboard.screenshots) }
        }
        if let e = equalizer { MainActor.assumeIsolated { e.set(vm.settings.eq) } }
        if let m = mixer {
            MainActor.assumeIsolated {
                m.setLibrary(vm.settings.eq)
                m.load(vm.settings.mixer.apps)
            }
        }
        if let b = vm.inbox.banner, b.id != latestBanner?.item.id {
            latestBanner = (b, uptime())
        }
        if vm.pomodoro.runState == .running && vm.pomodoro.phase == .focus { tourEvent(.focusRunning) }
        if before != after {
            withAnimation(NMotion.spring) { view = vm }
        } else {
            view = vm
        }
        panels.forEach { $0.syncOpenState() }
    }

    // MARK: UI to core

    public func send(_ command: ShellCommand) {
        bridge.send(command.encode())
    }

    /// Panels showing the lyrics. The core has one switch, so it is on while
    /// any panel shows them: one display's panel turning it off sent the other
    /// back to "Looking for lyrics".
    private var lyricsPanels: Set<ObjectIdentifier> = []

    func lyricsShown(by panel: PanelState, _ on: Bool) {
        let was = !lyricsPanels.isEmpty
        if on { lyricsPanels.insert(ObjectIdentifier(panel)) } else { lyricsPanels.remove(ObjectIdentifier(panel)) }
        if was != !lyricsPanels.isEmpty { send(.lyricsShow(on: !was)) }
    }

    /// Runs the screen sampler; the colour is copied and remembered by the core.
    public func pickColor() {
        sampler.sample { [weak self] hex in
            guard let self, let hex else { return }
            self.send(.colorPicked(hex: hex))
        }
    }

    /// Runs the screen sampler and makes the colour the accent.
    public func pickAccent() {
        sampler.sample { [weak self] hex in
            guard let self, let hex, var s = self.view?.settings else { return }
            s.appearance.accent = hex
            self.send(.setSettings(s))
        }
    }

    /// `panel_opened` is sent when the first panel opens, not once per
    /// display (an approval opens all of them at once).
    fileprivate func panel(_ p: PanelState, isOpen open: Bool) {
        let id = ObjectIdentifier(p)
        if open {
            let first = openPanels.isEmpty
            guard openPanels.insert(id).inserted else { return }
            if first { send(.panelOpened) }
            panelOpened.send()
        } else {
            openPanels.remove(id)
        }
    }

    // Snapshot support.
    func setForSnapshot(
        _ vm: ViewModel, expanded: Bool, tab: Tab,
        section: SettingsSection = .general, pane: AgentsPane = .sessions,
        timerPane: TimerPane = .focus, clipPreview: Int? = nil,
        calendarPage: CalendarPage = .list, accessibilityNeeded: Bool = false
    ) {
        NT.setAccent(vm.settings.appearance.accent)
        NB.setGlass(vm.settings.appearance.usesGlass)
        view = vm
        let p = primary
        p.expanded = expanded
        p.tab = tab
        p.settingsSection = section
        p.agentsPane = pane
        p.timerPane = timerPane
        p.clipPreview = clipPreview
        p.calendarPage = calendarPage
        self.accessibilityNeeded = accessibilityNeeded
        p.syncOpenState()
    }
}

// MARK: - Per-panel state

/// What one notch panel shows: open or closed, the tab, its notch size, and
/// the hover timing. Re-publishes the shared model's changes, so views only
/// need to observe this.
public final class PanelState: ObservableObject {
    @Published public var expanded = false
    @Published public var tab: Tab = .home {
        // A page's row and its "?" sheet are its own.
        didSet { if tab != oldValue { listSelection = nil; deleteArmed = nil; keysHelp = false } }
    }
    /// Which Settings category is showing; other tabs deep-link through
    /// `openSettings(_:)`.
    @Published public var settingsSection: SettingsSection = .general
    /// The row a Settings search result opened: scrolled to and lit for a moment.
    @Published public var settingsFocus: String?
    @Published public var agentsPane: AgentsPane = .sessions
    /// The session whose page Agents › Sessions shows; nil for the list.
    @Published public var sessionPage: String?
    /// The row the arrow keys are on in the sessions list.
    @Published var sessionSelection: String?
    /// The row ↑ ↓ are on in Clipboard, Inbox, Calendar or Notes (`PageKeys`).
    @Published var listSelection: String?
    /// The row a first ⌫ armed; a second within `ConfirmGate.window` deletes it.
    @Published var deleteArmed: String?
    /// The "?" sheet of the page's keys.
    @Published public var keysHelp = false
    /// "/" or a letter outside a field: the page's search takes the keyboard.
    @Published var searchRequest: SearchRequest?
    /// Clipboard's kind filter, here so the arrow keys walk the rows shown.
    @Published var clipFilter = ClipFilter.all
    @Published public var usagePeriod: UsagePeriod = .now
    @Published var usageGroup: UsageGroup = .projects
    @Published public var timerPane: TimerPane = .focus
    @Published public var utilityPane: UtilityPane = .overview {
        didSet { if utilityPane != .eq { eqFromMixer = false } }
    }
    /// Utilities › Equalizer: the preset shown (nil: all apps' or Flat), a
    /// built-in's unsaved edit, the point the keys move, whether a mixer
    /// row's Edit opened it (a Back to the mixer), and Delete armed.
    @Published public var eqPreset: String?
    @Published public var eqDraft: [Int]?
    @Published public var eqPoint = 0
    @Published public var eqFromMixer = false
    @Published var eqDeleteArmed = false
    var eqDeleteGate = ConfirmGate()
    /// Utilities' sidebar on screen: a swipe there only scrolls it.
    var utilitySidebarFrame: CGRect = .null
    /// The clipboard item shown large instead of the list, if any.
    @Published public var clipPreview: Int?
    @Published public var calendarPage: CalendarPage = .list
    /// The Utilities tab's page (its summary or one list).
    @Published public var macPage: MacPage = .main
    /// The days the Calendar tab is browsing; nil while it is not shown.
    @Published public var calendarWindow: CalendarWindow?
    /// The day at the top of the Calendar list, so the list comes back
    /// there from an event page; nil until it is first placed (on today).
    /// Not published: it changes as the list scrolls.
    var calendarTopDay: Int?
    /// The days the Calendar strip lights, as last worked out. Not
    /// published (layout only); tests read it.
    var calendarLit: [Int] = []
    /// The card each Home stack shows, chosen by a swipe, a dot or a button
    /// on it, by the stack's first kind; kept until the panel closes.
    @Published public var homeStackHeld: [TileKind: TileKind] = [:]
    /// Where each stack is (global), for `swiped`. Not published: layout only.
    var homeStackFrames: [TileKind: CGRect] = [:]
    /// Which reporter set each frame. After an edit the old copy of a stack
    /// can leave after the new one arrived (a branch swapped with animation);
    /// its leaving cleared the new frame and the stack stopped taking swipes.
    private var homeStackFrameOwners: [TileKind: UUID] = [:]
    func reportStackFrame(_ stack: TileKind, _ frame: CGRect, owner: UUID) {
        homeStackFrames[stack] = frame
        homeStackFrameOwners[stack] = owner
    }
    /// Forgets the frame only if `owner` set it last.
    func dropStackFrame(_ stack: TileKind, owner: UUID) {
        guard homeStackFrameOwners[stack] == owner else { return }
        homeStackFrames[stack] = nil
        homeStackFrameOwners[stack] = nil
    }
    /// Whether a Home tile of `kind` can draw now: built, its feature on, its data there.
    public func homeShown(_ kind: TileKind) -> Bool {
        view.map(kind.shows) ?? false
    }
    /// Home's edit mode, and its Add tile catalogue. Closing the panel ends both.
    @Published public var homeEditing = false
    @Published public var homeCatalogue = false
    /// Edit Stack's page, by the stack's first kind (indices move as tiles do).
    @Published public var homeStackEdit: TileKind?
    /// Home before the last Layout pick, for its Undo; gone at Done.
    @Published public var homeUndo: [HomeTile]?

    /// The tab bar's "Edit Home" and Home's right click.
    public func editHome() {
        moreOpen = false
        selectTab(.home)
        homeEditing = true
        homeCatalogue = false
        homeStackEdit = nil
    }

    public func endHomeEdit() {
        homeEditing = false
        homeCatalogue = false
        homeStackEdit = nil
        homeUndo = nil
    }

    /// The Layout menu: replaces Home with a preset, keeping what was there for Undo.
    public func applyHomeLayout(_ layout: HomeLayout) {
        guard let new = layout.tiles, let old = view?.settings.home.tiles, new != old else { return }
        if homeUndo == nil { homeUndo = old }
        setHome { $0.tiles = new }
    }

    public func undoHomeLayout() {
        guard let old = homeUndo else { return }
        homeUndo = nil
        setHome { $0.tiles = old }
    }

    /// Saves a changed tile list (the core repairs it).
    public func setHome(_ change: (inout HomeConfig) -> Void) {
        guard var s = view?.settings else { return }
        change(&s.home)
        // Picks are keyed by a stack's first card, which an edit may change.
        homeStackHeld = [:]
        send(.setSettings(s))
    }
    /// The Wellness tab shows All numbers, on this topic.
    @Published public var wellnessNumbers = false
    @Published public var wellnessTopic: WellnessTopic = .screen
    /// The topics All numbers lists, in its order, for ↑ ↓ (`stepTopic`).
    var wellnessTopics: [WellnessTopic] = []
    /// Its list of topics on screen: a swipe there only scrolls.
    var wellnessSidebarFrame: CGRect = .null
    /// Settings' search and section list on screen: a swipe there only scrolls.
    var settingsSidebarFrame: CGRect = .null
    /// Where Timer's or Agents' pane is (`PaneRail`); not published.
    var paneFrame: CGRect = .null
    /// Which way the last pane change went, for its slide.
    @Published public var paneForward = true
    /// Which way the last card change went, for its slide.
    @Published public var homeCardForward = true
    /// Where the Calendar tab's date strip is while it scrolls sideways
    /// (`.null` when it fits), so a sideways swipe there scrolls it
    /// instead of changing tab. Not published: layout only.
    var calendarStripFrame: CGRect = .null
    /// "Added", "Saved", "Deleted": shown beside the Calendar list's title
    /// for a few seconds after a change, so it is clear it happened.
    @Published public var calendarNotice: String?
    private var noticeWork: DispatchWorkItem?

    /// The Calendar tab is shown: browse from two weeks back to four
    /// ahead, unless it already is.
    func browseCalendar(nowMs: Int) {
        let w = calendarWindow ?? CalendarWindow.around(nowMs: nowMs)
        calendarWindow = w
        app?.calendarEditor?.browse(fromMs: w.fromMs, toMs: w.toMs)
    }

    /// The list neared its start (`back`) or end: read further that way.
    func extendCalendar(back: Bool) {
        guard let w = calendarWindow else { return }
        let wider = w.extended(back: back)
        calendarWindow = wider
        app?.calendarEditor?.browse(fromMs: wider.fromMs, toMs: wider.toMs)
    }

    /// The window slid away from today and Today was pressed: the first
    /// window again.
    func recenterCalendar(nowMs: Int) {
        let w = CalendarWindow.around(nowMs: nowMs)
        calendarWindow = w
        app?.calendarEditor?.browse(fromMs: w.fromMs, toMs: w.toMs)
    }

    /// The Calendar tab went away: its days are let go, and it opens on
    /// today next time.
    func endCalendarBrowse() {
        guard calendarWindow != nil else { return }
        calendarWindow = nil
        calendarTopDay = nil
        app?.calendarEditor?.endBrowse()
    }

    public func showCalendarNotice(_ text: String, for seconds: TimeInterval = 3) {
        calendarNotice = text
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.calendarNotice = nil }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    /// True while a text field (clipboard search, agenda) wants to type;
    /// the panel then allows itself to become key.
    @Published public var keyboardRequested = false
    /// Size of the physical (or fallback) notch; set by the panel controller.
    @Published public var notch = CGSize(width: 183, height: 32)
    /// False when `notch` is only the stand-in on a screen without one. With
    /// a real notch the closed shape stays black whatever `closed_notch` says.
    @Published public var hasNotch = true
    /// This display shows a full-screen app and "Shrink in full screen" is on.
    @Published public var fullScreen = false
    /// Height of this screen's menu bar; 0 when hidden or unknown.
    @Published public var menuBarHeight: CGFloat = 0

    public private(set) weak var app: AppModel?
    /// Monotonic seconds; the app's clock unless a test replaces it.
    var uptime: () -> TimeInterval

    private var forward: AnyCancellable?
    /// When the panel last closed; decides whether the last tab is kept.
    private var closedAt: TimeInterval?
    /// Banners that showed before this have been seen or followed.
    private var bannersSeenUntil: TimeInterval = -.infinity
    private var pointerInside = false
    /// The panel was opened by files dragged over the notch, not yet dropped.
    var openedByFileDrag = false
    /// Files are over the notch now: the Shelf draws its drop zone.
    @Published public private(set) var fileDragging = false
    private var hoverWork: DispatchWorkItem?
    private var wasOpen = false
    /// When the panel was last opened by hovering (see `stripClicked`).
    private var hoverOpenedAt: TimeInterval?
    /// Set by a click that closed the panel: the pointer is still on the
    /// notch, and hovering must not reopen it until it has left once.
    private var hoverSuppressed = false
    /// ⌘1…⌘9 changed the tab: the keyboard stays for the next key although the
    /// old page gives it back, until the pointer leaves or a field asks for it.
    private var keptByKeys = false
    /// Opened by the shortcut (or a click with Settings › Keyboard › Also on
    /// click): the keys stay until the panel closes or a click lands
    /// elsewhere. Pages let go of the keyboard as they disappear; without
    /// this, ← → from Clipboard or Timer reached Calendar with no keys left.
    private var heldByKeys = false
    /// The keys came from a mouse click (Settings › Keyboard › On click too),
    /// not the shortcut or a field: leaving the panel still closes it.
    private var keysByClick = false
    /// Whether a text view (a field's editor, the note editor) has the keys; tests swap it.
    var fieldHasKeys: () -> Bool = { NSApp.keyWindow?.firstResponder is NSTextView }
    /// The tab bar's pin: the panel stays open when the pointer leaves or
    /// a click lands elsewhere. Not saved; closing the panel drops it.
    @Published public private(set) var pinned = false
    /// The tab bar's "more" popover is showing.
    @Published public var moreOpen = false

    public func togglePin() { pinned.toggle() }

    /// The Music page shows its lyrics view. Not saved;
    /// closing the panel, leaving the page or Esc ends it.
    /// The Music page's Cover | Lyrics choice. It stays until the user picks
    /// Cover again (kept in `lyricsDefaults`); the core is told the lyrics
    /// show only while the panel is open on Music (`syncLyrics`).
    @Published public private(set) var lyricsOpen = PanelState.lyricsDefaults.bool(forKey: PanelState.lyricsKey)
    private var lyricsShown = false
    /// Replaced only by tests.
    static var lyricsDefaults = UserDefaults.standard
    static let lyricsKey = "musicLyrics"

    public func setLyrics(_ on: Bool) {
        guard on != lyricsOpen else { return }
        lyricsOpen = on
        Self.lyricsDefaults.set(on, forKey: Self.lyricsKey)
        syncLyrics()
    }

    private func syncLyrics() {
        let show = lyricsOpen && expanded && tab == .music
        guard show != lyricsShown else { return }
        lyricsShown = show
        app?.lyricsShown(by: self, show)
    }

    init(app: AppModel) {
        self.app = app
        uptime = { [weak app] in app?.uptime() ?? ProcessInfo.processInfo.systemUptime }
        forward = app.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        watchTour()
    }

    private var tourWatch: [AnyCancellable] = []

    /// Feeds the tour what this panel sees (`TourEvent`). `@Published` sends
    /// before the change, with the new value; the first value is the initial one.
    private func watchTour() {
        let event: (TourEvent) -> Void = { [weak self] e in self?.app?.tourEvent(e) }
        tourWatch = [
            $expanded.removeDuplicates().dropFirst().filter { $0 }.sink { _ in event(.opened) },
            $tab.removeDuplicates().dropFirst().sink { event(.tab($0)) },
            $timerPane.removeDuplicates().dropFirst().sink { _ in event(.subPage) },
            $agentsPane.removeDuplicates().dropFirst().sink { _ in event(.subPage) },
            $utilityPane.removeDuplicates().dropFirst().sink { _ in event(.subPage) },
            $keysHelp.filter { $0 }.sink { _ in event(.keysShown) },
            $lyricsOpen.removeDuplicates().dropFirst().sink { _ in event(.lyrics) },
        ]
    }

    fileprivate func detach() {
        forward = nil
        hoverWork?.cancel()
        hoverWork = nil
    }

    // MARK: Shared state, passed through

    /// This display holds the front app's window (set by the panel
    /// controller). Only it shows that app's usage gauges; the others show
    /// what they would without them (`compactElsewhere`).
    @Published public var showsFrontApp = true

    public var view: ViewModel? {
        guard var vm = app?.view, !showsFrontApp, let other = vm.compactElsewhere else { return app?.view }
        vm.compact = other.compact
        vm.compactSecondary = other.compactSecondary
        return vm
    }
    public var accessibilityNeeded: Bool { app?.accessibilityNeeded ?? false }
    public var levelHudNeedsAccess: Bool { app?.levelHudNeedsAccess ?? false }
    public var calendarAccess: CalendarAccess { app?.calendarAccess ?? .unknown }

    public func send(_ command: ShellCommand) {
        // Reported: "Answer in Terminal" left the user hunting for the
        // terminal. Passing a request hands it to Claude Code's own prompt,
        // so that session's terminal comes forward, its own tab if known.
        let passed: AgentSession? = {
            guard case .agentDecide(let id, .pass) = command,
                let request = view?.agents.pending.first(where: { $0.id == id })
            else { return nil }
            return view?.agents.sessions.first { $0.id == request.sessionId }
        }()
        app?.send(command)
        if let s = passed, let bundle = s.app { follow(.app(bundleId: bundle, tty: s.tty)) }
    }
    public func refreshClaudeWeb(_ ids: [String], force: Bool = false) { app?.claudeWeb.refresh(ids, force: force) }
    public func refreshClaudeCodeLogin(force: Bool = true) { app?.claudeWeb.refreshOAuth(force: force) }

    public var mode: NotchMode {
        NotchPresentation.mode(expanded: expanded, view: view)
    }

    public var layout: NotchLayout {
        let style = view?.settings.appearance.notchStyle ?? .attached
        let shrunk =
            mode == .closed
            && NotchLayout.shrinks(
                fullScreen ? .always : view?.settings.appearance.shrink ?? .off,
                content: ClosedContent(view: view),
                peek: view?.compact.peek != nil, hasNotch: hasNotch)
        return NotchLayout(
            style: style == .island ? .island : .attached,
            notch: notch, hasNotch: hasNotch, menuBarHeight: menuBarHeight, minimized: shrunk)
    }

    /// Target size of the current shape (not animated); used for hit testing.
    public var targetSize: CGSize {
        layout.size(for: mode, content: ClosedContent(view: view))
    }

    /// Whether a point (from the top-left of the shape's area) takes the
    /// pointer; see `NotchLayout.contains`.
    public func shapeContains(_ p: CGPoint) -> Bool {
        layout.contains(p, mode: mode, in: targetSize, shift: targetShift)
    }

    /// How far right of the notch the shape's centre sits (a closed peek
    /// whose two sides differ); used for hit testing and drawing.
    public var targetShift: CGFloat {
        layout.shift(for: mode, content: ClosedContent(view: view))
    }

    // MARK: Navigation

    /// Which way the last tab change went, for its slide.
    @Published public var tabForward = true

    /// `forward`: the slide's direction; by default the bar's order (a
    /// swipe passes its own, so Settings → Home still slides on).
    /// Ends typing in the page being left (set by `NotchPanel.attach`).
    var endTyping: () -> Void = {}

    public func selectTab(_ t: Tab, forward: Bool? = nil) {
        guard t != tab else { return }
        let tabs = swipeTabs
        let fwd = forward ?? ((tabs.firstIndex(of: t) ?? 0) > (tabs.firstIndex(of: tab) ?? 0))
        tabForward = fwd
        endTyping()
        tab = t
        moreOpen = false
        clipPreview = nil
        syncLyrics()
        send(.tabOpened(t))
    }

    /// Jumps to one category of the Settings tab.
    public func openSettings(_ section: SettingsSection) {
        settingsSection = section
        selectTab(.settings)
    }

    /// Jumps to one half of the Timer tab.
    public func openTimer(_ pane: TimerPane) {
        timerPane = pane
        selectTab(.timer)
    }

    /// Follows a notification's (or session's) target: another app is
    /// brought forward and the panel closes; a tab opens in this panel.
    public func follow(_ target: OpenTarget?) {
        // Whatever banner is showing has been answered by this click.
        bannersSeenUntil = uptime()
        switch target {
        case .app, .appNamed:
            if let target { app?.activateApp(target) }
            requestKeyboard(false)
            close()
        case .tab(let t, let pane):
            showPane(t, pane)
            selectTab(t)
            open(landing: false)
        case nil:
            selectTab(.inbox)
            open(landing: false)
        }
    }

    /// Sets the sub-page a `.tab` target names.
    private func showPane(_ t: Tab, _ pane: String?) {
        switch (t, pane) {
        case (.timer, let p?): timerPane = TimerPane(rawValue: p) ?? timerPane
        case (.agents, let p?): agentsPane = AgentsPane(rawValue: p) ?? agentsPane
        case (.settings, "keep_awake"): settingsSection = .keepAwake
        case (.settings, let p?): settingsSection = SettingsSection(rawValue: p) ?? settingsSection
        case (.calendar, let p?): calendarPage = .event(p)
        case (.calendar, nil): calendarPage = .list
        default: break
        }
    }

    /// How long the last tab is kept once the panel closes, and how long a
    /// banner still decides where the panel opens.
    static let rememberTab: TimeInterval = 300

    /// Where a panel opened by hover or click starts: the page of a banner
    /// that showed since it last closed (within `rememberTab`), else Home
    /// once it has been closed that long, else the tab it was left on.
    /// These are not the user's own picks, so no `tab_opened` is sent.
    private func landing() {
        let now = uptime()
        var target: Tab?
        if let b = app?.latestBanner, b.at > bannersSeenUntil, now - b.at < Self.rememberTab {
            bannersSeenUntil = now
            switch b.item.open {
            case .tab(let t, let pane):
                showPane(t, pane)
                target = t
            default:
                if AgentAttention.session(of: b.item) != nil {
                    agentsPane = .sessions
                    target = .agents
                } else {
                    target = .inbox
                }
            }
        } else if let closedAt, now - closedAt >= Self.rememberTab {
            target = .home
        }
        if let target, target != tab {
            tab = target
            clipPreview = nil
        }
    }

    /// A click on a notification (inbox row or toast). Going somewhere
    /// answers a showing banner; the inbox keeps the item.
    public func openNotification(_ n: NotificationItem, isBanner: Bool) {
        send(.notifyOpened(id: n.id))
        // Going to a session from its notice is attending to it.
        if let session = AgentAttention.session(of: n) { send(.agentSeen(sessionId: session)) }
        if isBanner && n.open != nil { send(.notifyDismissBanner) }
        follow(n.open)
    }

    /// A banner's own button. It answers the banner too.
    public func banner(_ n: NotificationItem, perform action: BannerAction) {
        switch action {
        case .pauseFocus: send(.pomodoroPause)
        case .skipBreak: send(.pomodoroSkip)
        // Offered only while the countdown is done, where toggle restarts it.
        case .timerAgain: send(.timerToggle)
        case .restoreSleep: send(.restoreSleep)
        case .readReply:
            send(.notifyOpened(id: n.id))
            send(.notifyDismissBanner)
            if let id = AgentAttention.session(of: n) { openSessionPage(id) }
            return
        case .unknown: return
        }
        send(.notifyOpened(id: n.id))
        send(.notifyDismissBanner)
    }

    /// A session's page in Agents › Sessions (a row, the finished notice's
    /// Read reply): its steps and last reply are read as it opens.
    public func openSessionPage(_ id: String) {
        send(.agentSeen(sessionId: id))
        agentsPane = .sessions
        sessionPage = id
        sessionSelection = id
        if !expanded { open(landing: false) }
        selectTab(.agents)
        send(.agentActivity(sessionId: id))
    }

    /// Back from a session page to the list, which reads every session again.
    public func closeSessionPage() {
        sessionPage = nil
        send(.agentActivity(sessionId: nil))
    }

    /// A click on a session row: brings its terminal forward when known.
    public func openSession(_ s: AgentSession) {
        // Clicking the session is attending to it, whether or not its
        // terminal is known.
        send(.agentSeen(sessionId: s.id))
        guard let app = s.app else { return }
        follow(.app(bundleId: app, tty: s.tty))
    }

    /// The tab-bar eyedropper: the panel gets out of the way first.
    public func pickColor() {
        requestKeyboard(false)
        close()
        app?.pickColor()
    }

    public func requestKeyboard(_ on: Bool) {
        if on { keptByKeys = false }
        keysByClick = false
        guard keyboardRequested != on, on || (!keptByKeys && !heldByKeys) else { return }
        keyboardRequested = on
        // One panel holds the keyboard, as one window is key: taking it here
        // (a field, a typed search, the shortcut, a click) drops it elsewhere.
        if on {
            for other in app?.panels ?? [] where other !== self {
                other.keptByKeys = false
                other.heldByKeys = false
                other.requestKeyboard(false)
            }
        }
        // Typing kept the panel open; if the pointer has left meanwhile,
        // no hover event will come to close it.
        if !on && !pointerInside { hoverChanged(false) }
    }

    // MARK: Approvals

    /// The request picked with the header's arrows or ←/→, and the list it
    /// was picked from.
    @Published private var approvalPick: (id: String, among: [String])?

    /// Which of `pending` is shown. Once the picked one is answered, the one
    /// that was after it takes its place, else the one before.
    func approvalIndex(_ pending: [PermissionRequest]) -> Int {
        guard let pick = approvalPick, let at = pick.among.firstIndex(of: pick.id) else { return 0 }
        for id in pick.among[at...] + pick.among[..<at].reversed() {
            if let i = pending.firstIndex(where: { $0.id == id }) { return i }
        }
        return 0
    }

    /// Looks at the previous or next request. Never answers one.
    public func stepApproval(_ d: Int) {
        let pending = view?.agents.pending ?? []
        guard expanded, pending.count > 1 else { return }
        let i = min(max(approvalIndex(pending) + d, 0), pending.count - 1)
        approvalPick = (pending[i].id, pending.map(\.id))
    }

    // MARK: Keys
    //
    // Only while the panel holds the keyboard (`NotchPanel.allowsKey`). On an
    // approval only ←/→ work: no key decides or hides one.

    public func escapePressed() {
        guard expanded, view?.agents.pending.isEmpty ?? true else { return }
        // Esc goes back one level (`backStep`); the last one closes.
        switch backStep {
        case .help: keysHelp = false
        case .homeEdit: endHomeEdit()
        case .lyrics: setLyrics(false)
        case .disarm: deleteArmed = nil
        case .preview: clipPreview = nil
        case .session: closeSessionPage()
        case .calendar(let page): calendarPage = page
        case .note: if let store = app?.notes { Task { await store.close() } }
        case .macPage: macPage = .main
        case .utilityOverview: showPane(forward: false) { self.utilityPane = .overview }
        case .numbers: wellnessNumbers = false
        case .popover:
            moreOpen = false
            pinned = false
        case .close:
            // As in `stripClicked`: the pointer may still be over the notch.
            hoverSuppressed = pointerInside
            close()
        }
    }

    /// ← →: the previous or next request while one waits, else the
    /// previous or next tab in the bar's order, round the ends.
    public func arrowPressed(_ d: Int) {
        guard expanded else { return }
        guard view?.agents.pending.isEmpty ?? true else { return stepApproval(d) }
        let tabs = swipeTabs
        guard let i = tabs.firstIndex(of: tab) else { return }
        selectTab(tabs[(i + d + tabs.count) % tabs.count], forward: d > 0)
    }

    /// The open shortcut: opens with the keyboard, so the keys work at once.
    /// Hover never takes it, the app in front keeps its typing.
    public func openByKeys() {
        open()
        requestKeyboard(true)
        heldByKeys = true
    }

    /// ⌘`number`: that tab, counted along the tab bar from 1.
    public func pickTab(number: Int) {
        let tabs = swipeTabs
        guard expanded, view?.agents.pending.isEmpty ?? true, tabs.indices.contains(number - 1),
            tabs[number - 1] != tab
        else { return }
        keptByKeys = true
        selectTab(tabs[number - 1])
    }

    /// A click somewhere else on screen (another app or another panel).
    /// A click anywhere in the open panel. With "On click too" it takes the
    /// keys, so a panel that hover opened answers the keys after a click.
    public func clickedInside() {
        guard expanded, !keyboardRequested, view?.settings.keyboard.keysOnClick == true else { return }
        requestKeyboard(true)
        heldByKeys = true
        keysByClick = true
    }

    public func clickedOutside() {
        guard expanded, !pinned, !(view?.agents.pending.isEmpty == false) else { return }
        heldByKeys = false
        requestKeyboard(false)
        close()
    }

    // MARK: Hover / click
    //
    // Hover and click both work, always. Hovering opens after a short delay
    // (when the setting is on) and closes after the pointer leaves; a click
    // on the closed notch opens at once, and a click on the open panel's top
    // strip closes it. The two only meet in one place: a click that lands
    // just after hovering opened the panel was aimed at the closed notch, so
    // it must not close what it meant to open (`clickGrace`).

    static let clickGrace: TimeInterval = 0.6

    public func hoverChanged(_ inside: Bool) {
        pointerInside = inside
        if !inside && keptByKeys {
            keptByKeys = false
            keyboardRequested = false
        }
        hoverWork?.cancel()
        hoverWork = nil
        if inside {
            guard !expanded, !hoverSuppressed, view?.settings.general.hoverToExpand ?? true else { return }
            schedule(after: NotchPresentation.hoverDelay) { [weak self] in
                guard let self, self.pointerInside, !self.expanded else { return }
                self.hoverOpenedAt = self.uptime()
                self.setExpanded(true)
            }
        } else {
            hoverSuppressed = false
            guard expanded, !holdsOpenByKeys, !pinned else { return }
            schedule(after: NotchPresentation.collapseDelay) { [weak self] in
                guard let self, !self.pointerInside, !self.holdsOpenByKeys, !self.pinned else { return }
                self.heldByKeys = false
                self.keysByClick = false
                self.setExpanded(false)
            }
        }
    }

    /// The keys keep the panel open when the pointer leaves: after the
    /// shortcut or while a field has them, but not when they came from a
    /// click alone (reported Dec 2026: a clicked panel stayed open after
    /// the pointer left), nor while an approval waits, as before.
    private var holdsOpenByKeys: Bool {
        guard keyboardRequested else { return false }
        return !keysByClick || fieldHasKeys() || view?.agents.pending.isEmpty == false
    }

    /// Click on the closed shape (or a toast): opens immediately, whether or
    /// not a hover is pending.
    public func open() { open(landing: true) }

    /// A click on the closed shape. With Settings › Keyboard › Always the
    /// panel takes the keys as after the shortcut; hover never does.
    public func clickOpen() {
        open()
        if view?.settings.keyboard.keysOnClick == true {
            openByKeys()
            keysByClick = true
        }
    }

    private func open(landing: Bool) {
        hoverWork?.cancel()
        hoverWork = nil
        hoverOpenedAt = nil
        setExpanded(true, landing: landing)
    }

    /// Files dragged over the notch: opens on the Shelf tab so the drop
    /// lands there. False (refused) while the Shelf is off.
    @discardableResult
    public func fileDragEntered() -> Bool {
        guard view?.settings.shelf.enabled == true else { return false }
        if !fileDragging { fileDragging = true }
        if !expanded {
            openedByFileDrag = true
            open(landing: false)
        }
        selectTab(.shelf)
        return true
    }

    /// The drag left without a drop: a panel it opened closes as after a hover.
    public func fileDragExited() {
        fileDragging = false
        guard openedByFileDrag else { return }
        openedByFileDrag = false
        hoverChanged(false)
    }

    /// Files dropped on the notch or the open panel, given to the Shelf.
    /// Returns how many were added.
    @discardableResult
    public func filesDropped(_ urls: [URL]) -> Int {
        openedByFileDrag = false
        fileDragging = false
        guard view?.settings.shelf.enabled == true, let store = app?.shelf else { return 0 }
        let n = store.add(urls)
        if n > 0 { app?.tourEvent(.fileDropped) }
        return n
    }

    public func close() {
        hoverWork?.cancel()
        hoverWork = nil
        setExpanded(false)
    }

    /// Click on the open panel's top strip (not on one of its buttons).
    public func stripClicked() {
        guard expanded else {
            clickOpen()
            return
        }
        // An approval keeps the panel open until it is answered.
        guard view?.agents.pending.isEmpty ?? true else { return }
        if let t = hoverOpenedAt, uptime() - t < Self.clickGrace { return }
        // The pointer is still over the notch; without this the hover that
        // follows the shape shrinking would reopen the panel straight away.
        hoverSuppressed = pointerInside
        close()
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let work = DispatchWorkItem(block: block)
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// After the close animation and the open panel's views are gone.
    static let releaseDelay: TimeInterval = 2

    /// Hands the pages the open panel's views freed back to the system.
    /// The allocator keeps them otherwise, so the footprint stayed at its
    /// peak (50–80 MB after the Calendar tab, 16–30 MB of it in use).
    /// Nothing on screen changes; skipped if the panel opened again.
    static func releaseFreedMemory(after delay: TimeInterval, stillClosed: @escaping () -> Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard stillClosed() else { return }
            DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private func setExpanded(_ value: Bool, landing land: Bool = true) {
        guard expanded != value else { return }
        if value && land { landing() }
        withAnimation(NMotion.spring) { expanded = value }
        syncLyrics()
        if !value {
            keyboardRequested = false
            keptByKeys = false
            heldByKeys = false
            pinned = false
            moreOpen = false
            hoverOpenedAt = nil
            homeStackHeld = [:]
            macPage = .main
            utilityPane = .overview
            keysHelp = false
            deleteArmed = nil
            endHomeEdit()
            wellnessNumbers = false
            // An unsaved Calendar form is dropped: a later hover must not
            // land on it with a field ready to take the keyboard.
            switch calendarPage {
            case .new: calendarPage = .list
            case .edit(let key): calendarPage = .event(key)
            default: break
            }
            closedAt = uptime()
            // A banner that came while the panel was open has been seen.
            bannersSeenUntil = closedAt ?? bannersSeenUntil
            Self.releaseFreedMemory(after: Self.releaseDelay, stillClosed: { [weak self] in self?.expanded == false })
        }
        syncOpenState()
    }

    /// Reports every closed to open transition, however it happened (hover,
    /// click, or an approval arriving).
    func syncOpenState() {
        let open = mode == .expanded
        guard open != wasOpen else { return }
        wasOpen = open
        app?.panel(self, isOpen: open)
    }
}
