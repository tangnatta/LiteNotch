# 0009. The Calendar tab browses its own window of days

- **Status:** Accepted
- **Date:** Nov 2026

## Context

The core keeps up to 50 upcoming events for alerts. The Calendar tab needs past days and months ahead.

## Decision

While the tab is shown, the shell reads every event from two weeks back to four ahead and sends it as `calendar_range`, apart from the alerts' list. It grows two weeks at a time as the user scrolls, up to 8 weeks, then slides. The view model carries the range only while the tab is open.

## Consequences

- Browsing never touches a reminder.
- With a full window the view model grows from 8 to 124 KB and decoding from 0.21 to 1.7 ms, paid only while the tab is open.
- Scrolling needed care: a cap of 16 weeks hid a read-on-by-itself loop; anchoring and `readFrom` fixed it.

## Alternatives tried and dropped

- A fixed seven days read up front: the past could not be shown.
- Widening the alerts' list: past days and months ahead would push reminders out of the core's 50 and cost view-model size even with the panel closed.
- Sliding 16 weeks in steps of 4: up to 100 % CPU and 130 to 147 MB peaks.
- Sending only the new weeks: decoding is cheap (1.7 ms); the cost is SwiftUI rebuilding.
- Waiting for the list to stand still before reading: delayed every read.
