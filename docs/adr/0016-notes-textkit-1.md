# 0016. The Notes editor stays on TextKit 1

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Typing in the Notes editor measures 85 to 101 MB against a 40 MB budget. The extra is Core Animation surfaces of the editor's visible area made while keys arrive. A stock `NSTextView` typing plain text in the same slot measures 95 MB on TextKit 1 and 44 MB on TextKit 2.

## Decision

Keep the editor on TextKit 1. Only TextKit 1 lays out `NSTextTable`, and its drawing matches Notes as the user wants it.

## Consequences

- `notestyping` stays over its memory budget, shipped as a known issue at 0.3.0-beta.
- Next tries: a cheaper way to make TextKit 1 reuse its surfaces, or TextKit 2 again if a pixel-identical setting is found.

## Alternatives tried and dropped

- TextKit 2 for notes without tables (a table insert swapping the view to TextKit 1 in place): built and dropped, the user's choice. It draws strikethrough, underlines, links, the selection's edge and mixed Thai/Japanese/emoji lines slightly differently. Kept in the git stash "textkit2-hybrid (declined)"; never measured in the app.
- Many other fixes were tried without effect (opaque panel, window level, layer-backing modes, pinning the clip view to whole points, turning off spelling, completion and the insertion point).
