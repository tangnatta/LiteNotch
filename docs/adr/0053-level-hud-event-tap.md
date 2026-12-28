# 0053. Volume and brightness keys: take only what LiteNotch can handle

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Showing volume and brightness in the notch means replacing macOS's own overlay for those keys.

## Decision

With Accessibility, a session `CGEventTap` on `NX_SYSDEFINED` only sees the special keys and swallows sound up/down/mute and brightness up/down only after applying the change itself. Anything it cannot do goes to macOS untouched, so its own overlay shows. Off by default.

## Consequences

- Brightness changed elsewhere is not shown: no notification exists without polling.
- Idle cost is one event tap that wakes only on special keys.
- Brightness uses private DisplayServices.

## Alternatives tried and dropped

None recorded.
