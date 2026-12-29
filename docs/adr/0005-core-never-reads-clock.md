# 0005. Core modules take `now_ms` and never read a clock

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Tests of timers, peeks, calendars and gauges need exact control of time.

## Decision

Every core input carries a timestamp (`apply(Input, now_ms)`, `hook(json, now_ms)`, `view(now)`); core modules never read a clock. The runtime's `SteadyClock` follows wall time but never goes backwards. In the shell, views read now from `@Environment(\.clock)` (`NotchClock`), never `Date()`.

## Consequences

- Core tests are deterministic.
- Snapshots freeze the clock. Before, the shell's clock was an offset added to the wall clock, so about 25 of 639 PNGs differed between two runs of the same code; now none (Dec 2026).

## Alternatives tried and dropped

None recorded.
