# 0046. The Calendar form cannot invite, and leaves events with guests to Calendar

- **Status:** Accepted
- **Date:** Nov 2026

## Context

EventKit can read attendees but has no public way to add them. Changing or deleting one's own meeting makes the server mail every guest.

## Decision

The shell edits only events the user owns on writable calendars, one occurrence at a time (`.thisEvent`), writing only changed fields. Someone else's invitation, a read-only calendar and any event with guests get Open Calendar instead. Links in events are shown with Copy, never opened.

## Consequences

- Calendar asks about mailing guests properly.

## Alternatives tried and dropped

None recorded.
