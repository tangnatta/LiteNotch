# 0034. Never renew Claude Code's login token

- **Status:** Accepted
- **Date:** Nov 2026

## Context

The login reading calls `api.anthropic.com/api/oauth/usage` with Claude Code's token.

## Decision

LiteNotch never renews the token. An expired one waits for Claude Code. Readings at most every 3 minutes, skipped when the status line has a current reading; after a 429 at least 5 minutes, doubling to 30.

## Consequences

- Refresh tokens are single-use; renewing would sign Claude Code out.

## Alternatives tried and dropped

None recorded.
