//! Connectors for coding agents other than Claude Code.
//!
//! Each agent runs `litenotch hook --agent <name>` with its own payload on
//! stdin. [`normalize`] turns that into the Claude Code shape the rest of the
//! core already understands (so sessions, the waiting dot and approvals work
//! unchanged), and [`decision_output`] / [`default_output`] write what the
//! agent expects back. What each agent offers differs, and the connector
//! only claims what the agent's documentation promises:
//!
//! | Agent | Config file | Session + "needs input" | Allow / Deny from the notch |
//! |---|---|---|---|
//! | Claude Code | `~/.claude/settings.json` | yes | yes (`PermissionRequest`) |
//! | Codex | `~/.codex/hooks.json` | yes | yes (`PermissionRequest`, same answer) |
//! | Antigravity | `~/.gemini/config/hooks.json` | start, working, finished | terminal commands (`PreToolUse` on `run_command`) |
//!
//! Antigravity has no "a prompt is showing" event, only `PreToolUse`, which
//! fires before every tool call. LiteNotch holds only `run_command` there
//! (the user's choice, Dec 2026): Allow answers `auto_approve`, Deny `deny`,
//! and anything else `allow`, which hands the call back to Antigravity's own
//! policy, so its prompt shows as it would without LiteNotch.
//!
//! Gemini CLI was dropped (deprecated in favour of Antigravity); an old
//! `--agent gemini` hook left in its settings is refused silently by the CLI.

use super::install::{
    command_with, events_installed, install_events, litenotch_hook_cli, parse_root, remove_hooks,
    render, InstallError,
};
use super::Decision;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

/// A coding agent LiteNotch can listen to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Agent {
    Claude,
    Codex,
    Antigravity,
}

impl Agent {
    pub const ALL: [Agent; 3] = [Agent::Claude, Agent::Codex, Agent::Antigravity];

    /// The value of `--agent`.
    pub fn flag(self) -> &'static str {
        match self {
            Agent::Claude => "claude",
            Agent::Codex => "codex",
            Agent::Antigravity => "antigravity",
        }
    }

    pub fn from_flag(flag: &str) -> Option<Agent> {
        Agent::ALL.into_iter().find(|a| a.flag() == flag)
    }

    /// The name people know it by.
    pub fn name(self) -> &'static str {
        match self {
            Agent::Claude => "Claude Code",
            Agent::Codex => "Codex",
            Agent::Antigravity => "Antigravity",
        }
    }

    /// Whether the agent can hold a permission request open for the notch.
    pub fn can_approve(self) -> bool {
        matches!(self, Agent::Claude | Agent::Codex | Agent::Antigravity)
    }
}

/// The agents Settings can connect besides Claude Code, in the order shown.
pub const OTHER_AGENTS: [Agent; 2] = [Agent::Codex, Agent::Antigravity];

/// What the runtime found out about one connector on disk.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConnectorState {
    /// `Agent::flag`.
    pub agent: String,
    /// The agent's configuration directory exists, so it is probably installed.
    pub present: bool,
    /// LiteNotch is registered with it; `None` when its file cannot be read.
    pub installed: Option<bool>,
}

/// One row of Settings › Agents.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConnectorView {
    pub agent: String,
    pub name: String,
    pub present: bool,
    pub installed: Option<bool>,
    /// Allow / Deny in the notch works; otherwise it only shows activity.
    pub approvals: bool,
}

impl ConnectorView {
    /// `None` for Claude Code (it has its own row) and for names we do not know.
    pub fn from_state(state: &ConnectorState) -> Option<ConnectorView> {
        let agent = Agent::from_flag(&state.agent).filter(|a| OTHER_AGENTS.contains(a))?;
        Some(ConnectorView {
            agent: agent.flag().to_owned(),
            name: agent.name().to_owned(),
            present: state.present,
            installed: state.installed,
            approvals: agent.can_approve(),
        })
    }
}

fn str_of<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key).and_then(Value::as_str).filter(|s| !s.is_empty())
}

/// A session id that cannot collide with another agent's.
fn scoped(agent: Agent, id: &str) -> String {
    format!("{}:{id}", agent.flag())
}

/// The payload as a Claude Code hook would have sent it, or `None` when the
/// event carries nothing LiteNotch shows (it is then acknowledged silently).
/// `event` is `--event`, needed by Antigravity, whose payloads do not name
/// the event that fired.
pub fn normalize(agent: Agent, event: Option<&str>, payload: &Value) -> Option<Value> {
    match agent {
        Agent::Claude => Some(payload.clone()),
        Agent::Codex => codex(payload),
        // Real payloads name the event (`hookEventName`), the docs' examples did not.
        Agent::Antigravity => antigravity(event.or(str_of(payload, "hookEventName"))?, payload),
    }
}

/// Codex's payloads and `PermissionRequest` answer follow Claude Code's
/// (same event names, `session_id`, `cwd`, `tool_name`, `tool_input`).
fn codex(payload: &Value) -> Option<Value> {
    str_of(payload, "hook_event_name")?;
    let id = str_of(payload, "session_id")?;
    let mut out = payload.clone();
    out["session_id"] = json!(scoped(Agent::Codex, id));
    Some(out)
}

/// Set by the CLI on a subagent's payload: the conversation that started it.
pub const PARENT_KEY: &str = "litenotch_parent";

fn antigravity(event: &str, payload: &Value) -> Option<Value> {
    // A subagent is part of its parent's work: its tool calls count there,
    // and its own start and finish are not the task starting or ending
    // (they showed as "finished" while the parent still worked).
    let parent = str_of(payload, PARENT_KEY);
    if parent.is_some() && matches!(event, "SessionStart" | "Stop" | "PreInvocation") {
        return None;
    }
    let id = parent.or(str_of(payload, "conversationId"))?;
    let cwd = str_of(payload, "cwd")
        .or(payload
            .get("workspacePaths")
            .and_then(Value::as_array)
            .and_then(|paths| paths.first())
            .and_then(Value::as_str))
        .unwrap_or_default();
    let mut out = json!({
        "session_id": scoped(Agent::Antigravity, id),
        "cwd": cwd,
    });
    let kind = match event {
        "SessionStart" => "SessionStart",
        // The first model call of a conversation is the user's prompt; later
        // ones only say the agent is still working.
        "PreInvocation" if payload.get("invocationNum").and_then(Value::as_u64) == Some(0) => {
            out["prompt"] = payload.get("lastUserInput").cloned().unwrap_or_default();
            "UserPromptSubmit"
        }
        "PreInvocation" => "PreToolUse",
        "PreToolUse" | "PostToolUse" => {
            let call = payload.get("toolCall");
            out["tool_name"] = call
                .and_then(|c| c.get("name"))
                .cloned()
                .unwrap_or_default();
            out["tool_input"] = call
                .and_then(|c| c.get("args"))
                .cloned()
                .unwrap_or_default();
            let run =
                call.and_then(|c| c.get("name")).and_then(Value::as_str) == Some("run_command");
            if event == "PreToolUse" && run {
                "PermissionRequest"
            } else {
                event
            }
        }
        // Not finished while background commands still run.
        "Stop" if payload.get("fullyIdle").and_then(Value::as_bool) == Some(true) => "Stop",
        _ => return None,
    };
    out["hook_event_name"] = json!(kind);
    Some(out)
}

/// What the agent is told when the user decided an approval in the notch.
/// Only agents that can hold a request open get one.
pub fn decision_output(agent: Agent, decision: Decision) -> Option<String> {
    if agent == Agent::Antigravity {
        match decision {
            Decision::Allow => Some(r#"{"decision":"auto_approve"}"#.to_owned()),
            Decision::Deny => {
                Some(r#"{"decision":"deny","reason":"Denied from LiteNotch"}"#.to_owned())
            }
            Decision::Pass => None,
        }
    } else if agent.can_approve() {
        super::decision_output(decision)
    } else {
        None
    }
}

/// What the agent is told when the user answered a question from the notch.
/// Codex rejects a changed input ("PermissionRequest hooks currently fail
/// closed if this field is present"), and has no question tool anyway.
pub fn answer_output(agent: Agent, updated_input: &Value) -> Option<String> {
    (agent == Agent::Claude).then(|| super::allow_with_input_output(updated_input))
}

/// What the agent needs on stdout when LiteNotch has no decision to give.
/// Antigravity wants JSON from some events (`decision` is required for
/// `PreToolUse` and `Stop`), and `allow` there only "delegates to the next
/// hook or default policy", so its own prompts stay in charge. Everyone
/// else is best left with silence.
pub fn default_output(agent: Agent, event: Option<&str>) -> Option<String> {
    if agent != Agent::Antigravity {
        return None;
    }
    Some(
        match event {
            Some("PreToolUse") => r#"{"decision":"allow"}"#,
            Some("Stop") => r#"{"decision":"stop"}"#,
            _ => "{}",
        }
        .to_owned(),
    )
}

// --- installing -----------------------------------------------------------

/// Events registered in `~/.codex/hooks.json`, timeout in seconds. Codex
/// limits `SessionEnd` to 3 s.
const CODEX_EVENTS: [(&str, u64); 5] = [
    ("PermissionRequest", 130),
    ("SessionStart", 5),
    ("SessionEnd", 2),
    ("UserPromptSubmit", 5),
    ("Stop", 5),
];

/// Events registered in Antigravity's `hooks.json`; the name is passed on as
/// `--event` (the docs' examples carried no event name).
const ANTIGRAVITY_EVENTS: [(&str, u64); 3] =
    [("SessionStart", 5), ("PreInvocation", 5), ("Stop", 5)];

/// Antigravity's `PreToolUse`, only for terminal commands, held while the
/// notch waits (the core gives up at 120 s).
const ANTIGRAVITY_TOOL: (&str, &str, u64) = ("PreToolUse", "run_command", 130);

/// The key Antigravity's `hooks.json` keeps LiteNotch's hooks under.
const ANTIGRAVITY_KEY: &str = "litenotch";

fn agent_tail(agent: Agent) -> String {
    format!(" --agent {}", agent.flag())
}

fn antigravity_command(cli_path: &str, event: &str) -> String {
    command_with(
        cli_path,
        &format!("{} --event {event}", agent_tail(Agent::Antigravity)),
    )
}

/// Adds LiteNotch's hooks for `agent` to that agent's config text, keeping
/// everything else; idempotent.
pub fn install(agent: Agent, config: &str, cli_path: &str) -> Result<String, InstallError> {
    let tail = agent_tail(agent);
    match agent {
        Agent::Claude => super::install(config, cli_path),
        Agent::Codex => install_events(config, cli_path, &CODEX_EVENTS, None, 1, |_| {
            command_with(cli_path, &tail)
        }),
        Agent::Antigravity => install_antigravity(config, cli_path),
    }
}

/// Removes LiteNotch's hooks for `agent`, keeping everything else; idempotent.
pub fn uninstall(agent: Agent, config: &str, cli_path: &str) -> Result<String, InstallError> {
    match agent {
        Agent::Claude => super::uninstall(config, cli_path),
        Agent::Codex => {
            let mut root = parse_root(config)?;
            remove_hooks(&mut root, |c| {
                litenotch_hook_cli(c).is_some_and(|cli| cli == cli_path)
            });
            Ok(render(root))
        }
        Agent::Antigravity => {
            let mut root = parse_root(config)?;
            root.remove(ANTIGRAVITY_KEY);
            Ok(render(root))
        }
    }
}

/// True when every event LiteNotch needs is registered for `cli_path`.
pub fn is_installed(agent: Agent, config: &str, cli_path: &str) -> bool {
    let tail = agent_tail(agent);
    match agent {
        Agent::Claude => super::is_installed(config, cli_path),
        Agent::Codex => events_installed(config, &CODEX_EVENTS, |_| command_with(cli_path, &tail)),
        Agent::Antigravity => {
            let Ok(root) = parse_root(config) else {
                return false;
            };
            let Some(entry) = root.get(ANTIGRAVITY_KEY) else {
                return false;
            };
            let (tool_event, _, _) = ANTIGRAVITY_TOOL;
            let tool_cmd = antigravity_command(cli_path, tool_event);
            let tool_ok = entry
                .get(tool_event)
                .and_then(Value::as_array)
                .is_some_and(|gs| {
                    gs.iter().any(|g| {
                        g.get("hooks").and_then(Value::as_array).is_some_and(|hs| {
                            hs.iter().any(|h| {
                                h.get("command").and_then(Value::as_str) == Some(tool_cmd.as_str())
                            })
                        })
                    })
                });
            tool_ok
                && ANTIGRAVITY_EVENTS.iter().all(|(event, _)| {
                    let cmd = antigravity_command(cli_path, event);
                    entry
                        .get(*event)
                        .and_then(Value::as_array)
                        .is_some_and(|hs| {
                            hs.iter().any(|h| {
                                h.get("command").and_then(Value::as_str) == Some(cmd.as_str())
                            })
                        })
                })
        }
    }
}

/// Antigravity's file maps a hook name to its events; the lifecycle events
/// take their handlers directly (no matcher level). Ours is one entry under
/// its own name, so other hooks are never touched.
fn install_antigravity(config: &str, cli_path: &str) -> Result<String, InstallError> {
    if cli_path.is_empty() {
        return Err(InstallError::EmptyCliPath);
    }
    let mut root = parse_root(config)?;
    let mut entry = Map::new();
    for (event, timeout) in ANTIGRAVITY_EVENTS {
        entry.insert(
            event.into(),
            json!([{"type": "command", "command": antigravity_command(cli_path, event), "timeout": timeout}]),
        );
    }
    let (event, matcher, timeout) = ANTIGRAVITY_TOOL;
    entry.insert(
        event.into(),
        json!([{"matcher": matcher, "hooks": [{"type": "command", "command": antigravity_command(cli_path, event), "timeout": timeout}]}]),
    );
    root.insert(ANTIGRAVITY_KEY.into(), Value::Object(entry));
    Ok(render(root))
}
