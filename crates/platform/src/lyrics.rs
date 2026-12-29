//! Asks lrclib.net for one song's lyrics.
//!
//! Only when the user turned lyrics on (`media.lyrics`) and opened the
//! lyrics view; the core decides when. Sends the song's title, artist, album
//! and length and nothing else (a search sends only title and artist): a client name with no version, no cookies.
//! Through `/usr/bin/curl`, like the update check: HTTPS only, no redirects,
//! 10 s, 256 KB. Values go to curl as separate arguments, which encodes them;
//! nothing is put through a shell.

use std::io::Read;
use std::process::{Command, Stdio};

const CURL: &str = "/usr/bin/curl";
const API: &str = "https://lrclib.net/api/get";
const SEARCH: &str = "https://lrclib.net/api/search";
pub const MAX_BYTES: usize = 256 * 1024;
/// The body's cap plus room for the headers.
const MAX_REPLY: usize = MAX_BYTES + 16 * 1024;
const USER_AGENT: &str = "LiteNotch (https://github.com/tangnatta/LiteNotch)";

/// What came back.
#[derive(Debug, Clone, PartialEq)]
pub enum Reply {
    Body(String),
    NotFound,
    /// 429, with `Retry-After` in seconds when given as a number.
    TooMany(Option<u64>),
    Failed,
}

pub fn curl_args(
    title: &str,
    artist: &str,
    album: &str,
    duration_secs: Option<u64>,
) -> Vec<String> {
    let duration = duration_secs.map(|d| d.to_string());
    let mut fields = vec![
        ("track_name", title),
        ("artist_name", artist),
        ("album_name", album),
    ];
    if let Some(d) = &duration {
        fields.push(("duration", d));
    }
    args_for(API, &fields)
}

/// `/api/search` by title and artist only.
pub fn search_args(title: &str, artist: &str) -> Vec<String> {
    args_for(SEARCH, &[("track_name", title), ("artist_name", artist)])
}

fn args_for(url: &str, fields: &[(&str, &str)]) -> Vec<String> {
    let mut args: Vec<String> = [
        "-q", // must be first: no ~/.curlrc
        "--silent",
        "--include",
        "--proto",
        "=https",
        "--tlsv1.2",
        "--max-time",
        "10",
        "--max-filesize",
        "262144",
        "--user-agent",
        USER_AGENT,
        "--get",
    ]
    .map(String::from)
    .to_vec();
    // `name=value`: curl encodes the value as it is (no `@file` reading).
    for (name, value) in fields {
        args.push("--data-urlencode".into());
        args.push(format!("{name}={value}"));
    }
    args.push("--".into());
    args.push(url.into());
    args
}

/// Reads curl's `--include` output: the status line, headers, then the body.
pub fn parse_reply(out: &[u8]) -> Reply {
    if out.len() > MAX_REPLY {
        return Reply::Failed;
    }
    let text = String::from_utf8_lossy(out);
    let Some((head, body)) = text.split_once("\r\n\r\n") else {
        return Reply::Failed;
    };
    let mut lines = head.lines();
    let status = lines
        .next()
        .and_then(|l| l.split_whitespace().nth(1))
        .and_then(|s| s.parse::<u16>().ok());
    match status {
        Some(200) => Reply::Body(body.to_string()),
        Some(404) => Reply::NotFound,
        Some(429) => Reply::TooMany(lines.find_map(|l| {
            let (k, v) = l.split_once(':')?;
            if k.trim().eq_ignore_ascii_case("retry-after") {
                v.trim().parse().ok()
            } else {
                None
            }
        })),
        _ => Reply::Failed,
    }
}

/// Blocks for up to ten seconds; call it off the runtime thread.
pub fn fetch(title: &str, artist: &str, album: &str, duration_secs: Option<u64>) -> Reply {
    run(curl_args(title, artist, album, duration_secs))
}

/// Blocks for up to ten seconds; call it off the runtime thread.
pub fn search(title: &str, artist: &str) -> Reply {
    run(search_args(title, artist))
}

fn run(args: Vec<String>) -> Reply {
    let mut curl = Command::new(CURL);
    curl.args(args);
    match output_capped(curl) {
        Some(out) => parse_reply(&out),
        None => Reply::Failed,
    }
}

/// The command's stdout, never holding more than `MAX_REPLY + 1` bytes:
/// `--max-filesize` need not stop a reply that declares no length. `None`
/// when it says more (it is killed) or fails.
fn output_capped(mut command: Command) -> Option<Vec<u8>> {
    let mut child = command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let mut out = Vec::new();
    let read = child
        .stdout
        .take()?
        .take(MAX_REPLY as u64 + 1)
        .read_to_end(&mut out);
    let fits = read.is_ok() && out.len() <= MAX_REPLY;
    if !fits {
        let _ = child.kill();
    }
    let ok = child.wait().ok()?.success();
    (fits && ok).then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_request_is_https_only_with_values_as_separate_arguments() {
        let args = curl_args("A & B?", "@etc/passwd", "x=y", Some(200));
        assert_eq!(args[0], "-q", "~/.curlrc is not read");
        let has = |a: &str, b: &str| args.windows(2).any(|w| w == [a, b]);
        assert!(has("--proto", "=https"));
        assert!(
            !args.iter().any(|a| a == "--location" || a == "-L"),
            "no redirects"
        );
        assert!(has("--data-urlencode", "track_name=A & B?"));
        assert!(has("--data-urlencode", "artist_name=@etc/passwd"));
        assert!(has("--data-urlencode", "album_name=x=y"));
        assert!(has("--data-urlencode", "duration=200"));
        assert!(has("--user-agent", USER_AGENT));
        assert_eq!(args.last().map(String::as_str), Some(API));
        assert!(!curl_args("a", "b", "", None)
            .iter()
            .any(|a| a.starts_with("duration")));
        let s = search_args("t", "a");
        assert_eq!(s[..13], args[..13], "same safety flags");
        assert!(s
            .windows(2)
            .any(|w| w == ["--data-urlencode", "track_name=t"]));
        assert!(!s.iter().any(|a| a.starts_with("album_name")));
        assert_eq!(s.last().map(String::as_str), Some(SEARCH));
        let joined = args.join(" ");
        for private in ["Authorization", "Cookie", "--cookie"] {
            assert!(!joined.contains(private), "{private}");
        }
    }

    #[test]
    fn output_is_cut_off_at_the_cap() {
        // `yes` never ends: without the cap this would fill memory.
        assert_eq!(output_capped(Command::new("/usr/bin/yes")), None);
        let mut echo = Command::new("/bin/echo");
        echo.arg("hi");
        assert_eq!(output_capped(echo), Some(b"hi\n".to_vec()));
        assert_eq!(output_capped(Command::new("/usr/bin/false")), None);
    }

    #[test]
    fn replies_by_status() {
        let r = |s: &str| parse_reply(s.as_bytes());
        assert_eq!(
            r("HTTP/2 200\r\nx: y\r\n\r\n{\"a\":1}"),
            Reply::Body("{\"a\":1}".into())
        );
        assert_eq!(r("HTTP/2 404\r\n\r\n{}"), Reply::NotFound);
        assert_eq!(
            r("HTTP/2 429\r\nRetry-After: 120\r\n\r\n"),
            Reply::TooMany(Some(120))
        );
        assert_eq!(
            r("HTTP/1.1 429 Too Many\r\nretry-after: soon\r\n\r\n"),
            Reply::TooMany(None)
        );
        assert_eq!(r("HTTP/2 301\r\nLocation: x\r\n\r\n"), Reply::Failed);
        assert_eq!(r(""), Reply::Failed);
        let big = format!("HTTP/2 200\r\n\r\n{}", "x".repeat(MAX_BYTES * 2));
        assert_eq!(r(&big), Reply::Failed);
    }
}
