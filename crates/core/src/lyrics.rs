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
    /// Word by word times from enhanced LRC (`<mm:ss.xx>` tags); empty for
    /// a plain line. Their texts joined are `text`.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub words: Vec<Word>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Word {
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
    showing: bool,
}

impl Lyrics {
    pub fn set_showing(&mut self, on: bool) {
        self.showing = on;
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
            || !self.showing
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
    // Word timings come only in `lyricsfile` (with `hasWordSync`); it wins
    // over `syncedLyrics`, which carries line times only.
    if let Some(lines) = text("lyricsfile")
        .map(|y| parse_lrc(&lyricsfile_to_lrc(y)))
        .filter(|l| !l.is_empty())
    {
        return Some(LyricsView::Synced { lines });
    }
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

/// A YAML scalar as LRCLIB writes it: double-quoted with `\"` and `\\`
/// escapes (and `\n`, `\t`, made spaces), single-quoted, or plain.
fn yaml_scalar(v: &str) -> String {
    let v = v.trim();
    if let Some(q) = v.strip_prefix('"') {
        let mut out = String::new();
        let mut chars = q.chars();
        while let Some(c) = chars.next() {
            match c {
                '"' => break,
                '\\' => match chars.next() {
                    Some('n' | 't' | 'r') => out.push(' '),
                    Some(e) => out.push(e),
                    None => break,
                },
                c => out.push(c),
            }
        }
        return out;
    }
    if let Some(q) = v.strip_prefix('\'') {
        return q.strip_suffix('\'').unwrap_or(q).replace("''", "'");
    }
    v.to_string()
}

fn lrc_time(ms: u64) -> String {
    format!("{:02}:{:02}.{:03}", ms / 60_000, ms / 1000 % 60, ms % 1000)
}

/// LRCLIB's `lyricsfile` (YAML: `lines`, each `text`, `start_ms` and
/// `words`, each `text` and `start_ms`) as enhanced LRC, so it is parsed,
/// sanitized and capped like any other. Only that shape is read; other keys
/// are skipped, and a line or word with no start is left out.
pub fn lyricsfile_to_lrc(yaml: &str) -> String {
    #[derive(Default)]
    struct Line {
        text: String,
        at: Option<u64>,
        words: Vec<(String, Option<u64>)>,
    }
    let mut lines: Vec<Line> = Vec::new();
    let mut in_lines = false;
    for raw in yaml.lines().take(20_000) {
        let indent = raw.len() - raw.trim_start().len();
        let t = raw.trim();
        if indent == 0 && !t.starts_with('-') {
            in_lines = t == "lines:";
            continue;
        }
        if !in_lines {
            continue;
        }
        let (item, body) = match t.strip_prefix("- ") {
            Some(b) => (true, b),
            None => (false, t),
        };
        let Some((key, value)) = body.split_once(':') else {
            continue;
        };
        match (indent, item, key.trim()) {
            (0, true, k) => {
                lines.push(Line::default());
                if k == "text" {
                    if let Some(l) = lines.last_mut() {
                        l.text = yaml_scalar(value);
                    }
                }
            }
            (2, false, "text") => {
                if let Some(l) = lines.last_mut() {
                    l.text = yaml_scalar(value);
                }
            }
            (2, false, "start_ms") => {
                if let Some(l) = lines.last_mut() {
                    l.at = value.trim().parse().ok();
                }
            }
            (2, true, k) => {
                if let Some(l) = lines.last_mut() {
                    let text = if k == "text" {
                        yaml_scalar(value)
                    } else {
                        String::new()
                    };
                    l.words.push((text, None));
                }
            }
            (4, false, k) => {
                if let Some(w) = lines.last_mut().and_then(|l| l.words.last_mut()) {
                    match k {
                        "text" => w.0 = yaml_scalar(value),
                        "start_ms" => w.1 = value.trim().parse().ok(),
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }
    let mut out = String::new();
    for l in lines {
        let Some(at) = l.at else { continue };
        out.push('[');
        out.push_str(&lrc_time(at));
        out.push(']');
        let words: Vec<_> = l
            .words
            .iter()
            .filter_map(|(t, a)| Some((t, (*a)?)))
            .collect();
        if words.is_empty() {
            out.push_str(&l.text.replace(['\n', '\r'], " "));
        }
        for (t, a) in words {
            out.push('<');
            out.push_str(&lrc_time(a));
            out.push('>');
            out.push_str(&t.replace(['\n', '\r'], " "));
        }
        out.push('\n');
    }
    out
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

/// A line's text and, when it has `<mm:ss.xx>` word tags, its words (text
/// before the first tag starts at the line's time `at_ms`). A `<…>` that is
/// not a time stays text. Words with no text (A2's closing tag) are dropped;
/// a line that would be cut short gets no words.
fn words(rest: &str, at_ms: u64) -> (String, Vec<Word>) {
    let mut words = Vec::new();
    let mut cur = (at_ms, String::new());
    let mut tagged = false;
    let mut rest = rest;
    while let Some(i) = rest.find('<') {
        let after = &rest[i + 1..];
        let Some(ms) = after.split_once('>').and_then(|(tag, _)| stamp(tag)) else {
            cur.1.push_str(&rest[..=i]);
            rest = after;
            continue;
        };
        cur.1.push_str(&rest[..i]);
        words.push(std::mem::replace(&mut cur, (ms, String::new())));
        tagged = true;
        rest = after.split_once('>').map_or("", |(_, t)| t);
    }
    cur.1.push_str(rest);
    words.push(cur);
    let joined: String = words.iter().map(|w| w.1.as_str()).collect();
    let text = clean(&joined);
    if !tagged || joined.trim().chars().count() > LINE_CHARS {
        return (text, Vec::new());
    }
    let words: Vec<Word> = words
        .into_iter()
        .map(|(at_ms, t)| Word {
            at_ms,
            text: sanitize(&t).replace('\t', " "),
        })
        .filter(|w| !w.text.is_empty())
        .collect();
    // Trimmed like the line, so the words join to exactly `text`.
    let n = words.len();
    let words = words
        .into_iter()
        .enumerate()
        .map(|(i, mut w)| {
            if i == 0 {
                w.text = w.text.trim_start().to_string();
            }
            if i + 1 == n {
                w.text = w.text.trim_end().to_string();
            }
            w
        })
        .filter(|w| !w.text.is_empty())
        .collect();
    (text, words)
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
        // Word times are written for the earliest of a repeated line's stamps.
        let Some(&first) = stamps.iter().min() else {
            continue;
        };
        let (text, words) = words(rest, first);
        // A repeated line's word times move with its own stamp.
        out.extend(stamps.into_iter().map(|at_ms| {
            SyncedLine {
                at_ms,
                text: text.clone(),
                words: words
                    .iter()
                    .map(|w| Word {
                        at_ms: (w.at_ms + at_ms).saturating_sub(first),
                        text: w.text.clone(),
                    })
                    .collect(),
            }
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
    fn enhanced_lrc_word_tags() {
        let lines = parse_lrc(
            "[00:12.00] <00:12.34>Never <00:12.80>gonna <00:13.10>give<00:13.50>\n[00:20.00]Plain <b> line\n[00:30.00]<00:31.00>Two <xx:yy>bad <00:32.00>end\n[01:00.00][00:40.00]<00:40.50>Again",
        );
        let w = |l: &SyncedLine| {
            l.words
                .iter()
                .map(|w| (w.at_ms, w.text.clone()))
                .collect::<Vec<_>>()
        };
        assert_eq!(lines[0].text, "Never gonna give");
        assert_eq!(
            w(&lines[0]),
            vec![
                (12_340, "Never ".into()),
                (12_800, "gonna ".into()),
                (13_100, "give".into())
            ]
        );
        assert_eq!(
            lines[0]
                .words
                .iter()
                .map(|w| w.text.as_str())
                .collect::<String>(),
            lines[0].text
        );
        // No tags, or only a malformed one: the line as before.
        assert_eq!(
            (lines[1].text.as_str(), lines[1].words.len()),
            ("Plain <b> line", 0)
        );
        assert_eq!(lines[2].text, "Two <xx:yy>bad end");
        assert_eq!(
            w(&lines[2]),
            vec![(31_000, "Two <xx:yy>bad ".into()), (32_000, "end".into())]
        );
        // A repeated line's words follow each stamp.
        assert_eq!(w(&lines[3]), vec![(40_500, "Again".into())]);
        assert_eq!(w(&lines[4]), vec![(60_500, "Again".into())]);
        // Plain lines carry no `words` key.
        assert!(!serde_json::to_string(&lines[1]).unwrap().contains("words"));
    }

    #[test]
    fn lyricsfile_words_win_over_synced_lyrics() {
        // Trimmed from LRCLIB's /api/get/1000 (Dec 2026), plus an escape,
        // an unknown key, a line with no start and a line with no words.
        let yaml = r#"version: "1.0"
metadata:
  title: Mastermind
  duration_ms: 191039
lines:
- text: "Once upon a time "
  start_ms: 8719
  end_ms: 16274
  words:
  - text: "Once "
    start_ms: 8719
    end_ms: 8980
    extra: 1
  - text: "upon "
    start_ms: 8980
  - text: "a \"time\" "
    start_ms: 9462
- text: "no start"
  words: []
- text: 'It''s plain'
  start_ms: 20000
"#;
        let body = serde_json::json!({
            "syncedLyrics": "[00:08.72]Once upon a time\n[00:20.00]It's plain",
            "lyricsfile": yaml,
            "hasWordSync": true,
        })
        .to_string();
        let Some(LyricsView::Synced { lines }) = parse_answer(&body) else {
            panic!("not synced")
        };
        assert_eq!(lines.len(), 2);
        assert_eq!(lines[0].at_ms, 8719);
        assert_eq!(lines[0].text, "Once upon a \"time\"");
        assert_eq!(
            lines[0].words.iter().map(|w| w.at_ms).collect::<Vec<_>>(),
            vec![8719, 8980, 9462]
        );
        assert_eq!(
            (lines[1].text.as_str(), lines[1].words.len()),
            ("It's plain", 0)
        );
        // Malformed or empty: syncedLyrics as before.
        let body =
            serde_json::json!({"syncedLyrics": "[00:01.00]A", "lyricsfile": "lines: nonsense"})
                .to_string();
        let Some(LyricsView::Synced { lines }) = parse_answer(&body) else {
            panic!("not synced")
        };
        assert_eq!(lines[0].text, "A");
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
    fn asks_once_per_track_only_while_the_view_shows() {
        let mut l = Lyrics::default();
        assert_eq!(l.wanted(Some(track("x")), true, 0), None, "not showing");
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
        assert_eq!(l.wanted(Some(track("y")), true, 0), None, "view closed");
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
