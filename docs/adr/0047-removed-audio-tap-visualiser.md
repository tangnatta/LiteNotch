# 0047. No music visualiser from a Core Audio tap

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Equaliser bars that followed the music would look better than a plain animation.

## Decision

The bars are a plain Core Animation loop.

## Consequences

- Saves about 3 % CPU and 7 MB while playing.

## Alternatives tried and dropped

- Bars following the music through a Core Audio tap: about 3 % CPU and 7 MB while playing, against 0 % for the plain animation. Removed for cost.
