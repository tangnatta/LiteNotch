# 0022. Closed-lid keep-awake through a root shell helper on a named pipe

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Keeping a Mac awake with the lid shut needs root (`pmset -a disablesleep 1`). Asking for the password every time is tiresome; a root process left behind is dangerous.

## Decision

One admin prompt per run of LiteNotch starts a root shell loop that sets the flag and sleeps in `read` on a named pipe LiteNotch holds open. `0` restores sleep, `1` disables it again. It restores sleep and exits when the pipe closes, when the LiteNotch process (pid + start time) is gone (checked every 30 s), after 25 h 10 min in one stretch, or on any other input. It reads four characters at a time and only compares them with `0` and `1`. The pipe is in the user's private temp dir with a fresh name per helper. The core also ends the mode after `lid_limit_hours` with the lid shut or nobody at the Mac, and 25 h after the helper's last restart. Since Dec 2026 the helper traps TERM and HUP, and a `lid-sleep-marker` lets the next launch offer Restore after a SIGKILL or power loss.

## Consequences

- One password per run; turning the mode off and on asks no second time.
- "Never" is not offered: the helper needs a fixed cap set once per password.
- Only with no external display.
- A marker can only lower the value to restore, never raise it.

## Alternatives tried and dropped

- A polled sentinel file (the earlier helper).
- A cap of 12 h from turning the mode on: a day of opening and closing the lid ended it and the next close slept the Mac (reported Dec 2026).
- A launchd daemon through SMAppService: would ask once ever, but needs a Developer ID (Not done yet).
