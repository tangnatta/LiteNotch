# 0052. State shared by several panels goes through `AppModel`

- **Status:** Accepted
- **Date:** Dec 2026

## Context

With several displays there is one panel each. Three reported bugs (lyrics with two displays, the shortcut's display, a stack after editing Home) came from one panel changing state the core holds once.

## Decision

State the core holds once but several panels change (lyrics showing, the panel opened, the keyboard) goes through one place in `AppModel` that tracks every panel, never straight from one panel to the core. `ScenarioTests.violations()` checks the rules after every step, including random sequences.

## Consequences

- Add a new such state to `violations()` and a new user action to the random steps.

## Alternatives tried and dropped

None recorded.
