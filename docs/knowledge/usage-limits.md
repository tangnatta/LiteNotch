# Usage limits and their sources

Each source belongs to one account and never lends numbers to another
([ADR 0033](../adr/0033-usage-sources-one-account.md)). Readings are in memory
only. Every view shows use (percent used), whatever the agent.

## Sources

| Agent | Source | Notes |
|---|---|---|
| Claude Code (terminal) | The status line JSON (`litenotch statusline`, the only documented source of `rate_limits`) and the login reading | A login reading from the last 10 minutes comes first; the status line fills its gaps. |
| Claude Code login reading | Keychain item `Claude Code-credentials` read with `/usr/bin/security`, then `api.anthropic.com/api/oauth/usage` (`anthropic-beta: oauth-2025-04-20`) | Never renews the token ([ADR 0034](../adr/0034-never-renew-claude-token.md)). At most every 3 minutes; after a 429 at least 5, doubling to 30. Undocumented. |
| Claude Desktop | Its own `sessionKey` and `lastActiveOrg` cookies, decrypted with the `Claude Safe Storage` Keychain key (Chromium `v10`, AES-128-CBC, PBKDF2-SHA1, salt `saltysalt`, 1003 rounds), then `claude.ai/api/organizations/{org}/usage` | Ephemeral `URLSession`, HTTPS, claude.ai only, 64 KB cap. At most once a minute, never on a timer. Undocumented. |
| Codex | Its session logs (`<CODEX_HOME>/sessions/YYYY/MM/DD/rollout-*.jsonl`, the last `token_count` with `rate_limits`) | Internal format. |
| Antigravity | Its local `language_server`: the live `~/.gemini/antigravity/daemon/hub_*.json`, then `RetrieveUserQuotaSummary` on `127.0.0.1` with its `csrfToken` | Model groups ("Gemini", "Claude and GPT"), each with a 5-hour and a weekly window. The token is never stored; `GetUserStatus` is never called. |

Both web requests refuse redirects. When the Keychain cannot be read,
automatic readings stop until the user presses Connect or Refresh, so macOS
does not ask on every app switch. Reading the Keychain through `security` is a
security invariant weakened on purpose
([ADR 0014](../adr/0014-usage-secrets-via-security.md)).

## Token totals and cost

The transcript scanner reads the last 30 days of Claude Code transcripts, Codex
logs and Antigravity transcripts off the core thread and passes compact
`UsageRecord`s in batches of 4096. Cost is tokens times the API list price
(`usage::PRICES`, first prefix match), an estimate with no surcharges. Codex
counts cached input inside `input_tokens`, so it is moved to `cache_read`.
Agents › Usage shows one period at a time
([ADR 0056](../adr/0056-usage-one-period.md)).

## Usage gauges in the closed notch

`agent.usage_gauges` (Off, Ring, Bar; off by default). The shell reports the
front app (`front_app`, on activation, never polled). `Core::gauge_agent` picks
whose limits to show: Claude for Claude Desktop, Codex for OpenAI's app, else
the agent of the app's most recent session; a terminal or editor with no
session shows none. In Terminal and iTerm2 the gauges follow the front tab; in
VS Code the focused window's title (only when Accessibility is already
allowed). Gauges show on the display of the front app's window only
(`compact_elsewhere` elsewhere). The core wakes at each shown window's reset so
the gauge drops to 0 % with no new reading.

## Things that may break

All of these are undocumented and may change: Claude Code's transcripts,
Codex's logs, Antigravity's transcripts and local endpoints, the claude.ai and
api.anthropic.com usage endpoints, Claude Desktop's cookie layout. See
[platform limits](platform-limits.md).
