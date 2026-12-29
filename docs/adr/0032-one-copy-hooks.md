# 0032. One copy of LiteNotch owns the hooks

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Each copy of the app registers its own CLI path, so test builds and moved installs piled up in `~/.claude/settings.json`: five hook processes per event and the status line wrapped once per copy.

## Decision

`install` removes every other LiteNotch hook first; `install_statusline` wraps the user's own command after peeling off every LiteNotch layer; uninstall restores that command. Other copies are reported and Settings › Agents › Remove them takes them out. A command counts as LiteNotch's only in exactly the form LiteNotch writes it.

## Consequences

- Everything that is not LiteNotch's is left alone.

## Alternatives tried and dropped

None recorded.
