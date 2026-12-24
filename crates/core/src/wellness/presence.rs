//! Today's presence: when the user was at the screen, when away, and when
//! nobody can tell, with the wander gauge's level at each change. From it
//! the shell draws the level through the day with the times away marked.
//!
//! A point is written only when something changes (away, back, wander turned
//! on or off, a level reaching empty or full), never on a timer. Between two
//! points the level is a straight line; from the last one to now it is the
//! live gauge (`body.wander`). Before the first point nothing is known.
//!
//! LiteNotch does not know when it is killed, so what is saved always ends
//! with `Unknown` at the last moment it was seen running: after a restart
//! the time in between reads as unknown, never as time away.

use serde::{Deserialize, Serialize};

use crate::body::{WANDER_FILL_MINS, WANDER_MINS};

/// Most points kept. A usual day has a few dozen; past this the oldest go,
/// and the morning reads as not known.
pub const MAX_POINTS: usize = 200;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Presence {
    /// At the screen: wander runs down.
    Here,
    /// Screen locked or asleep, lid shut: wander fills.
    Away,
    /// LiteNotch was not running, or wellness was off.
    Unknown,
}

/// From `at_ms` until the next point the user was `state`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PresencePoint {
    pub at_ms: u64,
    pub state: Presence,
    /// Wander's level then, 0 to 100; `None` while the gauge is off.
    pub level_pct: Option<u8>,
}

impl PresencePoint {
    /// When the level reaches its end (empty here, full away), if it moves.
    fn ends(&self) -> Option<(u64, u8)> {
        let level = u64::from(self.level_pct?);
        let (gap, mins, end) = match self.state {
            Presence::Here => (level, WANDER_MINS, 0),
            Presence::Away => (100u64.saturating_sub(level), WANDER_FILL_MINS, 100),
            Presence::Unknown => return None,
        };
        Some((self.at_ms + gap * u64::from(mins) * 600, end))
    }

    /// The level at `at`, had nothing changed since.
    fn level_at(&self, at: u64) -> Option<u8> {
        let Some((end_ms, end)) = self.ends() else {
            return self.level_pct;
        };
        // One percent per `mins * 600` ms, counted back from the end.
        let per_pct = 600
            * u64::from(match self.state {
                Presence::Here => WANDER_MINS,
                _ => WANDER_FILL_MINS,
            });
        let short = ((end_ms.saturating_sub(at) + per_pct / 2) / per_pct).min(100) as u8;
        Some(end.abs_diff(short))
    }
}

/// The points of one wellness day.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct PresenceLog {
    day: u32,
    points: Vec<PresencePoint>,
}

impl PresenceLog {
    pub fn is_empty(&self) -> bool {
        self.points.is_empty()
    }

    pub fn clear(&mut self) {
        self.points.clear();
    }

    /// The points of `day`, oldest first; none if the log is another day's.
    pub fn of(&self, day: u32) -> &[PresencePoint] {
        if self.day == day {
            &self.points
        } else {
            &[]
        }
    }

    fn push(&mut self, p: PresencePoint) {
        if self.points.len() >= MAX_POINTS {
            self.points.remove(0);
        }
        self.points.push(p);
    }

    /// Brings the log to `now`; returns whether a point was written.
    /// `day` began at `day_start`.
    pub fn note(
        &mut self,
        day: u32,
        day_start: u64,
        now: u64,
        state: Presence,
        level_pct: Option<u8>,
    ) -> bool {
        let mut changed = false;
        if day > self.day {
            // What was going on at 03:00 goes on in the new day.
            let carried = self
                .points
                .last()
                .filter(|p| p.state != Presence::Unknown)
                .map(|p| PresencePoint {
                    at_ms: day_start,
                    state: p.state,
                    level_pct: p.level_at(day_start),
                });
            changed = !self.points.is_empty();
            self.day = day;
            self.points = carried.into_iter().collect();
        }
        let last = self.points.last().copied();
        // A clock set back across a restart must not reorder the points.
        let now = last.map_or(now, |p| now.max(p.at_ms));
        let new = PresencePoint {
            at_ms: now,
            state,
            level_pct,
        };
        let Some(last) = last else {
            self.push(new);
            return true;
        };
        let switched = last.state != state || last.level_pct.is_some() != level_pct.is_some();
        let ended = last.ends().filter(|&(_, end)| {
            level_pct == Some(end) && last.level_pct != Some(end) && last.state != Presence::Unknown
        });
        if let Some((at, end)) = ended.filter(|_| switched || state == Presence::Here) {
            // The line bends where the gauge ran empty or was full.
            self.push(PresencePoint {
                at_ms: at.min(now),
                state: last.state,
                level_pct: Some(end),
            });
            changed = true;
        }
        if switched {
            self.push(new);
            changed = true;
        }
        changed
    }

    /// Nothing is known from `now` on.
    pub fn stop(&mut self, now: u64) -> bool {
        let Some(last) = self.points.last().copied() else {
            return false;
        };
        if last.state == Presence::Unknown {
            return false;
        }
        let at_ms = now.max(last.at_ms);
        if let Some((at, end)) = last
            .ends()
            .filter(|&(at, end)| at < at_ms && last.level_pct != Some(end))
        {
            self.push(PresencePoint {
                at_ms: at,
                level_pct: Some(end),
                ..last
            });
        }
        self.push(PresencePoint {
            at_ms,
            state: Presence::Unknown,
            level_pct: last.level_at(at_ms),
        });
        true
    }
}

#[cfg(test)]
mod tests {
    use super::Presence::{Away, Here, Unknown};
    use super::*;

    const MIN: u64 = 60_000;
    const D: u64 = 86_400_000;

    fn points(l: &PresenceLog, day: u32) -> Vec<(u64, Presence, Option<u8>)> {
        l.of(day)
            .iter()
            .map(|p| (p.at_ms / MIN, p.state, p.level_pct))
            .collect()
    }

    #[test]
    fn points_only_where_the_line_bends() {
        let mut l = PresenceLog::default();
        assert!(l.note(1, 0, 10 * MIN, Here, Some(50)));
        for m in 11..60 {
            assert!(!l.note(1, 0, m * MIN, Here, Some(50 - (m / 2) as u8)));
        }
        assert!(l.note(1, 0, 70 * MIN, Here, Some(0)), "ran empty");
        assert!(!l.note(1, 0, 90 * MIN, Here, Some(0)), "said once");
        assert!(l.note(1, 0, 100 * MIN, Away, Some(0)));
        // The gauge does not move while away: nothing to write.
        assert!(!l.note(1, 0, 120 * MIN, Away, Some(0)));
        assert!(l.note(1, 0, 160 * MIN, Here, Some(100)));
        assert_eq!(
            points(&l, 1),
            [
                (10, Here, Some(50)),
                (70, Here, Some(0)),
                (100, Away, Some(0)),
                (125, Away, Some(100)),
                (160, Here, Some(100)),
            ]
        );
        assert!(l.of(2).is_empty());
    }

    #[test]
    fn at_three_the_state_and_level_carry_over() {
        let mut l = PresenceLog::default();
        l.note(1, D, 2 * D - 10 * MIN, Away, Some(20));
        // Seen only at 08:00, on the way back: 03:00 is worked out.
        assert!(l.note(2, 2 * D, 2 * D + 300 * MIN, Here, Some(100)));
        assert!(l.of(1).is_empty(), "only today is kept");
        let day = 2 * D / MIN;
        assert_eq!(
            points(&l, 2),
            [
                (day, Away, Some(60)),
                (day + 10, Away, Some(100)),
                (day + 300, Here, Some(100)),
            ]
        );
        // Nothing carries over from a time that was not known.
        l.stop(3 * D - MIN);
        l.note(3, 3 * D, 3 * D + 60 * MIN, Here, Some(50));
        assert_eq!(points(&l, 3), [(3 * D / MIN + 60, Here, Some(50))]);
    }

    #[test]
    fn stopping_is_unknown_with_the_level_so_far() {
        let mut l = PresenceLog::default();
        assert!(!l.stop(5));
        l.note(1, 0, 0, Here, Some(50));
        assert!(l.stop(30 * MIN));
        assert!(!l.stop(40 * MIN));
        l.note(1, 0, 60 * MIN, Away, None);
        assert!(l.stop(70 * MIN));
        assert_eq!(
            points(&l, 1),
            [
                (0, Here, Some(50)),
                (30, Unknown, Some(25)),
                (60, Away, None),
                (70, Unknown, None),
            ]
        );
        l.clear();
        assert!(l.is_empty());
    }

    #[test]
    fn a_flapping_screen_stays_bounded_and_in_order() {
        let mut l = PresenceLog::default();
        for i in 0..1_000u64 {
            let state = if i % 2 == 0 { Here } else { Away };
            l.note(1, 0, i * 1_000, state, Some(50));
        }
        assert_eq!(l.of(1).len(), MAX_POINTS);
        assert_eq!(l.of(1).last().unwrap().at_ms, 999_000, "the newest stay");
        // A clock set back does not put a point before the last.
        l.note(1, 0, 5, Here, Some(50));
        assert!(l.of(1).windows(2).all(|w| w[0].at_ms <= w[1].at_ms));
    }
}
