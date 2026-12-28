# 0011. Panel spacing on one scale (`NSpace`) and shared measures (`NPanel`)

- **Status:** Accepted
- **Date:** Dec 2026

## Context

An interface inventory found 15 loose spacing values from 1 to 18 and a lead card of 220, 226 or 236 pt depending on the tab.

## Decision

Spacing is `NSpace` (2, 4, 6, 8, 12, 16, 24 in `Theme.swift`). Shared measures are `NPanel`: lead card 226 pt with 12 pt beside it, 20 pt under every tab and the approval. Off-scale values were snapped down on a tie (3 to 2, 5 to 4, 7 to 6, 10 to 8, 14 to 12, 18 to 16; 1 to 2) so nothing grows past a tab's 220 pt.

## Consequences

- Home's card got 10 pt narrower, Usage limits 6 pt wider, Settings rows 2 pt tighter.
- Left alone on purpose: the closed notch (gaps measured to the camera), the panel's `ear + 14` side inset, fractional and negative alignment insets, a few large one-off offsets.
- Checked with before/after renders of every fixture and `OverflowTests`.

## Alternatives tried and dropped

None recorded.
