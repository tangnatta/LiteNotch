//! The lyrics lookup over real songs, offline: LRCLIB's answers recorded by
//! `cargo run -p litenotch-app --example lyrics_eval` (trimmed to what the
//! picker reads, no lyrics), each expected id checked by hand to be the same
//! song and version. A wrong song's lyrics is worse than none, so every
//! `expect` must hold exactly.

use litenotch_core::lyrics::{lookup, Answer, Request, Track};
use serde_json::Value;

#[test]
fn recorded_songs_pick_the_right_lyrics() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("fixtures/lyrics/cases.json")).expect("fixture");
    assert!(cases.len() >= 40);
    for c in &cases {
        let s = |k: &str| c[k].as_str().unwrap_or_default().to_string();
        let track = Track {
            title: s("title"),
            artist: s("artist"),
            album: s("album"),
            duration_secs: c["duration"].as_u64(),
        };
        let mut answers = c["answers"].as_array().expect("answers").iter();
        let got = lookup(&track, |req| {
            let a = answers.next().expect("no more requests than recorded");
            let kind = if matches!(req, Request::Get) {
                "get"
            } else {
                "search"
            };
            assert_eq!(a["req"], kind, "{}", track.title);
            match a["status"].as_u64() {
                Some(200) => Answer::Body(a["body"].to_string()),
                Some(404) => Answer::NotFound,
                Some(429) => Answer::TooMany(None),
                _ => Answer::Failed,
            }
        });
        let id = match &got {
            Answer::Body(b) => serde_json::from_str::<Value>(b)
                .ok()
                .and_then(|v| v["id"].as_i64()),
            _ => None,
        };
        assert_eq!(
            id,
            c["expect"].as_i64(),
            "{} / {} ({})",
            track.title,
            track.artist,
            s("note")
        );
        assert!(
            answers.next().is_none(),
            "{}: fewer requests than recorded",
            track.title
        );
    }
}
