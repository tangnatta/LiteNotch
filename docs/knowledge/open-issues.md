# Known open issues

From CLAUDE.md's "Not done yet" and "Budgets" (Dec 2026). That file is the
source of truth; update it, then this page.

## Over budget at 0.3.0-beta (shipped as known issues)

- `notestyping` memory 85 to 101 MB (budget 40): TextKit 1 drawing keeps about
  20 Core Animation surfaces while keys arrive. TextKit 2 was built and dropped
  ([ADR 0016](../adr/0016-notes-textkit-1.md)).
- `calendarpanel` memory 39 to 46 MB (budget 40): mostly the list's SwiftUI
  view state. Next try: build fewer day sections up front.
- `glass`, `glassisland`, `notes`, `settingsbrowse`, `dayanim`, `treeanim`
  were 1 to 5 MB over in one run on a loaded Mac; not confirmed. Re-measure on
  an idle Mac first.
- Peaks with real data (start 104 MB, Calendar scrolling 295, Notes typing 342,
  Settings 345) are far above the stand-ins; not measured again after the
  autorelease-pool changes.

## Before a public release

- Downsample now-playing artwork and bound pasteboard text before converting it.
- Developer ID signing and notarization (then drop the cask's quarantine
  removal).

## Needs a Developer ID

- Closed-lid mode asks for the password once per run; a launchd daemon would
  ask once ever.
- In-app updates (a static JSON manifest next to the release archives) and the
  analytics upload endpoint.
- Reading the Keychain from LiteNotch itself instead of `/usr/bin/security`.

## Never tried in the running app or against the real thing

- Other apps' notifications against the real Notification Center.
- Volume and brightness keys: the real tap, CoreAudio and DisplayServices
  changing the level, the Accessibility prompt, F-key keyboards.
- Mixer, EQ, limiter and Match loudness: nobody has listened; a real mute, the
  audio recording question, Bluetooth switches.
- Closed-lid mode with a real lid, the real admin prompt and flag, the Restore
  prompt, a real restart with the mode on, a SIGKILLed helper.
- Calendar: macOS's permission question, a real event coming due, loading
  earlier days while scrolling up.
- Raising a session's terminal by click; the iTerm2 script (never run); the
  "control Terminal" question.
- Codex live; Antigravity Allow/Deny clicked live; plans (`ExitPlanMode`)
  against a live Claude Code; whether the terminal's own permission dialog is
  delayed while the hook waits.
- Usage limits: Codex gauges with a real session, a real 429, a redirect,
  several Claude Code profiles, gauges following the front terminal tab or VS
  Code window.
- The Shelf: real drags from Finder, AirDrop, the share menu.
- Media transport and seek against a real player.
- The Island style on a Mac with a notch.
- Two activities in the closed notch, the waiting dot, Pause focus and
  Settings › Notch; clicks in the real panel.
- Session history against a real Claude Code transcript.

## Not built

- A "Join" button for meeting links; choosing which calendars count.
- Quick Look on Space in the Shelf; LocalSend / Quick Share.
- The tool a session is running (needs `PreToolUse` hooks) and cost per session.
- Notes: checklists (Notes turns them into plain lists).
