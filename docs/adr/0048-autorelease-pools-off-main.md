# 0048. Autorelease pools for ObjC work off the main thread

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The view-model callback runs on the core's own Rust thread, which no run loop or GCD drains. Freed memory stays with the process as free malloc pages, so a peak is paid for until quit. Real use measured peaks of 104 to 345 MB.

## Decision

Decode the view model inside `autoreleasepool`; the EventKit queue drains per block (`autoreleaseFrequency: .workItem`); `osascript` output is read inside a pool; directory walks drain a pool per file. After a panel or tab closes, `malloc_zone_pressure_relief` returns freed pages.

## Consequences

- Keep ObjC-heavy work off the main thread inside a pool.
- Bench scenarios with peak budgets (`calendarscroll`, `notesbrowse`, `settingsbrowse`) watch it.

## Alternatives tried and dropped

None recorded.
