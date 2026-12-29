# 0021. Bench switches exist only in the bench build

- **Status:** Accepted
- **Date:** Nov 2026

## Context

`scripts/bench.sh` needs start-up commands, an open panel, a private data directory and a stand-in now-playing library. Those switches were in every build until 0.2.8-beta. The start-up commands go through the user's own click path (settings, hook install), which the socket is built never to reach, and the library would be loaded into the entitled perl.

## Decision

Only `dist/LiteNotch-bench.app` (`build-app.sh --bench`, `-DLITENOTCH_BENCH`) reads `LITENOTCH_DATA_DIR` and the `LITENOTCH_BENCH_*` variables. `build-app.sh` fails a normal build whose binary still names them. CI and the release build both variants.

## Consequences

- Any process of the user's that relaunched LiteNotch with its own environment can no longer use them.
- The tour, launch at login and permission prompts never run in a benchmark run.

## Alternatives tried and dropped

- Keeping the switches in every build (until 0.2.8-beta).
