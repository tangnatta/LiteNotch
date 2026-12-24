//! What a session did and said last, read from the tail of its own Claude
//! Code transcript (`~/.claude/projects/<project>/<session>.jsonl`). The
//! format is internal to Claude Code and may change; a line that does not
//! parse is skipped. Kept in memory only: commands can hold secrets.

use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::hooks::{sanitize, summarize};
use crate::usage::parse_rfc3339_ms;

/// Most bytes read from the end of a transcript.
pub const TAIL_BYTES: u64 = 256 * 1024;
/// Steps kept, newest first: the "Now" line and six before it.
pub const MAX_STEPS: usize = 7;
/// Longest reply kept, in chars.
pub const MAX_REPLY_CHARS: usize = 4000;

/// One tool call: `Bash` and its one-line argument.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Step {
    pub tool: String,
    pub text: String,
    pub at_ms: u64,
}

/// A session's recent steps and its last reply.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Activity {
    /// Newest first.
    pub steps: Vec<Step>,
    pub reply: Option<String>,
    /// The reply was longer than `MAX_REPLY_CHARS` and is cut.
    #[serde(default)]
    pub reply_cut: bool,
    /// A prompt came after the reply: it is the previous turn's.
    #[serde(default)]
    pub reply_previous: bool,
    /// The newest entry's time, for "No activity for 10m".
    pub last_ms: Option<u64>,
    /// When it was read.
    pub read_ms: u64,
}

/// Claude Code session ids are UUIDs; anything else is never made into a path.
pub fn valid_session_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

/// Parses the tail of a transcript (the first, possibly partial, line is skipped
/// when `partial`).
pub fn parse_tail(tail: &str, partial: bool, read_ms: u64) -> Activity {
    let mut steps = Vec::new();
    let mut reply: Vec<String> = Vec::new();
    let mut reply_previous = false;
    let mut last_ms = None;
    let mut lines = tail.lines();
    if partial {
        lines.next();
    }
    for line in lines {
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        let kind = v.get("type").and_then(Value::as_str).unwrap_or("");
        if kind != "user" && kind != "assistant" {
            continue;
        }
        let at = v
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(parse_rfc3339_ms);
        if at.is_some() {
            last_ms = at;
        }
        let content = v.pointer("/message/content");
        if kind == "user" {
            if v.get("isMeta").and_then(Value::as_bool) == Some(true) {
                continue;
            }
            let prompt = match content {
                Some(Value::String(_)) => true,
                Some(Value::Array(blocks)) => blocks
                    .iter()
                    .any(|b| b.get("type").and_then(Value::as_str) == Some("text")),
                _ => false,
            };
            // A new prompt: the text so far belongs to the previous turn.
            if prompt && !reply.is_empty() {
                reply_previous = true;
            }
            continue;
        }
        let Some(Value::Array(blocks)) = content else {
            continue;
        };
        for b in blocks {
            match b.get("type").and_then(Value::as_str) {
                Some("text") => {
                    let text = b.get("text").and_then(Value::as_str).unwrap_or("").trim();
                    if text.is_empty() {
                        continue;
                    }
                    if reply_previous {
                        reply.clear();
                        reply_previous = false;
                    }
                    reply.push(text.to_string());
                }
                Some("tool_use") => {
                    let name = b.get("name").and_then(Value::as_str).unwrap_or("tool");
                    let input = b.get("input").cloned().unwrap_or(Value::Null);
                    let (summary, _) = summarize(name, &input);
                    // The tool is shown beside it: no "Grep: " in front.
                    let summary = summary
                        .strip_prefix(&format!("{}: ", sanitize(name)))
                        .map_or(summary.clone(), str::to_string);
                    steps.push(Step {
                        tool: sanitize(name).chars().take(40).collect(),
                        text: summary,
                        at_ms: at.unwrap_or(0),
                    });
                }
                _ => {}
            }
        }
    }
    steps.reverse();
    steps.truncate(MAX_STEPS);
    let joined = sanitize(&reply.join("\n\n"));
    let reply_cut = joined.chars().count() > MAX_REPLY_CHARS;
    let reply = (!joined.is_empty()).then(|| joined.chars().take(MAX_REPLY_CHARS).collect());
    Activity {
        steps,
        reply,
        reply_cut,
        reply_previous,
        last_ms,
        read_ms,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn line(v: Value) -> String {
        v.to_string() + "\n"
    }

    fn tool(name: &str, input: Value, ts: &str) -> String {
        line(json!({"type":"assistant","timestamp":ts,
            "message":{"content":[{"type":"tool_use","name":name,"input":input}]}}))
    }

    fn text(t: &str, ts: &str) -> String {
        line(
            json!({"type":"assistant","timestamp":ts,"message":{"content":[{"type":"text","text":t}]}}),
        )
    }

    fn prompt(t: &str) -> String {
        line(json!({"type":"user","timestamp":"2026-12-24T10:00:00Z","message":{"content":t}}))
    }

    #[test]
    fn steps_newest_first_one_line_and_the_reply_after_the_last_prompt() {
        let tail = [
            prompt("first"),
            text("old reply", "2026-12-24T10:00:01Z"),
            prompt("go"),
            tool("Bash", json!({"command":"cargo test\necho hi"}), "2026-12-24T10:00:02Z"),
            line(json!({"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}})),
            tool("Read", json!({"file_path":"/a/b.rs"}), "2026-12-24T10:00:03Z"),
            text("## Done\n- one", "2026-12-24T10:00:04Z"),
            text("bye", "2026-12-24T10:00:05Z"),
        ]
        .concat();
        let a = parse_tail(&tail, false, 9);
        assert_eq!(a.steps.len(), 2);
        assert_eq!(a.steps[0].tool, "Read");
        assert_eq!(a.steps[1].text, "cargo test", "first line only");
        assert_eq!(a.reply.as_deref(), Some("## Done\n- one\n\nbye"));
        assert!(!a.reply_previous);
        assert_eq!(a.last_ms, parse_rfc3339_ms("2026-12-24T10:00:05Z"));
        assert_eq!(a.read_ms, 9);
    }

    #[test]
    fn while_working_the_reply_is_the_previous_turns() {
        let tail = [text("earlier", "2026-12-24T10:00:01Z"), prompt("next")].concat();
        let a = parse_tail(&tail, false, 0);
        assert_eq!(a.reply.as_deref(), Some("earlier"));
        assert!(a.reply_previous);
    }

    #[test]
    fn a_partial_first_line_and_junk_are_skipped_and_text_is_sanitized_and_capped() {
        let long = "x".repeat(MAX_REPLY_CHARS + 10);
        let tail = format!(
            "{{\"broken\nnot json\n{}{}",
            text("a\u{202E}b", "2026-12-24T10:00:01Z"),
            text(&long, "2026-12-24T10:00:02Z")
        );
        let a = parse_tail(&tail, true, 0);
        let r = a.reply.unwrap_or_default();
        assert!(r.starts_with("a\u{FFFD}b"));
        assert_eq!(r.chars().count(), MAX_REPLY_CHARS);
        assert!(a.reply_cut);
        let many: String = (0..20)
            .map(|i| {
                tool(
                    "Bash",
                    json!({"command": format!("c{i}")}),
                    "2026-12-24T10:00:02Z",
                )
            })
            .collect();
        let a = parse_tail(&many, false, 0);
        assert_eq!(a.steps.len(), MAX_STEPS);
        assert_eq!(a.steps[0].text, "c19");
    }

    #[test]
    fn only_uuid_like_ids_make_a_path() {
        assert!(valid_session_id("b1f33c15-7172-4612-a7cf-d05c5ce5b810"));
        for bad in ["", "../x", "a/b", "codex:1", "a.b", &"a".repeat(65)] {
            assert!(!valid_session_id(bad), "{bad}");
        }
    }
}
