# Agents and hooks

LiteNotch shows coding agents' sessions, holds their permission requests in
the notch, answers their questions and shows their usage. Claude Code, Codex
and Antigravity are supported. Gemini CLI was dropped
([ADR 0025](../adr/0025-drop-gemini-cli.md)).

## The path of a hook

Claude Code hook → `litenotch hook` (reads the JSON on stdin) → Unix socket →
runtime → core (`Core::hook`). The CLI adds `litenotch_app` (the terminal's
bundle id, from `__CFBundleIdentifier`) and `litenotch_tty` (the terminal
device, its own or the nearest ancestor's), dropping any copies already in the
payload.

## Permission requests

A `PermissionRequest` is held open until the user clicks Allow or Deny in the
notch, the request expires (120 s, below the 130 s hook timeout), the session
ends, or the CLI disconnects. Printing nothing means "show the normal prompt",
which is also what happens whenever the app is not running.

- The approval shows the whole tool input, sanitized. Input that cannot be
  reviewed in full is `truncated`: Allow becomes Pass and the button is hidden
  ([ADR 0013](../adr/0013-security-invariants.md)).
- **Questions** (`AskUserQuestion`) are answered from a form; the CLI prints
  `allow` with `updatedInput` = the original input plus `answers`. **Plans**
  (`ExitPlanMode`): Allow sends the tool's own input back as `updatedInput`
  ([ADR 0031](../adr/0031-ask-user-question-exception.md)).
- **Answer in Terminal** (Pass) brings the session's terminal forward, its own
  tab where known.
- No key ever answers a request; inside an approval nothing takes keyboard
  focus.

## The waiting dot

`waiting` is true while a session waits for input or an agent notification is
unread. `agent_seen` clears it for one session until its next hook event: when
the session or its notice is clicked, and when its terminal comes to the front.
For Terminal and iTerm2 the shell asks which tab is in front (fixed AppleScript
through `osascript`, the device passed as an argument) and clears only that
session. Switching tabs inside a terminal already in front is not noticed.

## Sessions board

Agents › Sessions lists sessions; a row opens the session's page with the last
reply as Markdown and, for Claude Code, the conversation history (read from the
transcript's tail on a thread of its own, only while the page is open; the
session id must be letters, digits and `-`, the file a regular file). Codex and
Antigravity pages say history is not available.

## Other agents (`core::agent::connector`)

`litenotch hook --agent codex|antigravity [--event NAME]` turns that agent's
payload into the Claude Code shape (session ids become `codex:<id>` and so on)
and writes what the agent expects back. Only what each agent's documentation
promises is claimed.

- **Codex**: the same `PermissionRequest` answer as Claude Code. An
  `updatedInput` is never sent; Codex fails closed on it. Hooks in
  `~/.codex/hooks.json` (`CODEX_HOME`). Not yet run live.
- **Antigravity**: only `PreToolUse`, registered for `run_command` only and
  held as a `PermissionRequest`. Allow prints `auto_approve`, Deny `deny`,
  anything else `allow` (delegates to its own policy). It must always get JSON
  back. Under the Turbo preset the request is answered at once
  ([ADR 0030](../adr/0030-antigravity-run-command-only.md)). Hooks in
  `~/.gemini/config/hooks.json`. Subagents are counted under their parent.
- Fixtures of the documented payloads are in
  `crates/core/tests/fixtures/connectors` (its README says which are quoted and
  which built from schemas).
- Cursor, Copilot CLI and Qwen Code have Claude-style command hooks and would
  be the next connectors.

## Installing hooks

`litenotch hooks install|uninstall|status [--agent claude|codex|antigravity|all]`;
plain `hooks install` is Claude Code. Settings › Agents has one row and one
button per agent ([ADR 0057](../adr/0057-one-button-per-agent.md)). Only one copy
of LiteNotch owns the hooks: installing removes other copies' entries
([ADR 0032](../adr/0032-one-copy-hooks.md)).

## Clicking through to the terminal

Notifications carry an `open` target. Agent notices open the session's
terminal; for Terminal and iTerm2 the shell raises the window and tab on the
session's device. Other terminals have no such interface: only the app is
activated. macOS asks once whether LiteNotch may control the terminal.
