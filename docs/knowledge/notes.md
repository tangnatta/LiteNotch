# Notes (Apple Notes)

Off by default (`settings.notes.enabled`). The shell does it all
(`AppleNotes.swift`, `NoteRich.swift`, `RichNoteEditor.swift`, `NotesStore`);
the core keeps only the choice. Needs the Automation permission for Notes.

## Reading and writing

Notes has no public API and no change notification. `OsaNotesSource` runs
fixed JavaScript for Automation scripts through `osascript`, with ids and
bodies as arguments. Recently Deleted has no flag in scripting, so it is
skipped by name in eight languages (sent as ASCII `\u` escapes, because
`osascript` runs with no locale).

## Sync ([ADR 0017](../adr/0017-notes-sync-on-events.md))

On events only: the tab opening, 1 s after typing stops, leaving a note or the
tab, and Notes.app leaving the front. Three versions are compared
(`NotesSync.decide`: last sync, editor, Notes) as content with formatting. A
conflict writes nothing until the user picks Keep mine, Keep Notes' or Keep
both, shown side by side (`NoteDiffView`). After each write the note is read
back and Notes' rewrite becomes the base (`settle`): Notes adds a `/` to links
and turns a subheading plain bold.

Known gap: an edit made in Notes between the read and the write of one sync is
overwritten (no compare-and-set).

## What survives a write

Checked by writing every style to scratch notes and reading back (Dec 2026):

- Survive: bold, italic, underline, strikethrough, text colour, Title (24 px),
  Heading (18 px), Monostyled, links, the three lists, tables.
- Changed: Subheading is written back as plain bold.
- Dropped: highlight, block quote; a checklist reads as a plain list.
- Deleted by any write: pictures, files and drawings (not in the HTML at all).

So notes with a picture and locked notes are read-only, each saying why. The
editor offers only what survives.

## The model and the editor

- `NoteDoc`: each top-level `div` or heading is a line, each list item a line,
  each table one line. A write keeps the HTML of unchanged lines (matched by
  common ends, then longest common subsequence).
- Entities are decoded in one pass (`NotesText.unescape`), including
  `amp lt gt quot nbsp` without `;`, which Notes writes; read literally they
  were escaped again on every save.
- `RichNoteEditor` is an AppKit text view on TextKit 1, which alone lays out
  `NSTextTable` ([ADR 0016](../adr/0016-notes-textkit-1.md)). Each character
  carries its `NoteStyle`; fonts and colours are drawn only from it. Only
  `.noteMarker` makes a list item. Restyling waits while text is composed
  (Thai, Japanese input). The text view needs `maxSize` set or long notes were
  unreachable.
- Shortcuts: ⌘B ⌘I ⌘U, ⇧⌘X strike, ⇧⌘T/H/B/M title/heading/body/mono,
  ⇧⌘7/8/9 lists.
- Copy as Markdown gives GitHub-flavoured Markdown of the open note.

## Search

Names are filtered at once; after a 0.4 s pause with 2+ characters, one
`osascript` run searches note text (at most 200 ids, 20 s timeout).

## Tests

`NotesE2ETests` (skipped unless `LITENOTCH_NOTES_E2E=1`, needs Automation) runs
against the real Notes: a scratch note through `NotesStore`, every supported
feature driven in the real editor, and every note on the Mac read and written
back unchanged. Test notes go to Recently Deleted.

## Performance

`notestyping` is over its memory budget (TextKit 1 drawing surfaces) and
`notesbrowse` was reduced by reparsing only the edited line. See
[benchmarks](benchmarks.md) and [open issues](open-issues.md).
