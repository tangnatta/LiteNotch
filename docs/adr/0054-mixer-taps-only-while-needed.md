# 0054. Per-app mute, volume and EQ through private process taps, only while needed

- **Status:** Accepted
- **Date:** Dec 2026

## Context

macOS has no public per-app volume.

## Decision

Per-app mute and volume use private process taps (macOS 14.2+) read by a private aggregate device with a C IOProc; the gain is a plain aligned Float read without locks. A tap exists only while an app is muted, away from 100 %, or on its own EQ preset. At 100 %, unmuted, with no preset, nothing runs. Choices are remembered per bundle id (at most 50).

## Consequences

- Needs the system audio recording permission; there is no public way to ask whether it is granted, so the first mute explains it first.
- Listeners only while the page is on screen or a tap exists; no timer.
- Nobody has yet heard that the sound changes in the running app.

## Alternatives tried and dropped

- A tap made and never read (first version): Mute did nothing (reported Dec 2026).
- An "Applies to" picker with per-app Custom bands for EQ: the user found it confusing; replaced by a preset library and per-app preset choice.
