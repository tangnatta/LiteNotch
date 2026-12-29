# Calendar

Off by default (`settings.calendar`). Needs the full calendar access
permission (`NSCalendarsFullAccessUsageDescription`, entitlement
`com.apple.security.personal-information.calendars`); full access is the only
level that allows reading. No event text is stored on disk.

## Alerts

The shell reads the system's calendars with EventKit (`CalendarObserver.swift`)
and sends the next 48 hours as one `calendar_events` command, which replaces
the core's list. It reads again only when EventKit says the database changed,
at midnight, after waking and when the setting turns on. No poll; an unchanged
list is not sent.

The core (`core::calendar`) owns the alerts: a reminder `alert_minutes` before
(0 to 60) and a notice at the start (not later than 2 minutes after it). Both
are High priority, so they pass a focus session. Notices are keyed by event id
and start time, so a re-read repeats nothing and a moved event is announced
again. A notice stays only while its event is kept and not ended. All-day
events are never announced. From the reminder to the start the closed notch
shows a countdown to the event.

## The Calendar tab

It browses its own window of days, apart from the alerts' list
([ADR 0009](../adr/0009-calendar-tab-own-window.md)).

- While shown, it reads two weeks back to four ahead (`CalendarWindow`) and
  sends `calendar_range` (at most 500 events, 120 days). Near an end it grows
  two weeks that way, up to 8 weeks, then slides. Reads are at least 150 ms
  apart. A spinner row stands at an end while days are on their way.
- Days arriving above keep the top day in place (`ListGeometry.anchor`) and no
  read goes out twice from the same first day (`readFrom`). It reads only where
  the days on screen match `scrollPosition`'s day. The rule is
  `CalendarText.readFurther`.
- Scrolling must not rebuild the list: grouped days are cached (`DaysCache`),
  the lit days live in `LitDays`, and `DaySection` / `DateCircle` are
  `Equatable`.
- An event is listed under every day it covers. Today is always a day of the
  list and strip.
- The date strip's pill slides behind the days on screen; the strip is drawn
  twice, plain and lit, the lit copy masked by the pill.

## Editing

The shell writes events itself (EventKit is Swift-only): New, Edit and a
two-step Delete, always one occurrence (`.thisEvent`), writing only changed
fields. Someone else's invitation, a read-only calendar and any event with
guests get Open Calendar instead
([ADR 0046](../adr/0046-calendar-no-invites.md)). Event links are shown with
Copy, never opened. No core command, socket request or notification target can
cause a write.

## Memory

Scrolling with real calendars peaked high; `EventKitSource`'s queue now drains
an autorelease pool per block, and `malloc_zone_pressure_relief` runs after the
panel closes. Bench scenarios `calendar`, `calendarpanel` and `calendarscroll`
cover it; see [benchmarks](benchmarks.md).
