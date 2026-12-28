# 0002. No async runtime

- **Status:** Accepted
- **Date:** Nov 2026

## Context

The runtime has to wait for deadlines, socket requests, platform events and shell commands.

## Decision

One runtime thread and channels; no async runtime (no tokio or similar).

## Consequences

- Smaller binary and idle footprint.
- Long reads (session transcripts, activity) run on threads of their own and pass compact records back.

## Alternatives tried and dropped

- An async runtime: not needed for this amount of concurrency, and it would grow the binary and idle footprint.
