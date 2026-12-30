//! Runs the lyrics lookup (get, then search) live against lrclib.net over a
//! list of songs, one request a second, stopping at a 429, and records the
//! answers trimmed to what the picker reads (no lyrics text):
//!
//! ```sh
//! cargo run -p litenotch-app --example lyrics_eval -- cases.tsv out.json
//! ```
//!
//! `cases.tsv`: title, artist, album, seconds, note (tab-separated). The
//! output's `expect` is filled with what was picked; check each by hand and
//! fix it before committing it as `crates/core/tests/fixtures/lyrics/cases.json`.

use std::thread::sleep;
use std::time::Duration;

use litenotch_core::lyrics::{lookup, Answer, Request, Track};
use litenotch_platform::lyrics::{fetch, search, Reply};
use serde_json::{json, Value};

/// Lyrics fields become "x" (or a one-line LRC); everything else the picker reads stays.
fn trim(v: &Value) -> Value {
    let mut out = json!({});
    for key in [
        "id",
        "trackName",
        "artistName",
        "albumName",
        "duration",
        "instrumental",
    ] {
        if let Some(x) = v.get(key) {
            out[key] = x.clone();
        }
    }
    let has = |k: &str| {
        v.get(k)
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty())
    };
    if has("syncedLyrics") {
        out["syncedLyrics"] = json!("[00:01.00]x");
    }
    if has("plainLyrics") {
        out["plainLyrics"] = json!("x");
    }
    out
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let input = std::fs::read_to_string(&args[0]).expect("cases");
    let mut out = vec![];
    let mut stopped = false;
    for line in input.lines().filter(|l| !l.trim().is_empty()) {
        let f: Vec<&str> = line.split('\t').collect();
        let track = Track {
            title: f[0].into(),
            artist: f[1].into(),
            album: f[2].into(),
            duration_secs: f[3].parse().ok(),
        };
        let mut answers = vec![];
        let answer = lookup(&track, |req| {
            if stopped {
                return Answer::Failed;
            }
            sleep(Duration::from_secs(1));
            let (kind, reply) = match req {
                Request::Get => (
                    "get",
                    fetch(
                        &track.title,
                        &track.artist,
                        &track.album,
                        track.duration_secs,
                    ),
                ),
                Request::Search { title, artist } => ("search", search(title, artist)),
            };
            let (status, body) = match &reply {
                Reply::Body(b) => (200, serde_json::from_str::<Value>(b).ok()),
                Reply::NotFound => (404, None),
                Reply::TooMany(_) => (429, None),
                Reply::Failed => (0, None),
            };
            let body = body.map(|b| match b.as_array() {
                Some(a) => Value::Array(a.iter().map(trim).collect()),
                None => trim(&b),
            });
            answers.push(json!({"req": kind, "status": status, "body": body.clone()}));
            match reply {
                Reply::TooMany(s) => {
                    stopped = true;
                    Answer::TooMany(s)
                }
                Reply::NotFound => Answer::NotFound,
                Reply::Failed => Answer::Failed,
                // The trimmed body, so a replay of the recording gives the same pick.
                Reply::Body(_) => Answer::Body(body.map(|b| b.to_string()).unwrap_or_default()),
            }
        });
        let picked = match &answer {
            Answer::Body(b) => serde_json::from_str::<Value>(b)
                .ok()
                .and_then(|v| v["id"].as_i64()),
            _ => None,
        };
        let how = match (&answer, answers.len()) {
            (Answer::Body(_), 1) => "get",
            (Answer::Body(_), _) => "search",
            (Answer::NotFound, _) => "none",
            _ => "error",
        };
        println!(
            "{how}\t{picked:?}\t{}\t{}\t{}",
            f[0],
            f[1],
            f.get(4).unwrap_or(&"")
        );
        out.push(json!({
            "title": f[0], "artist": f[1], "album": f[2], "duration": track.duration_secs,
            "note": f.get(4).unwrap_or(&""), "expect": picked, "answers": answers,
        }));
        if stopped {
            eprintln!("429: stopped");
            break;
        }
    }
    std::fs::write(&args[1], serde_json::to_string_pretty(&out).expect("json")).expect("write");
}
