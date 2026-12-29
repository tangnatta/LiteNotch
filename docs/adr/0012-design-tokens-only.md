# 0012. UI uses design tokens only (`DESIGN.md`)

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Agents kept picking new fonts and spacing (Dec 2026 inventory: 15 spacing values, three lead-card widths).

## Decision

Before changing anything the user sees, read `DESIGN.md`. Never set a font, size, colour, spacing or radius by hand; use `Theme.swift` (`NType`, `NT`, `NGlyph`, `NSpace`, radii, `NB`). If no token fits, add one there and to `DESIGN.md` in the same pull request with the reason. `DesignTokenTests` fails on hand-set values outside `Theme.swift`; the Dec 2026 leftovers are counted per file and may only go down. One accent rule: the accent marks what is the user's own and what is on.

## Consequences

- New panel pages pick one of the panel templates in `DESIGN.md`; an eighth needs a reason.
- The design-system picture in `docs/` is drawn from the tokens (`LiteNotchSnapshot --design docs`).

## Alternatives tried and dropped

None recorded.
