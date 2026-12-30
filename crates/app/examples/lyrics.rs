//! Looks up one song's lyrics through the app's real path (lrclib.net):
//!
//! ```sh
//! cargo run -p litenotch-app --example lyrics -- "บอกตัวเอง" "Room 39, โป่ง หินเหล็กไฟ" "บอกตัวเอง (feat. โป่ง หินเหล็กไฟ) - Single" 228
//! ```

use std::sync::mpsc;

use litenotch_app::ports::{MacPorts, Ports};
use litenotch_core::lyrics::{parse_answer, Answer, Track};

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let arg = |i: usize| a.get(i).cloned().unwrap_or_default();
    let track = Track {
        title: arg(0),
        artist: arg(1),
        album: arg(2),
        duration_secs: arg(3).parse().ok(),
    };
    let (tx, rx) = mpsc::channel();
    MacPorts::new().fetch_lyrics(track, Box::new(move |answer| drop(tx.send(answer))));
    match rx.recv() {
        Ok(Answer::Body(body)) => {
            let id = serde_json::from_str::<serde_json::Value>(&body)
                .ok()
                .map(|v| v["id"].clone());
            println!(
                "found id {id:?}: {:?}",
                parse_answer(&body).map(|v| format!("{v:?}").chars().take(160).collect::<String>())
            );
        }
        other => println!("{other:?}"),
    }
}
