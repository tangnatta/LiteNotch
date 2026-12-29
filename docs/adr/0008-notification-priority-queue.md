# 0008. Notifications are a priority queue

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Approvals, calendar alerts, finished timers, agent notices and captured banners compete for one notch.

## Decision

Notifications form a priority queue: higher preempts, lower waits. During a focus session anything below High is held and arrives in the "While you were focusing" summary. High: approvals' own path, calendar notices, finished timers and pomodoro phases, meeting and keep-awake notices, High `litenotch notify` messages and the 95 % usage warning.

## Consequences

- An agent's "needs input" or "finished" and the 80 % warning wait during focus.
- Peeks are separate: never in the inbox and not held by focus.

## Alternatives tried and dropped

- "Newest wins", as Notchy does.
