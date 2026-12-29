# 0030. Antigravity: hold `run_command` only; Turbo passes

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Antigravity has no "a prompt is showing" event, only `PreToolUse` before every tool call.

## Decision

LiteNotch registers Antigravity's `PreToolUse` for `run_command` only and holds it as a `PermissionRequest`. Allow prints `auto_approve`, Deny `deny`, anything else (Pass, timeout, app not running) `allow`, which only delegates to Antigravity's own policy. On the Turbo permission preset, which runs every command unasked, the core answers the request at once with no dot. Only what each agent's documentation promises is claimed.

## Consequences

- A command Antigravity would have run unasked also waits for the notch (except under Turbo).
- The Turbo preset is read from an undocumented local endpoint.
- Under Auto, Antigravity decides per command, which cannot be seen from outside, so it is held.

## Alternatives tried and dropped

- Holding every tool: too noisy (the user's choice).
