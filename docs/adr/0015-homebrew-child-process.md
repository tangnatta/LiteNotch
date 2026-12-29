# 0015. Run Homebrew's `brew` as a child (weakened on purpose)

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The Utilities tab can list outdated Homebrew packages. `brew` is a script the user (and any process of theirs) can rewrite, and a child inherits LiteNotch's TCC grants (Calendar, Automation, Accessibility).

## Decision

Behind `mac.brew`, off by default, LiteNotch runs `brew outdated --json=v2` directly from `/opt/homebrew/bin` or `/usr/local/bin` with an environment built from scratch, 20 s, output capped, the process group killed on timeout. Nothing is ever upgraded; Copy gives the fixed text `brew upgrade`.

## Consequences

- Needs the owner's agreement, recorded among the security invariants.
- With its cache missing, brew downloads its package list from formulae.brew.sh even with auto-update off; Settings › Privacy lists it.

## Alternatives tried and dropped

- Disclaiming responsibility through `posix_spawn`: private API.
- Dropping the feature.
