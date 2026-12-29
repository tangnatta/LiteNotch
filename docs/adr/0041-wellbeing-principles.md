# 0041. Wellbeing features never judge or set quotas

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Day progress, water, stretch and wander gauges touch on how people spend their time and body.

## Decision

Day progress: no bar, no colour, no overtime warning, no line that says to finish or stop; people have a life before and after work. Water and stretch: blue and orange at every level, never a warning colour; no daily water total (thirst is a fine guide for healthy adults at rest, and a total would be a quota). Water drains over 90 min of screen time with spaced drinks counting more; stretch fills in three taps. Gauges count screen time only and stand still while the user is away.

## Consequences

- Sources for the numbers are in the module comment of `core::body` (EFSA, US National Academies, NHS, ACSM).
- Wander's evidence is thin; 120 and 25 minutes are a first guess to tune.

## Alternatives tried and dropped

- Ten stretch taps of 10 % each: felt like too many (Nov 2026).
- A battery-shaped gauge icon: read as the Mac's battery.
