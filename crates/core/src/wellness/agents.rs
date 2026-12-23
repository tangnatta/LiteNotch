//! Agent sessions, read from the transcripts: how often the user stepped in
//! and what the agents did in between, in Claude Code and Codex. Counts,
//! times and durations only: the parser looks at prompt, command and result
//! text to classify a line and keeps none of it (tested by
//! `nothing_but_counts_leaves_the_parser`).
//!
//! Claude Code lines (`~/.claude/projects/*/*.jsonl`, internal and
//! undocumented; checked against 2.1.326 to 2.1.346):
//! - a typed prompt: `type:"user"` with a `promptId`, no `tool_result`, not
//!   `isMeta` / `isSidechain` / `isCompactSummary`, and not a wrapper
//!   (`<command-name>`, `<local-command-...>`, `<system-reminder>`, ...);
//! - a tool result's `permissionDecision.source`: `user_temporary` or
//!   `user_permanent` = the user approved a prompt, `hook` = answered in the
//!   notch, `config` or a saved rule = allowed without asking;
//! - a rejection: an error result starting "The user doesn't want to proceed
//!   with this tool use" (the auto-mode classifier's own denial is not one);
//! - an interrupt: a text block "[Request interrupted by user...";
//! - an answer: an `AskUserQuestion` result with `answers`; a plan: an
//!   `ExitPlanMode` result with `plan`, not an error;
//! - a commit: a `Bash` call running `git commit` whose result is no error.
//!
//! Subagents (`<session>/subagents/*.jsonl`) write the same lines with
//! `isSidechain`. An interrupt there repeats the session's own.
//!
//! Work is timed from the lines, not from `turn_duration`: Claude Desktop
//! writes none, and a turn's duration includes waiting for the user. The time
//! up to a line is work when the line is the agent's reply, or a tool result
//! nobody was asked about; a tool that waited for approval does not say how
//! long, so its time is left out.
//!
//! Codex lines (`~/.codex/sessions/**/rollout-*.jsonl`): a prompt is a
//! `response_item` message with `role:"user"` that is not a `<...>` wrapper;
//! `turn_aborted` with reason `interrupted` is an interrupt. Codex logs no
//! approvals.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::hash_map::DefaultHasher;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::hash::{Hash, Hasher};

use crate::day;
use crate::usage::parse_rfc3339_ms;

/// An agent silent for longer than this was not working.
const IDLE_MS: u64 = 5 * 60_000;
/// Work is reported in steps of at least this, not per line.
const STEP_MS: u64 = 30_000;
/// Longest gap before a tool's result that still counts as the tool working:
/// Claude Code stops a command after 10 minutes. Past it the Mac slept.
const TOOL_WORK_MS: u64 = 11 * 60_000;
/// Work this close together is one run: a subagent's report to the session
/// and the session's next line are seconds apart.
const RUN_JOIN_MS: u64 = 30_000;
/// `git commit` calls remembered while their result is awaited.
const MAX_PENDING: usize = 4096;
/// Agent work after the user stepped in that counts as handled alone. Five
/// minutes told the days apart on a month of real transcripts (0 to 34 %);
/// counting tool calls instead read 80 to 100 % every day in auto mode.
pub const ALONE_MS: u64 = 5 * 60_000;

/// One day of agent sessions.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct AgentDay {
    /// Every time the user stepped in: prompts, approvals, rejections,
    /// interrupts, answers and plans, in the terminal or the notch.
    pub touches: u32,
    pub commits: u32,
    pub output_tokens: u64,
    pub work: DayWork,
}

/// What `SessionWork` comes to in one day, over all sessions.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct DayWork {
    /// Time the agents worked; agents of one session working at once count
    /// once, sessions add up.
    pub ms: u64,
    pub longest_run_ms: u64,
    /// Times the user stepped in, and how many were followed by `ALONE_MS`
    /// of agent work without them.
    pub handoffs: u32,
    pub ran_alone: u32,
}

impl DayWork {
    pub fn add(&mut self, o: &DayWork) {
        self.ms += o.ms;
        self.longest_run_ms = self.longest_run_ms.max(o.longest_run_ms);
        self.handoffs += o.handoffs;
        self.ran_alone += o.ran_alone;
    }
}

/// Minutes with one decimal.
fn minutes(ms: f64) -> f64 {
    (ms / 6_000.0).round() / 10.0
}

/// The numbers of a day, `None` where there is nothing to tell.
impl AgentDay {
    fn per_touch(&self, total: u64) -> Option<f64> {
        (self.touches > 0 && total > 0).then(|| total as f64 / f64::from(self.touches))
    }

    pub fn minutes_per_touch(&self) -> Option<f64> {
        self.per_touch(self.work.ms).map(minutes)
    }

    pub fn tokens_per_touch(&self) -> Option<f64> {
        self.per_touch(self.output_tokens).map(f64::round)
    }

    pub fn handled_alone_pct(&self) -> Option<f64> {
        let w = &self.work;
        (w.handoffs > 0).then(|| (f64::from(w.ran_alone) * 100.0 / f64::from(w.handoffs)).floor())
    }

    /// Commits of a day with any agent session.
    pub fn commits_made(&self) -> Option<f64> {
        (*self != Self::default()).then(|| f64::from(self.commits))
    }

    pub fn longest_run_minutes(&self) -> Option<f64> {
        (self.work.longest_run_ms > 0).then(|| minutes(self.work.longest_run_ms as f64))
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EventKind {
    /// The user typed a prompt or interrupted.
    Prompt,
    /// The user decided on a tool call: an approval, a rejection, an answer
    /// or a plan. The time up to its result holds a wait.
    Decision,
    Commit,
    /// An agent (the session's own or a subagent) worked without a pause.
    Work {
        from_ms: u64,
        to_ms: u64,
    },
    /// A subagent reply's output tokens; the event's key is the reply's.
    Tokens {
        output: u64,
    },
}

impl EventKind {
    pub fn is_touch(&self) -> bool {
        matches!(self, Self::Prompt | Self::Decision)
    }
}

/// When one session's agents worked and when the user stepped in.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SessionWork {
    spans: Vec<(u64, u64)>,
    touches: BTreeSet<u64>,
}

impl SessionWork {
    pub fn add(&mut self, event: &SessionEvent) {
        match event.kind {
            EventKind::Work { from_ms, to_ms } if from_ms < to_ms => {
                cover(&mut self.spans, from_ms, to_ms)
            }
            ref k if k.is_touch() => {
                self.touches.insert(event.ts_ms);
            }
            _ => {}
        }
    }

    /// What it comes to per wellness day, and whether the last touch may
    /// still turn out either way at `now`.
    pub fn days(&self, now: u64, offset: i32) -> (BTreeMap<u32, DayWork>, bool) {
        let mut out: BTreeMap<u32, DayWork> = BTreeMap::new();
        for &span in &self.spans {
            by_day(span, offset, |d, ms| out.entry(d).or_default().ms += ms);
        }
        for run in self.runs() {
            by_day(run, offset, |d, ms| {
                let w = out.entry(d).or_default();
                w.longest_run_ms = w.longest_run_ms.max(ms);
            });
        }
        let open = self.alone(now, offset, &mut out);
        (out, open)
    }

    /// For each day, how often the user stepped in and after how many of
    /// those the agents worked `ALONE_MS` or more, pauses left out, before
    /// the next time. The last time is left out (`true`) while it is under
    /// twice `ALONE_MS` old and the agents have not worked that long yet:
    /// giving work out must not lower the number.
    fn alone(&self, now: u64, offset: i32, out: &mut BTreeMap<u32, DayWork>) -> bool {
        let mut touches = self.touches.iter().copied().peekable();
        while let Some(t) = touches.next() {
            let next = touches.peek().copied().unwrap_or(u64::MAX);
            let first = self.spans.partition_point(|&(_, to)| to <= t);
            let worked: u64 = self.spans[first..]
                .iter()
                .take_while(|&&(from, _)| from < next)
                .map(|&(from, to)| to.min(next) - from.max(t))
                .sum();
            if worked < ALONE_MS && next == u64::MAX && now.saturating_sub(t) < 2 * ALONE_MS {
                return true;
            }
            let w = out.entry(day::day_of(t, offset)).or_default();
            w.handoffs += 1;
            w.ran_alone += u32::from(worked >= ALONE_MS);
        }
        false
    }

    /// The stretches in which at least one agent was working without a
    /// pause, between two touches. Pauses up to `RUN_JOIN_MS` with no touch
    /// in them do not end a run.
    fn runs(&self) -> Vec<(u64, u64)> {
        let mut out: Vec<(u64, u64)> = Vec::new();
        for &(from, to) in &self.spans {
            let joins = out.last().is_some_and(|&(_, end)| {
                from - end <= RUN_JOIN_MS && self.touches.range(end..=from).next().is_none()
            });
            match out.last_mut() {
                Some(run) if joins => run.1 = to,
                _ => out.push((from, to)),
            }
            for &t in self.touches.range(from + 1..to) {
                if let Some(run) = out.last_mut() {
                    run.1 = t;
                }
                out.push((t, to));
            }
        }
        out
    }
}

/// Splits a time at 03:00 between its wellness days.
fn by_day((from, to): (u64, u64), offset: i32, mut add: impl FnMut(u32, u64)) {
    for d in day::day_of(from, offset)..=day::day_of(to, offset) {
        let start = from.max(day::day_start_ms(d, offset));
        let ms = to
            .min(day::day_start_ms(d + 1, offset))
            .saturating_sub(start);
        if ms > 0 {
            add(d, ms);
        }
    }
}

/// Adds `start..end` to sorted, separate `spans`.
fn cover(spans: &mut Vec<(u64, u64)>, start: u64, end: u64) {
    let (mut from, mut to) = (start, end);
    spans.retain(|&(a, b)| {
        let apart = b < start || a > end;
        if !apart {
            from = from.min(a);
            to = to.max(b);
        }
        apart
    });
    let at = spans.partition_point(|&(a, _)| a < from);
    spans.insert(at, (from, to));
}

/// One thing that happened in a session. `key` tells a line read twice (a
/// forked session copies its parent's lines) from a new one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionEvent {
    pub ts_ms: u64,
    pub key: u64,
    /// The session's transcript, shared with its subagents (set by the scanner).
    pub session: u64,
    pub kind: EventKind,
}

fn hash(parts: impl Hash) -> u64 {
    let mut h = DefaultHasher::new();
    parts.hash(&mut h);
    h.finish()
}

/// The text of a message's content: a string, or its text blocks.
fn texts(content: &Value) -> Vec<&str> {
    match content {
        Value::String(s) => vec![s.as_str()],
        Value::Array(a) => a
            .iter()
            .filter_map(|b| b.get("text").and_then(Value::as_str))
            .collect(),
        _ => Vec::new(),
    }
}

/// Not typed by the user: a command, a reminder, a summary carried over.
fn is_wrapper(text: &str) -> bool {
    let t = text.trim_start();
    t.starts_with('<')
        || t.starts_with("[Request interrupted")
        || t.starts_with("Caveat:")
        // Codex logs the project's instructions as the user's message.
        || t.starts_with("# AGENTS.md instructions")
        || t.starts_with("This session is being continued")
}

/// `git commit …` as one step of a shell command (`git add . && git commit`,
/// `git -C dir commit`).
fn is_git_commit(command: &str) -> bool {
    command.split(['\n', ';', '&', '|']).any(|step| {
        let mut words = step.split_whitespace();
        if words.next() != Some("git") {
            return false;
        }
        let mut next = words.next();
        while next == Some("-C") || next == Some("-c") {
            words.next();
            next = words.next();
        }
        next == Some("commit")
    })
}

const REJECTED: &str = "The user doesn't want to proceed with this tool use";
const INTERRUPTED: &str = "[Request interrupted by user";

/// Reads transcript lines into events. Holds only what joins two lines: the
/// `git commit` calls awaiting their result and the work not yet reported.
#[derive(Debug, Default)]
pub struct SessionParser {
    commits: HashSet<u64>,
    /// Each file's (one agent's) work not yet reported, up to its last line.
    working: HashMap<u64, (u64, u64)>,
}

impl SessionParser {
    /// The events in one line; most lines have none. `file` tells the
    /// transcripts apart: each is one agent's.
    pub fn parse(&mut self, file: u64, line: &str) -> Vec<SessionEvent> {
        // Cheap tests first: most lines are none of these.
        let claude = line.contains("\"type\":\"user\"") || line.contains("\"type\":\"assistant\"");
        let codex = line.contains("\"response_item\"")
            || line.contains("\"task_complete\"")
            || line.contains("\"turn_aborted\"");
        if !claude && !codex {
            return Vec::new();
        }
        let Ok(v) = serde_json::from_str::<Value>(line) else {
            return Vec::new();
        };
        let Some(ts) = v
            .get("timestamp")
            .and_then(Value::as_str)
            .and_then(parse_rfc3339_ms)
        else {
            return Vec::new();
        };
        let mut kinds = match v.get("type").and_then(Value::as_str) {
            Some("user") => self.claude_user(&v),
            Some("assistant") => {
                self.claude_assistant(&v);
                Vec::new()
            }
            Some("response_item") | Some("event_msg") => codex_line(&v).into_iter().collect(),
            _ => Vec::new(),
        };
        let waited = kinds.contains(&EventKind::Decision);
        kinds.extend(self.work_time(file, &v, ts, waited));
        // Claude lines have a uuid that a fork keeps; Codex lines have none.
        let base = v
            .get("uuid")
            .and_then(Value::as_str)
            .map_or_else(|| hash(line), hash);
        kinds
            .into_iter()
            .enumerate()
            .map(|(i, kind)| SessionEvent {
                ts_ms: ts,
                key: hash((base, i)),
                session: 0,
                kind,
            })
            .collect()
    }

    /// The time since the agent's last line, if it worked through it.
    /// Reported in steps, and at the end of a turn or a pause.
    fn work_time(&mut self, file: u64, v: &Value, ts: u64, waited: bool) -> Option<EventKind> {
        let (limit, done) = work_limit(v, waited)?;
        let (from, to) = *self.working.entry(file).or_insert((ts, ts));
        let worked = limit > 0 && ts.saturating_sub(to) <= limit;
        let end = if worked { to.max(ts) } else { to };
        let report = !worked || done || end - from >= STEP_MS;
        let next = if worked { end } else { ts.max(to) };
        self.working
            .insert(file, (if report { next } else { from }, next));
        (report && end > from).then_some(EventKind::Work {
            from_ms: from,
            to_ms: end,
        })
    }

    fn claude_assistant(&mut self, v: &Value) {
        let Some(blocks) = v.pointer("/message/content").and_then(Value::as_array) else {
            return;
        };
        for b in blocks {
            if b.get("type").and_then(Value::as_str) != Some("tool_use") {
                continue;
            }
            let (Some(id), Some(name)) = (
                b.get("id").and_then(Value::as_str),
                b.get("name").and_then(Value::as_str),
            ) else {
                continue;
            };
            let command = b.pointer("/input/command").and_then(Value::as_str);
            if name == "Bash" && command.is_some_and(is_git_commit) {
                if self.commits.len() >= MAX_PENDING {
                    self.commits.clear();
                }
                self.commits.insert(hash(id));
            }
        }
    }

    fn claude_user(&mut self, v: &Value) -> Vec<EventKind> {
        let flag = |k: &str| v.get(k).and_then(Value::as_bool).unwrap_or(false);
        let content = v.pointer("/message/content").unwrap_or(&Value::Null);
        let results: Vec<&Value> = content
            .as_array()
            .map(|a| {
                a.iter()
                    .filter(|b| b.get("type").and_then(Value::as_str) == Some("tool_result"))
                    .collect()
            })
            .unwrap_or_default();
        let mut out = Vec::new();
        let sidechain = flag("isSidechain");
        if !sidechain && texts(content).iter().any(|t| t.starts_with(INTERRUPTED)) {
            out.push(EventKind::Prompt);
        }
        if results.is_empty() {
            let typed = v.get("promptId").is_some()
                && !flag("isMeta")
                && !sidechain
                && !flag("isCompactSummary")
                && texts(content)
                    .first()
                    .is_some_and(|t| !t.trim().is_empty() && !is_wrapper(t));
            if typed {
                out.push(EventKind::Prompt);
            }
            return out;
        }
        let decision = v.get("permissionDecision");
        let source = decision
            .and_then(|d| d.get("source"))
            .and_then(Value::as_str);
        let accepted = decision
            .and_then(|d| d.get("decision"))
            .and_then(Value::as_str)
            == Some("accept");
        // `user_permanent` is also a saved rule at work: nobody was asked.
        let by_rule = decision
            .and_then(|d| d.get("reasonType"))
            .and_then(Value::as_str)
            == Some("rule");
        let used = v.get("toolUseResult");
        for r in results {
            let error = r.get("is_error").and_then(Value::as_bool).unwrap_or(false);
            let text = texts(r.get("content").unwrap_or(&Value::Null)).join(" ");
            if !sidechain && text.starts_with(INTERRUPTED) {
                out.push(EventKind::Prompt);
            }
            let id = r.get("tool_use_id").and_then(Value::as_str).map(hash);
            if !error && id.is_some_and(|id| self.commits.remove(&id)) {
                out.push(EventKind::Commit);
            }
            let decided = error && text.starts_with(REJECTED)
                || source == Some("hook")
                || used.and_then(|u| u.get("answers")).is_some()
                || !error && used.and_then(|u| u.get("plan")).is_some()
                || accepted
                    && !by_rule
                    && matches!(source, Some("user_temporary" | "user_permanent"));
            if decided {
                out.push(EventKind::Decision);
            }
        }
        out
    }
}

/// How long the agent can have worked up to this line, 0 if it was idle or
/// waiting for the user, and whether its turn ends here. `None` for a line
/// that says nothing about it.
fn work_limit(v: &Value, waited: bool) -> Option<(u64, bool)> {
    let text = |at: &str| v.pointer(at).and_then(Value::as_str);
    Some(match text("/type")? {
        "assistant" => (IDLE_MS, text("/message/stop_reason") == Some("end_turn")),
        "user" => {
            let result = v
                .pointer("/message/content")
                .and_then(Value::as_array)
                .is_some_and(|a| {
                    a.iter()
                        .any(|b| b.get("type").and_then(Value::as_str) == Some("tool_result"))
                });
            (if result && !waited { TOOL_WORK_MS } else { 0 }, false)
        }
        // Codex logs no approvals, so a wait can only be told by its length.
        "response_item" | "event_msg" => match text("/payload/type")? {
            "task_complete" => (IDLE_MS, true),
            "turn_aborted" => (0, true),
            "message" if text("/payload/role") != Some("assistant") => (0, false),
            _ => (IDLE_MS, false),
        },
        _ => return None,
    })
}

fn codex_line(v: &Value) -> Option<EventKind> {
    let p = v.get("payload")?;
    match p.get("type").and_then(Value::as_str)? {
        "message" if p.get("role").and_then(Value::as_str) == Some("user") => {
            let content = p.get("content")?;
            texts(content)
                .first()
                .is_some_and(|t| !t.trim().is_empty() && !is_wrapper(t))
                .then_some(EventKind::Prompt)
        }
        "turn_aborted" if p.get("reason").and_then(Value::as_str) == Some("interrupted") => {
            Some(EventKind::Prompt)
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TS: &str = "2026-12-15T03:00:00Z";
    const SECRET: &str = "SECRET-TEXT";

    fn kinds(p: &mut SessionParser, lines: &[String]) -> Vec<EventKind> {
        lines
            .iter()
            .flat_map(|l| p.parse(0, l))
            .map(|e| e.kind)
            .collect()
    }

    fn user(extra: &str, content: &str) -> String {
        format!(
            r#"{{"type":"user","timestamp":"{TS}","uuid":"u-{}"{extra},"message":{{"role":"user","content":{content}}}}}"#,
            hash((extra, content))
        )
    }

    fn result(id: &str, error: bool, text: &str, extra: &str) -> String {
        user(
            extra,
            &format!(
                r#"[{{"type":"tool_result","tool_use_id":"{id}","is_error":{error},"content":"{text}"}}]"#
            ),
        )
    }

    fn call(id: &str, name: &str, command: &str) -> String {
        format!(
            r#"{{"type":"assistant","timestamp":"{TS}","uuid":"a-{id}","message":{{"content":[{{"type":"tool_use","id":"{id}","name":"{name}","input":{{"command":"{command}"}}}}]}}}}"#
        )
    }

    fn decision(source: &str, decision: &str) -> String {
        format!(r#","permissionDecision":{{"decision":"{decision}","source":"{source}"}}"#)
    }

    #[test]
    fn typed_prompts_count_and_wrappers_do_not() {
        let mut p = SessionParser::default();
        let lines = [
            user(r#","promptId":"p1""#, &format!(r#""{SECRET}""#)),
            user(
                r#","promptId":"p2""#,
                &format!(r#"[{{"type":"text","text":"{SECRET}"}}]"#),
            ),
            user(r#","promptId":"p3","isMeta":true"#, r#""meta""#),
            user(r#","promptId":"p4","isSidechain":true"#, r#""sub""#),
            user(r#","promptId":"p5","isCompactSummary":true"#, r#""sum""#),
            user(
                r#","promptId":"p6""#,
                r#""<command-name>/x</command-name>""#,
            ),
            user(r#","promptId":"p7""#, r#""<local-command-stdout>x""#),
            user(r#","promptId":"p8""#, r#""<system-reminder>x""#),
            user(
                r#","promptId":"p9""#,
                r#""This session is being continued from x""#,
            ),
            user("", r#""no prompt id""#),
        ];
        assert_eq!(
            kinds(&mut p, &lines),
            vec![EventKind::Prompt, EventKind::Prompt]
        );
    }

    #[test]
    fn a_saved_rule_is_not_an_approval_and_an_artifact_comment_is_a_prompt() {
        let mut p = SessionParser::default();
        let rule = r#","permissionDecision":{"decision":"accept","source":"user_permanent","reasonType":"rule"}"#;
        let lines = [
            user(
                rule,
                r#"[{"type":"tool_result","tool_use_id":"t9","content":"ok"}]"#,
            ),
            user(
                r#","promptId":"p9""#,
                r#""[Artifact comment sent to Claude]""#,
            ),
        ];
        let kinds: Vec<_> = lines
            .iter()
            .flat_map(|l| p.parse(0, l))
            .map(|e| e.kind)
            .filter(|k| !matches!(k, EventKind::Work { .. }))
            .collect();
        assert_eq!(kinds, [EventKind::Prompt]);
    }

    // 2026-12-15 03:00 UTC, a wellness day's start.
    const T: u64 = 1_797_303_600_000;
    const S: u64 = 1_000;

    fn at(secs: u64) -> String {
        format!(
            "2026-12-15T{:02}:{:02}:{:02}Z",
            3 + secs / 3600,
            secs / 60 % 60,
            secs % 60
        )
    }

    fn line(secs: u64, kind: &str, extra: &str, content: &str) -> String {
        format!(
            r#"{{"type":"{kind}","timestamp":"{}","sessionId":"s","uuid":"{secs}{kind}"{extra},"message":{{"content":{content}}}}}"#,
            at(secs)
        )
    }

    fn work(lines: &[String]) -> Vec<(u64, u64)> {
        kinds(&mut SessionParser::default(), lines)
            .into_iter()
            .filter_map(|k| match k {
                EventKind::Work { from_ms, to_ms } => Some(((from_ms - T) / S, (to_ms - T) / S)),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn work_is_timed_from_the_lines_without_the_waits() {
        let text = r#"[{"type":"text","text":"x"}]"#;
        let result = r#"[{"type":"tool_result","tool_use_id":"t","content":"x"}]"#;
        let lines = [
            line(0, "user", r#","promptId":"p""#, r#""go""#),
            line(40, "assistant", "", text),
            // Allowed without asking: six minutes of the tool working.
            line(400, "user", &decision("config", "accept"), result),
            line(410, "assistant", "", text),
            // Approved by the user: how much was the wait is not known.
            line(500, "user", &decision("user_temporary", "accept"), result),
            line(520, "assistant", "", text),
            // Idle until the next prompt, then silent too long to be work.
            line(900, "user", r#","promptId":"p""#, r#""more""#),
            line(1300, "assistant", "", text),
            line(1310, "assistant", "", text),
            line(1310, "user", r#","promptId":"p""#, r#""end""#),
        ];
        assert_eq!(
            work(&lines),
            [(0, 40), (40, 400), (400, 410), (500, 520), (1300, 1310)]
        );
        // The end of a turn is reported at once, not with the next line.
        let last = r#"{"type":"assistant","timestamp":"2026-12-15T03:00:09Z","sessionId":"s","uuid":"e","message":{"stop_reason":"end_turn","content":[]}}"#;
        assert_eq!(work(&[lines[0].clone(), last.into()]), [(0, 9)]);
    }

    #[test]
    fn codex_work_leaves_out_long_silences_and_each_file_is_its_own() {
        let l = |secs, kind: &str, payload: &str| {
            format!(
                r#"{{"timestamp":"{}","type":"{kind}","payload":{payload}}}"#,
                at(secs)
            )
        };
        let call = r#"{"type":"custom_tool_call"}"#;
        let output = r#"{"type":"custom_tool_call_output"}"#;
        let lines = [
            l(0, "response_item", r#"{"type":"message","role":"user"}"#),
            l(20, "response_item", call),
            // Most likely an approval nobody gave for over two hours.
            l(8_000, "response_item", output),
            l(8_010, "response_item", call),
            l(
                8_015,
                "event_msg",
                r#"{"type":"task_complete","duration_ms":8015000}"#,
            ),
            l(
                8_100,
                "response_item",
                r#"{"type":"message","role":"user"}"#,
            ),
        ];
        assert_eq!(work(&lines), [(0, 20), (8_000, 8_015)]);
        // Two agents' lines read in turn do not run into each other.
        let mut p = SessionParser::default();
        assert!(p.parse(1, &lines[0]).is_empty());
        assert!(p
            .parse(2, &lines[4])
            .iter()
            .all(|e| !matches!(e.kind, EventKind::Work { .. })));
    }

    #[test]
    fn commits_count_once_their_result_is_no_error() {
        assert!(is_git_commit("git add . && git commit -m x"));
        assert!(is_git_commit("git -C /w commit -am x"));
        assert!(!is_git_commit("git log --grep commit"));
        assert!(!is_git_commit("echo git commit"));
        let mut p = SessionParser::default();
        let lines = [
            call("c1", "Bash", "git commit -m x"),
            result("c1", false, "[main abc1234] x", ""),
            call("c2", "Bash", "git commit -m x"),
            result("c2", true, "nothing to commit", ""),
            call("c3", "Bash", "ls"),
            result("c3", false, "x", ""),
            result("c1", false, "again", ""),
        ];
        assert_eq!(kinds(&mut p, &lines), vec![EventKind::Commit]);
    }

    #[test]
    fn codex_prompts_and_interrupts() {
        let mut p = SessionParser::default();
        let l = |payload: &str| {
            format!(r#"{{"timestamp":"{TS}","type":"response_item","payload":{payload}}}"#)
        };
        let e = |payload: &str| {
            format!(r#"{{"timestamp":"{TS}","type":"event_msg","payload":{payload}}}"#)
        };
        let lines = [
            l(
                r##"{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions for /work"}]}"##,
            ),
            l(&format!(
                r#"{{"type":"message","role":"user","content":[{{"type":"input_text","text":"{SECRET}"}}]}}"#
            )),
            l(
                r#"{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>x"}]}"#,
            ),
            l(
                r#"{"type":"message","role":"assistant","content":[{"type":"output_text","text":"x"}]}"#,
            ),
            e(r#"{"type":"item_completed","item":{"type":"UserMessage"}}"#),
            e(r#"{"type":"task_complete","duration_ms":4000}"#),
            e(r#"{"type":"turn_aborted","reason":"interrupted"}"#),
            e(r#"{"type":"turn_aborted","reason":"replaced"}"#),
        ];
        assert_eq!(
            kinds(&mut p, &lines),
            vec![EventKind::Prompt, EventKind::Prompt]
        );
    }

    #[test]
    fn nothing_but_counts_leaves_the_parser() {
        // Privacy: prompt, command and result text never leave the parser.
        let mut p = SessionParser::default();
        let lines = [
            user(r#","promptId":"p""#, &format!(r#""{SECRET}""#)),
            call("t", "Bash", &format!("git commit -m {SECRET} /etc/x")),
            result("t", false, SECRET, &decision("user_temporary", "accept")),
        ];
        let events: Vec<SessionEvent> = lines.iter().flat_map(|l| p.parse(0, l)).collect();
        assert_eq!(events.len(), 3);
        let shown = format!("{events:?}");
        assert!(
            !shown.contains("SECRET-TEXT") && !shown.contains('/'),
            "{shown}"
        );
    }

    #[test]
    fn a_forked_copy_of_a_line_has_the_same_key() {
        let mut p = SessionParser::default();
        let a = user(r#","promptId":"p""#, r#""hi""#);
        let b = a.replace(r#""type":"user""#, r#""type":"user","sessionId":"fork""#);
        assert_eq!(p.parse(0, &a)[0].key, p.parse(0, &b)[0].key);
    }

    #[test]
    fn odd_lines_give_nothing() {
        let mut p = SessionParser::default();
        for l in [
            "",
            "not json \"type\":\"user\"",
            r#"{"type":"user","promptId":"p","message":{"content":"no timestamp"}}"#,
            r#"{"type":"user","timestamp":"bad","promptId":"p","message":{"content":"x"}}"#,
            r#"{"type":"user","timestamp":"2026-12-15T03:00:00Z","promptId":"p","message":{"content":5}}"#,
            r#"{"type":"system","timestamp":"2026-12-15T03:00:00Z","subtype":"turn_duration"}"#,
        ] {
            assert!(p.parse(0, l).is_empty(), "{l}");
        }
    }

    #[test]
    fn what_the_user_decided_and_what_ran_unasked() {
        let mut p = SessionParser::default();
        let interrupted =
            r#"[{"type":"text","text":"[Request interrupted by user for tool use]"}]"#;
        let rejected = "The user doesn't want to proceed with this tool use. It was rejected";
        let classifier = "Permission for this action was denied by the auto mode classifier.";
        let answers = r#","toolUseResult":{"questions":[],"answers":{}}"#;
        let plan = r#","toolUseResult":{"plan":"x"}"#;
        let decided = [
            result("a", false, "ok", &decision("user_temporary", "accept")),
            result("b", false, "ok", &decision("user_permanent", "accept")),
            result("c", false, "ok", &decision("hook", "accept")),
            result("d", true, rejected, ""),
            result("e", false, "The user answered: x", answers),
            result("f", false, "approved", plan),
        ];
        assert_eq!(kinds(&mut p, &decided), vec![EventKind::Decision; 6]);
        assert_eq!(kinds(&mut p, &[user("", interrupted)]), [EventKind::Prompt]);
        let unasked = [
            result("g", false, "ok", &decision("config", "accept")),
            result("h", true, classifier, &decision("config", "reject")),
            // In a subagent: the session's own line says it.
            user(r#","isSidechain":true"#, interrupted),
        ];
        assert_eq!(kinds(&mut SessionParser::default(), &unasked), []);
    }

    fn session(spans: &[(u64, u64)], touches: &[u64]) -> SessionWork {
        let mut w = SessionWork::default();
        let mut add = |ts_ms, kind| {
            w.add(&SessionEvent {
                ts_ms,
                key: 0,
                session: 0,
                kind,
            })
        };
        for &(a, b) in spans {
            let (from_ms, to_ms) = (T + a * S, T + b * S);
            add(to_ms, EventKind::Work { from_ms, to_ms });
        }
        for t in touches {
            add(T + t * S, EventKind::Prompt);
        }
        w
    }

    #[test]
    fn the_longest_run_is_between_two_touches_and_counts_overlaps_once() {
        let longest = |spans: &[(u64, u64)], touches: &[u64]| {
            let (days, _) = session(spans, touches).days(u64::MAX, 0);
            days.values().map(|w| w.longest_run_ms / S).max()
        };
        assert_eq!(longest(&[], &[5]), Some(0));
        assert_eq!(longest(&[(0, 100), (50, 160), (60, 70)], &[0]), Some(160));
        // A pause of 30 s is the same run, a longer one is not.
        assert_eq!(longest(&[(0, 100), (130, 200)], &[0]), Some(200));
        assert_eq!(longest(&[(0, 100), (131, 200)], &[0]), Some(100));
        // A touch ends a run, in the middle of work or in a pause.
        assert_eq!(longest(&[(0, 100)], &[70]), Some(70));
        assert_eq!(longest(&[(0, 100), (110, 200)], &[105]), Some(100));
        assert_eq!(longest(&[(0, 100), (110, 200)], &[110]), Some(100));
        assert_eq!(longest(&[(0, 100), (110, 300)], &[50, 150]), Some(150));
    }

    #[test]
    fn work_adds_up_without_overlaps_and_splits_at_three_am() {
        let mut w = session(&[(0, 100), (50, 160), (300, 340)], &[]);
        cover(&mut w.spans, T - 1_200 * S, T + 10 * S);
        let (days, open) = w.days(u64::MAX, 0);
        let d = day::day_of(T, 0);
        let of = |d: u32| (days[&d].ms / S, days[&d].longest_run_ms / S);
        assert_eq!((of(d - 1), of(d)), ((1_200, 1_200), (200, 160)));
        assert!(!open);
    }

    #[test]
    fn handled_alone_needs_five_minutes_of_work_after_a_touch() {
        // 4 min, a pause, 1 min: alone. Then 2 min, stepped in, 9 min: one
        // of the two. The last touch has nothing after it.
        let w = session(
            &[(0, 240), (600, 660), (1_000, 1_660)],
            &[0, 1_000, 1_120, 1_700],
        );
        let at = |secs: u64| {
            let (days, open) = w.days(T + secs * S, 0);
            let w = &days[&day::day_of(T, 0)];
            (w.handoffs, w.ran_alone, open)
        };
        assert_eq!(at(1_701), (3, 2, true), "just asked");
        assert_eq!(at(2_400), (4, 2, false));
    }

    #[test]
    fn numbers_of_a_day_tell_none_from_zero() {
        let numbers = |d: &AgentDay| {
            [
                d.minutes_per_touch(),
                d.handled_alone_pct(),
                d.tokens_per_touch(),
                d.commits_made(),
                d.longest_run_minutes(),
            ]
        };
        assert_eq!(numbers(&AgentDay::default()), [None; 5]);
        let mut d = AgentDay {
            touches: 4,
            output_tokens: 1_000,
            work: DayWork {
                ms: 10 * 60_000,
                longest_run_ms: 90_000,
                handoffs: 3,
                ran_alone: 1,
            },
            ..AgentDay::default()
        };
        assert_eq!(
            numbers(&d),
            [Some(2.5), Some(33.0), Some(250.0), Some(0.0), Some(1.5)]
        );
        d.work = DayWork::default();
        assert_eq!(numbers(&d)[..2], [None, None], "never timed");
    }
}
