# 0037. Attached beside a notch stays pixel-identical; the notch stays black

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Existing users on a notched Mac should not see their notch change with each new style option.

## Decision

Attached is the default style and keeps the original geometry on a display with a notch. Theme, glass and Direction B leave the closed notch and toast alone there. On a display with a hardware notch the closed notch and toast are always black and the Closed notch row is hidden: the camera housing cannot turn white.

## Consequences

- New options (Island, Match theme, glass, Shrink strip) apply fully only without a hardware notch.
- Four layouts exist (notch or not × Attached or Island); `ClosedSpaceTests` measures what is drawn in each.

## Alternatives tried and dropped

None recorded.
