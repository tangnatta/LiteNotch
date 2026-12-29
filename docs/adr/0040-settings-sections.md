# 0040. Settings split into sections by task

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The one General list (ADR 0039) had grown to about 22 mixed rows.

## Decision

Settings is a sidebar of sections grouped by task and ordered most used first: General, Look, Notch, Agents, Notifications, Timer & breaks, Wellness, Music, Calendar, Clipboard, Keep awake, Notes, Utilities, Keyboard, Privacy & updates. Search lists every matching row. The user chose this split.

## Consequences

- Every section must fit or scroll (`OverflowTests`); every row title is in `SettingsSearch.labels` (`SettingsSearchTests`).

## Alternatives tried and dropped

- The one long list (ADR 0039).
