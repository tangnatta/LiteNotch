# Benchmarks and budgets

`scripts/bench.sh` runs `dist/LiteNotch-bench.app` (`scripts/build-app.sh
--bench`) in fixed scenarios, each in its own empty data directory. It measures
CPU over 20 s after an 8 s settle and the physical memory footprint. Scenarios
run side by side (about 35 s); one over budget is measured again alone and only
that counts. `--serial` runs them one at a time; `--check` fails on a budget.

Only the bench build reads `LITENOTCH_DATA_DIR` and the `LITENOTCH_BENCH_*`
variables ([ADR 0021](../adr/0021-bench-switches-bench-build-only.md)).

## Budgets

- Idle: ≤ 0.5 % CPU, ≤ 30 MB (and an 80 MB peak).
- Closed-notch scenarios (timer, music, island, calendar, pair, bodyclosed,
  dayover, closedglass): ≤ 1.0 %, ≤ 30 MB.
- Panel-open scenarios (panel, glass, glassisland, body, lyrics, lyricswords,
  homemusic, notes, wellness): ≤ 1.5 %, ≤ 40 MB.
- Heavier ones: notestyping ≤ 8 %; tabs and subpages ≤ 10 % (by name only, not
  in CI); calendarscroll ≤ 60 %, ≤ 90 MB, peak ≤ 100; notesbrowse ≤ 15 %,
  peak ≤ 120; settingsbrowse ≤ 20 %, ≤ 60 MB, peak ≤ 80.
- CLAUDE.md also names `day`, `dayanim`, `treeanim`, `daypanel`,
  `daypanelanim` and `calendarpanel` (40 MB) outside the table.
- Bundle ≤ 15 MB. Rust line coverage ≥ 90 %. Swift ≥ 86 % of testable lines.

The table with what each scenario runs and the measured figures is in
CLAUDE.md under "Budgets". Add a scenario when a feature adds steady work (a
timer, an animation, a poll).

## Reading the numbers

- The budget is on physical footprint; RSS (about 65 MB) is mostly shared
  framework pages.
- A loaded machine inflates memory (glass 43 MB at load ~30, 34 at load ~5);
  check `uptime` before trusting an over-budget result.
- Single runs occasionally show a burst from an outside event; a real
  regression repeats.
- With the screen locked or the display off, SwiftUI draws nothing: notes and
  calendar scenarios read low and mean nothing. Check `pmset -g log`.
- `tabs` often measures a panel that never opened (~0.3 %, 21 to 26 MB); read
  only runs near 30 MB.
- `bench.sh` counts LiteNotch's process only; WindowServer's compositing (the
  wave, glass) is not in the figure.
- `LITENOTCH_NO_STRIP=1 scripts/build-app.sh --bench` keeps symbols for
  `sample`.

## What cost was found and how it was fixed

- SwiftUI animations for continuous motion cost 9 % CPU; Core Animation layers
  cost almost nothing ([ADR 0028](../adr/0028-continuous-motion-core-animation.md)).
- A tab slide via `.push` on `NMotion.base` measured 21 %; `TabPush` on
  `NMotion.fast` 5.8 %.
- Restyling the whole note per key: 16.8 %; only the edited paragraphs now.
- Typing republished the open note and SwiftUI rebuilt the pane per key; now
  only a title change publishes.
- `notesbrowse` parsed the whole note per key; now the edited line only
  (21.3 % → 10.4 %).
- Freed malloc pages stayed with the process; autorelease pools off the main
  thread and `malloc_zone_pressure_relief` after closing
  ([ADR 0048](../adr/0048-autorelease-pools-off-main.md)).
- Reading a pasteboard type the copying app did not declare made the system
  convert the data and cost seconds of CPU; read only declared types.

Known over-budget results are in [open issues](open-issues.md).
