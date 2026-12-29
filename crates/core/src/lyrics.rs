//! Song lyrics from LRCLIB (lrclib.net), for the Music page's lyrics view.
//!
//! Pure state: the core decides when to ask (`Lyrics::wanted`), the platform
//! layer asks (`Effect::FetchLyrics`) and hands back what came
//! (`Input::LyricsFetched`). Answers are parsed and sanitized here, and kept
//! in memory only, for the last `CACHE_TRACKS` tracks.

use std::collections::VecDeque;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use unicode_normalization::UnicodeNormalization;

use crate::agent::hooks::truncate_chars;
use crate::agent::sanitize;
use crate::media::NowPlaying;

pub const CACHE_TRACKS: usize = 30;
/// The cache's text (keys and lines, UTF-8 bytes) stays under this. One
/// entry is at most 400 lines of 200 chars, words again: 640 KB.
pub const CACHE_BYTES: usize = 1024 * 1024;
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
            // NFC: LRCLIB matches exact strings and players may report NFD.
            title: np.title.nfc().collect(),
            artist: np.artist.nfc().collect(),
            album: np.album.nfc().collect(),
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
                self.cache.push_back((track, view));
                while self.cache.len() > CACHE_TRACKS
                    || (self.cache.len() > 1 && self.cache_bytes() > CACHE_BYTES)
                {
                    self.cache.pop_front();
                }
            }
            None => self.failed = Some(track),
        }
    }

    fn cache_bytes(&self) -> usize {
        self.cache.iter().map(|(t, v)| entry_bytes(t, v)).sum()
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

fn entry_bytes(t: &Track, v: &LyricsView) -> usize {
    let lines = match v {
        LyricsView::Synced { lines } => lines
            .iter()
            .map(|l| l.text.len() + l.words.iter().map(|w| w.text.len()).sum::<usize>())
            .sum(),
        LyricsView::Plain { lines } => lines.iter().map(String::len).sum(),
        _ => 0,
    };
    t.title.len() + t.artist.len() + t.album.len() + lines
}

/// One request to LRCLIB: the exact `/api/get`, or `/api/search` by title
/// and artist.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Request {
    Get,
    Search { title: String, artist: String },
}

/// Search answers looked at, at most; a longer list is cut.
pub const MAX_CANDIDATES: usize = 50;
/// How far a candidate's length may be from the song's.
pub const DURATION_SLACK_SECS: f64 = 3.0;

/// Finds a track's lyrics: `/api/get` first (exact), and on 404 up to two
/// searches (cleaned title with the full artist, then the first artist),
/// keeping only a candidate that is this song (`pick`). `ask` makes one
/// request; at most three are made.
pub fn lookup(track: &Track, mut ask: impl FnMut(&Request) -> Answer) -> Answer {
    match ask(&Request::Get) {
        Answer::NotFound => {}
        other => return other,
    }
    let title = strip_decorations(&track.title);
    let mut artists = vec![track.artist.clone()];
    let first = primary_artist(&track.artist);
    if first != track.artist {
        artists.push(first);
    }
    let mut failed = false;
    for artist in artists {
        let req = Request::Search {
            title: title.clone(),
            artist,
        };
        match ask(&req) {
            Answer::Body(body) => {
                if let Some(found) = pick(track, &body) {
                    return Answer::Body(found);
                }
            }
            Answer::NotFound => {}
            // A reply over the cap (a common title) fails; the next,
            // narrower search may still fit.
            Answer::Failed => failed = true,
            other => return other,
        }
    }
    if failed {
        Answer::Failed
    } else {
        Answer::NotFound
    }
}

/// Words in brackets or after " - " that do not change the recording.
fn is_noise(part: &str) -> bool {
    let l = part.trim().to_lowercase();
    ["feat", "ft.", "with "].iter().any(|p| l.starts_with(p))
        || l.contains("remaster")
        || l == "single"
        || l == "ep"
}

/// The title or album without what does not name a different recording:
/// " (feat. …)", "(with …)", "[Remastered 2011]", " - Single", " - EP"
/// dropped. Anything else in brackets or after " - " (Live, Remix, Radio
/// Edit) is kept, written as "(…)", so "Song - Live", "Song [Live]" and
/// "Song (Live)" are one title and none equals "Song".
pub fn strip_decorations(s: &str) -> String {
    let mut out = String::new();
    let mut rest = s;
    while let Some(i) = rest.find(['(', '[']) {
        let close = if rest[i..].starts_with('(') { ')' } else { ']' };
        let Some(end) = rest[i..].find(close).map(|j| i + j) else {
            break;
        };
        out.push_str(&rest[..i]);
        let inner = &rest[i + 1..end];
        if !is_noise(inner) {
            out.push_str(&format!("({})", inner.trim()));
        }
        rest = &rest[end + 1..];
    }
    out.push_str(rest);
    let mut t = out.trim().to_string();
    while let Some(i) = t.rfind(" - ") {
        let tail = t[i + 3..].trim().to_string();
        t.truncate(i);
        if !is_noise(&tail) {
            t.push_str(&format!(" ({tail})"));
            break;
        }
    }
    t.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The first of several artists: before ",", "&", " feat." or " x ".
pub fn primary_artist(artist: &str) -> String {
    let low = artist.to_ascii_lowercase();
    let cut = [",", "&", " feat.", " ft.", " x "]
        .iter()
        .filter_map(|sep| low.find(sep))
        .min()
        .unwrap_or(artist.len());
    artist[..cut].trim().to_string()
}

fn has_live(s: &str) -> bool {
    s.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .any(|w| w == "live")
}

fn norm(s: &str) -> String {
    strip_decorations(&s.nfc().collect::<String>()).to_lowercase()
}

/// The best `/api/search` candidate for this track, as a `/api/get`-shaped
/// body for `parse_answer`: same title (normalised), artist containing the
/// first artist, length within `DURATION_SLACK_SECS` (when known); synced
/// before plain before instrumental, then the closest length. `None` when
/// nothing is this song.
pub fn pick(track: &Track, body: &str) -> Option<String> {
    let v: Value = serde_json::from_str(body).ok()?;
    let title = norm(&track.title);
    let artist = norm(&primary_artist(&track.artist));
    let has = |c: &Value, key: &str| {
        c.get(key)
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty())
    };
    v.as_array()?
        .iter()
        .take(MAX_CANDIDATES)
        .filter(|c| c.is_object())
        .filter(|c| c.get("trackName").and_then(Value::as_str).map(norm) == Some(title.clone()))
        .filter(|c| {
            c.get("artistName")
                .and_then(Value::as_str)
                .is_some_and(|a| norm(a).contains(&artist))
        })
        // LRCLIB has live recordings filed under the studio title with only
        // the album saying "[Live]": no live take unless one was asked for.
        .filter(|c| {
            let album = c.get("albumName").and_then(Value::as_str).unwrap_or("");
            !has_live(album) || has_live(&track.album) || has_live(&track.title)
        })
        .filter_map(|c| {
            let off = match track.duration_secs {
                Some(d) => {
                    let off = (c.get("duration")?.as_f64()? - d as f64).abs();
                    (off <= DURATION_SLACK_SECS).then_some(off)?
                }
                None => 0.0,
            };
            let kind = if has(c, "syncedLyrics") || has(c, "lyricsfile") {
                0
            } else if has(c, "plainLyrics") {
                1
            } else {
                2
            };
            Some((kind, off, c))
        })
        .min_by(|a, b| {
            (a.0, a.1)
                .partial_cmp(&(b.0, b.1))
                .unwrap_or(std::cmp::Ordering::Equal)
        })
        .map(|(_, _, c)| c.to_string())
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

    fn room39(album: &str, title: &str, secs: u64) -> Track {
        Track {
            title: title.into(),
            artist: "Room 39, โป่ง หินเหล็กไฟ".into(),
            album: album.into(),
            duration_secs: Some(secs),
        }
    }

    /// Shaped like lrclib's `/api/search?track_name=บอกตัวเอง&artist_name=Room 39`.
    fn room39_search() -> String {
        serde_json::json!([
            {"id": 35368144, "trackName": "บอกตัวเอง", "artistName": "Room 39",
             "albumName": "Collection", "duration": 301.0, "syncedLyrics": "[00:01.00]decoy"},
            {"id": 23298044, "trackName": "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ)",
             "artistName": "Room 39", "albumName": "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ) - Single",
             "duration": 228.0, "plainLyrics": "plain only"},
            {"id": 34727210, "trackName": "บอกตัวเอง", "artistName": "Room 39 & โป่ง หินเหล็กไฟ",
             "albumName": "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ) - Single",
             "duration": 228.0, "syncedLyrics": "[00:10.00]right song"},
        ])
        .to_string()
    }

    fn id(body: &str) -> i64 {
        serde_json::from_str::<Value>(body).unwrap()["id"]
            .as_i64()
            .unwrap()
    }

    #[test]
    fn the_room39_song_is_found_through_search() {
        let single = "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ) - Single";
        for t in [
            room39(single, "บอกตัวเอง", 228),
            room39(single, "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ)", 228),
            room39(single, "บอกตัวเอง", 230),
        ] {
            let got = pick(&t, &room39_search()).expect("found");
            assert_eq!(id(&got), 34727210, "synced wins over plain");
            assert!(matches!(
                parse_answer(&got),
                Some(LyricsView::Synced { .. })
            ));
        }
        // 232 s is 4 off: not this song; the 301 s decoy never is.
        assert_eq!(
            pick(&room39(single, "บอกตัวเอง", 232), &room39_search()),
            None
        );
        assert_eq!(
            pick(&room39(single, "บอกตัวเอง", 300), &room39_search()).map(|b| id(&b)),
            Some(35368144)
        );
    }

    #[test]
    fn nothing_within_the_length_slack_is_not_found() {
        let t = room39("x", "บอกตัวเอง", 100);
        assert_eq!(pick(&t, &room39_search()), None);
        let mut l = vec![];
        let got = lookup(&t, |r| {
            l.push(r.clone());
            match r {
                Request::Get => Answer::NotFound,
                Request::Search { .. } => Answer::Body(room39_search()),
            }
        });
        assert_eq!(got, Answer::NotFound);
        assert_eq!(l.len(), 3, "get, then two searches, no more");
    }

    #[test]
    fn instrumental_only_when_nothing_else() {
        let t = track("Song");
        let inst = serde_json::json!({"trackName":"Song","artistName":"A","duration":200,"instrumental":true});
        let plain = serde_json::json!({"trackName":"Song","artistName":"A","duration":201,"plainLyrics":"la"});
        let one = pick(&t, &serde_json::json!([inst]).to_string()).unwrap();
        assert_eq!(parse_answer(&one), Some(LyricsView::Instrumental));
        let two = pick(&t, &serde_json::json!([inst, plain]).to_string()).unwrap();
        assert!(matches!(parse_answer(&two), Some(LyricsView::Plain { .. })));
    }

    #[test]
    fn bad_search_answers_pick_nothing() {
        let t = track("Song");
        for body in ["[]", "{", "{}", "null", "[1, \"x\", null]", ""] {
            assert_eq!(pick(&t, body), None, "{body}");
        }
        // Only the first MAX_CANDIDATES are looked at.
        let mut many = vec![
            serde_json::json!({"trackName":"Other","artistName":"A","duration":200});
            MAX_CANDIDATES
        ];
        many.push(serde_json::json!({"trackName":"Song","artistName":"A","duration":200,"plainLyrics":"x"}));
        assert_eq!(pick(&t, &serde_json::json!(many).to_string()), None);
        many.truncate(1);
        many.push(serde_json::json!({"trackName":"Song","artistName":"A","duration":200,"plainLyrics":"x"}));
        assert!(pick(&t, &serde_json::json!(many).to_string()).is_some());
    }

    #[test]
    fn nfd_and_nfc_are_the_same_title() {
        // Thai has no NFC compositions, so its two forms are equal; Latin does.
        assert_eq!("บอกตัวเอง".nfd().collect::<String>(), "บอกตัวเอง");
        let nfd = "Cafe\u{301}";
        let t = Track {
            title: nfd.into(),
            artist: "A".into(),
            album: String::new(),
            duration_secs: Some(200),
        };
        let body = serde_json::json!([{"trackName":"Caf\u{e9}","artistName":"a","duration":200,"plainLyrics":"x"}]);
        assert!(pick(&t, &body.to_string()).is_some());
        let np = NowPlaying {
            title: nfd.into(),
            artist: "A".into(),
            ..Default::default()
        };
        assert_eq!(Track::of(&np).unwrap().title, "Caf\u{e9}", "sent as NFC");
    }

    #[test]
    fn requests_stop_early_and_are_capped() {
        let t = room39(
            "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ) - Single",
            "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ)",
            228,
        );
        let run = |answers: Vec<Answer>| {
            let mut asked = vec![];
            let mut it = answers.into_iter();
            let got = lookup(&t, |r| {
                asked.push(r.clone());
                it.next().unwrap_or(Answer::Failed)
            });
            (got, asked)
        };
        let (got, asked) = run(vec![Answer::Body("{}".into())]);
        assert_eq!(
            (got, asked),
            (Answer::Body("{}".into()), vec![Request::Get])
        );
        let (got, asked) = run(vec![Answer::TooMany(Some(5))]);
        assert_eq!((got, asked.len()), (Answer::TooMany(Some(5)), 1));
        let (got, asked) = run(vec![
            Answer::NotFound,
            Answer::Body("[]".into()),
            Answer::Body(room39_search()),
        ]);
        assert_eq!(
            id(match &got {
                Answer::Body(b) => b,
                _ => panic!("{got:?}"),
            }),
            34727210
        );
        assert_eq!(
            asked,
            vec![
                Request::Get,
                Request::Search {
                    title: "บอกตัวเอง".into(),
                    artist: "Room 39, โป่ง หินเหล็กไฟ".into()
                },
                Request::Search {
                    title: "บอกตัวเอง".into(),
                    artist: "Room 39".into()
                },
            ]
        );
        let (got, asked) = run(vec![
            Answer::NotFound,
            Answer::Failed,
            Answer::Body(room39_search()),
        ]);
        assert!(matches!(got, Answer::Body(_)), "a failed search goes on");
        assert_eq!(asked.len(), 3);
        let (got, _) = run(vec![
            Answer::NotFound,
            Answer::Failed,
            Answer::Body("[]".into()),
        ]);
        assert_eq!(
            got,
            Answer::Failed,
            "a failure is not reported as not found"
        );
        // A single artist: one search only.
        let solo = Track {
            artist: "Room 39".into(),
            ..t.clone()
        };
        let mut n = 0;
        assert_eq!(
            lookup(&solo, |_| {
                n += 1;
                Answer::NotFound
            }),
            Answer::NotFound
        );
        assert_eq!(n, 2);
    }

    #[test]
    fn a_live_album_is_not_the_studio_song() {
        let t = Track {
            title: "Hotel California".into(),
            artist: "Eagles".into(),
            album: "Hotel California".into(),
            duration_secs: Some(391),
        };
        let live = serde_json::json!([{"id": 1, "trackName": "Hotel California", "artistName": "Eagles",
            "albumName": "Hell Freezes Over (Remastered) [Live]", "duration": 391, "syncedLyrics": "[00:01.00]x"}]);
        assert_eq!(pick(&t, &live.to_string()), None);
        let asked = Track {
            album: "Live at the Forum".into(),
            ..t
        };
        assert!(pick(&asked, &live.to_string()).is_some());
    }

    #[test]
    fn decorations_and_artists() {
        assert_eq!(
            strip_decorations("Song (feat. X) [Remastered] - Single"),
            "Song"
        );
        assert_eq!(strip_decorations("Album - EP"), "Album");
        assert_eq!(strip_decorations("Song (Live)"), "Song (Live)");
        assert_eq!(strip_decorations("Song [Live]"), "Song (Live)");
        assert_eq!(strip_decorations("Song - Live"), "Song (Live)");
        assert_eq!(strip_decorations("Song - Remastered 2011"), "Song");
        assert_eq!(strip_decorations("Song (Remastered 2011) - Single"), "Song");
        assert_eq!(strip_decorations("Song (with X)"), "Song");
        assert_eq!(strip_decorations("Broken (feat. X"), "Broken (feat. X");
        assert_eq!(primary_artist("A & B"), "A");
        assert_eq!(primary_artist("A x B"), "A");
        assert_eq!(primary_artist("A feat. B"), "A");
        assert_eq!(primary_artist("Solo"), "Solo");
    }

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
        // 60 tracks, every other one found through a search; only the
        // picked candidate's parsed lines are kept, and at most 50 tracks.
        for i in 0..60 {
            let t = track(&i.to_string());
            let answer = lookup(&t, |r| match r {
                Request::Get => Answer::NotFound,
                Request::Search { .. } if i % 2 == 0 => Answer::Body(
                    serde_json::json!([{"trackName": i.to_string(), "artistName": "A",
                        "duration": 200, "plainLyrics": "la"}, {"other": "x"}])
                    .to_string(),
                ),
                Request::Search { .. } => Answer::Body("[]".into()),
            });
            l.answer(t, answer, 0);
        }
        assert_eq!(l.cache.len(), CACHE_TRACKS);
        assert!(l.cached(&track("0")).is_none());
        assert!(matches!(
            l.cached(&track("58")),
            Some(LyricsView::Plain { .. })
        ));
        assert_eq!(l.cached(&track("59")), Some(&LyricsView::NotFound));
        assert!(
            l.cached(&track("29")).is_none(),
            "30 kept, not-found counted"
        );
        assert!(l.cached(&track("30")).is_some());
    }

    #[test]
    fn the_cache_is_bounded_in_bytes() {
        let mut l = Lyrics::default();
        // Each 400 lines of 200 4-byte chars, 320 KB: three fit under 1 MB.
        let big =
            serde_json::json!({"plainLyrics": vec!["😀".repeat(LINE_CHARS); MAX_LINES].join("\n")})
                .to_string();
        for i in 0..5 {
            l.answer(track(&i.to_string()), Answer::Body(big.clone()), 0);
            assert!(l.cache_bytes() <= CACHE_BYTES);
        }
        assert_eq!(l.cache.len(), 3, "evicted before 30");
        assert!(l.cached(&track("1")).is_none());
        assert!(l.cached(&track("4")).is_some());
        // The biggest entry possible still fits alone.
        let line = SyncedLine {
            at_ms: 0,
            text: "😀".repeat(LINE_CHARS),
            words: vec![Word {
                at_ms: 0,
                text: "😀".repeat(LINE_CHARS),
            }],
        };
        let max = LyricsView::Synced {
            lines: vec![line; MAX_LINES],
        };
        assert!(entry_bytes(&track("x"), &max) < CACHE_BYTES);
    }
}
