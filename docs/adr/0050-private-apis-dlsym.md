# 0050. Private APIs are looked up at run time and fail alone

- **Status:** Accepted
- **Date:** Dec 2026

## Context

LiteNotch uses private or undocumented macOS APIs (MediaRemote, CGS Spaces, DisplayServices, `_hasActiveAppearance`, clamshell state, Notification Center's AX tree).

## Decision

Private functions are looked up with `dlsym` and never linked by name; when one fails only its own feature goes quiet. Every one is listed in CLAUDE.md's "Private and undocumented APIs" with where it lives, what breaks and how to check it.

## Consequences

- A symbol a macOS update removed cannot stop the app from launching.
- Re-check the list on every macOS update.

## Alternatives tried and dropped

- Linking by name (`@_silgen_name`, `extern`): a removed symbol would stop the app from launching.
