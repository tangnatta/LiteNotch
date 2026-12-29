# 0033. Usage numbers: each source belongs to one account

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Limits come from several sources (status line, Claude Code's login reading, Claude Desktop's sign-in, Codex's logs, Antigravity's local server) that may describe different accounts.

## Decision

Each source belongs to one account and never lends numbers to another. Readings are in memory only. Every view shows use (percent used), for every agent; Antigravity's remaining fraction is turned into use.

## Consequences

- A terminal uses its status line and the Claude Code login reading; Claude Desktop its own sign-in; Codex its session log.
- Gemini.app shows none (ADR 0025).

## Alternatives tried and dropped

- Borrowing numbers across sources (before Nov 2026).
- Showing what is left for Antigravity, as its own app does: tried and dropped; the user preferred one meaning everywhere.
