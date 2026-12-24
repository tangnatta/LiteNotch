//! Song lyrics from LRCLIB (lrclib.net), for the Music page's lyrics view.
//!
//! Pure state: the core decides when to ask (`Lyrics::wanted`), the platform
//! layer asks (`Effect::FetchLyrics`) and hands back what came
//! (`Input::LyricsFetched`). Answers are parsed and sanitized here, and kept
//! in memory only, for the last `CACHE_TRACKS` tracks.

use std::collections::VecDeque;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::agent::hooks::truncate_chars;
use crate::agent::sanitize;
use crate::media::NowPlaying;

pub const CACHE_TRACKS: usize = 50;
pub const MAX_LINES: usize = 400;
pub const LINE_CHARS: usize = 200;
/// A 429 waits at least this long, whatever `Retry-After` says.
pub const MIN_BACKOFF_SECS: u64 = 60;
const MAX_BACKOFF_SECS: u64 = 3600;

/// What is asked for: the song as now playing reports it.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Track {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_secs: Option<u64>,
}

impl Track {
    pub fn of(np: &NowPlaying) -> Option<Self> {
        (!np.title.is_empty() && !np.artist.is_empty()).then(|| Track {
            title: np.title.clone(),
            artist: np.artist.clone(),
            album: np.album.clone(),
            duration_secs: np.duration_ms.map(|d| (d + 500) / 1000),
        })
    }

    fn same(&self, other: &Track) -> bool {
        (&self.title, &self.artist, &self.album) == (&other.title, &other.artist, &other.album)
    }
}

/// What the platform layer got back.
#[derive(Debug, Clone, PartialEq)]
pub enum Answer {
    /// HTTP 200 with this body.
    Body(String),
    /// HTTP 404: LRCLIB has no lyrics for it.
    NotFound,
    /// HTTP 429, with `Retry-After` in seconds when it gave one.
    TooMany(Option<u64>),
    Failed,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncedLine {
    pub at_ms: u64,
    pub text: String,
}

/// The lyrics view's state, as the shell draws it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum LyricsView {
    /// `media.lyrics` is off: nothing was or will be sent.
    Off,
    /// Nothing playing, or not enough to ask with (no artist).
    NoTrack,
    Loading,
    NotFound,
    Failed,
    Instrumental,
    Synced {
        lines: Vec<SyncedLine>,
    },
    Plain {
        lines: Vec<String>,
    },
}

#[derive(Debug, Default)]
pub struct Lyrics {
    cache: VecDeque<(Track, LyricsView)>,
    pending: Option<Track>,
    failed: Option<Track>,
    blocked_until_ms: u64,
    /// The view was opened this run: from then on each new track is asked for.
    wanted: bool,
    showing: bool,
}

impl Lyrics {
    pub fn set_showing(&mut self, on: bool) {
        self.showing = on;
        self.wanted |= on;
    }

    pub fn showing(&self) -> bool {
        self.showing
    }

    /// Try again after a failure (the user's button); a 429's wait still holds.
    pub fn retry(&mut self) {
        self.failed = None;
    }

    /// The track to ask for now, if any; marks it pending.
    pub fn wanted(&mut self, track: Option<Track>, on: bool, now: u64) -> Option<Track> {
        let track = track?;
        if !on
            || !self.wanted
            || self.pending.is_some()
            || now < self.blocked_until_ms
            || self.failed.as_ref().is_some_and(|t| t.same(&track))
            || self.cached(&track).is_some()
        {
            return None;
        }
        self.pending = Some(track.clone());
        Some(track)
    }

    pub fn answer(&mut self, track: Track, answer: Answer, now: u64) {
        self.pending = None;
        let view = match answer {
            Answer::Body(body) => parse_answer(&body),
            Answer::NotFound => Some(LyricsView::NotFound),
            Answer::TooMany(secs) => {
                let secs = secs.unwrap_or(0).clamp(MIN_BACKOFF_SECS, MAX_BACKOFF_SECS);
                self.blocked_until_ms = now.saturating_add(secs * 1000);
                None
            }
            Answer::Failed => None,
        };
        match view {
            Some(view) => {
                self.cache.retain(|(t, _)| !t.same(&track));
                if self.cache.len() >= CACHE_TRACKS {
                    self.cache.pop_front();
                }
                self.cache.push_back((track, view));
            }
            None => self.failed = Some(track),
        }
    }

    fn cached(&self, track: &Track) -> Option<&LyricsView> {
        self.cache
            .iter()
            .find(|(t, _)| t.same(track))
            .map(|(_, v)| v)
    }

    /// `None` unless the view is on screen (the lines are not carried otherwise).
    pub fn view(&self, track: Option<Track>, on: bool) -> Option<LyricsView> {
        if !self.showing {
            return None;
        }
        Some(if !on {
            LyricsView::Off
        } else if let Some(track) = track {
            if let Some(v) = self.cached(&track) {
                v.clone()
            } else if self.failed.as_ref().is_some_and(|t| t.same(&track)) {
                LyricsView::Failed
            } else {
                LyricsView::Loading
            }
        } else {
            LyricsView::NoTrack
        })
    }
}

fn clean(line: &str) -> String {
    truncate_chars(sanitize(line).replace('\t', " ").trim(), LINE_CHARS)
}

/// LRCLIB's `/api/get` answer: synced lyrics first, then plain, then the
/// instrumental flag. `None` when the body is not such an answer.
pub fn parse_answer(body: &str) -> Option<LyricsView> {
    let v: Value = serde_json::from_str(body).ok()?;
    let v = v.as_object()?;
    let text = |key: &str| {
        v.get(key)
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
    };
    if let Some(lines) = text("syncedLyrics")
        .map(parse_lrc)
        .filter(|l| !l.is_empty())
    {
        return Some(LyricsView::Synced { lines });
    }
    if let Some(plain) = text("plainLyrics") {
        let lines: Vec<String> = plain.lines().map(clean).take(MAX_LINES).collect();
        return Some(LyricsView::Plain { lines });
    }
    if v.get("instrumental").and_then(Value::as_bool) == Some(true) {
        return Some(LyricsView::Instrumental);
    }
    Some(LyricsView::NotFound)
}

/// `[mm:ss.xx]` (or `[mm:ss]`, `[mm:ss.xxx]`) to milliseconds.
fn stamp(tag: &str) -> Option<u64> {
    let (m, s) = tag.split_once(':')?;
    let (s, frac) = s.split_once('.').unwrap_or((s, ""));
    let all_digits = |x: &str| !x.is_empty() && x.bytes().all(|b| b.is_ascii_digit());
    if !all_digits(m) || !all_digits(s) || !(frac.is_empty() || all_digits(frac)) || m.len() > 3 {
        return None;
    }
    let (m, s): (u64, u64) = (m.parse().ok()?, s.parse().ok()?);
    if s >= 60 || frac.len() > 3 {
        return None;
    }
    let ms = if frac.is_empty() {
        0
    } else {
        frac.parse::<u64>().ok()? * 10u64.pow(3 - frac.len() as u32)
    };
    Some(m * 60_000 + s * 1000 + ms)
}

/// Parses LRC: every leading `[mm:ss.xx]` stamp gives the line's text a time;
/// other tags (`[offset:…]`, `[ar:…]`) and lines without a stamp are skipped.
/// Sorted by time, sanitized and capped.
pub fn parse_lrc(lrc: &str) -> Vec<SyncedLine> {
    let mut out = Vec::new();
    for line in lrc.lines() {
        let mut rest = line.trim_start();
        let mut stamps = Vec::new();
        while let Some(after) = rest.strip_prefix('[') {
            let Some((tag, tail)) = after.split_once(']') else {
                break;
            };
            match stamp(tag) {
                Some(ms) => stamps.push(ms),
                None => break,
            }
            rest = tail;
        }
        let text = clean(rest);
        out.extend(stamps.into_iter().map(|at_ms| SyncedLine {
            at_ms,
            text: text.clone(),
        }));
        if out.len() >= MAX_LINES {
            break;
        }
    }
    out.sort_by_key(|l| l.at_ms);
    out.truncate(MAX_LINES);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track(t: &str) -> Track {
        Track {
            title: t.into(),
            artist: "A".into(),
            album: "B".into(),
            duration_secs: Some(200),
        }
    }

    #[test]
    fn lrc_stamps_repeats_offsets_and_bad_lines() {
        let lines = parse_lrc(
            "[ar:Someone]\n[offset:+500]\n[00:12.30]First\n[01:02.5][00:05.00]Chorus\nno stamp\n[aa:bb]x\n[00:20]\u{202e}Evil\n[00:61.00]bad",
        );
        let got: Vec<(u64, &str)> = lines.iter().map(|l| (l.at_ms, l.text.as_str())).collect();
        assert_eq!(
            got,
            vec![
                (5_000, "Chorus"),
                (12_300, "First"),
                (20_000, "\u{fffd}Evil"),
                (62_500, "Chorus")
            ]
        );
    }

    #[test]
    fn lrc_is_capped() {
        let lrc: String = (0..1000)
            .map(|i| format!("[00:{:02}.00]{}\n", i % 60, "x".repeat(500)))
            .collect();
        let lines = parse_lrc(&lrc);
        assert_eq!(lines.len(), MAX_LINES);
        assert_eq!(lines[0].text.chars().count(), LINE_CHARS);
    }

    #[test]
    fn answers_prefer_synced_then_plain_then_instrumental() {
        assert!(matches!(
            parse_answer(r#"{"syncedLyrics":"[00:01.00]a","plainLyrics":"a"}"#),
            Some(LyricsView::Synced { .. })
        ));
        assert_eq!(
            parse_answer(r#"{"syncedLyrics":null,"plainLyrics":"a\nb"}"#),
            Some(LyricsView::Plain {
                lines: vec!["a".into(), "b".into()]
            })
        );
        assert_eq!(
            parse_answer(r#"{"instrumental":true}"#),
            Some(LyricsView::Instrumental)
        );
        assert_eq!(parse_answer(r#"{}"#), Some(LyricsView::NotFound));
        assert_eq!(parse_answer("<html>"), None);
    }

    #[test]
    fn asks_once_per_track_only_after_the_view_was_opened() {
        let mut l = Lyrics::default();
        assert_eq!(l.wanted(Some(track("x")), true, 0), None, "never opened");
        l.set_showing(true);
        assert_eq!(l.wanted(Some(track("x")), false, 0), None, "setting off");
        assert_eq!(l.wanted(Some(track("x")), true, 0), Some(track("x")));
        assert_eq!(l.wanted(Some(track("x")), true, 0), None, "pending");
        assert_eq!(l.view(Some(track("x")), true), Some(LyricsView::Loading));
        l.answer(track("x"), Answer::NotFound, 0);
        assert_eq!(l.wanted(Some(track("x")), true, 0), None, "cached");
        assert_eq!(l.view(Some(track("x")), true), Some(LyricsView::NotFound));
        l.set_showing(false);
        assert_eq!(l.view(Some(track("x")), true), None);
        assert_eq!(
            l.wanted(Some(track("y")), true, 0),
            Some(track("y")),
            "still wanted"
        );
    }

    #[test]
    fn a_failure_waits_for_retry_and_429_backs_off() {
        let mut l = Lyrics::default();
        l.set_showing(true);
        l.wanted(Some(track("x")), true, 0);
        l.answer(track("x"), Answer::Failed, 0);
        assert_eq!(l.view(Some(track("x")), true), Some(LyricsView::Failed));
        assert_eq!(l.wanted(Some(track("x")), true, 0), None, "no loop");
        l.retry();
        assert_eq!(l.wanted(Some(track("x")), true, 0), Some(track("x")));
        l.answer(track("x"), Answer::TooMany(Some(5)), 1_000);
        l.retry();
        assert_eq!(
            l.wanted(Some(track("x")), true, 60_999),
            None,
            "at least 60 s"
        );
        assert!(l.wanted(Some(track("x")), true, 61_000).is_some());
        l.answer(track("x"), Answer::TooMany(Some(120)), 0);
        l.retry();
        assert_eq!(
            l.wanted(Some(track("x")), true, 119_999),
            None,
            "Retry-After"
        );
        assert!(l.wanted(Some(track("x")), true, 120_000).is_some());
    }

    #[test]
    fn the_cache_is_bounded() {
        let mut l = Lyrics::default();
        for i in 0..CACHE_TRACKS + 5 {
            l.answer(track(&i.to_string()), Answer::NotFound, 0);
        }
        assert_eq!(l.cache.len(), CACHE_TRACKS);
        assert!(l.cached(&track("0")).is_none());
        assert!(l.cached(&track(&(CACHE_TRACKS + 4).to_string())).is_some());
    }
}
