# 0036. Mission Control and full screen

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The panel stayed on top of the Spaces bar in Mission Control, and users wanted the notch out of the way in full-screen apps.

## Decision

The panel is `.transient`, so macOS hides it in Mission Control. "Shrink in full screen" (off by default) shrinks the closed notch on a display showing a full-screen app, reading the private `CGSCopyManagedDisplaySpaces` only while the setting is on, on Space changes, never on a timer.

## Consequences

- Private API, looked up with `dlsym`; if it breaks the notch simply shows as usual.

## Alternatives tried and dropped

- `.stationary`: stayed on top of the Spaces bar.
- Shrinking in Mission Control: there is no public way to know it is open.
- Hiding the panel in full screen: the user wanted it findable.
- Dropping `.fullScreenAuxiliary`: macOS still draws a non-activating panel over full-screen apps.
- Comparing other apps' window sizes with the screen: beside a notch a full-screen window sits below the camera band, and an auto-hidden menu bar fools it.
