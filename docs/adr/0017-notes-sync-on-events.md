# 0017. Apple Notes synced on events, three-way, through fixed scripts

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Notes has no public API and no change notification.

## Decision

`OsaNotesSource` runs fixed JavaScript for Automation scripts through `osascript`, with ids and bodies as arguments. It syncs on events only, never on a timer: the tab opening, 1 s after typing stops, leaving a note or the tab, and Notes.app leaving the front. A sync compares three versions (last sync, editor, Notes) as content with formatting; one side changed, it wins; both changed is a conflict the user resolves (Keep mine, Keep Notes', Keep both) and nothing is written until then. After each write Notes' own rewrite becomes the base. Notes with pictures and locked notes stay read-only; the editor offers only styles that survive a write.

## Consequences

- An edit made in Notes between the read and the write of one sync is overwritten (Notes has no compare-and-set).
- Writing deletes pictures, files and drawings, hence read-only.
- Checklists cannot be made: Notes turned every candidate into a plain list.

## Alternatives tried and dropped

- Polling while the tab is open: rejected, the user's choice.
