# 0004. The runtime sleeps until the next deadline; end times, not seconds left

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Timers, countdowns and gauges change every second. Pushing a new view model each second would wake the core and redraw the shell constantly.

## Decision

The runtime thread sleeps until `Core::next_deadline`. The view model carries end times (`ends_at_ms`), never remaining seconds, and the shell draws countdowns itself. The only poll is the pasteboard change counter (500 ms, off when clipboard history is off). Anything that changes every second must not go into the view model.

## Consequences

- A running timer causes no core wakeups and no view-model pushes.
- Features add deadlines instead of polls (peek warnings, gauge marks, usage resets, the 03:00 day rollover).
- Water and stretch gauges are left untouched between events: rewriting them on every settle made the panel redraw twice a second (measured 1.3 % CPU, now 0.05 to 0.45 %).

## Alternatives tried and dropped

None recorded.
