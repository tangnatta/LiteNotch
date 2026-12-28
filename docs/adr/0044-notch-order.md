# 0044. What the closed notch shows: a fixed ranking the user can reorder

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Several activities can run at once in a small space.

## Decision

A pending approval, then a banner, then a peek take the notch alone. Otherwise running activities are ranked by `notch.order` (default `LIVE_ORDER`): deadlines other people wait on, then ones the user set, then things that are merely on. The first is shown; with `notch.two_places` the second too. Nothing rotates. The microphone and camera in use come first (the user's choice, Dec 2026): below a meeting the privacy sign vanished during a call. Usage gauges, when on, rank after a meeting or an event about to start.

## Consequences

- Settings › Notch edits the order with a preview drawn by the real closed-notch view; `NotchPriority.resolve` repeats the core's rule and both are tested against the same cases.

## Alternatives tried and dropped

- Rotating between activities: not done.
