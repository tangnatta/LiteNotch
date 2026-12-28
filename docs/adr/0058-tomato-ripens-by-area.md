# 0058. The focus tomato ripens from the bottom by area

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The pomodoro and the countdown shared the `timer` icon.

## Decision

Focus is a tomato that starts all accent and ripens from the bottom; the line is placed so the ripe share of its area is the share of the session gone (`TomatoMath.revealY`). Redrawn once per whole percent. The countdown is `hourglass`.

## Consequences

- At most 100 redraws per session.

## Alternatives tried and dropped

- Ripening by height: the round body made the middle of the session look too ripe.
