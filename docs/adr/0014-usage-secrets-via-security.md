# 0014. Read Claude Code's and Claude Desktop's secrets through `/usr/bin/security` (weakened on purpose)

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Usage limits for Claude come from undocumented endpoints that need Claude Code's login token or Claude Desktop's session cookie. Both are in the Keychain.

## Decision

Connecting Claude Code or Claude Desktop in Settings › Agents reads the Keychain item with `/usr/bin/security`. Connect is the consent. The secrets never reach the core, the view model, the FFI JSON, disk or a log, and are sent only to claude.ai or api.anthropic.com. Both requests refuse redirects. The info buttons say what allowing means before the click.

## Consequences

- If the user answers Always Allow, the permission belongs to `security`, not LiteNotch, so any process of the same user can then read the item. For `Claude Safe Storage` that unlocks all of Claude Desktop's cookies.
- A Deny is not remembered by macOS for `security`, so automatic readings stop until the user presses Connect or Refresh.

## Alternatives tried and dropped

- Reading the Keychain from LiteNotch itself: keeps the permission to LiteNotch but asks again after every ad-hoc rebuild. It becomes the better choice once the app has a Developer ID.
