# 0059. Lyrics: shallow edge fade and blur, and a scroll that holds

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The user asked for Apple Music's soft top and bottom edges on the lyrics, with clearer lines, a larger current line, and reading by hand without the lines snapping back.

## Decision

- Only the outer 22 % each way fades (to 15 % opacity) and blurs (1.2 pt), so the current line at 30 % and its neighbours stay sharp. One band: the blur's mask is the fade's stops turned over, in the same frame (two separately sized blur strips looked out of step with the fade). Static Core Animation layers (gradient mask, `backgroundFilters`), nothing redrawn per frame; the blur is off while the user scrolls.
- A scroll holds the lines until 3 s pass without one (`LyricsFollow`) or a line is tapped (which seeks there). Before, the next line took them back.
- The current line is 17 pt (`NType.lyric`, was 15), heading's step.

## Consequences

- One `asyncAfter` per scroll pause; no timer.
- Snapshots show the fade only; the blur needs the window server.

## Alternatives considered

- A blurred copy of the lines: twice the text layers for an effect at the edges only.
