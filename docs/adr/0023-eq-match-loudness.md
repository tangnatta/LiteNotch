# 0023. EQ presets matched to Flat's loudness with a static BS.1770 pre-gain

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Boosting EQ bands makes a preset louder, which sounds "better" and clips.

## Decision

"Match loudness" (`eq.match_loudness`, on by default): each preset is matched to Flat's loudness per ITU-R BS.1770-5 (Annex 1 K-weighting): pink noise on a 400-point log grid through the preset's biquads, evaluated analytically against the same without them; compensation −(L_eq − L_flat), clamped to −12…+6 dB. Computed once per preset and sample rate, off the audio thread. Off: minus the largest boost.

## Consequences

- It cannot pump and costs nothing per sample.
- The limiter still runs last either way (ADR 0024).
- Nobody has yet listened to it in the running app.

## Alternatives tried and dropped

- Metering BS.1770 loudness live before and after the EQ, as flowEQ does: not chosen.
