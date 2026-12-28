//! Reads this week's token usage out of Claude Code's session transcripts
//! (`~/.claude/projects/<project>/<session>.jsonl`; for wellness also its
//! subagents', `<session>/subagents/*.jsonl`), Codex's session logs
//! (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`) and Antigravity's
//! transcripts (`~/.gemini/antigravity/brain/<id>/.system_generated/logs/`).
//!
//! The transcript format is internal to Claude Code and may change; lines
//! that do not look like an assistant message with usage are skipped, so a
//! format change degrades to "no token totals" rather than an error.
//! Files are read incrementally: each scan continues where the last stopped.

use std::collections::hash_map::DefaultHasher;
use std::collections::HashMap;
use std::fs::{self, File};
use std::hash::{Hash, Hasher};
use std::io::{BufRead, BufReader, Seek, SeekFrom};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

pub use litenotch_core::usage::local_day_start_ms as day_start_ms;
use litenotch_core::usage::{
    parse_antigravity_record, parse_codex_limits, parse_codex_record, parse_record_in, AgentLimits,
    CodexContext, UsageRecord, HISTORY_DAYS,
};
use litenotch_core::wellness::agents::{EventKind, SessionParser};
use litenotch_core::wellness::SessionEvent;

/// Most bytes read from one file in one scan.
const MAX_BYTES_PER_FILE: u64 = 32 * 1024 * 1024;
/// Longest line considered. Usage lines are a few kilobytes.
const MAX_LINE_BYTES: usize = 256 * 1024;

pub struct TranscriptScanner {
    projects_dir: PathBuf,
    codex_dir: Option<PathBuf>,
    antigravity_dir: Option<PathBuf>,
    offsets: HashMap<PathBuf, u64>,
    /// What each Codex log said before the point read up to.
    codex_ctx: HashMap<PathBuf, CodexContext>,
    day_start_ms: Option<u64>,
    /// Agent-session events for wellness: counts and times only.
    sessions: SessionParser,
    /// The last scan read those too, subagents' files included.
    agents: bool,
    /// The last scan left some file unread past `MAX_BYTES_PER_FILE`.
    more: bool,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Claude,
    /// Feeds the agent metrics only: the usage totals leave subagents out.
    Subagent,
    Codex,
    Antigravity,
}

/// Codex logs looked at per scan, newest first.
/// shortcut: a week of very many short Codex sessions loses its oldest; raise if seen.
const MAX_CODEX_LOGS: usize = 200;

fn modified_ms(meta: &fs::Metadata) -> u64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_millis() as u64)
}

/// A regular file (not a link, pipe or device) changed since `since_ms`.
fn fresh_file(path: &Path, since_ms: u64) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| m.is_file() && modified_ms(&m) >= since_ms)
}

pub struct Scan {
    /// The day changed since the last scan: discard earlier totals first.
    pub reset: bool,
    /// Only the usage fields: a transcript line itself can be very large.
    pub records: Vec<UsageRecord>,
    /// Lines are read from here on (with `reset`, afresh).
    pub since_ms: u64,
    pub events: Vec<SessionEvent>,
    /// A file had more than one scan reads: scan again for the rest.
    pub more: bool,
}

/// Reads one complete line into `line`, returning how many bytes it took
/// and whether it was kept. Lines longer than `MAX_LINE_BYTES` (transcripts
/// also hold whole API requests) are skipped without being held in memory.
/// `None` means there is no complete line left; nothing is consumed then.
fn read_line_bounded(reader: &mut BufReader<File>, line: &mut Vec<u8>) -> Option<(u64, bool)> {
    line.clear();
    let start = reader.stream_position().ok()?;
    let (mut consumed, mut kept) = (0u64, true);
    loop {
        let available = match reader.fill_buf() {
            Ok(bytes) if !bytes.is_empty() => bytes,
            _ => {
                // No newline before the end: leave the partial line for next time.
                let _ = reader.seek(SeekFrom::Start(start));
                return None;
            }
        };
        let newline = available.iter().position(|b| *b == b'\n');
        let take = newline.map_or(available.len(), |i| i + 1);
        if kept {
            if line.len() + take > MAX_LINE_BYTES {
                kept = false;
                line.clear();
            } else {
                line.extend_from_slice(&available[..take]);
            }
        }
        reader.consume(take);
        consumed += take as u64;
        if newline.is_some() {
            return Some((consumed, kept));
        }
    }
}

fn is_candidate(kind: Kind, line: &str) -> bool {
    match kind {
        Kind::Claude | Kind::Subagent => {
            line.contains("\"usage\"") && line.contains("\"assistant\"")
        }
        Kind::Codex => {
            line.contains("\"token_count\"")
                || line.contains("\"turn_context\"")
                || line.contains("\"session_meta\"")
        }
        Kind::Antigravity => line.contains("\"input_tokens\""),
    }
}

impl TranscriptScanner {
    pub fn new(projects_dir: PathBuf) -> Self {
        Self {
            projects_dir,
            codex_dir: None,
            antigravity_dir: None,
            offsets: HashMap::new(),
            codex_ctx: HashMap::new(),
            day_start_ms: None,
            sessions: SessionParser::default(),
            agents: false,
            more: false,
        }
    }

    /// Also reads Codex's `sessions` folder.
    pub fn with_codex(mut self, sessions_dir: PathBuf) -> Self {
        self.codex_dir = Some(sessions_dir);
        self
    }

    /// Also reads Antigravity's `brain` folder.
    pub fn with_antigravity(mut self, brain_dir: PathBuf) -> Self {
        self.antigravity_dir = Some(brain_dir);
        self
    }

    /// What is new since the last scan. `agents` also reads what happened in
    /// agent sessions; turned on, everything is read from the start, as the
    /// lines read before were not looked at for it.
    pub fn scan(&mut self, day_start_ms: u64, agents: bool) -> Scan {
        let reset = self.day_start_ms != Some(day_start_ms) || (agents && !self.agents);
        self.agents = agents;
        self.more = false;
        if reset {
            self.offsets.clear();
            self.codex_ctx.clear();
            self.day_start_ms = Some(day_start_ms);
            self.sessions = SessionParser::default();
        }
        let mut records = Vec::new();
        let mut events = Vec::new();
        // The usage chart covers the days before today as well.
        let since = day_start_ms.saturating_sub(86_400_000 * (HISTORY_DAYS as u64 - 1));
        for file in self.files_touched_since(since) {
            self.read_new_lines(Kind::Claude, &file, &mut records, &mut events);
        }
        if self.agents {
            for file in self.subagent_files(since) {
                self.read_new_lines(Kind::Subagent, &file, &mut records, &mut events);
            }
        }
        if let Some(dir) = &self.codex_dir {
            let logs: Vec<_> = recent_logs(dir, MAX_CODEX_LOGS)
                .into_iter()
                .filter(|p| fresh_file(p, since))
                .collect();
            for log in logs {
                self.read_new_lines(Kind::Codex, &log, &mut records, &mut events);
            }
        }
        if let Some(dir) = &self.antigravity_dir {
            let mut logs: Vec<PathBuf> = fs::read_dir(dir)
                .map(|r| {
                    r.flatten()
                        .map(|e| {
                            e.path()
                                .join(".system_generated/logs/transcript_full.jsonl")
                        })
                        .filter(|p| fresh_file(p, since))
                        .collect()
                })
                .unwrap_or_default();
            logs.sort();
            for log in logs {
                self.read_new_lines(Kind::Antigravity, &log, &mut records, &mut events);
            }
        }
        Scan {
            reset,
            records,
            since_ms: since,
            events,
            more: self.more,
        }
    }

    fn files_touched_since(&self, since_ms: u64) -> Vec<PathBuf> {
        let mut out = Vec::new();
        let Ok(projects) = fs::read_dir(&self.projects_dir) else {
            return out;
        };
        for project in projects.flatten() {
            let Ok(files) = fs::read_dir(project.path()) else {
                continue;
            };
            for file in files.flatten() {
                let path = file.path();
                if path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
                    continue;
                }
                let modified_ms = file
                    .metadata()
                    .and_then(|m| m.modified())
                    .ok()
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map_or(0, |d| d.as_millis() as u64);
                if modified_ms >= since_ms {
                    out.push(path);
                }
            }
        }
        out.sort();
        out
    }

    /// shortcut: only files directly in `subagents`; walk deeper if nested ones appear.
    fn subagent_files(&self, since_ms: u64) -> Vec<PathBuf> {
        let list = |dir: &Path| {
            fs::read_dir(dir)
                .into_iter()
                .flatten()
                .flatten()
                .map(|e| e.path())
        };
        let mut out: Vec<PathBuf> = list(&self.projects_dir)
            .flat_map(|project| list(&project))
            .flat_map(|session| list(&session.join("subagents")))
            .filter(|p| p.extension().is_some_and(|e| e == "jsonl") && fresh_file(p, since_ms))
            .collect();
        out.sort();
        out
    }

    fn read_new_lines(
        &mut self,
        kind: Kind,
        path: &Path,
        records: &mut Vec<UsageRecord>,
        events: &mut Vec<SessionEvent>,
    ) {
        let Ok(file) = File::open(path) else { return };
        let len = file.metadata().map_or(0, |m| m.len());
        let mut offset = self.offsets.get(path).copied().unwrap_or(0);
        if len < offset {
            // The file was replaced or truncated.
            offset = 0;
        }
        if offset == 0 {
            self.codex_ctx.remove(path);
        }
        let mut reader = BufReader::new(file);
        if reader.seek(SeekFrom::Start(offset)).is_err() {
            return;
        }
        let limit = offset.saturating_add(MAX_BYTES_PER_FILE);
        let project_dir = path
            .parent()
            .and_then(Path::file_name)
            .map(|name| name.to_string_lossy().into_owned());
        // brain/<conversation>/.system_generated/logs/transcript_full.jsonl
        let conversation = path
            .ancestors()
            .nth(3)
            .and_then(Path::file_name)
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        // `<session>.jsonl` and `<session>/subagents/x.jsonl` are one session.
        let session = match kind {
            Kind::Subagent => path.ancestors().nth(2).map(Path::to_path_buf),
            _ => Some(path.with_extension("")),
        };
        let mut hasher = DefaultHasher::new();
        session.hash(&mut hasher);
        let session = hasher.finish();
        let mut hasher = DefaultHasher::new();
        path.hash(&mut hasher);
        let file_id = hasher.finish();
        let mut ctx = self.codex_ctx.remove(path).unwrap_or_default();
        let mut line = Vec::new();
        while offset < limit {
            // `None`: end of file, or a last line that is still being written.
            let Some((consumed, kept)) = read_line_bounded(&mut reader, &mut line) else {
                break;
            };
            offset += consumed;
            if !kept {
                continue;
            }
            if let Ok(text) = std::str::from_utf8(&line) {
                if kind == Kind::Subagent && is_candidate(kind, text) {
                    let record = parse_record_in(text, None);
                    events.extend(record.and_then(|r| {
                        Some(SessionEvent {
                            ts_ms: r.ts_ms,
                            key: r.key?,
                            session,
                            kind: EventKind::Tokens { output: r.output },
                        })
                    }));
                } else if is_candidate(kind, text) {
                    records.extend(match kind {
                        Kind::Claude | Kind::Subagent => {
                            parse_record_in(text, project_dir.as_deref())
                        }
                        Kind::Codex => parse_codex_record(text, &mut ctx),
                        Kind::Antigravity => parse_antigravity_record(text, &conversation),
                    });
                }
                if self.agents && kind != Kind::Antigravity {
                    let parsed = self.sessions.parse(file_id, text);
                    events.extend(parsed.into_iter().map(|e| SessionEvent { session, ..e }));
                }
            }
        }
        self.more |= offset >= limit;
        if kind == Kind::Codex {
            self.codex_ctx.insert(path.to_path_buf(), ctx);
        }
        self.offsets.insert(path.to_path_buf(), offset);
    }
}

/// Most bytes read from the end of a Codex session log. A `token_count`
/// event follows every reply, so the last one is near the end.
const CODEX_TAIL_BYTES: u64 = 2 * 1024 * 1024;

/// Finds Codex's newest usage-limit reading in `<codex home>/sessions`
/// (`YYYY/MM/DD/rollout-*.jsonl`). Only the newest log is read, only its
/// tail, and only again when it has grown.
#[derive(Default)]
pub struct CodexLimitsReader {
    sessions_dir: PathBuf,
    /// The log read last and its length then.
    last: Option<(PathBuf, u64)>,
}

impl CodexLimitsReader {
    pub fn new(sessions_dir: PathBuf) -> Self {
        Self {
            sessions_dir,
            last: None,
        }
    }

    /// The newest reading, or `None` when nothing changed or none was found.
    /// A session that ended before Codex replied has none, so older logs
    /// are tried too, a few at most.
    pub fn read(&mut self) -> Option<AgentLimits> {
        let logs = recent_logs(&self.sessions_dir, CODEX_LOGS_TRIED);
        let newest = logs.first()?;
        let key = (newest.clone(), fs::metadata(newest).ok()?.len());
        if self.last.as_ref() == Some(&key) {
            return None;
        }
        self.last = Some(key);
        logs.iter().find_map(|path| last_reading(path))
    }
}

/// Session logs tried for a reading, newest first.
const CODEX_LOGS_TRIED: usize = 8;

/// The last limit reading in the tail of one log.
fn last_reading(path: &Path) -> Option<AgentLimits> {
    // A regular file only, not followed through a link: a pipe would block
    // the open and a device such as /dev/zero would never end.
    if !fs::symlink_metadata(path).ok()?.file_type().is_file() {
        return None;
    }
    let mut file = File::open(path).ok()?;
    let len = file.metadata().ok()?.len();
    let start = len.saturating_sub(CODEX_TAIL_BYTES);
    file.seek(SeekFrom::Start(start)).ok()?;
    let mut reader = BufReader::new(file);
    let mut line = Vec::new();
    if start > 0 {
        // Partway into a line: skip to the next one.
        read_line_bounded(&mut reader, &mut line)?;
    }
    let mut found = None;
    // A log still being written is read up to the size it had, plus a line.
    let mut budget = CODEX_TAIL_BYTES + MAX_LINE_BYTES as u64;
    while let Some((took, kept)) = read_line_bounded(&mut reader, &mut line) {
        budget = budget.saturating_sub(took);
        if budget == 0 {
            break;
        }
        if kept {
            if let Some(l) = std::str::from_utf8(&line).ok().and_then(parse_codex_limits) {
                found = Some(l);
            }
        }
    }
    found
}

/// Up to `max` session logs, newest first: by folder (`YYYY/MM/DD`), then
/// by modification time within a day.
fn recent_logs(sessions_dir: &Path, max: usize) -> Vec<PathBuf> {
    // Folder names are numbers, so the newest sorts last.
    fn children(dir: &Path) -> Vec<PathBuf> {
        let mut v: Vec<PathBuf> = fs::read_dir(dir)
            .map(|r| {
                r.flatten()
                    .map(|e| e.path())
                    .filter(|p| p.is_dir())
                    .collect()
            })
            .unwrap_or_default();
        v.sort();
        v.reverse();
        v
    }
    let mut out = Vec::new();
    for year in children(sessions_dir) {
        for month in children(&year) {
            for day in children(&month) {
                let mut logs: Vec<(std::time::SystemTime, PathBuf)> = fs::read_dir(&day)
                    .map(|r| {
                        r.flatten()
                            .filter(|e| {
                                let name = e.file_name();
                                let name = name.to_string_lossy();
                                name.starts_with("rollout-") && name.ends_with(".jsonl")
                            })
                            .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
                            .collect()
                    })
                    .unwrap_or_default();
                logs.sort();
                out.extend(logs.into_iter().rev().map(|(_, p)| p));
                if out.len() >= max {
                    out.truncate(max);
                    return out;
                }
            }
        }
    }
    out
}

/// Opens a regular file and gives its length. Checked on the open handle, so
/// a link or pipe swapped in after an earlier look is refused too.
fn open_regular(path: &Path) -> Option<(File, u64)> {
    let file = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
        .ok()?;
    let meta = file.metadata().ok()?;
    meta.is_file().then_some((file, meta.len()))
}

/// The steps and last reply of one Claude Code session, from the tail of its
/// transcript. The file is looked for only as `<projects>/<dir>/<id>.jsonl`,
/// a regular file in a real directory (no links), so a hook payload cannot
/// point the read anywhere else.
pub fn read_activity(
    projects_dir: &Path,
    session_id: &str,
    history: bool,
) -> Option<litenotch_core::agent::activity::Activity> {
    use litenotch_core::agent::activity::{
        parse_history, parse_tail, valid_session_id, HISTORY_TAIL_BYTES, TAIL_BYTES,
    };
    use std::io::Read;
    if !valid_session_id(session_id) {
        return None;
    }
    let name = format!("{session_id}.jsonl");
    let path = fs::read_dir(projects_dir)
        .ok()?
        .flatten()
        .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
        .map(|e| e.path().join(&name))
        .find(|p| fs::symlink_metadata(p).is_ok_and(|m| m.file_type().is_file()))?;
    let (mut file, len) = open_regular(&path)?;
    let tail = if history {
        HISTORY_TAIL_BYTES
    } else {
        TAIL_BYTES
    };
    let start = len.saturating_sub(tail);
    file.seek(SeekFrom::Start(start)).ok()?;
    let mut bytes = Vec::new();
    file.take(tail).read_to_end(&mut bytes).ok()?;
    let text = String::from_utf8_lossy(&bytes);
    Some(if history {
        parse_history(&text, start > 0, 0)
    } else {
        parse_tail(&text, start > 0, 0)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::temp_dir;
    use std::io::Write;

    const USAGE: &str = r#"{"type":"assistant","timestamp":"2023-11-14T22:14:00Z","message":{"usage":{"input_tokens":1}}}"#;

    #[test]
    fn activity_is_read_only_from_a_regular_transcript_in_a_project_folder() {
        let dir = temp_dir("activity");
        let id = "b1f33c15-7172-4612-a7cf-d05c5ce5b810";
        let line = r#"{"type":"assistant","message":{"content":[{"type":"text","text":"hi"}]}}"#;
        append(
            &project(&dir, "-w-api").join(format!("{id}.jsonl")),
            &format!("{line}\n"),
        );
        let a = read_activity(&dir, id, false).unwrap();
        assert_eq!(a.reply.as_deref(), Some("hi"));
        assert_eq!(
            read_activity(&dir, "../-w-api/x", false),
            None,
            "no paths from ids"
        );
        assert_eq!(read_activity(&dir, "c0ffee", false), None, "not there");
        let other = temp_dir("activity-out");
        append(&other.join("t.jsonl"), &format!("{line}\n"));
        std::os::unix::fs::symlink(
            other.join("t.jsonl"),
            project(&dir, "-w-x").join("ab-1.jsonl"),
        )
        .unwrap();
        std::os::unix::fs::symlink(&other, dir.join("-linked")).unwrap();
        std::os::unix::fs::symlink(other.join("t.jsonl"), other.join("cd-2.jsonl")).unwrap();
        assert_eq!(read_activity(&dir, "ab-1", false), None, "a linked file");
        assert_eq!(read_activity(&dir, "t", false), None, "a linked folder");
    }

    #[test]
    fn an_open_page_reads_the_history_from_the_tail_of_a_long_transcript() {
        use litenotch_core::agent::activity::{Role, HISTORY_TAIL_BYTES};
        let dir = temp_dir("history");
        let id = "c2f33c15-7172-4612-a7cf-d05c5ce5b810";
        let path = project(&dir, "-w-demo").join(format!("{id}.jsonl"));
        let filler = format!(
            "{{\"type\":\"user\",\"message\":{{\"content\":\"old {}\"}}}}\n",
            "o".repeat(1000)
        );
        append(
            &path,
            &filler.repeat(HISTORY_TAIL_BYTES as usize / 1000 + 10),
        );
        append(
            &path,
            include_str!("../../core/tests/fixtures/transcripts/claude-session.jsonl"),
        );
        let a = read_activity(&dir, id, true).unwrap();
        assert!(a.history_cut, "the start was not read");
        assert_eq!(a.history.last().map(|t| t.role), Some(Role::User));
        assert!(a
            .history
            .iter()
            .any(|t| t.text == "I'll read the file first."));
        assert!(read_activity(&dir, id, false).unwrap().history.is_empty());
        assert_eq!(
            read_activity(&dir, "d0d0d0d0-0000", true),
            None,
            "a missing file"
        );
    }

    #[test]
    fn a_link_or_pipe_swapped_in_is_not_opened() {
        let dir = temp_dir("activity-swap");
        append(&dir.join("t.jsonl"), "x\n");
        assert_eq!(open_regular(&dir.join("t.jsonl")).map(|f| f.1), Some(2));
        std::os::unix::fs::symlink(dir.join("t.jsonl"), dir.join("link")).unwrap();
        assert!(open_regular(&dir.join("link")).is_none(), "a link");
        let made = std::process::Command::new("/usr/bin/mkfifo")
            .arg(dir.join("fifo"))
            .status()
            .unwrap();
        assert!(made.success());
        assert!(open_regular(&dir.join("fifo")).is_none(), "a pipe");
    }

    #[test]
    fn subagents_feed_the_agent_metrics_under_their_session_only() {
        let dir = temp_dir("scan-subagents");
        let line = |ts: &str, more: &str| {
            format!(
                r#"{{"type":"assistant","timestamp":"2026-09-30T{ts}Z","uuid":"{ts}","isSidechain":true,"agentId":"a","message":{{"role":"assistant","id":"m{ts}"{more},"usage":{{"output_tokens":5}},"content":[{{"type":"tool_use","id":"{ts}","name":"Bash","input":{{}}}}]}}}}"#
            ) + "\n"
        };
        let prompt = r#"{"type":"user","timestamp":"2026-09-30T09:00:00Z","uuid":"t","promptId":"p","message":{"content":"hi"}}"#;
        append(&project(&dir, "p").join("s1.jsonl"), &format!("{prompt}\n"));
        let sub = project(&dir, "p/s1/subagents").join("agent-a.jsonl");
        append(&sub, &line("09:00:00", ""));
        append(&sub, &line("09:01:00", ""));
        let mut scanner = TranscriptScanner::new(dir.clone());
        let scan = scanner.scan(0, true);
        assert!(scan.records.is_empty(), "usage totals stay as they were");
        let kinds: Vec<_> = scan.events.iter().map(|e| e.kind.clone()).collect();
        assert_eq!(
            kinds,
            vec![
                EventKind::Prompt,
                EventKind::Tokens { output: 5 },
                EventKind::Tokens { output: 5 },
                EventKind::Work {
                    from_ms: 1_790_758_800_000,
                    to_ms: 1_790_758_860_000,
                },
            ]
        );
        assert!(scan
            .events
            .iter()
            .all(|e| e.session == scan.events[0].session));
        assert!(scanner.scan(0, true).events.is_empty(), "read once");
        assert!(scanner.scan(0, false).events.is_empty());
        let again = scanner.scan(0, true);
        assert!(again.reset, "turned on: from the start");
        assert_eq!(again.events.len(), 4);
    }

    #[test]
    fn a_codex_log_that_is_not_a_regular_file_is_skipped() {
        // From review: a pipe here blocked the reader thread for good, and a
        // link to /dev/zero kept it reading forever.
        let dir = temp_dir("codex-odd");
        let link = dir.join("rollout-zero.jsonl");
        std::os::unix::fs::symlink("/dev/zero", &link).unwrap();
        assert_eq!(last_reading(&link), None);
        let fifo = dir.join("rollout-fifo.jsonl");
        let made = std::process::Command::new("/usr/bin/mkfifo")
            .arg(&fifo)
            .status()
            .unwrap();
        assert!(made.success());
        assert_eq!(last_reading(&fifo), None);
    }

    fn project(dir: &Path, name: &str) -> PathBuf {
        let p = dir.join(name);
        fs::create_dir_all(&p).unwrap();
        p
    }

    fn append(path: &Path, text: &str) {
        fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)
            .unwrap()
            .write_all(text.as_bytes())
            .unwrap();
    }

    #[test]
    fn day_start_follows_the_local_day() {
        assert_eq!(day_start_ms(0, 0), 0);
        assert_eq!(day_start_ms(86_400_000 + 5, 0), 86_400_000);
        // 01:00 UTC on day 1 is 08:00 local at UTC+7; local midnight was 17:00 UTC on day 0.
        assert_eq!(
            day_start_ms(86_400_000 + 3_600_000, 7 * 3600),
            86_400_000 - 7 * 3_600_000
        );
        // West of UTC early on day 0 would be before the epoch: clamped.
        assert_eq!(day_start_ms(1000, -3600), 0);
    }

    #[test]
    fn codex_and_antigravity_logs_are_read_too_and_codex_keeps_its_model_between_scans() {
        use litenotch_core::usage::UsageAgent;
        let dir = temp_dir("tr-agents");
        let codex = project(&dir, "codex/2026/09/30").join("rollout-a.jsonl");
        append(
            &codex,
            concat!(
                r#"{"timestamp":"2026-09-30T14:48:39Z","type":"turn_context","payload":{"model":"gpt-6-sol","cwd":"/x/farm"}}"#,
                "\n"
            ),
        );
        let ag = project(&dir, "brain/conv1/.system_generated/logs").join("transcript_full.jsonl");
        append(
            &ag,
            concat!(
                r#"{"step_index": 1, "source": "MODEL", "created_at": "2026-12-06T03:44:25Z", "model": "gemini-3-pro", "input_tokens": 9, "output_tokens": 1}"#,
                "\n"
            ),
        );
        let mut scanner = TranscriptScanner::new(dir.join("claude"))
            .with_codex(dir.join("codex"))
            .with_antigravity(dir.join("brain"));
        let first = scanner.scan(0, false);
        assert_eq!(first.records.len(), 1);
        assert_eq!(first.records[0].agent, UsageAgent::Antigravity);
        // The count arrives in a later scan; the model came in the first.
        append(
            &codex,
            concat!(
                r#"{"timestamp":"2026-09-30T14:51:40Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":5},"last_token_usage":{"input_tokens":4,"output_tokens":1}}}}"#,
                "\n"
            ),
        );
        let second = scanner.scan(0, false);
        assert_eq!(second.records.len(), 1);
        assert_eq!(second.records[0].agent, UsageAgent::Codex);
        assert_eq!(second.records[0].model, "gpt-6-sol");
        assert_eq!(second.records[0].project, "farm");
    }

    #[test]
    fn reads_only_usage_lines_and_continues_where_it_stopped() {
        let dir = temp_dir("tr-inc");
        let file = project(&dir, "proj-a").join("s1.jsonl");
        append(&file, &format!("{{\"type\":\"user\"}}\n{USAGE}\n"));
        let mut scanner = TranscriptScanner::new(dir.clone());
        let first = scanner.scan(0, false);
        assert!(first.reset, "the first scan starts a day");
        assert_eq!(first.records.len(), 1);
        assert_eq!(first.records[0].input, 1);

        let second = scanner.scan(0, false);
        assert!(!second.reset);
        assert!(second.records.is_empty(), "nothing new");

        append(
            &file,
            &format!(
                "{USAGE}\n{{\"type\":\"assistant\",\"timestamp\":\"2023-11-14T22:14:00Z\",\"message\":{{\"partial"
            ),
        );
        assert_eq!(
            scanner.scan(0, false).records.len(),
            1,
            "the unfinished last line waits"
        );
        append(&file, "\":1,\"usage\":{}}}\n");
        assert_eq!(
            scanner.scan(0, false).records.len(),
            1,
            "and is read once complete"
        );
    }

    #[test]
    fn a_file_larger_than_one_scan_is_read_to_its_end_by_the_next() {
        let dir = crate::store::temp_dir("scan-large");
        let file = project(&dir, "p").join("s1.jsonl");
        let filler = format!("{}\n", " ".repeat(1024 * 1024 - 1));
        append(&file, &filler.repeat(33));
        let prompt = r#"{"type":"user","timestamp":"2026-09-30T09:00:00Z","uuid":"t","promptId":"p","message":{"content":"hi"}}"#;
        append(&file, &format!("{prompt}\n"));
        let mut scanner = TranscriptScanner::new(dir.clone());
        let first = scanner.scan(0, true);
        assert_eq!((first.more, first.events.len()), (true, 0));
        let rest = scanner.scan(0, true);
        assert_eq!(
            (rest.more, rest.reset, rest.events.len()),
            (false, false, 1)
        );
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn session_events_are_read_with_the_usage_and_again_on_a_new_day() {
        let dir = temp_dir("tr-events");
        let prompt = r#"{"type":"user","timestamp":"2023-11-14T22:14:00Z","uuid":"u1","promptId":"p","message":{"content":"hi"}}"#;
        append(
            &project(&dir, "p").join("s.jsonl"),
            &format!("{prompt}\n{USAGE}\n"),
        );
        let mut scanner = TranscriptScanner::new(dir);
        let first = scanner.scan(0, true);
        assert_eq!((first.events.len(), first.records.len()), (1, 1));
        assert!(scanner.scan(0, true).events.is_empty(), "nothing new");
        let next = scanner.scan(86_400_000, true);
        assert!(next.reset);
        assert_eq!(next.events.len(), 1, "read afresh, the core starts over");
        assert_eq!(next.since_ms, 0);
    }

    #[test]
    fn a_new_day_starts_over() {
        let dir = temp_dir("tr-day");
        append(&project(&dir, "p").join("s.jsonl"), &format!("{USAGE}\n"));
        let mut scanner = TranscriptScanner::new(dir);
        assert_eq!(scanner.scan(0, false).records.len(), 1);
        let next = scanner.scan(1, false);
        assert!(next.reset);
        assert_eq!(next.records.len(), 1, "offsets are forgotten with the day");
    }

    #[test]
    fn old_files_other_extensions_and_missing_dirs_are_skipped() {
        let dir = temp_dir("tr-skip");
        let p = project(&dir, "p");
        append(&p.join("notes.txt"), &format!("{USAGE}\n"));
        append(&p.join("s.jsonl"), &format!("{USAGE}\n"));
        fs::write(dir.join("stray-file"), "x").unwrap();
        let mut scanner = TranscriptScanner::new(dir.clone());
        assert_eq!(scanner.scan(0, false).records.len(), 1);
        // Everything was modified before a day that starts in the future.
        let mut scanner = TranscriptScanner::new(dir);
        assert!(scanner.scan(u64::MAX, false).records.is_empty());
        let mut scanner = TranscriptScanner::new(PathBuf::from("/nonexistent/litenotch"));
        assert!(scanner.scan(0, false).records.is_empty());
    }

    #[test]
    fn a_truncated_file_is_read_again_from_the_start() {
        let dir = temp_dir("tr-trunc");
        let file = project(&dir, "p").join("s.jsonl");
        append(&file, &format!("{USAGE}\n{USAGE}\n"));
        let mut scanner = TranscriptScanner::new(dir);
        assert_eq!(scanner.scan(0, false).records.len(), 2);
        fs::write(&file, format!("{USAGE}\n")).unwrap();
        assert_eq!(scanner.scan(0, false).records.len(), 1);
    }

    #[test]
    fn oversized_lines_are_skipped_without_losing_the_ones_after_them() {
        let dir = temp_dir("tr-big");
        let file = project(&dir, "p").join("s.jsonl");
        let blob = format!(
            "{{\"type\":\"assistant\",\"usage\":1,\"blob\":\"{}\"}}",
            "x".repeat(MAX_LINE_BYTES * 2)
        );
        append(&file, &format!("{USAGE}\n{blob}\n{USAGE}\n"));
        let mut scanner = TranscriptScanner::new(dir);
        assert_eq!(scanner.scan(0, false).records.len(), 2);
        // A huge line still being written is not consumed until it is complete.
        append(&file, &blob);
        assert!(scanner.scan(0, false).records.is_empty());
        append(&file, &format!("\n{USAGE}\n"));
        assert_eq!(scanner.scan(0, false).records.len(), 1);
    }

    #[test]
    fn invalid_utf8_lines_are_skipped() {
        let dir = temp_dir("tr-utf8");
        let file = project(&dir, "p").join("s.jsonl");
        fs::write(
            &file,
            [
                b"\"usage\" \"assistant\" \xff\n".as_slice(),
                USAGE.as_bytes(),
                b"\n",
            ]
            .concat(),
        )
        .unwrap();
        let mut scanner = TranscriptScanner::new(dir);
        assert_eq!(scanner.scan(0, false).records.len(), 1);
    }

    fn codex_line(pct: f64) -> String {
        format!(
            "{{\"timestamp\":\"2026-11-26T08:00:00Z\",\"payload\":{{\"type\":\"token_count\",\"rate_limits\":{{\"primary\":{{\"used_percent\":{pct},\"window_minutes\":300,\"resets_at\":1795000000}}}}}}}}\n"
        )
    }

    #[test]
    fn codex_limits_come_from_the_newest_log_and_only_when_it_grew() {
        let dir = temp_dir("codex-limits");
        let old = project(&dir, "2026/10/31");
        let new = project(&dir, "2026/11/02");
        append(&old.join("rollout-old.jsonl"), &codex_line(90.0));
        append(
            &new.join("rollout-b.jsonl"),
            "{\"type\":\"session_meta\"}\n",
        );
        append(&new.join("rollout-b.jsonl"), &codex_line(10.0));
        append(&new.join("rollout-b.jsonl"), &codex_line(20.0));
        // Not a session log: ignored.
        append(&new.join("notes.txt"), &codex_line(99.0));

        let mut reader = CodexLimitsReader::new(dir.clone());
        let first = reader.read().unwrap();
        assert_eq!(first.primary.unwrap().used_pct, 20.0);
        assert_eq!(first.updated_ms, 1_795_680_000_000);
        // Unchanged: not read again.
        assert_eq!(reader.read(), None);
        append(&new.join("rollout-b.jsonl"), &codex_line(30.0));
        assert_eq!(reader.read().unwrap().primary.unwrap().used_pct, 30.0);
        // A log with no reading yet gives none.
        let empty = project(&dir, "2026/11/03");
        append(
            &empty.join("rollout-c.jsonl"),
            "{\"type\":\"session_meta\"}\n",
        );
        // A newer session that ended before any reply: the reading before
        // it still counts (reported: on a real Mac the limits never showed).
        assert_eq!(reader.read().unwrap().primary.unwrap().used_pct, 30.0);
        assert_eq!(CodexLimitsReader::new(dir.join("missing")).read(), None);
    }

    #[test]
    fn codex_limits_are_found_in_the_tail_of_a_long_log() {
        let dir = temp_dir("codex-tail");
        let day = project(&dir, "2026/11/26");
        let log = day.join("rollout-long.jsonl");
        let filler = format!("{{\"text\":\"{}\"}}\n", "x".repeat(1024 * 1024));
        append(&log, &codex_line(5.0));
        for _ in 0..3 {
            append(&log, &filler);
        }
        append(&log, &codex_line(55.0));
        let limits = CodexLimitsReader::new(dir).read().unwrap();
        assert_eq!(limits.primary.unwrap().used_pct, 55.0);
    }
}
