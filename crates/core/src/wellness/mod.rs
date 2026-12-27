//! Wellness: the user's own numbers per day, for the Wellness tab. Off by
//! default; while off nothing is counted, no transcript is read for it and
//! the view model has no `wellness`.
//!
//! Counted per Day progress day (03:00 to 03:00): screen time (from the
//! presence the shell already reports, on its changes only), completed
//! breaks, water and stretch taps, how often the front app changed (a count,
//! never which app), and what happened in agent sessions (`agents`). It is
//! its own section of the saved file, never part of analytics, kept 90 days.
//!
//! Nothing here wakes by the second: the view model carries when screen time
//! started counting, and changes on events and at 03:00.

pub mod agents;
pub mod presence;

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use crate::day;
pub use agents::SessionEvent;
use agents::{AgentDay, DayWork, EventKind, SessionWork};
use presence::PresenceLog;
pub use presence::{Presence, PresencePoint};

/// Days of history kept, like analytics.
const RETAIN_DAYS: u32 = 90;
/// Days in the view's series.
pub const SERIES_DAYS: u32 = 14;
/// Keeps usage-record keys apart from session-event keys in `seen`.
const TOKENS_SALT: u64 = 0x5eed_7043_e115;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct WellnessConfig {
    pub enabled: bool,
}

/// What one day held: counts and times only.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct WellnessDay {
    /// Screen time counted so far (the screen on and the user not away).
    pub screen_ms: u64,
    /// Pomodoro breaks completed (not skipped).
    pub breaks: u32,
    /// Taps on Drink. Before Dec 2026 one `refills` counted Drink and
    /// Stretch together; that key is ignored on load (it cannot be split).
    pub drinks: u32,
    /// Taps on Stretch.
    pub stretches: u32,
    pub app_switches: u32,
    pub agents: AgentDay,
}

/// The history on disk. A section, not the bare days, so that something
/// added later cannot make an older file unreadable: that would cost the
/// user every setting, not only this.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SavedWellness {
    /// By day number (`day::day_of`).
    pub days: BTreeMap<u32, WellnessDay>,
    /// "Delete history" was last pressed then: transcripts from before it
    /// are not counted again.
    pub cleared_ms: u64,
    /// Today's times away, for wander's day.
    #[serde(skip_serializing_if = "PresenceLog::is_empty")]
    pub presence: PresenceLog,
}

/// One number per day over `SERIES_DAYS`, oldest first, today last. A day
/// without data is `None`, never 0.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Series {
    pub metric: String,
    pub values: Vec<Option<f64>>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WellnessView {
    /// When today began (03:00 local).
    pub day_ms: u64,
    /// Today's screen time up to `screen_since_ms`; while that is set the
    /// shell adds the time since.
    pub screen_ms: u64,
    pub screen_since_ms: Option<u64>,
    /// When the user was here or away today, with wander's level at each
    /// change, oldest first; nothing is added while wander is off.
    pub presence: Vec<PresencePoint>,
    pub series: Vec<Series>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Wellness {
    cfg: WellnessConfig,
    days: BTreeMap<u32, WellnessDay>,
    cleared_ms: u64,
    presence: PresenceLog,
    /// Screen time counted since then; `None` while away or off.
    screen_since: Option<u64>,
    /// The last `settle`: screen time is known up to then.
    now: u64,
    /// The day being counted, to notice 03:00.
    day: Option<u32>,
    wake: Option<u64>,
    /// Session events counted since the transcripts were last read afresh.
    seen: HashSet<u64>,
    /// Days before this one were not read afresh: their counts stay.
    agent_floor: Option<u32>,
    sessions: HashMap<u64, Session>,
    /// The latest event read of any session: the clock `SessionWork` goes by.
    agent_latest_ms: u64,
}

/// One session's work and touches, and what they come to per day.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct Session {
    work: SessionWork,
    days: BTreeMap<u32, DayWork>,
    /// The last touch may still turn out either way.
    open: bool,
}

impl Wellness {
    pub fn from_persisted(cfg: WellnessConfig, saved: Option<SavedWellness>) -> Self {
        let SavedWellness {
            days,
            cleared_ms,
            presence,
        } = saved.unwrap_or_default();
        Self {
            cfg,
            days,
            cleared_ms,
            presence,
            ..Self::default()
        }
    }

    /// The history, screen time up to the last `settle` included; `None`
    /// while there is none.
    pub fn to_persisted(&self) -> Option<SavedWellness> {
        let mut days = self.days.clone();
        if let (Some(day), Some(since)) = (self.day, self.screen_since) {
            days.entry(day).or_default().screen_ms += self.now.saturating_sub(since);
        }
        days.retain(|_, d| *d != WellnessDay::default());
        // LiteNotch does not know when it is killed: after the last moment
        // seen nothing is known.
        let mut presence = self.presence.clone();
        presence.stop(self.now);
        let saved = SavedWellness {
            days,
            cleared_ms: self.cleared_ms,
            presence,
        };
        (saved != SavedWellness::default()).then_some(saved)
    }

    /// Days with anything recorded, on or off, for "Delete history".
    pub fn days_kept(&self) -> u32 {
        let kept = self.days.values().filter(|d| **d != WellnessDay::default());
        kept.count() as u32
    }

    /// Deletes every day; today's counting starts again from now. Turning
    /// wellness off never does.
    pub fn clear(&mut self, now: u64) {
        self.days.clear();
        self.sessions.clear();
        self.cleared_ms = now;
        self.presence.clear();
        self.screen_since = self.screen_since.map(|_| now);
    }

    pub fn set_config(&mut self, cfg: WellnessConfig, now: u64, offset: i32) {
        if self.cfg.enabled && !cfg.enabled {
            self.flush(now, offset);
            self.presence.stop(now);
            self.screen_since = None;
            self.wake = None;
        }
        self.cfg = cfg;
    }

    pub fn next_deadline(&self) -> Option<u64> {
        self.wake
    }

    /// The entry for `day`, made if needed; days too old are dropped.
    fn day_mut(&mut self, day: u32) -> &mut WellnessDay {
        let oldest = self.day.unwrap_or(day).saturating_sub(RETAIN_DAYS - 1);
        self.days.retain(|&d, _| d >= oldest);
        self.days.entry(day).or_default()
    }

    /// Adds the screen time since the last count, and counts on from `now`.
    fn flush(&mut self, now: u64, offset: i32) {
        if let Some(since) = self.screen_since {
            self.day_mut(day::day_of(now, offset)).screen_ms += now.saturating_sub(since);
            self.screen_since = Some(now.max(since));
        }
    }

    /// Brings counting to `now`: the day turning over, the user going away
    /// or coming back. `wander_pct` is that gauge's level, `None` while off.
    /// Returns whether anything to save changed.
    pub fn settle(
        &mut self,
        now: u64,
        offset: i32,
        counting: bool,
        wander_pct: Option<u8>,
    ) -> bool {
        if !self.cfg.enabled {
            return false;
        }
        let today = day::day_of(now, offset);
        let mut changed = false;
        if let Some(prev) = self.day.filter(|&d| d < today) {
            // Up to 03:00 belongs to the day before.
            let edge = day::day_start_ms(prev + 1, offset);
            if let Some(since) = self.screen_since.filter(|&s| s < edge) {
                self.day_mut(prev).screen_ms += edge - since;
                self.screen_since = Some(edge);
                changed = true;
            }
        }
        self.day = Some(today);
        match (counting, self.screen_since) {
            (true, None) => self.screen_since = Some(now),
            (false, Some(_)) => {
                self.flush(now, offset);
                self.screen_since = None;
                changed = true;
            }
            _ => {}
        }
        if wander_pct.is_some() {
            let state = if counting {
                Presence::Here
            } else {
                Presence::Away
            };
            let start = day::day_start_ms(today, offset);
            changed |= (self.presence).note(today, start, now, state, wander_pct);
        } else {
            changed |= self.presence.stop(now);
        }
        self.now = now;
        self.wake = Some(day::day_start_ms(today + 1, offset));
        changed
    }

    /// Runs `f` on today's entry while on; returns whether it ran.
    fn today(&mut self, now: u64, offset: i32, f: impl FnOnce(&mut WellnessDay)) -> bool {
        if self.cfg.enabled {
            f(self.day_mut(day::day_of(now, offset)));
        }
        self.cfg.enabled
    }

    pub fn break_done(&mut self, now: u64, offset: i32) -> bool {
        self.today(now, offset, |d| d.breaks += 1)
    }

    pub fn drink(&mut self, now: u64, offset: i32) -> bool {
        self.today(now, offset, |d| d.drinks += 1)
    }

    pub fn stretch(&mut self, now: u64, offset: i32) -> bool {
        self.today(now, offset, |d| d.stretches += 1)
    }

    pub fn app_switch(&mut self, now: u64, offset: i32) -> bool {
        self.today(now, offset, |d| d.app_switches += 1)
    }

    /// The transcripts are read afresh from `since_ms`: the days read in
    /// full start over, so nothing counts twice. The day `since_ms` falls in
    /// began before it (03:00), so it keeps what it has.
    pub fn agent_rescan(&mut self, since_ms: u64, offset: i32) -> bool {
        if !self.cfg.enabled {
            return false;
        }
        let floor = day::day_of(since_ms, offset) + 1;
        self.seen.clear();
        self.sessions.clear();
        self.agent_floor = Some(floor);
        for (_, d) in self.days.range_mut(floor..) {
            d.agents = AgentDay::default();
        }
        true
    }

    /// Whether what happened on `day` is counted: its transcripts were read.
    fn counted(&self, day: u32) -> bool {
        self.agent_floor.is_none_or(|floor| day >= floor)
    }

    /// Events from agent sessions, each counted once.
    pub fn agent_events(&mut self, events: &[SessionEvent], offset: i32) -> bool {
        if !self.cfg.enabled {
            return false;
        }
        let mut changed = false;
        let mut worked = HashSet::new();
        for e in events {
            if let EventKind::Tokens { output } = e.kind {
                changed |= self.agent_tokens(Some(e.key), e.ts_ms, output, offset);
                continue;
            }
            let day = day::day_of(e.ts_ms, offset);
            if e.ts_ms < self.cleared_ms || !self.seen.insert(e.key) || !self.counted(day) {
                continue;
            }
            changed = true;
            self.agent_latest_ms = self.agent_latest_ms.max(e.ts_ms);
            match e.kind {
                EventKind::Commit => self.day_mut(day).agents.commits += 1,
                _ => {
                    if e.kind.is_touch() {
                        self.day_mut(day).agents.touches += 1;
                    }
                    self.sessions.entry(e.session).or_default().work.add(e);
                    worked.insert(e.session);
                }
            }
        }
        // A touch read later can cut a run short, so the days are worked out
        // again rather than only raised.
        let mut days = BTreeSet::new();
        for (id, s) in &mut self.sessions {
            if s.open || worked.contains(id) {
                days.extend(s.days.keys().copied());
                (s.days, s.open) = s.work.days(self.agent_latest_ms, offset);
                days.extend(s.days.keys().copied());
            }
        }
        for d in days {
            if !self.counted(d) {
                continue;
            }
            let mut sum = DayWork::default();
            for w in self.sessions.values().filter_map(|s| s.days.get(&d)) {
                sum.add(w);
            }
            self.day_mut(d).agents.work = sum;
        }
        changed
    }

    /// An agent reply's output tokens (a usage record), counted once.
    pub fn agent_tokens(&mut self, key: Option<u64>, ts_ms: u64, output: u64, offset: i32) -> bool {
        let day = day::day_of(ts_ms, offset);
        if !self.cfg.enabled
            || output == 0
            || ts_ms < self.cleared_ms
            || !self.counted(day)
            || key.is_some_and(|k| !self.seen.insert(k ^ TOKENS_SALT))
        {
            return false;
        }
        self.day_mut(day).agents.output_tokens += output;
        true
    }

    pub fn view(&self, now: u64, offset: i32) -> Option<WellnessView> {
        if !self.cfg.enabled {
            return None;
        }
        let today = day::day_of(now, offset);
        let days: Vec<WellnessDay> = (0..SERIES_DAYS)
            .rev()
            .map(|back| {
                let d = today.checked_sub(back).and_then(|d| self.days.get(&d));
                d.cloned().unwrap_or_default()
            })
            .collect();
        Some(WellnessView {
            day_ms: day::day_start_ms(today, offset),
            screen_ms: days.last().map_or(0, |d| d.screen_ms),
            screen_since_ms: self.screen_since,
            presence: self.presence.of(today).to_vec(),
            series: series(&days),
        })
    }
}

fn series(days: &[WellnessDay]) -> Vec<Series> {
    type Metric = (&'static str, fn(&WellnessDay) -> f64);
    type AgentMetric = (&'static str, fn(&AgentDay) -> Option<f64>);
    let own: [Metric; 6] = [
        ("screen", |d| (d.screen_ms / 60_000) as f64),
        ("breaks", |d| d.breaks.into()),
        ("water", |d| d.drinks.into()),
        ("stretch", |d| d.stretches.into()),
        ("switches", |d| d.app_switches.into()),
        ("decisions", |d| d.agents.touches.into()),
    ];
    let agents: [AgentMetric; 5] = [
        ("agent_run", AgentDay::longest_run_minutes),
        ("agent_alone", AgentDay::handled_alone_pct),
        ("agent_time", AgentDay::minutes_per_touch),
        ("agent_output", AgentDay::tokens_per_touch),
        ("agent_commits", AgentDay::commits_made),
    ];
    let last = days.len().saturating_sub(1);
    let own = own.iter().map(|(metric, f)| Series {
        metric: (*metric).into(),
        // A day LiteNotch did not see has no screen time: no data, not zero.
        // Its transcripts may still tell the decisions.
        values: (days.iter().enumerate())
            .map(|(i, d)| (i == last || d.screen_ms > 0 || f(d) > 0.0).then(|| f(d)))
            .collect(),
    });
    let agents = agents.iter().map(|(metric, f)| Series {
        metric: (*metric).into(),
        values: days.iter().map(|d| f(&d.agents)).collect(),
    });
    own.chain(agents).collect()
}

#[cfg(test)]
mod tests;
