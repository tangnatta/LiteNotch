# 0042. The Shelf keeps references, not copies

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Files dropped on the notch should be at hand without LiteNotch owning or duplicating them.

## Decision

Each item is a bookmark plus the last known path in `<data dir>/shelf.json`; a moved or renamed file is followed, a deleted one shows as Missing. Nothing ever deletes, moves or copies a file. At most 50 items. No count in the closed notch.

## Consequences

- A file dropped from a temporary folder goes Missing when the system cleans it.
- File promises (the screenshot thumbnail, Photos) are not accepted.
- A count in the closed notch would hold it open for as long as files sit there, and the shelf has no deadline like the rest of `LIVE_ORDER`.

## Alternatives tried and dropped

- Copying files from temporary places: considered and not done.
