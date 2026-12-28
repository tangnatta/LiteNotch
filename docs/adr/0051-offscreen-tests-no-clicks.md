# 0051. Views are tested off-screen, never by clicking a real window

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Swift coverage needed raising, and button actions need a click.

## Decision

Views are drawn off-screen (`OffscreenViewTests`, `ImageRenderer`, every fixture, tab and pane). Scenario tests host panels in borderless windows at alpha 0 that ignore the mouse and drive the shell's entry points; no click is ever posted. Coverage is raised with targeted tests of the logic behind buttons (72 % to 86.5 %, Dec 2026).

## Consequences

- Button actions and focus handling stay mostly uncovered.

## Alternatives tried and dropped

- A click sweep over a real window (Dec 2026): opened a real pop-up menu on the developer's screen that took over the Mac.
