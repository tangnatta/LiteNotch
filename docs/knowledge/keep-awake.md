# Keep awake and closed-lid mode

## Keep awake

An IOKit power assertion from the platform layer. Modes are labelled "System
and screen" and "System only". One `battery_floor_pct` covers every mode
(0 = no limit).

## The lid choice

`lid_closed` is a saved setting, not an action. Turning keep awake on brings
the lid mode with it when set; turning it off takes both away. Changing the
choice while keep awake is on applies at once; picking another duration never
asks for the password again. A failed or cancelled password prompt turns the
saved choice off.

## Closed-lid mode ([ADR 0022](../adr/0022-closed-lid-root-helper.md))

Needs root: `pmset -a disablesleep 1`. One admin prompt per run of LiteNotch
starts a root shell loop (the helper, `crates/platform/src/lid.rs`):

- It opens a named pipe in the user's private temp dir (fresh name per helper)
  before it first sets the flag, then sleeps in `read`.
- `0` restores sleep, `1` disables it again. Anything else ends it with sleep
  restored. It reads four characters at a time and never runs what it read.
- It restores and exits when the pipe closes (LiteNotch quit or crashed), when
  the LiteNotch process (pid + start time) is gone (checked every 30 s), after
  25 h 10 min with sleep disabled, and on TERM or HUP.
- The core ends the mode after `caffeine.lid_limit_hours` (4, 8, 12 default,
  24) with the lid shut or nobody there, and 25 h after the helper's last
  restart. Opening the lid and each successful hourly idle check send `0` then
  `1`, which restarts the helper's backstop. Closing does not (off then on with
  the lid shut could let the Mac sleep).
- Only with no external display.
- The lid is not polled: `LidWatcher` listens for the power manager's
  clamshell-changed message, only while the mode is on. The undocumented
  `AppleClamshellState` property tells the lid is shut.
- If the helper is gone, closing the lid (`Input::LidLost`) or the next enable
  (flag unchanged after 2 s) notices.

## Leaks across a restart

For what no trap catches (SIGKILL, power loss) LiteNotch writes
`lid-sleep-marker` in its data dir before disabling sleep and removes it once
the flag is back. At launch `lid::check_stale` looks at it: a marker from
before the last boot or of a reused pid counts as dead; with the flag 1 and a
previous 0 the runtime posts "Your Mac cannot sleep" with a Restore button,
which alone asks for the password and runs the fixed
`/usr/bin/pmset -a disablesleep 0`. A marker can only lower the value to
restore, never raise it.

## Security

Only validated integers and a `[A-Za-z0-9/._-]` path go into the root command.
What remains: after the password, another process of the same user could write
to the pipe and keep the Mac awake with the lid closed; it cannot do more.

## Not yet

A real lid closing, the real admin prompt and the real flag since the pipe
design, the Restore prompt, a real restart with the mode on. A launchd daemon
through SMAppService would ask only once ever but needs a Developer ID.
