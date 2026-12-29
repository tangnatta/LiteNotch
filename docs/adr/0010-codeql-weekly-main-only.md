# 0010. CodeQL scans `main` weekly only

- **Status:** Accepted
- **Date:** Dec 2026

## Context

GitHub's default CodeQL setup cannot build the Swift shell, which needs the Rust static library first. The Swift scan takes about 19 minutes.

## Decision

`.github/workflows/codeql.yml` builds the Rust library and then scans Actions, C, Rust and Swift on `main` only: weekly (Mondays) and on demand. Pull requests are not scanned. Default setup stays off, or GitHub rejects these results.

## Consequences

- A change is first scanned in the next weekly run after merging; run the workflow by hand after a risky merge and before a release.

## Alternatives tried and dropped

- Scanning every pull request: too much runner time for the owner.
- Scanning pull requests, Swift only when it changed (Nov 2026): dropped for its runner cost.
