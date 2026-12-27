import Foundation

// Mirrors `crates/core/src/state.rs`. Keys are snake_case on the wire; the
// shared `ViewModel.decoder` / `encoder` convert to and from camelCase.

// MARK: - Lenient enums

/// Decoding an unrecognised string yields `.unknown` instead of throwing, so a
/// newer core can never crash an older shell.
protocol LenientEnum: RawRepresentable, Codable, Equatable where RawValue == String {
    static var unknownCase: Self { get }
}

private func decodeLenient<E: LenientEnum>(_ decoder: Decoder) throws -> E {
    let raw = try decoder.singleValueContainer().decode(String.self)
    return E(rawValue: raw) ?? E.unknownCase
}

public enum ActivityKind: String, LenientEnum, CaseIterable {
    case idle, approval, banner, pomodoro, media, caffeine, agent, meeting, timer, calendar, nudge, day, body, usage, mic, camera, unknown
    static var unknownCase: ActivityKind { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// Why the closed notch is showing something for a moment (`compact.peek`).
public enum PeekKind: String, LenientEnum, CaseIterable {
    case trackChanged = "track_changed"
    case timeWarning = "time_warning"
    /// Blink and look away, briefly; `compact.kind` is `.nudge`.
    case eyeBreak = "eye_break"
    /// Stretch, walk or drink water; `compact.title` says which.
    case move
    /// A short line after a pomodoro break; `compact.kind` is `.nudge`.
    case quote
    /// Still at the keyboard during a break; `compact.kind` is `.nudge`.
    case stillWorking = "still_working"
    /// The charger went in or out, or the battery is low; `compact.value` says which.
    case battery
    /// The speaker changed; `compact.value` is its name.
    case sound
    /// The Mac got warm or hot; `compact.value` says which.
    case thermal
    /// Volume or brightness changed; `compact.title` is Volume, Muted or
    /// Brightness, `compact.value` the level (`48%`).
    case level
    case unknown
    static var unknownCase: PeekKind { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }

    /// A wellbeing peek: a face or symbol and a short line.
    public var isNudge: Bool {
        self == .eyeBreak || self == .move || self == .quote || self == .stillWorking || self == .battery || self == .sound
            || self == .thermal || self == .level
    }
}

/// Something a banner offers to do in one click.
public enum BannerAction: String, LenientEnum {
    /// Pause the running focus session (a meeting is starting).
    case pauseFocus = "pause_focus"
    /// End the running break (the user kept working through it).
    case skipBreak = "skip_break"
    /// Start the finished countdown again.
    case timerAgain = "timer_again"
    /// Open the finished session's page on its last reply.
    case readReply = "read_reply"
    /// Ask for the password and let the Mac sleep again (an earlier run's
    /// helper was killed with sleep disabled).
    case restoreSleep = "restore_sleep"
    case unknown
    static var unknownCase: BannerAction { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum Phase: String, LenientEnum, CaseIterable {
    case idle, focus
    case shortBreak = "short_break"
    case longBreak = "long_break"
    case unknown
    static var unknownCase: Phase { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum RunState: String, LenientEnum, CaseIterable {
    case stopped, running, paused, unknown
    static var unknownCase: RunState { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum ClipKind: String, LenientEnum, CaseIterable {
    case text, files, image, unknown
    static var unknownCase: ClipKind { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum Priority: String, LenientEnum, CaseIterable {
    case low, normal, high, critical, unknown
    static var unknownCase: Priority { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum AwakeMode: String, LenientEnum, CaseIterable {
    case off, system, display, unknown
    static var unknownCase: AwakeMode { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum LidState: String, LenientEnum, CaseIterable {
    case off, pending, on, unknown
    static var unknownCase: LidState { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum AgentStatus: String, LenientEnum, CaseIterable {
    case working
    case waitingApproval = "waiting_approval"
    case waitingInput = "waiting_input"
    case idle, ended, unknown
    static var unknownCase: AgentStatus { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum Decision: String, Codable, Equatable {
    case allow, deny, pass
}

public enum MediaAction: String, Codable, Equatable {
    case playPause = "play_pause"
    case next, previous
}

public enum Tab: String, Codable, CaseIterable, Equatable {
    case home, music, timer, clipboard, agents, inbox, settings, calendar, notes, mac, wellness, shelf
}

// MARK: - Settings (sent back whole, so every field is mirrored)

public struct GeneralSettings: Codable, Equatable {
    public var persistClipboard: Bool
    public var hoverToExpand: Bool
    public var usageAlerts: Bool
    /// One notch per display instead of only the built-in (or main) one.
    public var allScreens: Bool
    /// Without a notch, shrink to the thin strip while an app is full screen.
    public var shrinkFullScreen: Bool
    /// Look for a newer version at start and once a day (contacts GitHub).
    public var checkUpdates: Bool
    /// A system-wide shortcut opens and closes the panel.
    public var panelShortcut: Bool = false
    /// Its keys, `ctrl+opt+n` (`ShortcutKey`).
    public var panelShortcutKey: String = GeneralSettings.defaultPanelKey
    /// Mirrors `state::DEFAULT_PANEL_SHORTCUT`.
    public static let defaultPanelKey = "ctrl+opt+n"
}

extension GeneralSettings {
    // `all_screens` and `shrink_full_screen` are newer than the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        persistClipboard = try c.decode(Bool.self, forKey: .persistClipboard)
        hoverToExpand = try c.decode(Bool.self, forKey: .hoverToExpand)
        usageAlerts = try c.decode(Bool.self, forKey: .usageAlerts)
        allScreens = (try? c.decodeIfPresent(Bool.self, forKey: .allScreens)) ?? false
        shrinkFullScreen = (try? c.decodeIfPresent(Bool.self, forKey: .shrinkFullScreen)) ?? false
        checkUpdates = (try? c.decodeIfPresent(Bool.self, forKey: .checkUpdates)) ?? false
        panelShortcut = (try? c.decodeIfPresent(Bool.self, forKey: .panelShortcut)) ?? false
        panelShortcutKey = (try? c.decodeIfPresent(String.self, forKey: .panelShortcutKey)) ?? Self.defaultPanelKey
    }
}

/// Which peeks are on (`settings.peek`).
public struct PeekConfig: Codable, Equatable {
    public var trackChange: Bool
    /// 0 is off.
    public var timeWarningSecs: Int

    /// Minutes of screen time between eye breaks; 0 (the default) is off.
    public var eyeBreakMins: Int = 0
    /// A short encouraging line when a pomodoro break completes.
    public var breakQuote: Bool = true
    /// Remind the user who keeps working during a break.
    public var stillWorking: Bool = true
    public var battery: Bool = false
    public var soundOutput: Bool = false
    public var thermal: Bool = false
    /// No wellbeing nudges while a calendar event is on.
    public var quietInMeetings: Bool = false
    /// Volume and brightness keys show their level in the notch.
    public var levelHud: Bool = false

    public static let `default` = PeekConfig(trackChange: true, timeWarningSecs: 300)

    enum CodingKeys: String, CodingKey {
        case trackChange, timeWarningSecs, eyeBreakMins, breakQuote, stillWorking, battery, soundOutput, thermal, quietInMeetings, levelHud
    }
}

extension PeekConfig {
    // The reminders and the break line are newer than the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackChange = try c.decode(Bool.self, forKey: .trackChange)
        timeWarningSecs = try c.decode(Int.self, forKey: .timeWarningSecs)
        eyeBreakMins = (try? c.decodeIfPresent(Int.self, forKey: .eyeBreakMins)) ?? 0
        breakQuote = (try? c.decodeIfPresent(Bool.self, forKey: .breakQuote)) ?? true
        stillWorking = (try? c.decodeIfPresent(Bool.self, forKey: .stillWorking)) ?? true
        battery = (try? c.decodeIfPresent(Bool.self, forKey: .battery)) ?? false
        soundOutput = (try? c.decodeIfPresent(Bool.self, forKey: .soundOutput)) ?? false
        thermal = (try? c.decodeIfPresent(Bool.self, forKey: .thermal)) ?? false
        quietInMeetings = (try? c.decodeIfPresent(Bool.self, forKey: .quietInMeetings)) ?? false
        levelHud = (try? c.decodeIfPresent(Bool.self, forKey: .levelHud)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(trackChange, forKey: .trackChange)
        try c.encode(timeWarningSecs, forKey: .timeWarningSecs)
        try c.encode(eyeBreakMins, forKey: .eyeBreakMins)
        try c.encode(breakQuote, forKey: .breakQuote)
        try c.encode(stillWorking, forKey: .stillWorking)
        try c.encode(battery, forKey: .battery)
        try c.encode(soundOutput, forKey: .soundOutput)
        try c.encode(thermal, forKey: .thermal)
        try c.encode(quietInMeetings, forKey: .quietInMeetings)
        try c.encode(levelHud, forKey: .levelHud)
    }
}

public enum ThemeChoice: String, LenientEnum, CaseIterable {
    case system, dark, light, unknown
    static var unknownCase: ThemeChoice { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// How the notch is drawn: hanging from the top edge in the notch's own
/// silhouette (the original look), or as an island: a capsule inside the
/// menu bar with the toast and the open panel just below it.
public enum NotchStyle: String, LenientEnum, CaseIterable {
    case attached, island, unknown
    static var unknownCase: NotchStyle { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// How the closed notch and the toast are drawn: black in every theme
/// (the default, it reads as part of the hardware notch) or like the panel.
public enum ClosedNotchChoice: String, LenientEnum, CaseIterable {
    case dark, theme, unknown
    static var unknownCase: ClosedNotchChoice { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// On a display without a notch, when the closed notch shrinks to a thin
/// strip (`appearance.shrink`). Never with a hardware notch.
public enum ShrinkChoice: String, LenientEnum, CaseIterable {
    case off
    case whenEmpty = "when_empty"
    case always, unknown
    static var unknownCase: ShrinkChoice { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// What the open panel is drawn with (`appearance.material`). Glass is the
/// macOS 26 Liquid Glass material; see `GlassSupport`.
public enum MaterialChoice: String, LenientEnum, CaseIterable {
    case solid, glass, unknown
    static var unknownCase: MaterialChoice { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public struct AppearanceConfig: Codable, Equatable {
    public var theme: ThemeChoice
    /// `#RRGGBB`; anything unparsable falls back to the default accent.
    public var accent: String
    public var notchStyle: NotchStyle
    public var closedNotch: ClosedNotchChoice
    public var material: MaterialChoice
    public var shrink: ShrinkChoice

    // Plain names: the view model is decoded with `.convertFromSnakeCase` and
    // settings are encoded with `.convertToSnakeCase`, which map them to snake_case.
    enum CodingKeys: String, CodingKey { case theme, accent, notchStyle, closedNotch, material, shrink }

    public static let defaultAccent = "#FF9E0A"
    public static let `default` = AppearanceConfig(theme: .system, accent: defaultAccent)

    public init(
        theme: ThemeChoice, accent: String, notchStyle: NotchStyle = .attached,
        closedNotch: ClosedNotchChoice = .dark, material: MaterialChoice = .solid,
        shrink: ShrinkChoice = .off
    ) {
        self.theme = theme
        self.accent = accent
        self.notchStyle = notchStyle
        self.closedNotch = closedNotch
        self.material = material
        self.shrink = shrink
    }

    // `notch_style` is newer than the rest; a missing or unknown one draws
    // the original look.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = (try? c.decodeIfPresent(ThemeChoice.self, forKey: .theme)) ?? .system
        accent = (try? c.decodeIfPresent(String.self, forKey: .accent)) ?? Self.defaultAccent
        notchStyle = (try? c.decodeIfPresent(NotchStyle.self, forKey: .notchStyle)) ?? .attached
        closedNotch = (try? c.decodeIfPresent(ClosedNotchChoice.self, forKey: .closedNotch)) ?? .dark
        material = (try? c.decodeIfPresent(MaterialChoice.self, forKey: .material)) ?? .solid
        shrink = (try? c.decodeIfPresent(ShrinkChoice.self, forKey: .shrink)) ?? .off
    }

    // An unknown value is left out so the core keeps its own.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if theme != .unknown { try c.encode(theme, forKey: .theme) }
        try c.encode(accent, forKey: .accent)
        if notchStyle != .unknown { try c.encode(notchStyle, forKey: .notchStyle) }
        if closedNotch != .unknown { try c.encode(closedNotch, forKey: .closedNotch) }
        if material != .unknown { try c.encode(material, forKey: .material) }
        if shrink != .unknown { try c.encode(shrink, forKey: .shrink) }
    }

    /// Whether the open panel is drawn with Liquid Glass: chosen, and this
    /// build and system can draw it.
    public var usesGlass: Bool { material == .glass && GlassSupport.available }

    /// Whether to draw the open panel as glass right now. Never while an
    /// approval is waiting: that text has to read over any wallpaper, and it
    /// is contrast-tested against the solid panel colour only.
    public func drawsGlass(approvalPending: Bool) -> Bool { usesGlass && !approvalPending }
}

public struct PomodoroConfig: Codable, Equatable {
    public var focusSecs: Int
    public var shortBreakSecs: Int
    public var longBreakSecs: Int
    public var roundsBeforeLong: Int
    public var autoStartBreaks: Bool
    public var autoStartFocus: Bool
    public var utcOffsetSecs: Int
}

public struct ClipboardConfig: Codable, Equatable {
    public var enabled: Bool
    public var maxItems: Int
    public var maxItemBytes: Int
    public var maxTotalBytes: Int
    public var ignoreConcealed: Bool
    public var excludedApps: [String]
    /// ⇧⌘V opens `ClipboardPopup`.
    public var shortcut: Bool
    /// Its keys, `shift+cmd+v` (`ShortcutKey`).
    public var shortcutKey: String
    /// The newest screenshot at the top of the Clipboard tab.
    public var screenshots: Bool = false

    enum CodingKeys: String, CodingKey {
        case enabled, maxItems, maxItemBytes, maxTotalBytes, ignoreConcealed, excludedApps, shortcut, shortcutKey,
            screenshots
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        maxItems = try c.decode(Int.self, forKey: .maxItems)
        maxItemBytes = try c.decode(Int.self, forKey: .maxItemBytes)
        maxTotalBytes = try c.decode(Int.self, forKey: .maxTotalBytes)
        ignoreConcealed = try c.decode(Bool.self, forKey: .ignoreConcealed)
        excludedApps = try c.decode([String].self, forKey: .excludedApps)
        shortcut = try c.decode(Bool.self, forKey: .shortcut)
        shortcutKey = try c.decode(String.self, forKey: .shortcutKey)
        screenshots = (try? c.decodeIfPresent(Bool.self, forKey: .screenshots)) ?? false
    }
}

public struct MediaConfig: Codable, Equatable {
    public var enabled: Bool
    /// A ring around the closed notch's artwork that fills as the song plays.
    public var progressRing: Bool = true
    /// Lyrics from lrclib.net on the Music page; off by default (it sends
    /// the song's title and artist out).
    public var lyrics: Bool = false

    public static let `default` = MediaConfig(enabled: true, progressRing: true)

    enum CodingKeys: String, CodingKey { case enabled, progressRing, lyrics }

    // The ring is newer than the rest.
    public init(enabled: Bool, progressRing: Bool = true, lyrics: Bool = false) {
        self.enabled = enabled
        self.progressRing = progressRing
        self.lyrics = lyrics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        progressRing = (try? c.decodeIfPresent(Bool.self, forKey: .progressRing)) ?? true
        lyrics = (try? c.decodeIfPresent(Bool.self, forKey: .lyrics)) ?? false
    }
}

public struct NotifyConfig: Codable, Equatable {
    public var enabled: Bool
    /// Show other apps' notifications (captured by the shell).
    public var system: Bool
    public var bannerSecs: Int
    public var maxHistory: Int
    public var dndDuringFocus: Bool
    public var dndMinPriority: Priority

    enum CodingKeys: String, CodingKey {
        case enabled, system, bannerSecs, maxHistory, dndDuringFocus, dndMinPriority
    }

    // An unknown enum value is left out so the core keeps its own default
    // instead of rejecting the whole settings object.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(system, forKey: .system)
        try c.encode(bannerSecs, forKey: .bannerSecs)
        try c.encode(maxHistory, forKey: .maxHistory)
        try c.encode(dndDuringFocus, forKey: .dndDuringFocus)
        if dndMinPriority != .unknown { try c.encode(dndMinPriority, forKey: .dndMinPriority) }
    }
}

extension NotifyConfig {
    // `system` is new; an older core that leaves it out must not break decoding.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        system = try c.decodeIfPresent(Bool.self, forKey: .system) ?? false
        bannerSecs = try c.decode(Int.self, forKey: .bannerSecs)
        maxHistory = try c.decode(Int.self, forKey: .maxHistory)
        dndDuringFocus = try c.decode(Bool.self, forKey: .dndDuringFocus)
        dndMinPriority = try c.decode(Priority.self, forKey: .dndMinPriority)
    }
}

public struct CaffeineConfig: Codable, Equatable {
    public var defaultMode: AwakeMode
    public var batteryFloorPct: Int
    /// Keep awake with the lid closed: saved, and applied whenever keep awake is turned on.
    public var lidClosed: Bool
    /// Closed-lid mode ends after this many hours with the lid shut or nobody at the Mac.
    public var lidLimitHours: Int

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if defaultMode != .unknown { try c.encode(defaultMode, forKey: .defaultMode) }
        try c.encode(batteryFloorPct, forKey: .batteryFloorPct)
        try c.encode(lidClosed, forKey: .lidClosed)
        try c.encode(lidLimitHours, forKey: .lidLimitHours)
    }
}

public struct AgentConfig: Codable, Equatable {
    public var enabled: Bool
    public var approvalTimeoutSecs: Int
    /// The approval dot wears a ring that drains to the request's expiry.
    public var approvalRing: Bool = false
    public var sessionTtlSecs: Int
    /// A session with no event for this long is forgotten (no control for it).
    public var sessionKeepSecs: Int
    public var autoAllowTools: [String]
    /// Two gauges (5 hours, a week) in the closed notch while Claude or
    /// Codex is in front.
    public var usageGauges: Bool = false
    public var gaugeStyle: GaugeStyle = .ring
    public var gaugeColors: GaugeColors = .accent
    /// Claude.ai accounts; their session keys are in the Keychain only.
    public var webAccounts: [WebAccount] = []
    /// The account the Claude desktop app is signed in to.
    public var webActive: String? = nil
    /// Read the terminal account's limits with Claude Code's saved login.
    public var oauthUsage: Bool = false
    /// Codex is one of the user's accounts: its limits show in the notch.
    public var codexUsage: Bool = false
    /// Antigravity's limits are read from its local process.
    public var antigravityUsage: Bool = false
    /// What estimated costs are shown in.
    public var currency: Currency = .usd
    /// Baht to one dollar, the user's own rate.
    public var thbPerUsd: Int = 33

    enum CodingKeys: String, CodingKey {
        case enabled, approvalTimeoutSecs, approvalRing, sessionTtlSecs, sessionKeepSecs, autoAllowTools, usageGauges, gaugeStyle,
            gaugeColors
        case webAccounts, webActive, oauthUsage, codexUsage, antigravityUsage, currency, thbPerUsd
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(approvalTimeoutSecs, forKey: .approvalTimeoutSecs)
        try c.encode(approvalRing, forKey: .approvalRing)
        try c.encode(sessionTtlSecs, forKey: .sessionTtlSecs)
        try c.encode(sessionKeepSecs, forKey: .sessionKeepSecs)
        try c.encode(autoAllowTools, forKey: .autoAllowTools)
        try c.encode(usageGauges, forKey: .usageGauges)
        try c.encode(gaugeStyle, forKey: .gaugeStyle)
        try c.encode(gaugeColors, forKey: .gaugeColors)
        try c.encode(webAccounts, forKey: .webAccounts)
        try c.encode(webActive, forKey: .webActive)
        try c.encode(oauthUsage, forKey: .oauthUsage)
        try c.encode(codexUsage, forKey: .codexUsage)
        try c.encode(antigravityUsage, forKey: .antigravityUsage)
        try c.encode(currency, forKey: .currency)
        try c.encode(thbPerUsd, forKey: .thbPerUsd)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        approvalTimeoutSecs = try c.decode(Int.self, forKey: .approvalTimeoutSecs)
        approvalRing = (try? c.decodeIfPresent(Bool.self, forKey: .approvalRing)) ?? false
        sessionTtlSecs = try c.decode(Int.self, forKey: .sessionTtlSecs)
        sessionKeepSecs = try c.decode(Int.self, forKey: .sessionKeepSecs)
        autoAllowTools = try c.decode([String].self, forKey: .autoAllowTools)
        usageGauges = try c.decodeIfPresent(Bool.self, forKey: .usageGauges) ?? false
        gaugeStyle = (try? c.decodeIfPresent(GaugeStyle.self, forKey: .gaugeStyle)) ?? .ring
        gaugeColors = (try? c.decodeIfPresent(GaugeColors.self, forKey: .gaugeColors)) ?? .accent
        webAccounts = (try? c.decodeIfPresent([WebAccount].self, forKey: .webAccounts)) ?? []
        webActive = try? c.decodeIfPresent(String.self, forKey: .webActive)
        oauthUsage = (try? c.decodeIfPresent(Bool.self, forKey: .oauthUsage)) ?? false
        codexUsage = (try? c.decodeIfPresent(Bool.self, forKey: .codexUsage)) ?? false
        antigravityUsage = (try? c.decodeIfPresent(Bool.self, forKey: .antigravityUsage)) ?? false
        currency = (try? c.decodeIfPresent(Currency.self, forKey: .currency)) ?? .usd
        thbPerUsd = (try? c.decodeIfPresent(Int.self, forKey: .thbPerUsd)) ?? 33
    }
}

/// A Claude.ai account the user added (`agent::WebAccount`).
public struct WebAccount: Codable, Equatable, Identifiable {
    public var id: String
    public var label: String

    public init(id: String, label: String) { self.id = id; self.label = label }
}

/// What estimated costs are shown in (`agent::Currency`).
public enum Currency: String, LenientEnum, CaseIterable {
    case usd, thb, unknown
    static var unknownCase: Currency { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// How a usage gauge is coloured (`agent::GaugeColors`).
public enum GaugeColors: String, LenientEnum, CaseIterable {
    case accent, usage, unknown
    static var unknownCase: GaugeColors { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// How a usage gauge is drawn (`agent::GaugeStyle`).
public enum GaugeStyle: String, LenientEnum, CaseIterable {
    case ring, bar, unknown
    static var unknownCase: GaugeStyle { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public struct AnalyticsConfig: Codable, Equatable {
    public var enabled: Bool
    public var share: Bool
}

/// Mirrors `state::SoundConfig`: a sound when a timer, a focus session or a
/// break ends.
public struct SoundConfig: Codable, Equatable {
    public var enabled: Bool
    /// One of `sounds`.
    public var name: String

    /// The system alert sounds; mirrors `state::SOUNDS`.
    public static let sounds = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop",
        "Purr", "Sosumi", "Submarine", "Tink",
    ]
    public static let defaultName = "Glass"
    public static let `default` = SoundConfig(enabled: true, name: defaultName)

    public init(enabled: Bool, name: String) {
        self.enabled = enabled
        self.name = name
    }
}

/// Mirrors `state::NotchConfig`: what the closed notch shows when several
/// things are running.
public struct NotchConfig: Codable, Equatable {
    /// The running activities, most important first.
    public var order: [ActivityKind]
    /// Activities kept out of the closed notch.
    public var hidden: [ActivityKind]
    /// Show the second activity beside the first.
    public var twoPlaces: Bool
    /// A dot while an agent is waiting for the user.
    public var waitingDot: Bool
    /// Without a camera notch, the number of waiting sessions after the dot.
    public var waitingCount: Bool = false
    /// Show the microphone while one is in use.
    public var micInUse: Bool = false
    /// Show the camera while one is in use.
    public var cameraInUse: Bool = false

    /// The default order; mirrors `state::LIVE_ORDER`.
    public static let liveOrder: [ActivityKind] = [
        .mic, .camera, .meeting, .calendar, .timer, .pomodoro, .media, .caffeine, .agent, .day, .body,
    ]
    public static let `default` = NotchConfig(order: liveOrder, hidden: [], twoPlaces: true, waitingDot: true)

    public init(order: [ActivityKind], hidden: [ActivityKind], twoPlaces: Bool, waitingDot: Bool) {
        self.order = order
        self.hidden = hidden
        self.twoPlaces = twoPlaces
        self.waitingDot = waitingDot
    }

    enum CodingKeys: String, CodingKey { case order, hidden, twoPlaces, waitingDot, waitingCount, micInUse, cameraInUse }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = try c.decode([ActivityKind].self, forKey: .order)
        hidden = try c.decode([ActivityKind].self, forKey: .hidden)
        twoPlaces = try c.decode(Bool.self, forKey: .twoPlaces)
        waitingDot = try c.decode(Bool.self, forKey: .waitingDot)
        waitingCount = (try? c.decodeIfPresent(Bool.self, forKey: .waitingCount)) ?? false
        micInUse = (try? c.decodeIfPresent(Bool.self, forKey: .micInUse)) ?? false
        cameraInUse = (try? c.decodeIfPresent(Bool.self, forKey: .cameraInUse)) ?? false
    }
}

/// Mirrors `calendar::CalendarConfig`.
public struct CalendarConfig: Codable, Equatable {
    public var enabled: Bool
    /// Minutes before an event to remind; 0 for no reminder.
    public var alertMinutes: Int
    public var alertAtStart: Bool

    public static let `default` = CalendarConfig(enabled: false, alertMinutes: 5, alertAtStart: true)
}

/// What the big card on the left of Home shows (`day::HomeCard`).
public enum HomeCard: String, Codable, Equatable, CaseIterable {
    case media, day, auto, body
    public init(from decoder: Decoder) throws {
        self = HomeCard(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .auto
    }
}

/// Mirrors `day::DayIcons`: sun and moon, or a growing plant.
public enum DayIcons: String, Codable, Equatable, CaseIterable {
    case sun, tree
    public init(from decoder: Decoder) throws {
        self = DayIcons(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .sun
    }
}

/// Mirrors `day::DayConfig`: fixed office hours.
public struct DayConfig: Codable, Equatable {
    public var enabled: Bool
    /// Minutes after local midnight.
    public var startMin: Int
    public var endMin: Int
    /// Working days, bit 0 = Monday … bit 6 = Sunday.
    public var days: Int
    public var homeCard: HomeCard = .auto
    public var icons: DayIcons = .sun
    public var motion = false

    public static let `default` = DayConfig(enabled: false, startMin: 600, endMin: 1080, days: 0b001_1111)

}

/// The marks and times of a Home stack's Auto (`StackPick.auto`), the
/// rule the big card had before every tile became a stack:
/// 1. the gauges, if one is below `lowPct` (20 %);
/// 2. music, for `musicMs` (one minute) after a new track starts;
/// 3. the gauges, if one is below `halfPct` (50 %);
/// 4. the day, if day progress is on;
/// 5. music, while something plays;
/// 6. the gauges, if on (rather than an empty "Nothing playing");
/// 7. now playing.
public enum HomeCardPick {
    public static let musicMs = 60_000
    public static let lowPct = 20
    public static let halfPct = 50

    /// Every time ahead when a stack's Auto may give another answer without
    /// a new view model, soonest first: the end of a new track's minute, a
    /// gauge falling past 50 % or 20 %. All of them: the view is not rebuilt
    /// when one passes, so a later one must already be there.
    static func autoTimesMs(_ vm: ViewModel, nowMs: Int) -> [Int] {
        var times: [Int] = []
        if newTrack(vm, nowMs: nowMs), let at = vm.media?.changedAtMs { times.append(at + musicMs) }
        for g in [vm.body?.water, vm.body?.stretch].compactMap({ $0 }) {
            guard let end = g.emptyAtMs else { continue }
            for pct in [halfPct, lowPct] {
                // Below `pct` from this moment on (the level rounds to whole
                // percent, so a hair past the mark).
                let t = end - g.spanMs * pct / 100 + g.spanMs / 200 + 1
                if t > nowMs { times.append(t) }
            }
        }
        return times.sorted()
    }

    static func newTrack(_ vm: ViewModel, nowMs: Int) -> Bool {
        guard let m = vm.media, m.playing, let at = m.changedAtMs else { return false }
        return nowMs < at + musicMs
    }

    /// The lower of the two gauges, in whole percent, or nil when both are off.
    static func lowestPct(_ vm: ViewModel, nowMs: Int) -> Int? {
        [vm.body?.water, vm.body?.stretch].compactMap { $0 }
            .map { BodyMath.percent($0, nowMs: nowMs) }.min()
    }
}

/// Which kind a Home stack shows (`HomeTile.kinds`): the user's pick while
/// the panel is open, else with Auto the big card's rule over the stack's
/// kinds, else its first.
public enum StackPick {
    /// The kinds of `tile` that can draw now, in stack order.
    public static func pages(_ tile: HomeTile, shown: (TileKind) -> Bool) -> [TileKind] {
        tile.kinds.filter(shown)
    }

    public static func pick(_ pages: [TileKind], auto: Bool, _ vm: ViewModel, nowMs: Int, held: TileKind?) -> TileKind? {
        if let held, pages.contains(held) { return held }
        return auto ? self.auto(pages, vm, nowMs: nowMs) : pages.first
    }

    /// The big card's Auto order: a gauge under 20 %, a new track for a
    /// minute, a gauge under 50 %, the day, music playing, the gauges, now
    /// playing; among `kinds` only, else the first of them.
    public static func auto(_ kinds: [TileKind], _ vm: ViewModel, nowMs: Int) -> TileKind? {
        let lowest = kinds.contains(.body) ? HomeCardPick.lowestPct(vm, nowMs: nowMs) : nil
        let music = kinds.contains(.nowPlaying)
        if let l = lowest, l < HomeCardPick.lowPct { return .body }
        if music, HomeCardPick.newTrack(vm, nowMs: nowMs) { return .nowPlaying }
        if let l = lowest, l < HomeCardPick.halfPct { return .body }
        if kinds.contains(.day) { return .day }
        if music, vm.media?.playing ?? false { return .nowPlaying }
        if kinds.contains(.body) { return .body }
        if music { return .nowPlaying }
        return kinds.first
    }
}

extension DayConfig {
    // `home_card`, `icons` and `motion` are newer than the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        startMin = try c.decode(Int.self, forKey: .startMin)
        endMin = try c.decode(Int.self, forKey: .endMin)
        days = try c.decode(Int.self, forKey: .days)
        homeCard = (try? c.decodeIfPresent(HomeCard.self, forKey: .homeCard)) ?? .auto
        icons = (try? c.decodeIfPresent(DayIcons.self, forKey: .icons)) ?? .sun
        motion = (try? c.decodeIfPresent(Bool.self, forKey: .motion)) ?? false
    }
}

/// Today's office hours (`day::DayView`).
public struct DayView: Codable, Equatable {
    public var startMs: Int
    public var endMs: Int
    public var line: String

    public init(startMs: Int, endMs: Int, line: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.line = line
    }
}

public struct Settings: Codable, Equatable {
    public var general: GeneralSettings
    public var appearance: AppearanceConfig
    public var pomodoro: PomodoroConfig
    public var clipboard: ClipboardConfig
    public var media: MediaConfig
    public var notify: NotifyConfig
    public var caffeine: CaffeineConfig
    public var agent: AgentConfig
    public var analytics: AnalyticsConfig
    public var calendar: CalendarConfig
    public var notch: NotchConfig
    public var peek: PeekConfig = .default
    public var sound: SoundConfig = .default
    public var day: DayConfig = .default
    public var body: BodyConfig = .default
    public var notes: NotesConfig = .default
    public var mac: MacConfig = .default
    public var eq: EqConfig = .default
    public var mixer: MixerSettings = .default
    public var shelf: ShelfConfig = .default
    public var keyboard: KeyboardConfig = .default
    public var tabBar: TabBarConfig = .default
    public var home: HomeConfig = .default
    public var wellness: WellnessConfig = .default
}

/// The Utilities tab (saved as `mac`): disk space, caches, large downloads, macOS updates.
public struct MacConfig: Codable, Equatable {
    public var enabled: Bool
    public var brew: Bool
    public var batteryHealth: Bool
    public var buildFolders: Bool
    public var buildRoot: String
    public static let `default` = MacConfig(
        enabled: false, brew: false, batteryHealth: false, buildFolders: false, buildRoot: "")
}

/// What the volume mixer remembers per app (`settings.mixer`; the core
/// validates and caps it).
public struct MixerSettings: Codable, Equatable {
    public var apps: [MixerAppSetting]
    public static let `default` = MixerSettings(apps: [])
}

public struct MixerAppSetting: Codable, Equatable {
    public var bundleId: String
    /// 0...100 %.
    public var level: Int
    public var muted: Bool
    /// nil: the system EQ. `.flat`: off for this app. `.custom`: `bands`.
    public var eq: EqPreset? = nil
    /// dB per band for `.custom` only.
    public var bands: [Int]? = nil
}

/// Keys in the open panel (`settings.keyboard`; the core repairs what is sent).
public struct KeyboardConfig: Codable, Equatable {
    /// False: only after the panel shortcut opened it. True: after a click too.
    public var keysOnClick: Bool
    public var prevTab: String
    public var nextTab: String
    public var prevPage: String
    public var nextPage: String
    public static let `default` = KeyboardConfig(
        keysOnClick: false, prevTab: "left", nextTab: "right", prevPage: "opt+up", nextPage: "opt+down")
}

/// A one-click switch on the right of the tab bar (`settings.tab_bar.toggles`).
public enum BarToggle: String, Codable, CaseIterable, Equatable {
    case keepAwake = "keep_awake"
    case focus
}

/// The tab bar's pages in order, those left out of it, and its switches
/// (`settings.tab_bar`; the core repairs whatever is sent).
public struct TabBarConfig: Codable, Equatable {
    /// Every page, in the bar's order (`Tab` minus Inbox and Settings).
    public var pages: [Tab]
    /// Pages only in the "more" menu. Never Home.
    public var hidden: [Tab]
    /// The switches shown, at most `maxToggles`.
    public var toggles: [BarToggle]
    /// Mirrors the core's `BAR_PAGES` and `MAX_BAR_TOGGLES`.
    public static let allPages: [Tab] = [.home, .music, .timer, .clipboard, .agents, .calendar, .notes, .shelf, .wellness, .mac]
    public static let maxToggles = 3
    public static let `default` = TabBarConfig(pages: allPages, hidden: [], toggles: [.keepAwake])
}

extension TabBarConfig {
    /// Settings › Look › Tab bar's arrows: one place earlier (-1) or later.
    public mutating func move(_ t: Tab, by d: Int) {
        guard let i = pages.firstIndex(of: t), pages.indices.contains(i + d) else { return }
        pages.swapAt(i, i + d)
    }

    /// Its eye. Home always stays in the bar.
    public mutating func toggleHidden(_ t: Tab) {
        guard t != .home else { return }
        if let i = hidden.firstIndex(of: t) { hidden.remove(at: i) } else { hidden.append(t) }
    }

    /// Shows a switch at the end, or hides it; none past `maxToggles`.
    public mutating func toggleShown(_ t: BarToggle) {
        if let i = toggles.firstIndex(of: t) {
            toggles.remove(at: i)
        } else if toggles.count < Self.maxToggles {
            toggles.append(t)
        }
    }

    public mutating func move(_ t: BarToggle, by d: Int) {
        guard let i = toggles.firstIndex(of: t), toggles.indices.contains(i + d) else { return }
        toggles.swapAt(i, i + d)
    }
}

public struct WellnessConfig: Codable, Equatable {
    public var enabled: Bool
    public static let `default` = WellnessConfig(enabled: false)
}

/// The Shelf tab (`settings.shelf`); the files themselves are the shell's (`FileShelf`).
public struct ShelfConfig: Codable, Equatable {
    public var enabled: Bool
    public static let `default` = ShelfConfig(enabled: false)
}

public struct NotesConfig: Codable, Equatable {
    public var enabled: Bool
    public static let `default` = NotesConfig(enabled: false)
}

extension Settings {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        general = try c.decode(GeneralSettings.self, forKey: .general)
        appearance = (try? c.decodeIfPresent(AppearanceConfig.self, forKey: .appearance)) ?? .default
        pomodoro = try c.decode(PomodoroConfig.self, forKey: .pomodoro)
        clipboard = try c.decode(ClipboardConfig.self, forKey: .clipboard)
        media = try c.decodeIfPresent(MediaConfig.self, forKey: .media) ?? .default
        notify = try c.decode(NotifyConfig.self, forKey: .notify)
        caffeine = try c.decode(CaffeineConfig.self, forKey: .caffeine)
        agent = try c.decode(AgentConfig.self, forKey: .agent)
        analytics = try c.decode(AnalyticsConfig.self, forKey: .analytics)
        calendar = (try? c.decodeIfPresent(CalendarConfig.self, forKey: .calendar)) ?? .default
        notch = (try? c.decodeIfPresent(NotchConfig.self, forKey: .notch)) ?? .default
        peek = (try? c.decodeIfPresent(PeekConfig.self, forKey: .peek)) ?? .default
        sound = (try? c.decodeIfPresent(SoundConfig.self, forKey: .sound)) ?? .default
        day = (try? c.decodeIfPresent(DayConfig.self, forKey: .day)) ?? .default
        body = (try? c.decodeIfPresent(BodyConfig.self, forKey: .body)) ?? .default
        notes = (try? c.decodeIfPresent(NotesConfig.self, forKey: .notes)) ?? .default
        mac = (try? c.decodeIfPresent(MacConfig.self, forKey: .mac)) ?? .default
        eq = (try? c.decodeIfPresent(EqConfig.self, forKey: .eq)) ?? .default
        mixer = (try? c.decodeIfPresent(MixerSettings.self, forKey: .mixer)) ?? .default
        shelf = (try? c.decodeIfPresent(ShelfConfig.self, forKey: .shelf)) ?? .default
        keyboard = (try? c.decodeIfPresent(KeyboardConfig.self, forKey: .keyboard)) ?? .default
        tabBar = (try? c.decodeIfPresent(TabBarConfig.self, forKey: .tabBar)) ?? .default
        home = (try? c.decodeIfPresent(HomeConfig.self, forKey: .home)) ?? .default
        wellness = (try? c.decodeIfPresent(WellnessConfig.self, forKey: .wellness)) ?? .default
    }
}

// MARK: - View model

public struct CompactView: Codable, Equatable {
    public var kind: ActivityKind
    public var title: String
    public var value: String
    public var endsAtMs: Int?
    public var totalSecs: Int?
    public var count: Int
    /// Set while this is shown for a moment only.
    public var peek: PeekKind?
    /// `.usage` only: the short window, then the long one.
    public var gauges: [LimitGauge]
    /// `.mic` only: a camera is on too and shares its place.
    public var cameraToo: Bool

    public init(
        kind: ActivityKind, title: String, value: String, endsAtMs: Int?, totalSecs: Int?,
        count: Int, peek: PeekKind? = nil, gauges: [LimitGauge] = [], cameraToo: Bool = false
    ) {
        self.cameraToo = cameraToo
        self.kind = kind
        self.title = title
        self.value = value
        self.endsAtMs = endsAtMs
        self.totalSecs = totalSecs
        self.count = count
        self.peek = peek
        self.gauges = gauges
    }

    enum CodingKeys: String, CodingKey { case kind, title, value, endsAtMs, totalSecs, count, peek, gauges, cameraToo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(ActivityKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        value = try c.decode(String.self, forKey: .value)
        endsAtMs = try c.decodeIfPresent(Int.self, forKey: .endsAtMs)
        totalSecs = try c.decodeIfPresent(Int.self, forKey: .totalSecs)
        count = try c.decode(Int.self, forKey: .count)
        peek = try c.decodeIfPresent(PeekKind.self, forKey: .peek)
        gauges = (try? c.decodeIfPresent([LimitGauge].self, forKey: .gauges)) ?? []
        cameraToo = try c.decodeIfPresent(Bool.self, forKey: .cameraToo) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(value, forKey: .value)
        try c.encode(endsAtMs, forKey: .endsAtMs)
        try c.encode(totalSecs, forKey: .totalSecs)
        try c.encode(count, forKey: .count)
        try c.encode(peek, forKey: .peek)
        if !gauges.isEmpty { try c.encode(gauges, forKey: .gauges) }
        if cameraToo { try c.encode(cameraToo, forKey: .cameraToo) }
    }
}

/// One usage-limit window drawn as a gauge (`state::LimitGauge`).
public struct LimitGauge: Codable, Equatable {
    /// `5h`, `7d`.
    public var label: String
    /// 0 to 100.
    public var usedPct: Double
    public var resetsAtMs: Int?
    /// The window's length, for the line that marks how far through it is.
    public var windowMins: Int
    /// The ring's character when it is not a window ("G", "C": Antigravity's
    /// model groups); then the gauges go left and right in their order.
    public var mark: String? = nil

    public init(label: String, usedPct: Double, resetsAtMs: Int? = nil, windowMins: Int = 300, mark: String? = nil) {
        self.label = label; self.usedPct = usedPct; self.resetsAtMs = resetsAtMs; self.windowMins = windowMins
        self.mark = mark
    }
}

public struct PomodoroView: Codable, Equatable {
    public var phase: Phase
    public var runState: RunState
    public var remainingSecs: Int
    public var totalSecs: Int
    public var endsAtMs: Int?
    public var round: Int
    public var roundsBeforeLong: Int
    public var completedToday: Int
    public var focusSecsToday: Int
}

public struct MediaView: Codable, Equatable {
    public var app: String
    public var title: String
    public var artist: String
    public var album: String
    public var playing: Bool
    public var durationMs: Int?
    public var positionMs: Int?
    public var positionAtMs: Int
    public var controllable: Bool
    /// Absolute path of the current artwork image; changes with the art.
    public var artworkPath: String?
    /// When this track started playing, as the core saw it.
    public var changedAtMs: Int? = nil
}

public struct ClipView: Codable, Equatable, Identifiable {
    public var id: Int
    public var kind: ClipKind
    public var preview: String
    public var sourceApp: String?
    public var createdMs: Int
    public var pinned: Bool
    /// For an image: a PNG or TIFF in the app's data directory.
    public var imagePath: String?
    /// For files: up to four absolute paths.
    public var files: [String]
    /// Text copied with formatting; "copy as plain text" leaves it out.
    public var rich: Bool

    public init(
        id: Int, kind: ClipKind, preview: String, sourceApp: String?, createdMs: Int,
        pinned: Bool, imagePath: String? = nil, files: [String] = [], rich: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.preview = preview
        self.sourceApp = sourceApp
        self.createdMs = createdMs
        self.pinned = pinned
        self.imagePath = imagePath
        self.files = files
        self.rich = rich
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        kind = try c.decode(ClipKind.self, forKey: .kind)
        preview = try c.decode(String.self, forKey: .preview)
        sourceApp = try c.decodeIfPresent(String.self, forKey: .sourceApp)
        createdMs = try c.decode(Int.self, forKey: .createdMs)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        imagePath = (try? c.decodeIfPresent(String.self, forKey: .imagePath)) ?? nil
        files = (try? c.decodeIfPresent([String].self, forKey: .files)) ?? []
        rich = (try? c.decodeIfPresent(Bool.self, forKey: .rich)) ?? false
    }
}

public struct ClipboardView: Codable, Equatable {
    public var items: [ClipView]
    public var total: Int
    public var query: String
}

/// Where clicking a notification or session takes the user.
public enum OpenTarget: Codable, Equatable {
    /// Bring an app forward by bundle id (a session's terminal). With `tty`
    /// (`ttys003`), the window and tab on that terminal device, in terminals
    /// that can be asked for one (`TerminalWindow`).
    case app(bundleId: String, tty: String? = nil)
    /// Bring an app forward by name (another app's notification).
    case appNamed(String)
    /// A tab in the notch, and a sub-view of it where there is one.
    case tab(Tab, pane: String?)

    private enum Keys: String, CodingKey { case kind, bundleId, name, tab, pane, tty }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "app":
            // Anything that is not a terminal device name is dropped.
            let tty = ((try? c.decodeIfPresent(String.self, forKey: .tty)) ?? nil).flatMap {
                TerminalWindow.validTTY($0) ? $0 : nil
            }
            self = .app(bundleId: try c.decode(String.self, forKey: .bundleId), tty: tty)
        case "app_named": self = .appNamed(try c.decode(String.self, forKey: .name))
        case "tab":
            guard let tab = Tab(rawValue: try c.decode(String.self, forKey: .tab)) else {
                throw DecodingError.dataCorruptedError(forKey: .tab, in: c, debugDescription: "unknown tab")
            }
            self = .tab(tab, pane: try c.decodeIfPresent(String.self, forKey: .pane))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown target")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .app(let id, let tty):
            try c.encode("app", forKey: .kind)
            try c.encode(id, forKey: .bundleId)
            try c.encodeIfPresent(tty, forKey: .tty)
        case .appNamed(let n):
            try c.encode("app_named", forKey: .kind)
            try c.encode(n, forKey: .name)
        case .tab(let t, let p):
            try c.encode("tab", forKey: .kind)
            try c.encode(t.rawValue, forKey: .tab)
            try c.encodeIfPresent(p, forKey: .pane)
        }
    }
}

public struct NotificationItem: Codable, Equatable, Identifiable {
    public var id: Int
    public var source: String
    public var title: String
    public var body: String
    public var priority: Priority
    public var group: String?
    public var ttlSecs: Int?
    public var createdMs: Int
    public var read: Bool
    /// What a click opens; nil means it only opens the inbox.
    public var open: OpenTarget?
    /// A button the banner offers.
    public var action: BannerAction?

    public init(
        id: Int, source: String, title: String, body: String, priority: Priority, group: String?,
        ttlSecs: Int?, createdMs: Int, read: Bool, open: OpenTarget? = nil,
        action: BannerAction? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.body = body
        self.priority = priority
        self.group = group
        self.ttlSecs = ttlSecs
        self.createdMs = createdMs
        self.read = read
        self.open = open
        self.action = action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        source = try c.decode(String.self, forKey: .source)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decode(String.self, forKey: .body)
        priority = try c.decode(Priority.self, forKey: .priority)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        ttlSecs = try c.decodeIfPresent(Int.self, forKey: .ttlSecs)
        createdMs = try c.decode(Int.self, forKey: .createdMs)
        read = try c.decode(Bool.self, forKey: .read)
        // A target this shell does not know just means "no target".
        open = (try? c.decodeIfPresent(OpenTarget.self, forKey: .open)) ?? nil
        action = (try? c.decodeIfPresent(BannerAction.self, forKey: .action)) ?? nil
    }
}

public struct InboxView: Codable, Equatable {
    public var banner: NotificationItem?
    public var history: [NotificationItem]
    public var unread: Int
    public var dnd: Bool
}

public struct AgentSession: Codable, Equatable, Identifiable {
    public var id: String
    public var project: String
    public var cwd: String
    public var status: AgentStatus
    public var lastEventMs: Int
    public var lastMessage: String?
    /// Bundle id of the terminal or editor it runs in, when known.
    public var app: String?
    /// The terminal device it runs on (`ttys003`), when known.
    public var tty: String?

    public init(
        id: String, project: String, cwd: String, status: AgentStatus, lastEventMs: Int,
        lastMessage: String? = nil, app: String? = nil, tty: String? = nil
    ) {
        self.id = id
        self.project = project
        self.cwd = cwd
        self.status = status
        self.lastEventMs = lastEventMs
        self.lastMessage = lastMessage
        self.app = app
        self.tty = tty
    }
}

public struct QuestionOption: Codable, Equatable {
    public var label: String
    public var description: String
    public init(label: String, description: String = "") {
        self.label = label
        self.description = description
    }
}

/// One question of Claude Code's `AskUserQuestion`, as the core cleaned it.
public struct AgentQuestion: Codable, Equatable {
    public var header: String
    public var question: String
    public var multiSelect: Bool
    public var options: [QuestionOption]
    public init(header: String, question: String, multiSelect: Bool = false, options: [QuestionOption]) {
        self.header = header
        self.question = question
        self.multiSelect = multiSelect
        self.options = options
    }
}

public struct PermissionRequest: Codable, Equatable, Identifiable {
    public var id: String
    public var sessionId: String
    public var project: String
    public var toolName: String
    public var summary: String
    public var detail: String
    public var truncated: Bool
    public var createdMs: Int
    public var expiresMs: Int
    /// Not empty for a question: the prompt shows choices instead of Allow / Deny.
    public var questions: [AgentQuestion]

    public init(
        id: String, sessionId: String, project: String, toolName: String,
        summary: String, detail: String, truncated: Bool = false,
        createdMs: Int, expiresMs: Int, questions: [AgentQuestion] = []
    ) {
        self.questions = questions
        self.id = id
        self.sessionId = sessionId
        self.project = project
        self.toolName = toolName
        self.summary = summary
        self.detail = detail
        self.truncated = truncated
        self.createdMs = createdMs
        self.expiresMs = expiresMs
    }

    // `truncated` has a serde default on the Rust side, so tolerate its absence.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        project = try c.decode(String.self, forKey: .project)
        toolName = try c.decode(String.self, forKey: .toolName)
        summary = try c.decode(String.self, forKey: .summary)
        detail = try c.decode(String.self, forKey: .detail)
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        createdMs = try c.decode(Int.self, forKey: .createdMs)
        expiresMs = try c.decode(Int.self, forKey: .expiresMs)
        questions = try c.decodeIfPresent([AgentQuestion].self, forKey: .questions) ?? []
    }
}

public struct AgentsView: Codable, Equatable {
    public var sessions: [AgentSession]
    public var pending: [PermissionRequest]
    public var hooksInstalled: Bool?
    /// LiteNotch is Claude Code's status line (the source of usage limits);
    /// nil when not known.
    public var statuslineInstalled: Bool? = nil
    /// Other copies of LiteNotch still registered with Claude Code (a test
    /// build, an old location); each runs on every event as well.
    public var otherCopies: Int? = nil
    /// How many of those no longer exist on disk.
    public var otherCopiesMissing: Int? = nil
    /// Codex and Antigravity; nil from a core that predates them.
    public var connectors: [ConnectorView]? = nil
    /// Steps and last reply by session id, as last read from the
    /// transcript (Claude Code sessions only); in memory only.
    public var activity: [String: SessionActivity]? = nil
}

/// One tool call a session made: `Bash` and its one-line argument.
public struct ActivityStep: Codable, Equatable {
    public var tool: String
    public var text: String
    public var atMs: Int
}

/// What a session did and said last, read from its transcript's tail.
public struct SessionActivity: Codable, Equatable {
    /// Newest first.
    public var steps: [ActivityStep]
    public var reply: String?
    public var replyCut: Bool? = nil
    /// A prompt came after the reply: it is the previous turn's.
    public var replyPrevious: Bool? = nil
    public var lastMs: Int?
    public var readMs: Int
    /// The conversation, oldest first; only while the session's page is open.
    public var history: [HistoryTurn]? = nil
    /// Older messages were left out.
    public var historyCut: Bool? = nil
}

/// One message of a session's conversation, already sanitized by the core.
public struct HistoryTurn: Codable, Equatable {
    public enum Role: String, LenientEnum {
        case user, agent, tool, unknown
        static var unknownCase: Role { .unknown }
        public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
    }
    public var role: Role
    public var text: String
}

/// One of the other agents Settings can connect.
public struct ConnectorView: Codable, Equatable, Identifiable {
    /// `codex` or `antigravity`: what the connector commands take.
    public var agent: String
    public var name: String
    /// Its configuration folder exists, so it is probably installed.
    public var present: Bool
    /// LiteNotch is registered with it; nil when its file cannot be read.
    public var installed: Bool?
    /// Allow / Deny works from the notch; otherwise it only shows activity.
    public var approvals: Bool
    public var id: String { agent }
}

public struct RateWindow: Codable, Equatable {
    public var usedPct: Double
    public var resetsAtMs: Int?
}

public struct TokenTotals: Codable, Equatable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var messages: Int
}

public struct UsageSnapshot: Codable, Equatable {
    public var fiveHour: RateWindow?
    public var sevenDay: RateWindow?
    public var sessionCostUsd: Double?
    public var contextPct: Double?
    public var model: String?
    public var updatedMs: Int
    public var today: TokenTotals
    /// Seven days, oldest first, the last one is today.
    public var week: [UsageDay]
    /// Today, largest first, at most eight of each.
    public var models: [UsageShare]
    public var projects: [UsageShare]
    /// The same over the seven days.
    public var weekModels: [UsageShare] = []
    public var weekProjects: [UsageShare] = []
    /// Thirty days, oldest first, the last one is today; empty when none has any use.
    public var month: [UsageDay] = []
    /// Models and projects over the thirty days.
    public var monthModels: [UsageShare] = []
    public var monthProjects: [UsageShare] = []
    /// One plain sentence; may be empty.
    public var summary: String
    /// Codex's own limits, read from its session logs; nil until found.
    public var codex: AgentLimits? = nil
    /// Antigravity's limits per model group; nil until read.
    public var antigravity: GroupedLimits? = nil
    /// Each Claude.ai account's limits, in the order of the settings.
    public var web: [WebUsage] = []
    /// Claude Code's login read from Anthropic's usage endpoint, when on.
    public var oauth: WebUsage? = nil
}

/// One Claude.ai account's limits as last read (`usage::WebUsage`).
public struct WebUsage: Codable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var fiveHour: RateWindow?
    public var sevenDay: RateWindow?
    public var updatedMs: Int
    public var error: String?
}

/// Another agent's usage limits (today only Codex reports them).
public struct AgentLimits: Codable, Equatable {
    public var primary: LimitWindow?
    public var secondary: LimitWindow?
    public var updatedMs: Int
}

/// Antigravity's limits: models in a group share a 5-hour and a weekly one.
public struct GroupedLimits: Codable, Equatable {
    public var groups: [QuotaGroup]
    public var updatedMs: Int
}

public struct QuotaGroup: Codable, Equatable {
    /// "Gemini", "Claude and GPT".
    public var name: String
    public var primary: LimitWindow?
    public var secondary: LimitWindow?

    /// Its windows, shortest first.
    var windows: [LimitWindow] { [primary, secondary].compactMap { $0 } }
}

/// One limit window with its length, since Codex names none.
public struct LimitWindow: Codable, Equatable {
    public var usedPct: Double
    public var windowMins: Int
    public var resetsAtMs: Int?
}

/// One day's total; `tokens` is input + output.
public struct UsageDay: Codable, Equatable {
    public var dayStartMs: Int
    public var tokens: Int
    public var messages: Int
    /// Estimated at API list prices, in millionths of a dollar.
    public var costMicros: Int = 0
    /// Agents with any use that day, Claude, Codex, Antigravity in that order.
    public var agents: [AgentDay] = []

    public init(dayStartMs: Int, tokens: Int, messages: Int, costMicros: Int = 0, agents: [AgentDay] = []) {
        (self.dayStartMs, self.tokens, self.messages, self.costMicros, self.agents) =
            (dayStartMs, tokens, messages, costMicros, agents)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayStartMs = try c.decode(Int.self, forKey: .dayStartMs)
        tokens = try c.decode(Int.self, forKey: .tokens)
        messages = try c.decode(Int.self, forKey: .messages)
        costMicros = (try? c.decodeIfPresent(Int.self, forKey: .costMicros)) ?? 0
        agents = (try? c.decodeIfPresent([AgentDay].self, forKey: .agents)) ?? []
    }
}

/// Which agent a share of usage came from (`usage::UsageAgent`).
public enum UsageAgent: String, Codable, CaseIterable {
    case claude, codex, antigravity
}

public struct AgentDay: Codable, Equatable {
    public var agent: UsageAgent
    public var tokens: Int
    public var costMicros: Int
}

public struct UsageShare: Codable, Equatable {
    public var name: String
    public var tokens: Int
    public var costMicros: Int = 0

    public init(name: String, tokens: Int, costMicros: Int = 0) {
        (self.name, self.tokens, self.costMicros) = (name, tokens, costMicros)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        tokens = try c.decode(Int.self, forKey: .tokens)
        costMicros = (try? c.decodeIfPresent(Int.self, forKey: .costMicros)) ?? 0
    }
}

extension UsageSnapshot {
    // The breakdown fields are newer than the rest and decode leniently:
    // missing or malformed values become empty instead of failing the view model.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fiveHour = try c.decodeIfPresent(RateWindow.self, forKey: .fiveHour)
        sevenDay = try c.decodeIfPresent(RateWindow.self, forKey: .sevenDay)
        sessionCostUsd = try c.decodeIfPresent(Double.self, forKey: .sessionCostUsd)
        contextPct = try c.decodeIfPresent(Double.self, forKey: .contextPct)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        updatedMs = try c.decode(Int.self, forKey: .updatedMs)
        today = try c.decode(TokenTotals.self, forKey: .today)
        week = (try? c.decodeIfPresent([UsageDay].self, forKey: .week)) ?? []
        models = (try? c.decodeIfPresent([UsageShare].self, forKey: .models)) ?? []
        projects = (try? c.decodeIfPresent([UsageShare].self, forKey: .projects)) ?? []
        weekModels = (try? c.decodeIfPresent([UsageShare].self, forKey: .weekModels)) ?? []
        weekProjects = (try? c.decodeIfPresent([UsageShare].self, forKey: .weekProjects)) ?? []
        month = (try? c.decodeIfPresent([UsageDay].self, forKey: .month)) ?? []
        monthModels = (try? c.decodeIfPresent([UsageShare].self, forKey: .monthModels)) ?? []
        monthProjects = (try? c.decodeIfPresent([UsageShare].self, forKey: .monthProjects)) ?? []
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        codex = try? c.decodeIfPresent(AgentLimits.self, forKey: .codex)
        antigravity = try? c.decodeIfPresent(GroupedLimits.self, forKey: .antigravity)
        web = (try? c.decodeIfPresent([WebUsage].self, forKey: .web)) ?? []
        oauth = try? c.decodeIfPresent(WebUsage.self, forKey: .oauth)
    }
}

public struct CaffeineView: Codable, Equatable {
    public var mode: AwakeMode
    public var lid: LidState
    public var untilMs: Int?
    public var guardText: String?

    enum CodingKeys: String, CodingKey {
        case mode, lid, untilMs
        case guardText = "guard"
    }
}

// MARK: - Meeting

public enum MeetingRunState: String, LenientEnum {
    case stopped, running, paused, finished, unknown
    static var unknownCase: MeetingRunState { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public enum MeetingItemState: String, LenientEnum {
    case pending, running, done, unknown
    static var unknownCase: MeetingItemState { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public struct MeetingItem: Codable, Equatable {
    public var name: String
    public var plannedSecs: Int
    /// Excludes the live stretch of a running item.
    public var elapsedSecs: Int
    public var state: MeetingItemState

    public init(name: String, plannedSecs: Int, elapsedSecs: Int = 0, state: MeetingItemState = .pending) {
        self.name = name
        self.plannedSecs = plannedSecs
        self.elapsedSecs = elapsedSecs
        self.state = state
    }
}

public struct MeetingPreset: Codable, Equatable {
    public var id: String
    public var title: String
}

public enum TimerRunState: String, LenientEnum {
    case stopped, running, paused, done, unknown
    static var unknownCase: TimerRunState { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// One upcoming (or running) calendar event.
public struct CalendarEvent: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var calendar: String
    /// The calendar's colour, `#RRGGBB`.
    public var color: String?
    public var location: String
    /// A whole day: listed in the Calendar tab only.
    public var allDay: Bool

    public init(
        id: String, title: String, startMs: Int, endMs: Int, calendar: String = "",
        color: String? = nil, location: String = "", allDay: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startMs = startMs
        self.endMs = endMs
        self.calendar = calendar
        self.color = color
        self.location = location
        self.allDay = allDay
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, startMs, endMs, calendar, color, location, allDay
    }

    /// `all_day` may be missing (a core from before it).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), title: try c.decode(String.self, forKey: .title),
            startMs: try c.decode(Int.self, forKey: .startMs), endMs: try c.decode(Int.self, forKey: .endMs),
            calendar: try c.decodeIfPresent(String.self, forKey: .calendar) ?? "",
            color: try c.decodeIfPresent(String.self, forKey: .color),
            location: try c.decodeIfPresent(String.self, forKey: .location) ?? "",
            allDay: try c.decodeIfPresent(Bool.self, forKey: .allDay) ?? false)
    }
}

public struct CalendarView: Codable, Equatable {
    /// Soonest first; may still hold one that ended since it was sent.
    public var events: [CalendarEvent]
    /// The event the Calendar tab shows in full, sanitized by the core.
    public var detail: EventDetail? = nil
    /// The days the Calendar tab is browsing, while it is open.
    public var range: CalendarRange? = nil
    public static let empty = CalendarView(events: [])

    /// The events still to come or running at `nowMs`.
    public func upcoming(nowMs: Int) -> [CalendarEvent] { events.filter { $0.endMs > nowMs } }

    /// The event to show at `nowMs`: the first that has not ended.
    public func current(nowMs: Int) -> CalendarEvent? { events.first { $0.endMs > nowMs } }
    /// How many more follow it.
    public func later(nowMs: Int) -> Int { max(0, events.filter { $0.endMs > nowMs }.count - 1) }
}

/// Every event of a span of days, ended ones too, sanitized by the core.
public struct CalendarRange: Codable, Equatable {
    public var fromMs: Int
    public var toMs: Int
    public var events: [CalendarEvent]
    /// More than the core keeps: the latest were left out.
    public var truncated = false

    public init(fromMs: Int, toMs: Int, events: [CalendarEvent], truncated: Bool = false) {
        self.fromMs = fromMs
        self.toMs = toMs
        self.events = events
        self.truncated = truncated
    }
}

extension CalendarEvent {
    /// One occurrence of one event: `<start>-<id>`, as in a calendar notice's pane.
    public var key: String { "\(startMs)-\(id)" }
}

/// An attendee's answer to the invitation.
public enum AttendeeStatus: String, LenientEnum, CaseIterable {
    case accepted, declined, tentative, pending, unknown
    static var unknownCase: AttendeeStatus { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

public struct Attendee: Codable, Equatable {
    public var name: String
    public var status: AttendeeStatus
    /// This attendee is the user.
    public var me: Bool
}

/// One event in full: everything the Calendar tab's event page shows. The
/// text is the invitation's, sanitized and capped by the core.
public struct EventDetail: Codable, Equatable {
    public var id: String
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var calendar: String
    public var color: String?
    public var location: String
    /// Several lines; shown, never interpreted.
    public var notes: String
    public var notesTruncated: Bool
    /// Shown as text and copied on request; never opened.
    public var url: String
    public var organizer: String
    public var attendees: [Attendee]
    public var attendeesMore: Int
    public var recurring: Bool
    /// The calendar allows changes and the event is not someone else's invitation.
    public var canEdit: Bool

    public var key: String { "\(startMs)-\(id)" }
}

/// The plain countdown timer.
public struct CountdownView: Codable, Equatable {
    public var durationSecs: Int
    public var runState: TimerRunState
    /// Only while running.
    public var endsAtMs: Int?
    /// Time left when not running.
    public var remainingSecs: Int
    public var presets: [Int]

    public static let empty = CountdownView(
        durationSecs: 300, runState: .stopped, endsAtMs: nil,
        remainingSecs: 300, presets: [60, 180, 300, 600, 900, 1800])

    public init(durationSecs: Int, runState: TimerRunState, endsAtMs: Int?, remainingSecs: Int, presets: [Int]) {
        self.durationSecs = durationSecs
        self.runState = runState
        self.endsAtMs = endsAtMs
        self.remainingSecs = remainingSecs
        self.presets = presets
    }

    public var isActive: Bool { runState == .running || runState == .paused }
}

public struct MeetingView: Codable, Equatable {
    public var title: String
    public var items: [MeetingItem]
    public var current: Int?
    public var runState: MeetingRunState
    /// Planned end of the current item, only while running; may be past.
    public var endsAtMs: Int?
    /// Only while running.
    public var runningSinceMs: Int?
    /// The current item's planned time left when not running; negative when over.
    public var remainingSecs: Int
    public var totalPlannedSecs: Int
    /// Excludes the live stretch.
    public var totalElapsedSecs: Int
    public var presets: [MeetingPreset]

    public static let empty = MeetingView(
        title: "", items: [], current: nil, runState: .stopped,
        endsAtMs: nil, runningSinceMs: nil, remainingSecs: 0,
        totalPlannedSecs: 0, totalElapsedSecs: 0, presets: [])

    public init(
        title: String, items: [MeetingItem], current: Int?, runState: MeetingRunState,
        endsAtMs: Int?, runningSinceMs: Int?, remainingSecs: Int, totalPlannedSecs: Int,
        totalElapsedSecs: Int, presets: [MeetingPreset]
    ) {
        self.title = title
        self.items = items
        self.current = current
        self.runState = runState
        self.endsAtMs = endsAtMs
        self.runningSinceMs = runningSinceMs
        self.remainingSecs = remainingSecs
        self.totalPlannedSecs = totalPlannedSecs
        self.totalElapsedSecs = totalElapsedSecs
        self.presets = presets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        items = (try? c.decodeIfPresent([MeetingItem].self, forKey: .items)) ?? []
        current = (try? c.decodeIfPresent(Int.self, forKey: .current)) ?? nil
        runState = (try? c.decodeIfPresent(MeetingRunState.self, forKey: .runState)) ?? .stopped
        endsAtMs = (try? c.decodeIfPresent(Int.self, forKey: .endsAtMs)) ?? nil
        runningSinceMs = (try? c.decodeIfPresent(Int.self, forKey: .runningSinceMs)) ?? nil
        remainingSecs = (try? c.decodeIfPresent(Int.self, forKey: .remainingSecs)) ?? 0
        totalPlannedSecs = (try? c.decodeIfPresent(Int.self, forKey: .totalPlannedSecs)) ?? 0
        totalElapsedSecs = (try? c.decodeIfPresent(Int.self, forKey: .totalElapsedSecs)) ?? 0
        presets = (try? c.decodeIfPresent([MeetingPreset].self, forKey: .presets)) ?? []
    }
}

public struct FeatureCount: Codable, Equatable {
    public var feature: String
    public var count: Int
}

/// Where the check for a newer version stands (`update.status`).
public enum UpdateStatus: String, LenientEnum, CaseIterable {
    case idle, checking, available, failed, unknown
    case upToDate = "up_to_date"
    static var unknownCase: UpdateStatus { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// Which stream of releases this build follows (`update.channel`): a plain
/// version is stable, one with a label (`-beta`) is beta.
public enum UpdateChannel: String, LenientEnum, CaseIterable {
    case stable, beta, unknown
    static var unknownCase: UpdateChannel { .unknown }
    public init(from decoder: Decoder) throws { self = try decodeLenient(decoder) }
}

/// This build's version and what the last check found (`update`).
public struct UpdateView: Codable, Equatable {
    public var current: String
    public var status: UpdateStatus
    /// The newest version, when `available`.
    public var latest: String?
    /// Its release page, when `available`.
    public var url: String?
    public var checkedMs: Int?
    /// What to run to update a Homebrew install (fixed text from the core).
    public var command: String
    /// The channel this build follows; nil from a core that predates channels.
    public var channel: UpdateChannel? = nil

    public static let none = UpdateView(
        current: "", status: .idle, latest: nil, url: nil,
        checkedMs: nil, command: "")
}

/// What one closed notch shows (`state::CompactPair`).
public struct CompactPair: Codable, Equatable {
    public var compact: CompactView
    public var compactSecondary: CompactView?
}

public struct ViewModel: Codable, Equatable {
    public var compact: CompactView
    /// A second running activity shown beside `compact`.
    public var compactSecondary: CompactView?
    /// While `compact` is the usage gauges: what the other displays show.
    public var compactElsewhere: CompactPair? = nil
    /// An agent is waiting for the user: the closed notch shows a dot.
    public var waiting: Bool
    /// Sessions waiting, when more than one and `notch.waiting_count` is on.
    public var waitingCount: Int = 0
    public var attention: Bool
    public var pomodoro: PomodoroView
    public var media: MediaView?
    public var clipboard: ClipboardView
    public var inbox: InboxView
    public var agents: AgentsView
    public var usage: UsageSnapshot
    public var caffeine: CaffeineView
    public var meeting: MeetingView
    public var timer: CountdownView
    public var calendar: CalendarView
    /// Today's office hours, on a working day with day progress on.
    public var day: DayView? = nil
    /// The water and stretch gauges, while either is on.
    public var body: BodyView? = nil
    /// The user's own numbers, while wellness is on.
    public var wellness: WellnessView? = nil
    /// Days of wellness history kept, on or off.
    public var wellnessKept: Int = 0
    /// Colours picked from the screen, newest first.
    public var colors: [String]
    public var analytics: [FeatureCount]
    /// This build's version and the state of the check for a newer one.
    public var update: UpdateView = .none
    /// Only while the Music page's lyrics view is on screen.
    public var lyrics: LyricsView? = nil
    public var settings: Settings
}

/// The lyrics view's state (`lyrics::LyricsView`).
public struct LyricsView: Codable, Equatable {
    public enum State: String, Codable, CaseIterable {
        case off, noTrack = "no_track", loading, notFound = "not_found", failed, instrumental, synced, plain
    }
    public struct Line: Equatable {
        /// When it is sung; nil for plain lyrics.
        public var atMs: Int?
        public var text: String
        /// Word by word times (enhanced LRC); empty for a plain line.
        public var words: [Word] = []
    }
    public struct Word: Codable, Equatable {
        public var atMs: Int
        public var text: String
    }
    public var state: State
    public var lines: [Line] = []

    private struct Synced: Codable { var atMs: Int; var text: String; var words: [Word]? }
    enum CodingKeys: String, CodingKey { case state, lines }

    public init(state: State, lines: [Line] = []) {
        self.state = state
        self.lines = lines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try c.decode(State.self, forKey: .state)
        if let synced = try? c.decode([Synced].self, forKey: .lines) {
            lines = synced.map { Line(atMs: $0.atMs, text: $0.text, words: $0.words ?? []) }
        } else {
            lines = ((try? c.decode([String].self, forKey: .lines)) ?? []).map { Line(atMs: nil, text: $0) }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(state, forKey: .state)
        if state == .synced {
            try c.encode(lines.map { Synced(atMs: $0.atMs ?? 0, text: $0.text, words: $0.words.isEmpty ? nil : $0.words) }, forKey: .lines)
        } else if state == .plain {
            try c.encode(lines.map(\.text), forKey: .lines)
        }
    }
}

/// One number per day over 14 days, oldest first, today last. nil is a day
/// without data, never 0.
public struct WellnessSeries: Codable, Equatable {
    public var metric: String
    public var values: [Double?]
}

public enum WellnessPresence: String, Codable, CaseIterable {
    /// `unknown`: LiteNotch was not running.
    case here, away, unknown
    public init(from decoder: Decoder) throws {
        self = WellnessPresence(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// From `atMs` until the next point the user was `state`. Wander's level is a
/// straight line between two points; after the last one it is the live gauge.
public struct WellnessPresencePoint: Codable, Equatable {
    public var atMs: Int
    public var state: WellnessPresence
    /// 0 to 100.
    public var levelPct: Int?
}

public struct WellnessView: Codable, Equatable {
    /// When today began (03:00).
    public var dayMs: Int
    /// Counted up to `screenSinceMs`; while that is set, the time since adds on.
    public var screenMs: Int
    public var screenSinceMs: Int?
    /// Today's times here and away; empty while wander is off.
    public var presence: [WellnessPresencePoint]
    public var series: [WellnessSeries]
}

extension ViewModel {
    // `meeting` and `colors` are newer than the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        compact = try c.decode(CompactView.self, forKey: .compact)
        compactSecondary = try? c.decodeIfPresent(CompactView.self, forKey: .compactSecondary)
        compactElsewhere = try? c.decodeIfPresent(CompactPair.self, forKey: .compactElsewhere)
        waiting = (try? c.decodeIfPresent(Bool.self, forKey: .waiting)) ?? false
        waitingCount = (try? c.decodeIfPresent(Int.self, forKey: .waitingCount)) ?? 0
        attention = try c.decode(Bool.self, forKey: .attention)
        pomodoro = try c.decode(PomodoroView.self, forKey: .pomodoro)
        media = try c.decodeIfPresent(MediaView.self, forKey: .media)
        clipboard = try c.decode(ClipboardView.self, forKey: .clipboard)
        inbox = try c.decode(InboxView.self, forKey: .inbox)
        agents = try c.decode(AgentsView.self, forKey: .agents)
        usage = try c.decode(UsageSnapshot.self, forKey: .usage)
        caffeine = try c.decode(CaffeineView.self, forKey: .caffeine)
        meeting = (try? c.decodeIfPresent(MeetingView.self, forKey: .meeting)) ?? .empty
        timer = (try? c.decodeIfPresent(CountdownView.self, forKey: .timer)) ?? .empty
        calendar = (try? c.decodeIfPresent(CalendarView.self, forKey: .calendar)) ?? .empty
        day = try? c.decodeIfPresent(DayView.self, forKey: .day)
        body = try? c.decodeIfPresent(BodyView.self, forKey: .body)
        wellness = try? c.decodeIfPresent(WellnessView.self, forKey: .wellness)
        wellnessKept = (try? c.decodeIfPresent(Int.self, forKey: .wellnessKept)) ?? 0
        colors = (try? c.decodeIfPresent([String].self, forKey: .colors)) ?? []
        analytics = try c.decode([FeatureCount].self, forKey: .analytics)
        update = (try? c.decodeIfPresent(UpdateView.self, forKey: .update)) ?? .none
        lyrics = try? c.decodeIfPresent(LyricsView.self, forKey: .lyrics)
        settings = try c.decode(Settings.self, forKey: .settings)
    }
}

extension ViewModel {
    public static func decode(_ data: Data) throws -> ViewModel {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(ViewModel.self, from: data)
    }
}

extension BarToggle {
    var title: String {
        switch self {
        case .keepAwake: return "Keep awake"
        case .focus: return "Focus"
        }
    }

    var symbol: String {
        switch self {
        case .keepAwake: return "cup.and.heat.waves"
        case .focus: return ClosedActivityView.focusSymbol
        }
    }
}
