# 0025. Drop the Gemini CLI connector

- **Status:** Accepted
- **Date:** Dec 2026

## Context

A Gemini CLI connector was added with Codex and Antigravity (Nov 2026). Gemini CLI was then deprecated in favour of Antigravity.

## Decision

Gemini CLI is no longer supported. An old `--agent gemini` hook left in `~/.gemini/settings.json` exits silently. Gemini.app shows no usage gauges.

## Consequences

- Gemini CLI keeps no limits on disk, and asking would be a second outgoing request.
- Gemini.app once showed Antigravity's Gemini group as a stand-in, but it has its own quota pool, so those bars were not its usage (removed Dec 2026). Its own quota is only behind undocumented web calls with a Google sign-in; not built.

## Alternatives tried and dropped

None recorded.
