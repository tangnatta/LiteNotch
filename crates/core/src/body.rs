//! Water and stretch: two gauges that run down with screen time and are
//! filled again by hand. They replace the Move reminder: when one runs
//! empty the closed notch says so once (a Move peek), then it stays empty
//! and quiet until the user fills it.
//!
//! A gauge is a countdown that can be refilled, so the view model carries
//! when it will be empty (`empty_at_ms`), not a percentage: the shell draws
//! the level itself and nothing here changes by the second. While the user
//! is away (screen locked, Mac asleep, lid shut) it stands still.
//!
//! Water is counted in millilitres, the level shown in percent. The tank
//! holds `TANK_ML`, two cups. A cup is `CUP_ML`, and one drunk soon after
//! the last counts less, down to `SIP_ML` right after it (`water_gain`):
//! drinking little and often is gentler than a lot at once (the kidneys
//! clear about 0.8 to 1 L an hour; spread-out drinks are kept better,
//! though the evidence is small). At 250 ml an hour, about 2 L over a
//! working day (EFSA, the US National Academies, NHS 6 to 8 glasses), the
//! tank empties in about 90 minutes.
//!
//! Stretching is one tap per movement, a third of the gauge each
//! (`STRETCH_REPS`), so a short break of two or three moves fills it. A
//! stretch is held 10 to 30 s and repeated 2 to 4 times (ACSM's
//! guidelines, 2021), and the break itself does most of the good (a NIOSH
//! study of data-entry work: extra breaks eased discomfort, stretching
//! added little), so many quick taps would only ask for clicking. Ten taps
//! of 10 % each were tried first and felt like too many. There is no goal
//! for the day and nothing counts against the user: an empty gauge only
//! means it is a good moment.
//!
//! Wander (Dec 2026) is the third gauge and runs the
//! other way: it empties with screen time like the others, but nothing
//! fills it by hand. Time away from the screen fills it, a full tank per
//! `WANDER_FILL_MINS`, worked out once when the user comes back (empty
//! time as creative fuel; the evidence is in CLAUDE.md). Nothing ticks
//! while away.

use serde::{Deserialize, Serialize};

/// A full water gauge: two cups.
pub const TANK_ML: u32 = 400;
/// A cup drunk at least `CUP_SPACING_MS` after the last one.
pub const CUP_ML: u32 = 200;
/// A cup drunk right after the last one counts as a sip.
pub const SIP_ML: u32 = 50;
/// How long after a cup the next one counts whole again.
pub const CUP_SPACING_MS: u64 = 15 * 60_000;
/// Below this a gauge says so once (as when it runs empty), so there is a
/// little warning before it is empty. Filling it above re-arms it.
pub const LOW_PCT: u32 = 20;
/// Stretching movements that fill an empty gauge; each tap is one of them.
pub const STRETCH_REPS: u32 = 3;
/// Where a gauge starts when turned on: half, so the first drink or stretch
/// already shows. A restart keeps the level (`SavedBody`).
pub const START_PCT: u32 = 50;

/// Screen time from full to empty, in minutes, when on.
pub const MIN_MINS: u32 = 5;
pub const MAX_MINS: u32 = 180;

/// Wander: screen time from full to empty, and time away that fills it.
/// A first guess to tune, not evidence.
pub const WANDER_MINS: u32 = 120;
pub const WANDER_FILL_MINS: u32 = 25;
/// A return that filled less than this says nothing.
pub const WANDER_SAY_PCT: u32 = 5;

/// Which gauges Home's big card shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum BodyShow {
    /// Water and stretch side by side.
    #[default]
    Both,
    /// Water only, across the whole card.
    Water,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct BodyConfig {
    /// Screen time from full to empty; 0 is off (the default).
    pub water_mins: u32,
    pub stretch_mins: u32,
    pub show: BodyShow,
    /// The wander gauge, off by default.
    pub wander: bool,
}

impl Default for BodyConfig {
    fn default() -> Self {
        Self {
            water_mins: 0,
            stretch_mins: 0,
            show: BodyShow::Both,
            wander: false,
        }
    }
}

impl BodyConfig {
    pub fn normalized(self) -> Self {
        let on = |mins: u32| {
            if mins == 0 {
                0
            } else {
                mins.clamp(MIN_MINS, MAX_MINS)
            }
        };
        Self {
            water_mins: on(self.water_mins),
            stretch_mins: on(self.stretch_mins),
            ..self
        }
    }

    /// Settings saved when there was one Move reminder: it covered water
    /// and stretching, so both gauges take its interval.
    pub fn from_move(move_mins: u32) -> Self {
        Self {
            water_mins: move_mins,
            stretch_mins: move_mins,
            ..Self::default()
        }
        .normalized()
    }
}

/// What one cup counts for, in ml, by how long ago the last one was:
/// from `SIP_ML` right after it up to `CUP_ML`, in steps of 10 ml.
pub fn water_gain(since_last_ms: Option<u64>) -> u32 {
    let Some(gap) = since_last_ms else {
        return CUP_ML;
    };
    let gap = gap.min(CUP_SPACING_MS);
    let ml = u64::from(SIP_ML) + u64::from(CUP_ML - SIP_ML) * gap / CUP_SPACING_MS;
    ((ml + 5) / 10 * 10) as u32
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Which {
    Water,
    Stretch,
    Wander,
}

/// One gauge.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Gauge {
    span_ms: u64,
    /// Screen time left at `since`, or now when not counting.
    left_ms: u64,
    /// Counting down since then; `None` while the user is away.
    since: Option<u64>,
    /// The last time it was filled, and by how much (ml for water, percent
    /// for stretch).
    last: Option<(u64, u32)>,
    /// Fills while away (wander): since when the user has been away, and
    /// what the last return added, in percent, until taken.
    fills_away: bool,
    away_from: Option<u64>,
    gained: Option<u32>,
}

impl Gauge {
    fn start(span_ms: u64) -> Self {
        Self {
            span_ms,
            left_ms: span_ms * u64::from(START_PCT) / 100,
            since: None,
            last: None,
            fills_away: false,
            away_from: None,
            gained: None,
        }
    }

    fn filling(span_ms: u64) -> Self {
        Self {
            fills_away: true,
            ..Self::start(span_ms)
        }
    }

    fn left(&self, now: u64) -> u64 {
        match self.since {
            Some(s) => self.left_ms.saturating_sub(now.saturating_sub(s)),
            None => self.left_ms,
        }
    }

    /// Brings it to `now`, counting or not. Returns when it ran empty if
    /// that happened since the last call.
    ///
    /// While it keeps counting nothing is written: the view model would
    /// change on every settle (the pasteboard poll runs twice a second)
    /// and the shell would redraw the panel each time.
    fn sync(&mut self, counting: bool, now: u64) -> Option<u64> {
        let mut said = None;
        if let Some(s) = self.since {
            let low = self.low_ms();
            let left = self.left(now);
            if self.left_ms > 0 && left == 0 {
                said = Some(s.saturating_add(self.left_ms));
                self.rebase(now);
            } else if self.left_ms > low && left <= low {
                // Rebased, so it is said once per fall past the mark.
                said = Some(s.saturating_add(self.left_ms - low));
                self.rebase(now);
            }
        }
        if counting != self.since.is_some() {
            self.rebase(now);
            if self.fills_away {
                if !counting {
                    self.away_from = Some(now);
                } else if let Some(from) = self.away_from.take() {
                    self.fill_for(now.saturating_sub(from));
                }
            }
            self.since = counting.then_some(now);
        }
        said
    }

    /// Time away adds a full tank per `WANDER_FILL_MINS`, up to full.
    fn fill_for(&mut self, away_ms: u64) {
        let fill_ms = u128::from(WANDER_FILL_MINS) * 60_000;
        let more = u128::from(away_ms) * u128::from(self.span_ms) / fill_ms;
        let before = self.left_ms;
        self.left_ms = (u128::from(before) + more).min(u128::from(self.span_ms)) as u64;
        let pct = ((self.left_ms - before) * 100 + self.span_ms / 2) / self.span_ms.max(1);
        self.gained = Some(pct as u32);
    }

    /// Time left at `LOW_PCT`.
    fn low_ms(&self) -> u64 {
        self.span_ms * u64::from(LOW_PCT) / 100
    }

    /// When `sync` has something to say: falling past `LOW_PCT`, or empty.
    fn wake(&self) -> Option<u64> {
        let s = self.since?;
        let low = self.low_ms();
        match self.left_ms {
            0 => None,
            l if l > low => Some(s.saturating_add(l - low)),
            l => Some(s.saturating_add(l)),
        }
    }

    /// Makes `left_ms` the time left at `now`.
    fn rebase(&mut self, now: u64) {
        self.left_ms = self.left(now);
        self.since = self.since.map(|_| now);
    }

    fn deadline(&self) -> Option<u64> {
        let s = self.since?;
        (self.left_ms > 0).then(|| s.saturating_add(self.left_ms))
    }

    /// The same share of a new span.
    fn respan(&mut self, span_ms: u64, now: u64) {
        if span_ms == self.span_ms {
            return;
        }
        self.rebase(now);
        if self.span_ms > 0 {
            self.left_ms =
                (u128::from(self.left_ms) * u128::from(span_ms) / u128::from(self.span_ms)) as u64;
        }
        self.span_ms = span_ms;
    }

    /// Adds `amount` out of `whole` (ml of `TANK_ML`, or percent of 100)
    /// at `now`.
    fn add(&mut self, amount: u32, whole: u32, now: u64) {
        self.rebase(now);
        // Rounded up, so three thirds fill the gauge to the last millisecond.
        let more = (self.span_ms * u64::from(amount)).div_ceil(u64::from(whole.max(1)));
        self.left_ms = self.left_ms.saturating_add(more).min(self.span_ms);
        self.last = Some((now, amount));
    }

    fn view(&self, which: Which) -> GaugeView {
        let label = |amount: u32| match which {
            Which::Water => format!("+{amount} ml"),
            Which::Stretch | Which::Wander => "+1".to_string(),
        };
        GaugeView {
            span_ms: self.span_ms,
            left_ms: self.left_ms,
            empty_at_ms: self.deadline(),
            last_ms: self.last.map(|(at, _)| at),
            last_label: self.last.map(|(_, amount)| label(amount)),
        }
    }
}

pub const WATER_TITLE: &str = "Water";
pub const STRETCH_TITLE: &str = "Stretch";
pub const WANDER_TITLE: &str = "Wander";

/// The gauge the closed notch shows (`Body::first_empty`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Closed {
    pub title: &'static str,
    pub span_ms: u64,
    left_ms: u64,
    /// Set while counting.
    pub empty_at_ms: Option<u64>,
    since: Option<u64>,
}

impl Closed {
    /// The level in whole percent, when standing still.
    pub fn percent(&self) -> u64 {
        (self.left_ms * 100 + self.span_ms / 2) / self.span_ms.max(1)
    }
}

/// One gauge as the shell draws it. While counting, the level is
/// `(empty_at_ms − now) / span_ms`; otherwise `left_ms / span_ms`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GaugeView {
    pub span_ms: u64,
    pub left_ms: u64,
    pub empty_at_ms: Option<u64>,
    /// When it was last filled, for "20m ago".
    pub last_ms: Option<u64>,
    /// What floats up from the button when it was filled: "+200 ml",
    /// "+50 ml" … for water, "+1" for stretch.
    pub last_label: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BodyView {
    pub water: Option<GaugeView>,
    pub stretch: Option<GaugeView>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wander: Option<GaugeView>,
}

/// A gauge's level in the saved file. How long LiteNotch was closed says
/// nothing about where the user was, so the level stands still meanwhile.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SavedGauge {
    left_ms: u64,
    last: Option<(u64, u32)>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SavedBody {
    water: Option<SavedGauge>,
    stretch: Option<SavedGauge>,
    wander: Option<SavedGauge>,
}

/// The gauges.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Body {
    /// The last `sync`: levels are known up to then.
    seen: u64,
    water: Option<Gauge>,
    stretch: Option<Gauge>,
    wander: Option<Gauge>,
}

fn span(mins: u32) -> Option<u64> {
    (mins > 0).then(|| u64::from(mins) * 60_000)
}

impl Body {
    /// The levels to save; `None` while every gauge is off.
    pub fn saved(&self) -> Option<SavedBody> {
        let save = |g: Option<Gauge>| {
            g.map(|g| SavedGauge {
                left_ms: g.left(self.seen),
                last: g.last,
            })
        };
        self.view().map(|_| SavedBody {
            water: save(self.water),
            stretch: save(self.stretch),
            wander: save(self.wander),
        })
    }

    /// Puts saved levels back into the gauges that are on, before the first
    /// `sync`.
    pub fn restore(&mut self, saved: SavedBody) {
        for (gauge, s) in [
            (&mut self.water, saved.water),
            (&mut self.stretch, saved.stretch),
            (&mut self.wander, saved.wander),
        ] {
            if let (Some(g), Some(s)) = (gauge, s) {
                g.left_ms = s.left_ms.min(g.span_ms);
                g.last = s.last;
            }
        }
    }

    /// Takes new settings at `now`: a gauge turned on starts at half, one whose
    /// interval changed keeps its level, one turned off is gone.
    pub fn set_config(&mut self, cfg: &BodyConfig, counting: bool, now: u64) {
        let wander = if cfg.wander { WANDER_MINS } else { 0 };
        for (gauge, mins, fills) in [
            (&mut self.water, cfg.water_mins, false),
            (&mut self.stretch, cfg.stretch_mins, false),
            (&mut self.wander, wander, true),
        ] {
            *gauge = match (gauge.take(), span(mins)) {
                (_, None) => None,
                (None, Some(s)) if fills => Some(Gauge::filling(s)),
                (None, Some(s)) => Some(Gauge::start(s)),
                (Some(mut g), Some(s)) => {
                    g.sync(counting, now);
                    g.respan(s, now);
                    Some(g)
                }
            };
            if let Some(g) = gauge {
                g.sync(counting, now);
            }
        }
    }

    /// Still at or below `LOW_PCT`: a mark held through a meeting is still worth saying.
    pub fn is_low(&self, which: Which, now: u64) -> bool {
        let g = match which {
            Which::Water => self.water,
            Which::Stretch => self.stretch,
            Which::Wander => self.wander,
        };
        g.is_some_and(|g| g.left(now) <= g.low_ms())
    }

    /// Brings both to `now`. Returns the gauges that fell past `LOW_PCT` or
    /// ran empty since the last call, with when.
    pub fn sync(&mut self, counting: bool, now: u64) -> Vec<(Which, u64)> {
        self.seen = now;
        let mut out = Vec::new();
        for (which, gauge) in [
            (Which::Water, &mut self.water),
            (Which::Stretch, &mut self.stretch),
            (Which::Wander, &mut self.wander),
        ] {
            if let Some(at) = gauge.as_mut().and_then(|g| g.sync(counting, now)) {
                out.push((which, at));
            }
        }
        out
    }

    /// Wander's level at `now`, 0 to 100, for Wellness; `None` while it is off.
    pub fn wander_pct(&self, now: u64) -> Option<u8> {
        let g = self.wander.as_ref()?;
        Some(((g.left(now) * 100 + g.span_ms / 2) / g.span_ms.max(1)).min(100) as u8)
    }

    /// What wander gained on the user's last return, in percent, once.
    pub fn take_wander_gain(&mut self) -> Option<u32> {
        self.wander.as_mut()?.gained.take()
    }

    /// A cup of water. Returns what it counted for in ml, or `None` when water is
    /// off.
    pub fn drink(&mut self, counting: bool, now: u64) -> Option<u32> {
        let g = self.water.as_mut()?;
        g.sync(counting, now);
        let gain = water_gain(g.last.map(|(at, _)| now.saturating_sub(at)));
        g.add(gain, TANK_ML, now);
        Some(gain)
    }

    /// One stretching movement.
    pub fn stretch(&mut self, counting: bool, now: u64) -> Option<u32> {
        let g = self.stretch.as_mut()?;
        g.sync(counting, now);
        g.add(1, STRETCH_REPS, now);
        Some(1)
    }

    /// When the next gauge runs empty, while counting.
    pub fn next_deadline(&self) -> Option<u64> {
        [self.water, self.stretch, self.wander]
            .iter()
            .flatten()
            .filter_map(Gauge::wake)
            .min()
    }

    /// The gauge to show in the closed notch: the one that runs empty first
    /// (while counting), else the lower. Which one it is changes only when
    /// a gauge does, so it needs no wake-up of its own.
    pub fn first_empty(&self) -> Option<Closed> {
        let mut gauges: Vec<Closed> = [
            (WATER_TITLE, self.water),
            (STRETCH_TITLE, self.stretch),
            (WANDER_TITLE, self.wander),
        ]
        .into_iter()
        .filter_map(|(title, g)| {
            g.map(|g| Closed {
                title,
                span_ms: g.span_ms,
                left_ms: g.left_ms,
                empty_at_ms: g.deadline(),
                since: g.since,
            })
        })
        .collect();
        gauges.sort_by_key(|c| match c.since {
            Some(s) => s.saturating_add(c.left_ms),
            // Standing still: by its share left, after any counting one.
            None => u64::MAX / 2 + c.left_ms * 1000 / c.span_ms.max(1),
        });
        gauges.into_iter().next()
    }

    pub fn view(&self) -> Option<BodyView> {
        if self.water.is_none() && self.stretch.is_none() && self.wander.is_none() {
            return None;
        }
        Some(BodyView {
            water: self.water.map(|g| g.view(Which::Water)),
            stretch: self.stretch.map(|g| g.view(Which::Stretch)),
            wander: self.wander.map(|g| g.view(Which::Wander)),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const T0: u64 = 1_700_000_000_000;
    const MIN: u64 = 60_000;

    fn both(water: u32, stretch: u32) -> Body {
        let mut b = Body::default();
        let cfg = BodyConfig {
            water_mins: water,
            stretch_mins: stretch,
            ..BodyConfig::default()
        };
        b.set_config(&cfg, true, T0);
        // Full, so the times below are whole spans; `starts_at_half` checks
        // where they really start.
        for g in [&mut b.water, &mut b.stretch].into_iter().flatten() {
            g.left_ms = g.span_ms;
        }
        b
    }

    #[test]
    fn starts_at_half() {
        let mut b = Body::default();
        let cfg = BodyConfig {
            water_mins: 60,
            stretch_mins: 0,
            ..BodyConfig::default()
        };
        b.set_config(&cfg, true, T0);
        assert_eq!(level(&b, Which::Water, T0), u64::from(START_PCT));
        assert_eq!(empties(&b), Some(T0 + 30 * MIN));
        assert_eq!(b.view().unwrap().water.unwrap().last_ms, None);
    }

    #[test]
    fn a_restart_keeps_the_levels_and_the_time_closed_changes_nothing() {
        let mut b = both(60, 60);
        b.sync(true, T0 + 15 * MIN);
        b.drink(true, T0 + 15 * MIN);
        b.sync(true, T0 + 30 * MIN);
        let json = serde_json::to_string(&b.saved()).unwrap();
        let mut back = Body::default();
        let cfg = BodyConfig {
            water_mins: 60,
            stretch_mins: 60,
            wander: true,
            ..BodyConfig::default()
        };
        back.set_config(&cfg, false, 0);
        back.restore(serde_json::from_str(&json).unwrap());
        let later = T0 + 600 * MIN;
        back.sync(true, later);
        assert_eq!(level(&back, Which::Water, later), 75);
        assert_eq!(level(&back, Which::Stretch, later), 50);
        assert_eq!(level(&back, Which::Wander, later), 50, "never saved: half");
        assert_eq!(
            back.water.unwrap().last,
            b.water.unwrap().last,
            "the next cup knows when the last one was"
        );
        back.restore(SavedBody {
            water: Some(SavedGauge {
                left_ms: u64::MAX,
                last: None,
            }),
            ..SavedBody::default()
        });
        assert_eq!(back.water.unwrap().left_ms, 60 * MIN, "never over full");
        assert_eq!(Body::default().saved(), None);
    }

    /// When the first gauge runs empty, as the view says.
    fn empties(b: &Body) -> Option<u64> {
        let v = b.view()?;
        [v.water, v.stretch]
            .into_iter()
            .flatten()
            .filter_map(|g| g.empty_at_ms)
            .min()
    }

    fn level(b: &Body, which: Which, now: u64) -> u64 {
        let v = b.view().unwrap();
        let g = match which {
            Which::Water => v.water.unwrap(),
            Which::Stretch => v.stretch.unwrap(),
            Which::Wander => v.wander.unwrap(),
        };
        let left = g
            .empty_at_ms
            .map_or(g.left_ms, |end| end.saturating_sub(now));
        (left * 100 + g.span_ms / 2) / g.span_ms
    }

    #[test]
    fn off_by_default_and_clamped() {
        assert_eq!(Body::default().view(), None);
        let cfg = BodyConfig {
            water_mins: 1,
            stretch_mins: 9_999,
            show: BodyShow::Water,
            wander: false,
        }
        .normalized();
        assert_eq!((cfg.water_mins, cfg.stretch_mins), (MIN_MINS, MAX_MINS));
        assert_eq!(BodyConfig::default().normalized().water_mins, 0);
        assert_eq!(BodyConfig::from_move(20).stretch_mins, 20);
        assert_eq!(BodyConfig::from_move(20).water_mins, 20);
    }

    #[test]
    fn a_gauge_starts_full_and_runs_down_with_screen_time() {
        let mut b = both(60, 45);
        assert_eq!(level(&b, Which::Water, T0), 100);
        assert_eq!(empties(&b), Some(T0 + 45 * MIN));
        // The first wake: stretch falling past 20 % (36 of its 45 minutes).
        assert_eq!(b.next_deadline(), Some(T0 + 36 * MIN));
        assert_eq!(level(&b, Which::Water, T0 + 15 * MIN), 75);
        assert!(b.sync(true, T0 + 30 * MIN).is_empty());
        assert_eq!(level(&b, Which::Stretch, T0 + 30 * MIN), 33);
        assert_eq!(
            b.sync(true, T0 + 36 * MIN),
            [(Which::Stretch, T0 + 36 * MIN)]
        );
        assert!(b.sync(true, T0 + 40 * MIN).is_empty(), "said once");
        assert_eq!(b.next_deadline(), Some(T0 + 45 * MIN));
        assert_eq!(
            b.sync(true, T0 + 45 * MIN),
            [(Which::Stretch, T0 + 45 * MIN)]
        );
        assert_eq!(b.next_deadline(), Some(T0 + 48 * MIN), "water's 20 %");
        // Slept past both of water's marks: said once, as empty.
        assert_eq!(b.sync(true, T0 + 70 * MIN), [(Which::Water, T0 + 60 * MIN)]);
        assert_eq!(b.next_deadline(), None);
        assert!(b.sync(true, T0 + 90 * MIN).is_empty());
        assert_eq!(level(&b, Which::Water, T0 + 90 * MIN), 0);
    }

    #[test]
    fn filling_above_the_mark_arms_it_again() {
        let mut b = both(0, 50);
        assert_eq!(
            b.sync(true, T0 + 40 * MIN),
            [(Which::Stretch, T0 + 40 * MIN)]
        );
        // At 18 % (9 of 50 minutes left), one stretch adds a third, 16 min
        // 40 s: 25 min 40 s left, above the mark (10 min) again.
        let mark = T0 + 56 * MIN + 40_000;
        b.stretch(true, T0 + 41 * MIN);
        assert_eq!(b.next_deadline(), Some(mark));
        assert_eq!(b.sync(true, mark), [(Which::Stretch, mark)]);
    }

    #[test]
    fn the_view_does_not_change_while_it_only_counts_down() {
        let mut b = both(60, 45);
        let before = b.view();
        for minute in 1..36 {
            assert!(b.sync(true, T0 + minute * MIN).is_empty());
        }
        assert_eq!(b.view(), before, "the shell draws the fall itself");
        b.sync(true, T0 + 36 * MIN);
        assert_ne!(b.view(), before, "falling past 20 % is news, once");
    }

    #[test]
    fn away_it_stands_still() {
        let mut b = both(60, 0);
        b.sync(true, T0 + 30 * MIN);
        b.sync(false, T0 + 30 * MIN);
        assert_eq!(b.next_deadline(), None);
        assert_eq!(level(&b, Which::Water, T0 + 90 * MIN), 50);
        b.sync(true, T0 + 90 * MIN);
        assert_eq!(empties(&b), Some(T0 + 120 * MIN));
        // Filled while away (a click after the lid opens, before the shell
        // says so) is kept too.
        b.sync(false, T0 + 100 * MIN);
        b.drink(false, T0 + 100 * MIN);
        assert_eq!(level(&b, Which::Water, T0 + 200 * MIN), 83, "20 min + 30");
    }

    #[test]
    fn cups_count_best_one_at_a_time() {
        assert_eq!(water_gain(None), CUP_ML);
        assert_eq!(water_gain(Some(0)), SIP_ML);
        assert_eq!(water_gain(Some(5 * MIN)), 100);
        assert_eq!(water_gain(Some(7 * MIN + 30_000)), 130, "125 rounds up");
        assert_eq!(water_gain(Some(CUP_SPACING_MS)), CUP_ML);
        assert_eq!(water_gain(Some(3 * CUP_SPACING_MS)), CUP_ML);
        assert_eq!(TANK_ML, 2 * CUP_ML, "a cup is half the tank");

        let mut b = both(60, 0);
        b.sync(true, T0 + 60 * MIN);
        assert_eq!(b.drink(true, T0 + 60 * MIN), Some(200));
        assert_eq!(level(&b, Which::Water, T0 + 60 * MIN), 50);
        assert_eq!(b.drink(true, T0 + 60 * MIN), Some(50), "right after: a sip");
        assert_eq!(level(&b, Which::Water, T0 + 60 * MIN), 63);
        let w = b.view().unwrap().water.unwrap();
        assert_eq!(
            (w.last_ms, w.last_label.as_deref()),
            (Some(T0 + 60 * MIN), Some("+50 ml"))
        );
        // Fifteen minutes later a whole cup again; never past full.
        assert_eq!(b.drink(true, T0 + 75 * MIN), Some(200));
        assert_eq!(level(&b, Which::Water, T0 + 75 * MIN), 88);
        assert_eq!(b.drink(true, T0 + 90 * MIN), Some(200));
        assert_eq!(level(&b, Which::Water, T0 + 90 * MIN), 100);
        let w = b.view().unwrap().water.unwrap();
        assert_eq!(w.last_label.as_deref(), Some("+200 ml"));
    }

    #[test]
    fn three_stretches_fill_it() {
        let mut b = both(0, 45);
        assert_eq!(b.drink(true, T0), None, "water is off");
        b.sync(true, T0 + 45 * MIN);
        let at = T0 + 45 * MIN;
        assert_eq!(b.stretch(true, at), Some(1));
        assert_eq!(level(&b, Which::Stretch, at), 33);
        b.stretch(true, at);
        assert_eq!(level(&b, Which::Stretch, at), 67);
        b.stretch(true, at);
        assert_eq!(
            b.stretch.as_ref().unwrap().left_ms,
            45 * MIN,
            "full, not 99 %"
        );
        b.stretch(true, at);
        assert_eq!(level(&b, Which::Stretch, at), 100, "a fourth adds nothing");
        let s = b.view().unwrap().stretch.unwrap();
        assert_eq!(s.last_label.as_deref(), Some("+1"));
        assert_eq!(b.view().unwrap().water, None);
    }

    fn wander_only() -> Body {
        let mut b = Body::default();
        let cfg = BodyConfig {
            wander: true,
            ..BodyConfig::default()
        };
        b.set_config(&cfg, true, T0);
        b.sync(true, T0);
        b
    }

    fn wander_pct(b: &Body, now: u64) -> u64 {
        let g = b.view().unwrap().wander.unwrap();
        let left = g
            .empty_at_ms
            .map_or(g.left_ms, |end| end.saturating_sub(now));
        (left * 100 + g.span_ms / 2) / g.span_ms
    }

    #[test]
    fn wander_is_off_by_default_and_old_files_load() {
        assert!(!BodyConfig::default().wander);
        let old: BodyConfig =
            serde_json::from_str(r#"{"water_mins":90,"stretch_mins":60,"show":"water"}"#).unwrap();
        assert_eq!(
            (old.wander, old.show, old.water_mins),
            (false, BodyShow::Water, 90)
        );
        let mut b = both(60, 0);
        assert_eq!(b.view().unwrap().wander, None);
        assert_eq!(b.take_wander_gain(), None);
        let json = serde_json::to_value(b.view().unwrap()).unwrap();
        assert!(
            json.get("wander").is_none(),
            "views without it are as before"
        );
    }

    #[test]
    fn wander_drains_while_present_and_cannot_be_clicked_full() {
        let mut b = wander_only();
        assert_eq!(wander_pct(&b, T0), 50);
        assert_eq!(b.view().unwrap().wander.unwrap().span_ms, 120 * MIN);
        assert_eq!(wander_pct(&b, T0 + 30 * MIN), 25);
        // Half a tank: 60 min to empty; 20 % is 24 min of it.
        assert_eq!(b.next_deadline(), Some(T0 + 36 * MIN));
        assert_eq!(
            b.sync(true, T0 + 36 * MIN),
            [(Which::Wander, T0 + 36 * MIN)]
        );
        assert!(b.sync(true, T0 + 40 * MIN).is_empty(), "said once");
        assert_eq!(
            b.sync(true, T0 + 60 * MIN),
            [(Which::Wander, T0 + 60 * MIN)]
        );
        assert!(b.sync(true, T0 + 90 * MIN).is_empty(), "empty, said once");
        assert_eq!(b.next_deadline(), None);
        assert_eq!((b.drink(true, T0), b.stretch(true, T0)), (None, None));
        assert_eq!(b.take_wander_gain(), None, "no return, no gain");
    }

    #[test]
    fn wander_fills_once_on_return() {
        // From empty, so the gain is plain: a full tank per 25 minutes away.
        for (away_mins, pct) in [(5, 20), (12, 48), (60, 100)] {
            let mut b = wander_only();
            b.sync(true, T0 + 60 * MIN);
            assert_eq!(wander_pct(&b, T0 + 60 * MIN), 0);
            let gone = T0 + 60 * MIN;
            b.sync(false, gone);
            assert_eq!(b.next_deadline(), None, "nothing ticks while away");
            b.sync(false, gone + 3 * MIN);
            assert_eq!(wander_pct(&b, gone + 3 * MIN), 0, "away, it waits");
            let back = gone + away_mins * MIN;
            b.sync(true, back);
            assert_eq!(wander_pct(&b, back), pct, "{away_mins} min away");
            assert_eq!(b.take_wander_gain(), Some(pct as u32));
            assert_eq!(b.take_wander_gain(), None, "said once");
        }
    }

    #[test]
    fn wander_clamps_at_full_and_rearms_its_marks() {
        let mut b = wander_only();
        b.sync(true, T0 + 36 * MIN);
        b.sync(false, T0 + 40 * MIN);
        b.sync(true, T0 + 300 * MIN);
        assert_eq!(wander_pct(&b, T0 + 300 * MIN), 100);
        // From 17 % to full: what it really added.
        assert_eq!(b.take_wander_gain(), Some(83));
        assert_eq!(b.next_deadline(), Some(T0 + 300 * MIN + 96 * MIN));
    }

    #[test]
    fn new_settings_keep_the_level() {
        let mut b = both(60, 45);
        b.sync(true, T0 + 30 * MIN);
        let longer = BodyConfig {
            water_mins: 120,
            stretch_mins: 45,
            ..BodyConfig::default()
        };
        b.set_config(&longer, true, T0 + 30 * MIN);
        assert_eq!(level(&b, Which::Water, T0 + 30 * MIN), 50);
        assert_eq!(empties(&b), Some(T0 + 45 * MIN));
        let water_off = BodyConfig {
            water_mins: 0,
            ..longer.clone()
        };
        b.set_config(&water_off, true, T0 + 31 * MIN);
        assert_eq!(b.view().unwrap().water, None);
        // On again: from half.
        b.set_config(&longer, true, T0 + 32 * MIN);
        assert_eq!(level(&b, Which::Water, T0 + 32 * MIN), u64::from(START_PCT));
        b.set_config(&BodyConfig::default(), true, T0 + 33 * MIN);
        assert_eq!(b.view(), None);
        assert_eq!(b.next_deadline(), None);
    }
}
