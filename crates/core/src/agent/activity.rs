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

/// Most bytes read from the end of a transcript for an open session page's
/// conversation history.
pub const HISTORY_TAIL_BYTES: u64 = 1024 * 1024;
/// Messages kept in the history, newest last.
pub const MAX_HISTORY: usize = 200;
/// Chars kept over the whole history; the oldest messages go first.
pub const MAX_HISTORY_CHARS: usize = 200_000;
/// Longest single message kept, in chars.
pub const MAX_TURN_CHARS: usize = 8000;
/// Lines longer than this are skipped for the history (a pasted log or a
/// huge tool result), as the usage scanner does.
pub const MAX_HISTORY_LINE_BYTES: usize = 256 * 1024;

/// Who said a message in the history.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    User,
    Agent,
    /// A tool call, one line: `Bash · cargo test`.
    Tool,
}

/// One message of the conversation.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Turn {
    pub role: Role,
    pub text: String,
}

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
    /// The conversation, oldest first; read only for the open session page
    /// and dropped when it closes.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub history: Vec<Turn>,
    /// Older messages were left out (the read's tail or the caps).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub history_cut: bool,
}

/// Claude Code session ids are UUIDs; anything else is never made into a path.
pub fn valid_session_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

/// `parse_tail` with the conversation history too.
pub fn parse_history(tail: &str, partial: bool, read_ms: u64) -> Activity {
    let mut a = parse_tail(tail, partial, read_ms);
    let mut lines = tail.lines();
    if partial {
        lines.next();
    }
    let mut turns: Vec<Turn> = lines
        .filter(|l| l.len() <= MAX_HISTORY_LINE_BYTES)
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .flat_map(|v| turns_of(&v))
        .collect();
    let mut cut = partial;
    if turns.len() > MAX_HISTORY {
        turns.drain(..turns.len() - MAX_HISTORY);
        cut = true;
    }
    let mut chars = 0;
    let keep = turns
        .iter()
        .rev()
        .take_while(|t| {
            chars += t.text.chars().count();
            chars <= MAX_HISTORY_CHARS
        })
        .count();
    if keep < turns.len() {
        turns.drain(..turns.len() - keep);
        cut = true;
    }
    a.history = turns;
    a.history_cut = cut;
    a
}

/// The messages of one transcript line: a prompt, the agent's text, its tool
/// calls. Thinking, tool results, meta lines, compaction summaries and the
/// echo of slash commands are left out.
fn turns_of(v: &Value) -> Vec<Turn> {
    let kind = v.get("type").and_then(Value::as_str).unwrap_or("");
    let flag = |k: &str| v.get(k).and_then(Value::as_bool) == Some(true);
    if flag("isMeta") || flag("isCompactSummary") || flag("isSidechain") {
        return Vec::new();
    }
    let text = |t: &str, role: Role| {
        let t = sanitize(t.trim());
        let t = if t.chars().count() > MAX_TURN_CHARS {
            t.chars().take(MAX_TURN_CHARS).collect::<String>() + "\u{2026}"
        } else {
            t
        };
        (!t.is_empty()).then_some(Turn { role, text: t })
    };
    let content = v.pointer("/message/content");
    match (kind, content) {
        ("user", Some(Value::String(t))) if !command_echo(t) => {
            text(t, Role::User).into_iter().collect()
        }
        ("user", Some(Value::Array(blocks))) => blocks
            .iter()
            .filter(|b| b.get("type").and_then(Value::as_str) == Some("text"))
            .filter_map(|b| b.get("text").and_then(Value::as_str))
            .filter(|t| !command_echo(t))
            .filter_map(|t| text(t, Role::User))
            .collect(),
        ("assistant", Some(Value::Array(blocks))) => blocks
            .iter()
            .filter_map(|b| match b.get("type").and_then(Value::as_str) {
                Some("text") => text(b.get("text").and_then(Value::as_str)?, Role::Agent),
                Some("tool_use") => {
                    let name = b.get("name").and_then(Value::as_str).unwrap_or("tool");
                    let input = b.get("input").cloned().unwrap_or(Value::Null);
                    let (summary, _) = summarize(name, &input);
                    let name = sanitize(name);
                    let summary = summary
                        .strip_prefix(&format!("{name}: "))
                        .unwrap_or(&summary);
                    let line: String = summary
                        .lines()
                        .next()
                        .unwrap_or("")
                        .chars()
                        .take(120)
                        .collect();
                    let name: String = name.chars().take(40).collect();
                    text(&format!("{name} \u{00B7} {line}"), Role::Tool)
                }
                _ => None,
            })
            .collect(),
        _ => Vec::new(),
    }
}

/// Claude Code writes a slash command and its output as user lines in tags.
fn command_echo(t: &str) -> bool {
    let t = t.trim_start();
    ["<command-", "<local-command-", "<system-reminder>"]
        .iter()
        .any(|p| t.starts_with(p))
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
        history: Vec::new(),
        history_cut: false,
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

    const SESSION: &str = include_str!("../../tests/fixtures/transcripts/claude-session.jsonl");

    fn turn(role: Role, text: &str) -> Turn {
        Turn {
            role,
            text: text.into(),
        }
    }

    #[test]
    fn history_keeps_prompts_replies_and_one_line_tool_calls_oldest_first() {
        let a = parse_history(SESSION, false, 0);
        assert_eq!(
            a.history,
            vec![
                turn(Role::User, "Add a greeting function to demo.rs"),
                turn(Role::Agent, "I'll read the file first."),
                turn(Role::Tool, "Read \u{00B7} /tmp/example/demo.rs"),
                turn(Role::Tool, "Bash \u{00B7} cargo test"),
                turn(
                    Role::Agent,
                    "Done. Use it like this:\n\n```rust\ngreet(\"Ada\");\n```"
                ),
                turn(Role::User, "Thanks \u{FFFD}evil\u{FFFD} text"),
            ],
            "no thinking, tool results, meta, summaries, compactions or command echoes"
        );
        assert!(!a.history_cut);
        assert!(
            a.reply.is_some() && a.reply_previous,
            "steps and reply still read"
        );
        assert!(
            parse_tail(SESSION, false, 0).history.is_empty(),
            "only on request"
        );
    }

    #[test]
    fn history_of_nothing_or_junk_is_empty() {
        for tail in ["", "\n\n", "{\"type\":\"user\"", "[1,2]\n{}"] {
            let a = parse_history(tail, false, 0);
            assert!(a.history.is_empty(), "{tail}");
            assert!(!a.history_cut);
        }
        let a = parse_history(&prompt("kept"), true, 0);
        assert!(a.history.is_empty(), "a partial first line is dropped");
        assert!(a.history_cut, "and the history said to be cut");
    }

    #[test]
    fn history_skips_huge_lines_and_keeps_the_newest_within_the_caps() {
        let huge = prompt(&"y".repeat(MAX_HISTORY_LINE_BYTES));
        let a = parse_history(
            &[prompt("before"), huge, prompt("after")].concat(),
            false,
            0,
        );
        assert_eq!(
            a.history,
            vec![turn(Role::User, "before"), turn(Role::User, "after")]
        );

        let many: String = (0..MAX_HISTORY + 5)
            .map(|i| prompt(&format!("p{i}")))
            .collect();
        let a = parse_history(&many, false, 0);
        assert_eq!(a.history.len(), MAX_HISTORY);
        assert_eq!(a.history[0].text, "p5", "oldest dropped");
        assert_eq!(
            a.history.last().unwrap().text,
            format!("p{}", MAX_HISTORY + 4)
        );
        assert!(a.history_cut);

        let long = "z".repeat(MAX_TURN_CHARS + 50);
        let a = parse_history(&text(&long, "2026-12-24T10:00:01Z"), false, 0);
        assert_eq!(
            a.history[0].text.chars().count(),
            MAX_TURN_CHARS + 1,
            "cut with an ellipsis"
        );
        assert!(a.history[0].text.ends_with('\u{2026}'));

        let big: String = (0..40)
            .map(|i| text(&format!("{i}{}", "w".repeat(7000)), "2026-12-24T10:00:01Z"))
            .collect();
        let a = parse_history(&big, false, 0);
        let total: usize = a.history.iter().map(|t| t.text.chars().count()).sum();
        assert!(total <= MAX_HISTORY_CHARS && a.history.len() < 40);
        assert!(
            a.history.last().unwrap().text.starts_with("39"),
            "newest kept"
        );
        assert!(a.history_cut);
    }
}
