# 0038. The tab bar lines up with the page content

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Six pages beside a notch did not fit with the mock-ups' gaps, and the bar did not line up with the content below.

## Decision

The tab bar's inset is the content's `ear + 14`, so the first button starts at the content's left edge and Settings ends at its right edge, with 24 pt around the camera. The panel grew from 630 to 646 pt (content 598) so six pages fit beside a notch.

## Consequences

- Buttons are 26 pt with gap 4, not the mock-ups' gap 8 and 24 pt inset, which do not fit.

## Alternatives tried and dropped

- Aligning only the glyphs (`ear + 10`) and a 20 pt camera gap: tried first and dropped.
- Shrinking icons or gaps instead of growing the panel.
