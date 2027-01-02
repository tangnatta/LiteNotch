# LiteNotch

A notch / dynamic-island utility for macOS with a Rust core and a thin SwiftUI
shell. Positioning: fewer features than Notchy (notchy.dev), aimed at
productivity and agentic coding, with a measured memory/CPU budget.
Stage: prototype for early adopters. Windows is a later goal; nothing
Windows-specific exists yet.

## Keeping this file current

This file is the project's memory, for people and for AI coding tools
alike. Whoever makes a decision writes it down here in the same pull
request, with the reason: a design choice, a trade-off, something tried and
dropped, a CI or release change, a bug whose cause was not obvious, a
limit of a platform API. Put it where it belongs (How it works, Rules that
are easy to break, Releasing, Decisions and why, Not done yet), correct
what it makes wrong rather than adding beside it, and say what was and was
not checked in the running app. A reviewer should ask for it when it is
missing. CONTRIBUTING.md points contributors here.

## Decision records and topic guides

Architecture decision records live in `docs/adr/` (index in
`docs/adr/README.md`), topic guides for contributors in `docs/knowledge/`. A
new decision gets an ADR in the same pull request, alongside its note here;
one that replaces an earlier decision marks the old ADR superseded.

## Commands

Rust is installed through Homebrew's keg-only `rustup`, so it is not on PATH
by default:

```sh
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH

cargo test --workspace                      # all Rust tests (~5 s)
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all
scripts/coverage.sh                         # tests under coverage, fails < 90 % lines
swift test --package-path macos             # shell tests; needs target/release/liblitenotch_app.a (cargo build --release -p litenotch-app)
scripts/swift-coverage.sh                   # shell tests under coverage, fails < 86 % of testable lines
swift format --in-place --recursive macos/Sources macos/Tests   # style: macos/../.swift-format; CI lints with --strict
swift run --package-path macos LiteNotchSnapshot --design docs   # the design-system picture in DESIGN.md (after a token or component change)
scripts/build-app.sh                        # → dist/LiteNotch.app (release, ad-hoc signed)
scripts/build-app.sh --bench                # → dist/LiteNotch-bench.app (the only build with the bench switches)
scripts/smoke.sh                            # launch the --bench build on an empty data dir, `litenotch status`, SIGTERM, no helper left (CI job app)
scripts/bench.sh                            # memory / CPU / bundle size vs budget (all scenarios side by side, ~35 s; needs --bench build)
open dist/LiteNotch.app
```

Run one Rust test: `cargo test -p litenotch-core state::tests::<name>`.
`litenotch --version` (`-V`) prints the CLI's version without contacting the app.
Regenerate the shell's fixtures after changing the view model:
`cargo run -p litenotch-core --example fixtures -- macos/Fixtures`.
Before/after PNG sheets of the closed notch (any fixture, the four layouts,
with and without the dot): `scripts/sample-sheet.py --out <dir>` (defaults:
peeks, `origin/main` vs the working tree; `--refs`, `--only`, `--layouts`,
`--dot`, `--crop`). It runs `LiteNotchSnapshot --samples`
(`SampleRenderer`) in a worktree per ref. The project skill `.claude/skills/sample-sheet` says
which flags fit which request; extend the script rather than rewriting it.
`crates/cli/tests/e2e.rs` runs the real CLI binary over the real socket
against the real runtime (a do-nothing `Ports`; the shell's clicks sent as
`Runtime::send` commands); `cli.rs` tests the CLI against a scripted server.
`macos/Tests/LiteNotchFFITests` starts the real core through
`ln_start`/`ln_send`/`ln_stop`, linked to the static library like the app,
with a temp `home` and `data_dir` from the start config (no bench switch),
and decodes what the callback delivers with the shell's `ViewModel`. Keep
that directory short (`/tmp/...`): a socket path over 104 bytes makes
`ln_start` return false with no reason given.
Drive the real runtime without the UI (end-to-end checks of hooks/CLI):
`cargo run -p litenotch-app --example headless -- /tmp/ln-e2e allow`, then
`LITENOTCH_SOCKET=/tmp/ln-e2e/litenotch.sock target/debug/litenotch status`.

## Layout

```
crates/core      litenotch-core      all logic; no I/O, no clock, no threads, forbid(unsafe)
crates/platform  litenotch-platform  macOS calls: pasteboard, IOKit power assertion, pmset, osascript, closed-lid helper, now-playing helper process, afplay
crates/files     litenotch-files     saved state + editing ~/.claude/settings.json (shared by app and CLI)
crates/app       litenotch-app       runtime thread, socket server, transcript scanner, C FFI (staticlib)
crates/cli       litenotch (bin)     hook | statusline | notify | status | hooks install/uninstall/status
macos/           SwiftPM package     LiteNotchUI (views, panel, models), LiteNotch (app), LiteNotchSnapshot
macos/NowPlayingHelper  nowplaying.m, built into Contents/Helpers/libnowplaying.dylib
macos/Fixtures   generated view-model JSON used by shell tests and snapshots
macos/Icon       AppIcon.png: 1024 px full-bleed master (macOS applies the rounded mask; transparent corners get a grey frame on macOS 26+); build-app.sh makes AppIcon.icns from it
scripts/         build-app.sh, bench.sh, coverage.sh
```

## How it works

- **Rust owns everything except pixels.** `core::state::Core` holds the
  feature modules (pomodoro, timer, meeting, clipboard, colours, notify,
  caffeine, media, agent, usage, calendar, analytics). Inputs go in with a timestamp (`apply(Input, now_ms)`,
  `hook(json, now_ms)`); `Effect`s come out for the platform layer; `view(now)`
  builds the `ViewModel` the shell renders.
- **Autorelease pools off the main thread.** The view-model callback runs
  on the core's own Rust thread, which no run loop or GCD drains, so it
  decodes inside `autoreleasepool` (`viewCallback`, main.swift); the
  Calendar queue drains per block, and `osascript`'s output (a note's whole
  HTML) is read inside one. Freed memory stays with the process as free
  malloc pages (40–50 % of the zone after a spike), so a peak is paid for
  until quit: keep ObjC-heavy work off the main thread inside a pool.
- **Shell ⇄ core** is JSON over three C functions (`crates/app/src/ffi.rs`,
  header in `macos/Sources/CLiteNotch`): `ln_start(config, callback, ctx)`,
  `ln_send(command_json)`, `ln_stop()`. Commands are `state::Command`
  (`{"cmd":"pomodoro_toggle"}`) plus `hooks_install` / `hooks_uninstall`.
  The callback delivers the whole view model whenever it changes.
- **The runtime thread sleeps until the next deadline** (`Core::next_deadline`).
  The view model carries end times (`ends_at_ms`), not remaining seconds, and
  the shell draws countdowns itself, so a running timer causes no wakeups in
  the core and no view-model pushes. The only poll is the pasteboard change
  counter (500 ms, off when clipboard history is disabled). Keep it that way:
  anything that changes every second must not go into the view model.
- **What the closed notch shows** (`Core::compact`, `settings.notch`). A
  pending approval, then a banner, then a peek, take it alone. Otherwise the running
  activities are ranked by `notch.order` (default `LIVE_ORDER`: microphone,
  camera, meeting agenda, event about to start, countdown, pomodoro, media, keep awake,
  working agent, day progress, water and stretch; deadlines other people wait on, then ones the user set,
  then things that are merely on), those in `notch.hidden` left out. The
  first is `compact`; with `notch.two_places` the second is
  `compact_secondary`. `waiting` (the dot, `notch.waiting_dot`, agents only) is true
  while a session is `WaitingInput` or an agent notification is unread.
  `agent_seen` clears it for one session until that session's next hook
  event: the shell sends it when the session or its notice is clicked,
  and when the session's terminal comes to the front
  (`AgentAttentionObserver`: on app activation and when a session starts
  waiting, never on a timer). For Terminal and iTerm2 it asks which tab
  is in front and clears only the session on that device; where that
  cannot be told (another terminal, or control not yet allowed, which is
  checked without ever raising the permission question) the app being in
  front counts for all its waiting sessions. Switching tabs inside a
  terminal that is already in front is not noticed.
  `notch.waiting_count` (off by default, Settings › Notch, shown on every
  Mac with the caption "Only on displays without a notch.": the switch was
  hidden on a notched Mac, so it could not be set for an external display)
  draws how many sessions wait when more than one does: the core sends
  `waiting_count` (sessions waiting for input and not attended, plus those
  waiting for approval; unread notices alone do not count, 0 without the
  dot), and only the no-notch layouts draw it, as an accent badge in place
  of the dot (the approval's `CountBadge`; a bare number after the dot read
  as part of the value beside it), so layouts beside a camera are unchanged.
  Checked with `ClosedSpaceTests` and sample sheets; not yet tried in the
  running app.
  The shell draws one activity exactly as before (icon left, value right);
  two as icon + time on each side, the second dimmed
  (`ClosedActivityView`, widths in `NotchGeometry.wingWidth(for:island:)`).
  On a display without a notch there is no camera to keep clear, so in
  both styles the same content is one row with no gap in the middle
  (`NotchLayout.oneRow`, `NotchGeometry.rowWidth`): one activity is its
  icon then its value through the middle, two sit side by side; never
  narrower than the idle shape. Attached there, the closed shape is as tall
  as the measured menu bar (`NotchLayout.closedHeight`; 32 pt when it is
  hidden): the fixed 32 pt stand-in hung 8 pt below a 24 pt menu bar.
  A paused timer or pomodoro draws its still digits in `NT.text3`
  (`ClosedActivityView.isPaused`: a length, no end time); as the second
  activity its icon is dimmed as usual but the digits are not dimmed twice.
  Nothing rotates. Settings › Notch (`NotchPriority.swift`) is, top
  to bottom, a preview drawn by the real closed-notch view (naming which of
  the four layouts it is), the order as rows with up/down arrows and an eye,
  the other choices, then every "Briefly show" note; its
  `NotchPriority.resolve` repeats the core's rule and both are tested
  against the same cases. A calendar banner (the reminder or
  "starting now") carries `action: pause_focus` while a focus session runs; its button sends
  `pomodoro_pause` (pause only, never resume). The "Timer done" banner
  carries `action: timer_again` (button Again) while the countdown still
  shows as done; it sends `timer_toggle`, which from done starts the same
  length over. Checked with rendered samples, not in the running app.
  Focus policy: only High passes a focus session. High are approvals'
  own path, calendar notices, finished timers and pomodoro phases, meeting
  and keep-awake notices, High `litenotch notify` messages, and the 95 %
  usage warning (Settings › Notifications › Hold during focus says so); agent "needs input"/"finished" and the 80 % warning
  are Normal and arrive in the "While you were focusing" summary,
  which opens the Inbox tab.
  Peeks (`state/presentation.rs`): about 4 s on one of the user's own
  activities, then gone: the track changed (`peek.track_change`) or a
  running countdown has `peek.time_warning_secs` left. Never in the inbox,
  not held by focus. A countdown peek fires when time left crosses the
  mark while running; pausing keeps time left still, so it never repeats.
  Warning times join `next_deadline`, so peeks add no polling.
  Beside a hardware notch a peek (it never has a second activity) has
  wings of its own widths (`NotchLayout.wings`, `NotchGeometry.peekWings`):
  the icon side just fits the icon, the text side the measured text up to
  `peekTextMax` (170, Island 110), past which it scrolls, plus the waiting
  dot when it is on. At first the dot turned a peek back into equal 141 pt
  wings ("Blink" in a 479 pt shape), and without a notch every scrolling
  peek had a fixed 200 pt line; now a row's line is the measured text up to
  `rowPeekTextMax` (200) too (`PeekFitTests`). The shape then
  moves by `NotchLayout.shift` so the camera stays between the wings (drawn
  with `.offset`, hit test and pointer column shifted the same). Equal
  130 pt wings left "Relax" in a wide shape and a gap between the song's
  artwork and the camera. Two activities beside a notch also get a side
  each of its own width (an agent's lone icon beside the stretch gauge had
  the gauge's room, mostly empty), and day progress or a gauge alone, whose
  icon and percent are both on the left, gets a right side of just its
  padding. The time-left peek is fitted too, its text side sized for
  `00:00 left` (`timeLeftWidth`) so it does not twitch as the digits
  change (plus the dot's room when it is on). One activity otherwise keeps equal wings; music
  playing, Attached beside a notch, keeps the artwork and the equaliser
  as far from the outer ends as the artwork is from the bottom
  (`NotchLayout.mediaEdge`, 6 pt on a 32 pt notch; 12 pt looked wider than
  the space below) and 8 pt from the camera. Checked in
  the running app by the user with a demo of every peek and banner. The
  README previews draw the camera housing black (`NotchHousing`, previews
  only, not the test snapshots); a dashed outline was used first and
  left a lit hole in the panel's top that the real Mac never shows.
  Three wellbeing peeks (`ActivityKind::Nudge`), each with an Off choice
  (all in Settings › Wellbeing). The eye break and the gauges both count screen time only
  (`Core::is_away`: the shell's `screen_away` or `lid_shut`, which is the lid
  shut in closed-lid mode with no other display, so caffeine holding a shut
  Mac awake does not count); they never follow the focus timer (an earlier
  `move_counts` choice is gone, old files still load):
  the eye break (`peek.eye_break_mins`, 0 = off, the default; every few
  minutes of screen time), a quick blinking `O-O` (`>-<` on the blink)
  with one of `EYE_LINES` ("Blink", "Relax", "Look away", picked from the
  minute) in the accent colour for 3 s
  (`EYE_MS`) so the user blinks; a gauge running empty (`PeekKind::Move`,
  see Water and stretch below), titled Water or Stretch with one of
  `WATER_LINES` / `STRETCH_LINES` picked from `now_ms` ("Water and
  stretch" when both empty at once), 8 s (`NUDGE_MS`) so its line can
  scroll; and a
  line after a completed (not skipped) break (`peek.break_quote`, on by
  default), one of `BREAK_LINES` picked from `now_ms`, which waits until
  the "Break over" banner (or an approval) is gone and is dropped after
  60 s. A nudge is not cut short: a countdown or track peek arriving
  meanwhile waits and follows it (with a 25-minute focus and a 20-minute
  stretch gauge, the gauge and the 5-minute warning both fall at 20
  minutes); when the eye break and a gauge fall together, the gauge
  shows. The shell reports the
  screen locked, the displays or the Mac asleep, or another user's
  session in front (`ScreenPresenceObserver`, system notifications, no
  polling) as `screen_away`; reminders are skipped then, the eye break's
  count starts over and the gauges stand still. A mark seen over 60 s late was slept through and is
  skipped too, so it needs no word from the shell.
  Battery (`peek.battery`, off by default, Settings › Notch › Briefly show battery
  changes; all five persona reviewers wanted it, Dec 2026): a nudge
  peek ("Charging", "On battery", "20% left", "10% left", 8 s) when the
  charger goes in or out or the charge on battery falls past 20 % or 10 %.
  The shell's `PowerObserver` reads IOKit's power sources only on its
  change notice (`IOPSNotificationCreateRunLoopSource`, no polling) and
  sends `power_status`; the first reading sets the baseline, a Mac without
  a battery sends nothing, nobody at the Mac gets nothing. Checked with
  `scripts/sample-sheet.py --only peek-battery` in all four layouts; not yet
  seen with a real charger.
  Heat (`peek.thermal`, off by default, Settings › Notch › Briefly show when the
  Mac is hot): a nudge peek ("Mac is warm" at serious, "Mac is hot" at
  critical, orange thermometer, 8 s) when macOS's thermal state rises that
  far; said once until it has cooled to fair or nominal. The shell's
  `ThermalObserver` sends `thermal` at start and on
  `ProcessInfo.thermalStateDidChangeNotification` (no polling); the first
  reading is the baseline, so an already hot Mac says nothing at launch,
  and nobody at the Mac gets nothing. Checked with `scripts/sample-sheet.py
  --only peek-thermal`; not tried in the running app.
  Speaker and microphone (Utilities tab, its first group; Settings ›
  Utilities › Sound devices always, so they stay reachable; persona review Dec 2026, 4 of
  5): Speaker and Microphone pickers set the system's default devices
  (`AudioDevices`, CoreAudio, no permission; aggregate and virtual devices
  such as Zoom's are left out unless in use), and `peek.sound_output` (off
  by default) peeks the new speaker's name when the output changes
  (`audio_output`; the first report is the baseline, the same name again is
  no news, names sanitized and cut to 60). Read on CoreAudio's change
  listeners only. The microphone in use (`notch.mic_in_use`, off by
  default; 3 of 5): `ActivityKind::Mic`, an orange `mic.fill` alone, first
  in `LIVE_ORDER` (Dec 2026, the user's choice: below a meeting the
  privacy sign vanished during a call; movable in Settings › Notch, where
  its row is the one switch: it starts or stops the watching and shows or
  hides it, `NotchPriority.setShown`; Reset keeps the watching as it is).
  Orders saved without the microphone or camera get them first, not last
  (`NotchConfig::normalized`); an order that places them is left alone. The shell listens to
  `kAudioDevicePropertyDeviceIsRunningSomewhere` on each input device
  (renewed when the device list changes) and sends `mic_in_use` on a
  change; no permission, it reads whether a device runs, not the sound.
  Which app records is not shown (macOS 14 process objects could; not
  built). Siri or dictation also count. Mic mute was rejected (2 of 5). Unit-tested with a fake; not tried with real
  AirPods.
  The camera in use (`notch.camera_in_use`, off by default, Settings ›
  Notch): `ActivityKind::Camera`, a green `video.fill` alone, right after
  the microphone in `LIVE_ORDER`. With both on (a video call) and neither
  hidden, the core sends one activity, `Mic` with `camera_too`, at the
  microphone's rank: both glyphs side by side (`micCameraWidth`), spoken
  "Microphone and camera", leaving the second place free. A flag rather
  than a new kind, so the order and hidden settings stay as they are;
  `NotchPriority.resolve` repeats the rule.
  The shell's `CameraUse` listens to CoreMediaIO's
  `kCMIODevicePropertyDeviceIsRunningSomewhere` on each video device
  (renewed when the device list changes) and sends `camera_in_use` on a
  change; it never opens a camera, so there is no permission question.
  Checked with a fake and `scripts/sample-sheet.py --only 'mic*' 'camera*'`; not
  tried in the running app with a real camera.
  Quiet during meetings (`peek.quiet_in_meetings`, off by default, Settings ›
  Notifications › Quiet times beside Hold during focus, both being "keep
  things back while busy"; needs Calendar): while a timed event the core holds spans now
  (`Calendar::in_event`; all-day ones are never in that list, a timed event
  of several days is), no eye break, gauge peek, line after a break or
  still-working check. The eye break's count goes on, so one that falls in
  the meeting is dropped, not moved. The gauges still drain; a mark passed
  in the meeting is held and said when it ends (and someone is at the
  screen), unless the gauge was filled above the mark or turned off
  meanwhile: each mark is said once, so dropping it lost the reminder for
  good. The break line waits its usual 60 s. No new wake-ups (the
  calendar already wakes at every event's end); closed-lid mode's hourly
  check is unaffected.
  Unit-tested only, not tried in the running app.
  Still working on a break (`peek.still_working`, on by default, Settings ›
  Wellbeing): at 1:00, 2:30, 4:00 … into a running break the core sets
  `wants_idle`; the runtime then reads the keyboard and mouse idle time
  once (`platform::idle`, `CGEventSourceSecondsSinceLastEventType`, no
  permission) and sends `Input::InputIdle`. Used within 30 s counts as
  working: the first two times a `StillWorking` nudge, after that a banner
  whose `skip_break` button sends `pomodoro_skip`. An idle user gets
  nothing; a new break starts gently again. No polling: a 5-minute break
  costs three readings. Reading the screen without touching the keyboard
  or mouse counts as being on the break.
- **Settings search** (`SettingsSearch`, SettingsTab.swift): typing lists
  every matching row as "row over section" (`results`: a section's name,
  a row's title, or a word only in its caption, `help`); a click opens
  the section, scrolls the row to the top (`PanelState.settingsFocus`,
  rows and headers carry `.found(title)`: their title as scroll id) and
  lights it with `NT.foundWash` for 2 s. Both tables are checked against
  the source by `SettingsSearchTests` (every literal row title, every
  literal caption), so they cannot drift. Rows drawn by other files
  (Notch order, the agent list, audio pickers) open their section but do
  not scroll. Rendered off-screen; not yet tried in the running app.
- **Settings › Privacy** (Dec 2026): Permissions first, one row each for
  Accessibility, Calendars, Automation (Terminal, iTerm2, Notes), Keychain
  and Launch at login, with state, what it allows, which features use it
  and Open for its Privacy & Security page (`PrivacyText.permissions`).
  States are read without ever asking (`PrivacyText.readSystem`:
  `AXIsProcessTrusted`, `AEDeterminePermissionToAutomateTarget` with asking
  off, off the main thread, when the pane opens; set by the app only, so
  tests read nothing real). Automation for an app that is not running
  cannot be told ("asks when first used"); the Keychain has no readable
  state, so it says which connections read it. Then Talks to the internet
  (see Outgoing requests; links only, no second switch), Usage statistics,
  Kept on this Mac. Updates (Check for updates, the daily check) are at the
  end of Settings › General: the user looks for them there (Dec 2026).
  Unit-tested and rendered off-screen; not yet seen in the running app.
- **Wellness settings layout** (Dec 2026, the user found one "Breaks and
  gauges" group cramped): Settings › Wellness has Day, Eye break, Water and
  stretch (with the big gauges card choice), Wellness tab, each its own
  group. The line after a break and the still-working check are in
  Settings › Timer & breaks › Breaks, since both are about the focus
  timer's breaks.
- **Day progress** (`settings.day`, off by default, `core::day`): fixed
  office hours (default 10:00–18:00, Mon–Fri). On a working day the view
  model carries today's `day: {start_ms, end_ms, line}` and the closed
  notch can rank `ActivityKind::Day` last in `LIVE_ORDER` (`ends_at_ms` =
  end, `total_secs` = length). The shell works out the percentage:
  `−12%` before the start, `37%`, `+19%` past the end
  (`Format.dayProgress`), and redraws only when the whole percent changes
  (`DaySchedule`). The day turns over at 03:00 local (`ROLLOVER_MS`), so a
  late night still counts as the day it started; the core wakes once then.
  Settings › Wellness
  holds it all; the hours are one strip (`DayHoursPicker`, from the owner's
  reference picture: Before work, Work hours, After work on `DaySky`
  gradients) with two handles, dragged or moved by ← / →, in half-hour steps
  at least an hour apart (the core still keeps 30 minutes, so nothing saved
  changes until a handle moves). It replaced the two − / + rows. Unit tests
  and snapshots only; dragging and the arrow keys have not been tried in the
  running app. The icon (`day.icons`) is Default, the time of day
  (`Format.daySymbol`): horizon before the start, sun until 3 h before
  the end, horizon, then moon; or Grow a tree (`GrowthIcon.swift`,
  `Format.growthStage`): seed before the start, two leaves to 33 %,
  sapling to 66 %, young tree, then a full tree after the end. It never
  withers. With the tree the closed notch's icon and value are green
  (`NT.grow`), the same all day; Home stays grey. Home's big left card is the first stack of
  the default Home (see Home tiles below): day, gauges, now playing, with
  Auto. Auto (`StackPick.auto`, Models.swift) takes the
  first that applies: the gauges if one is below 20 %; music for one
  minute after a new track starts (`media.changed_at_ms`, set by the core
  when the title or artist changes while playing); the gauges if one is
  below 50 %; the day; music while it plays; the gauges; now playing.
  Home redraws only when that answer can change, at the end of the
  minute or when a gauge falls past 50 % or 20 % (explicit `TimelineView`
  dates, all of them, from `HomeCardPick.autoTimesMs`, no timer).
  The user can pick the card themselves: dots down its right edge
  (`CardPageDots`, the cards that have something to show), a two-finger
  swipe up or down over it, or a tap on one of its buttons (Drink,
  Stretch, play) all set `PanelState.homeStackHeld`, which wins until the
  panel closes or Home is edited; without it a stretch tap past 50 % sent
  the card to the day under the finger.
  **Swipes** (`Swipe.swift`): a local `.scrollWheel` monitor in
  `NotchPanelController` feeds `SwipeTracker`, which locks the axis on the
  first 8 pt (sideways only with twice as much across as down, so a list
  scrolled askew keeps its tab) and fires one step at 40 pt, then nothing until the fingers
  lift; momentum and a mouse wheel are ignored, the event passes on
  unchanged. Left/right anywhere on the open panel moves one tab in the
  bar's order, round from Settings to Home and back; up/down counts only
  when it began over a stack (`homeStackFrames`), pages only that stack,
  (each frame remembers which copy of the stack set it, `reportStackFrame`
  / `dropStackFrame`: reported Dec 2026, a stack sometimes took no swipe
  after an edit, because the old copy, swapped out with animation, left
  after the new one had reported and cleared its frame; nothing then
  reported again),
  stops at the ends, and slides up to a later card and down to an earlier
  one (`homeCardForward`, shared by every stack, drawn once before the
  change so the outgoing card leaves the same way). The dots sit inside
  the card and do not slide; they are bright while the pointer is over the
  card and for 1.5 s after a change (`AutoHidingDots`), faint (35 %) the
  rest of the time so a stack is seen to be one, 16 pt targets, read by
  VoiceOver as "Page 2 of 3" with an adjustable action (Dec 2026 review).
  No card a stack holds scrolls inside, so a vertical swipe never fights a
  scroll view; a scrolling card would have to page only at its edge. None while an approval or a
  text field is being typed in (`typingInField`: keys taken by the shortcut or a click leave swipes working, reported Dec 2026). Direction follows the system's natural scrolling.
  **Sub-pages** (Dec 2026, user's wish): a tab with panes (Timer: Focus |
  Meeting | Timer; Agents: Sessions | Usage; Wellness: Overview then each
  topic in its sidebar's order, `wellnessTopics`, set by the tab on either page;
  Settings: its sections in sidebar order; Utilities: Overview then one page per utility in its sidebar's order, `UtilityPane`; ↑ ↓ too there) changes pane by `PanelState.stepSubPage`, the one owner,
  stopping at the ends; reached by an up/down swipe and by ⌥↑ / ⌥↓
  (`NotchPanel.NavKey.page`, not in a text field or under an approval).
  Plain ← → stay tabs and plain ↑ ↓ controls, so swipe and keys never
  share an input. Timer and Agents show `PaneRail` (dots in the side
  margin right of the pane, faint until hovered or changed; the pill
  above still names them) and slide the pane the swipe's way
  (`paneSlide`, cross-fade with Reduce Motion). Over a list a swipe
  scrolls: the pane changes only when it began over the dots or the
  scroll view under the fingers had no room that way when they came down
  (`SwipeTracker.Room`, read once at `began` from its `NSScrollView`), so
  a list at its end changes pane on the next gesture. To add sub-pages to
  a tab: a `CaseIterable` pane enum, a case in `stepSubPage`,
  `.modifier(PaneRail(...))` and `.paneSlide` on the pane. Wellness and
  Settings scroll like Utilities (Dec 2026, user's wish): a page at its end
  shows the end, the next gesture that way steps; a swipe begun over their
  sidebar (`wellnessSidebarFrame`, `settingsSidebarFrame`, like
  `utilitySidebarFrame`) only scrolls it; they have no dots, so the rail
  check is skipped there (`paneFrame` would be another tab's). Settings
  steps through every section: its search, the only thing that hides some,
  holds the keyboard, which stops swipes. ↑ ↓ on their sidebars go through
  `stepSubPage` too. Not adopted:
  Clipboard's kind filter (a filter, not pages), Home's stacks (per tile, own rule). Unit-tested and
  rendered off-screen only; not tried in the running app (the room
  reading assumes SwiftUI's ScrollView is an `NSScrollView`); Wellness and
  Settings stepping not tried there either. The line under the
  number is one of `DAY_LINES`, one per day.
  With the sun icons Home's day card sits on a grainy sky gradient at 50 % (`DaySky.swift`): morning, day, evening, night follow `Format.daySymbol`; still, no animation.
  Settings › Wellness › Animate (`day.motion`, off by default): the sun turns
  once a minute, horizon and moon bob 1 pt, the tree sways ±5° about its
  soil line while the soil stays (`DayMotion.swift`: the glyph is drawn
  once to a bitmap, cached in `GlyphCache`, that a Core Animation layer
  moves). Off draws the
  exact still icon. Bench scenarios `day`/`dayanim`/`treeanim`/
  `daypanel`/`daypanelanim`; the app's own CPU barely changes, the
  WindowServer/GPU cost was lost in noise when measured.
  The principle: people have a life before and after work, so nothing
  here limits or judges their time. No bar, no colour, no overtime
  warning, no line that says to finish or stop.
- **Water and stretch** (`settings.body`, `core::body`, both off by
  default, Settings › Wellbeing, apart from day progress; only on and off, on being 90 min for water and 60 for stretch, `SettingsLimits`): two gauges that replaced the Move reminder
  (an old `peek.move_mins` loads into both, `BodyConfig::from_move`, and
  is never written back). Each runs from full to empty over
  `water_mins` / `stretch_mins` of screen time (starting at half, `START_PCT`, when turned on) and stands still while
  `Core::is_away`. The view model carries `body: {water, stretch}`, each
  `span_ms`, `left_ms` and `empty_at_ms` (set while counting), so the shell
  draws the level itself; between events a gauge is left untouched, or the
  view model would change on every settle (the pasteboard poll) and the
  panel would redraw twice a second (measured: 1.3 % CPU, now 0.05–0.45 %).
  The levels survive a restart: `state.json` keeps each gauge's time left
  (`SavedBody`, taken at the last settle; the runtime ticks once before the
  save on quit, and a drink or stretch saves at once), and the time
  LiteNotch was not running counts as away. A file without it starts at
  half. The time of the last cup is not kept. Unit-tested, not seen across a
  real restart of the app. It
  says so twice, as the Move peek above: once when it falls past
  `LOW_PCT` (20 %) and once when empty (`Gauge::wake` puts both in
  `next_deadline`; the gauge is rebased at each, so each is said once,
  and filling it above 20 % arms the first again), then stays empty and
  quiet. Water counts in ml, the card shows percent: the tank is `TANK_ML`
  (400 ml, two cups); `body_drink` adds `CUP_ML` (200 ml) when the last cup
  was `CUP_SPACING_MS` (15 min) or more ago, down to `SIP_ML` (50 ml) right
  after it, in 10 ml steps (`water_gain`), so drinking spaced out counts
  more; the label is "+200 ml", "+130 ml", "+50 ml". Why (sources in the
  module comment of `core::body`): about 2 L of drinks a day (EFSA, US
  National Academies, NHS), kidneys clear about 0.8 to 1 L an hour, spread
  drinks are kept a little better (small studies); 90 min to empty is
  about 250 ml an hour. No daily total is shown: thirst is a fine guide for
  healthy adults at rest, and a total would be a quota. `body_stretch`: one tap per movement, a third of the gauge each
  (`STRETCH_REPS` = 3), so a break of two or three moves fills it; a held
  stretch is 10 to 30 s, 2 to 4 times (ACSM), and the break does most of
  the good, so more taps would only ask for clicking (10 % a tap, ten to
  fill, felt like too many; Nov 2026). Home's big card (`home_card: body`,
  `body.show`: Water | Both) is `BodyCard` (`Body.swift`): each gauge a
  tank filled from the bottom, blue water and orange stretch at every
  level (never a warning colour), the number centred like day progress,
  a button that floats the label up (a click anywhere on the tank counts the same; the card does not open Settings, a near miss did) ("+2", "+3" for stretch taps in a
  row, counted in the shell). The water falls, rises over 0.6 s after a tap
  (from where it is on screen; none on a resize), and its wave slides by Core
  Animation only (`LiquidNSView`, the wave capped at 30 fps, the fall at
  2 fps); the number redraws about once per percent
  (`BodyMath.redrawSecs`). The tank clips itself (`clipsToBounds` and the
  card's corner radius): SwiftUI's `clipShape` does not reach a hosted
  NSView. `bench.sh` counts LiteNotch's process only; the wave's
  compositing is WindowServer's and is not in its figure. In the closed notch the gauges are
  `ActivityKind::Body`, last in `LIVE_ORDER`, while either is on: the one
  that runs empty first (`Body::first_empty`; that choice changes only
  when a gauge does, so no wake-up of its own), `title` Water or Stretch,
  `ends_at_ms` = empty, `total_secs` = span, or `value` "48%" while
  standing still. The shell draws it like day progress: the gauge's symbol
  in its colour (`BodyIcon`, a drop or a stretching figure; a battery
  filled to the level read as the Mac's battery) and the percent right after
  it in the secondary text colour (`BodyPercent`), redrawn once per whole
  percent (`BodySchedule`). Not yet: a button on the empty peek, and a look
  at the wave in the running app (snapshots draw the liquid flat).
  **In the Wellness tab** (Dec 2026, the user's wish): Water and Stretch
  are two topics (`WellnessTopic.water` / `.stretch`, series `water` and
  `stretch` from `WellnessDay.drinks` / `.stretches`), each listed only
  while its gauge is on. One "Water and stretch" topic counted both taps as
  `refills` before; that key cannot be split, so old days load without it
  (shown as 0, the history is 14 days).
  **Kept across a restart** (Dec 2026; they went back to half before):
  `Persisted.gauges` (`body::SavedBody`) holds each level and its last fill.
  The time LiteNotch was closed counts as neither use nor rest, so the level
  stands still. Saved on a fill, at the 20 % and empty marks and on quit; a
  crash loses what drained since.
  **Wander** (`body.wander`, off by default, Settings › Wellness, Dec 2026): a
  third gauge that runs the other way. It empties over `WANDER_MINS` (120)
  of screen time, but nothing fills it by hand: time away (`Core::is_away`)
  does, a full tank per `WANDER_FILL_MINS` (25), worked out once on return
  (`Gauge::fill_for`), so nothing ticks while away and it adds no wake-up
  beyond `Gauge::wake`. Peeks: an invitation at 20 % and empty
  (`WANDER_LINES`; water or stretch falling at the same moment say theirs
  instead), and "+N% while you were away" on a return that gave 5 % or
  more. Home's card draws two tanks at most, water and stretch first since
  they have a button (`BodyKind.shown`), so with all three on wander is in
  the closed notch and its peeks only; a low
  wander never brings the card up as water and stretch do. Its icon is a bulb that fills to the level, with rays over 50 %
  (`WanderBulb`). Why: empty time as room for ideas. The evidence is thin
  (small studies on boredom and creativity, some not replicated); short
  breaks do help energy and fatigue. 120 and 25 minutes are a first guess to
  tune. Blind spot: away from the Mac but on the phone fills it too.
- **Volume and brightness in the notch** (`peek.level_hud`, off by
  default, Settings › Notch › Brief notes; Dec 2026, "everything on centre
  stage"). `LevelHUD.swift`: with Accessibility, a session `CGEventTap` on
  `NX_SYSDEFINED` only (`SessionKeyTap`) sees the special keys
  (`MediaKeys.decode`: subtype 8, `data1` key in bits 16-31, state 0xA/0xB,
  repeat bit) and swallows only sound up/down/mute and brightness up/down,
  key down and key up both, after applying the change itself
  (`LevelStep`: 16 steps, Shift-Option 64; up or down unmutes, reaching 0
  mutes, a held mute does not toggle again). Volume is the default output
  device's `VirtualMainVolume` and mute (`LevelSystem.swift`, CoreAudio);
  brightness the built-in display's through DisplayServices (see Private and
  undocumented APIs). Anything it cannot do goes to macOS untouched, so its
  own overlay shows: no permission, no tap, no device or no settable volume,
  no built-in display or symbol, a failed write, Option alone (opens Sound
  or Displays settings), Command or Control held, the setting off. When the
  system disables the tap (timeout, user input) it is turned on again.
  The tap runs on a thread of its own (`SessionKeyTap`), and `handle`
  applies the change there and only posts the `level` command to the main
  thread. Reported Dec 2026: sometimes macOS's overlay showed at its usual
  place and the notch nothing. The tap was on the main run loop, so while
  the main thread was busy (SwiftUI drawing, the peek resizing the panel,
  a synchronous script) the system timed it out and passed that key to
  macOS; re-enabling only helped the next one. Regression test
  `testAKeyIsTakenWhileTheMainThreadIsBusy` (the real tap needs
  Accessibility, so only the handler off the main thread is tested). Not
  yet checked by pressing keys in the running app.
  The shell sends `level {kind, pct, muted}` (shell-only: the socket has no
  such request, tested); the core shows `PeekKind::Level`
  (`ActivityKind::Nudge`, title Volume / Muted / Brightness, value `48%`)
  until `LEVEL_MS` (1.5 s) after the last change, so held keys keep it up
  and its end is a deadline, not a poll. It shows at once over any other
  peek, which comes back after it; peeks arriving meanwhile wait; approvals
  and banners still win; focus does not hold it. Volume changed elsewhere
  (Control Centre, other apps) arrives through CoreAudio listeners on the
  default device's volume and mute, re-registered when the default device
  changes (a new device alone is not shown). Brightness changed elsewhere
  is not shown: no notification for it exists without polling. The closed
  notch draws the symbol (speaker with 0-3 waves, muted, sun) on the left
  and a 48 pt bar plus `100%`-wide percent on the right
  (`NotchGeometry.levelWidth`, the same size at every level so the shape
  does not twitch), the fill animating `NMotion.fast` per change (none with Reduce motion), nothing running
  on. Not taking the keys costs nothing; idle cost is one event tap that
  wakes only on special keys, so no bench scenario. Permission flow: the
  prompt once when turned on, the Open Settings / Reset and ask again rows
  in Settings › Notch, looked at again when the panel opens (no timer).
  Never in a benchmark run.
- **Sound** (`settings.sound`, on by default, "Glass"): one of the 14
  system alert sounds when the countdown timer, a focus session or a break
  ends (not on skip, reset or pause). The core emits `Effect::PlaySound`
  with a name from `SOUNDS`; the platform layer starts `afplay` on that
  file in `/System/Library/Sounds` and lets it finish. `sound_preview`
  plays one while the user chooses. Names are letters only, checked in
  the core and again when the path is built.
  The pomodoro's icon is a tomato while focusing and a leaf during a break
  (`ClosedActivityView.pomodoroSymbol`, from the core's phase label). The
  tomato (`FocusTomato` → `RipeningTomato`, `Tomato.swift`) starts as an
  all-accent silhouette and ripens from the bottom: the red body and green
  leaves take over below a line placed so their share of the tomato's
  *area* is the share of the session gone (`TomatoMath.revealY`, a
  cumulative-area table of the shape's mask made once; by height the
  round body made the middle of the session look too ripe). Bottom to top
  because a tomato ripens from the bottom and the leaves come last. Same
  in the closed notch, Home and the current round's dot on Timer › Focus
  (the user's idea, Dec 2026). Redrawn once per whole percent
  (`TomatoSchedule`, at most 100 per session, about a pixel at these
  sizes; the marks are now worked out in integers, the float level put
  some a hair early so each came twice); paused draws once (reads its
  time left from the closed notch's `value`). Not started (idle) is all
  accent. A break shows the leaf as before. The tab-bar Focus switch and
  `SymbolIcon` keep the outlined `FillingTomato`. It replaced `timer`, which the tab
  bar's Focus switch shared with the Timer tab (Dec 2026 review); the
  countdown is `hourglass`. Seen in snapshots only, not the running app.
- **Keys in the panel** (`NotchPanel.onEscape` / `onDigit`): Escape closes
  it and ⌘1…⌘9 pick a tab in the bar's order (by key code, so a Thai layout
  works; a tenth tab has no key). Only while the panel holds the keyboard:
  after a text field or the key recorder asked for it, or when the panel
  shortcut opened it (`PanelState.openByKeys`, user's request Dec 2026, so
  the panel works without the mouse; the pointer passing does not drop
  it, Esc or a click elsewhere does and the app in front gets its keys
  back, since the panel never activates LiteNotch). Hover never takes it.
  Keys outside a field (`NotchPanel.navKey`, pure, unit-tested): ←/→ the
  previous/next tab round the ends (`arrowPressed`), ↑/↓ the previous/next
  control (AppKit's key view loop), Return presses the focused control
  (sent on as Space), Tab/Shift-Tab and Space are AppKit's. SwiftUI puts
  buttons in that loop only with macOS's Keyboard navigation setting on,
  and the focus ring is the system's (accent colour); per-view
  `.focusable` was not added. No key hint is shown. A
  field's own Escape (`onExitCommand`) comes first. While an approval
  shows only ←/→ work, stepping between waiting requests when no field
  has the keys (`PanelState.stepApproval`, which the header's arrows use
  too); no key decides one, and an approval never takes the keyboard for
  them, so they work only if the panel already held it. Once the shown
  request is answered the next one takes its place, else the previous
  (it jumped back to the first before). After ⌘N the old page's release of the
  keyboard is ignored, so the panel stays open with the keys (Esc works)
  until the pointer leaves it, then it closes as usual (releasing it at once
  left an open panel that heard no Esc). ⌘N does nothing while input is
  being composed.
  **Settings › Keyboard** (`settings.keyboard`, `KeyboardConfig`): the
  previous/next tab and sub-page keys are the user's (defaults ←, →, ⌥↑,
  ⌥↓; any modifiers with an arrow, letter or digit, recorded like the
  shortcuts; the core's `normalize_nav_key` cleans them and puts all four
  back when one is unreadable or used twice), checked before the fixed
  ↑/↓/Return. "Use keys in the panel: Shortcut only | On click too"
  (`keys_on_click`, off by default): on, a click that opens the panel
  takes the keys as the shortcut does (`PanelState.clickOpen`), and so
  does a click anywhere in a panel that hover opened (`clickedInside`,
  from the panel's local mouse-down monitor; reported Dec 2026: hover
  usually opens the panel before the click lands, so the click reached an
  open panel and the keys never came). Hover alone never takes them, so
  the app in front keeps its typing.
  Keys taken by a click do not hold the panel open (`keysByClick`,
  `holdsOpenByKeys`; reported Dec 2026: a clicked panel stayed open after
  the pointer left, until a click elsewhere): leaving closes it after the
  usual delay and gives the keys back. They hold it open only after the
  shortcut, while a text view is first responder (`fieldHasKeys`: search,
  the note editor, a question's typing box, the key recorder), or while
  an approval waits; the pin, drags and popovers keep their own rules.
  `PanelKeyTests`; not yet tried in the running app.
  One panel holds the keys at a time (`requestKeyboard(true)` drops them
  in every other panel, as one window is key): with several displays a
  letter typed into one panel's search left another holding them too
  (CI's random sequences, Dec 2026;
  `testTypingIntoASecondPanelTakesTheKeysFromTheFirst`).
  Window tests on CI: a window that cannot become key skips locally and
  fails on CI, but occlusion only skips locally; GitHub's runner reports
  the Calendar test window not visible and scrolls it anyway.
  A window test that leaves a tab must put the pointer over the panel
  (`hoverChanged(true)`): `SidebarKeyTests.testTabReachesSidebarsAndCards`
  failed on CI on most pull requests (Dec 2026, "wellness: Tab reached no
  control") because Tab's first stop in Settings is the search field, which
  let go of the keyboard when the test moved to Wellness, and hover-close
  shut the panel 0.4 s later (`collapseDelay`), as long as the test spun;
  CI's slower runner usually lost that race. Not macOS's Keyboard
  navigation setting: the runner reports it off, as here.
  **Lost on Calendar** (reported Dec 2026): two causes, both fixed. Pages
  let go of the keyboard in `onDisappear` (Clipboard, Timer's meeting,
  Notes, the Calendar form), so ← → walking from them reached Calendar
  with no keys; a panel opened with the keys now keeps them until it
  closes or a click lands elsewhere (`heldByKeys`). And the tab and page
  keys are now taken in `sendEvent` before any view (a scroll view or a
  selectable text view held the keyboard and ate them), and only an
  editable text view or field counts as typing (`takesTyping`; it was
  any `NSText`). `ScenarioTests.testArrowsChangeTabsOnEveryTabEvenWhenAViewHoldsTheKeyboard`
  walks every tab with the real core and real key events.
  Tested with a real `NotchPanel` that is never shown; not tried in the
  running app or with VoiceOver.
  **Keys inside a page** (Dec 2026, user's wish: "a way to interact with
  each panel"; `PageKeys.swift`, pure and unit-tested in `PageKeyTests`):
  a key no view took reaches `NotchPanel.keyDown`, which offers it to the
  page first (`PanelState.pageKey`; only with the keys held, no editable
  field typing, no approval), then falls back to the old ↑/↓ key view loop
  and Return-as-Space. ↑ ↓ walk the rows of Clipboard, Agents › Sessions,
  Inbox, Calendar's list and Notes' list (`listSelection`, Agents keeps its
  `sessionSelection`; cleared on a tab change, clamped at the ends), Return
  is the row's main action (copy, the session's terminal, open, the event,
  the note), ⌫ ⌫ deletes a clipboard row (first press arms, ring turns
  red, `ConfirmGate.window`); the inbox has no ⌫ since its ✕ only marks a
  notice read. Space: Music play/pause, Timer › Focus and › Timer
  start/pause, Wellness drink. "/" or a letter focuses the search of
  Clipboard, Notes and Settings with that letter (`searchRequest`). "?"
  toggles `KeysSheet` over the page (≤ 8 lines). Esc goes back one level
  before closing (`PanelState.backStep`: sheet, Home edit, lyrics, armed
  ⌫, clip preview, session page, calendar edit → event → list, open
  note, Utilities page, All numbers, popover/pin, then close). Tab/⇧Tab:
  `IconButton`, `TextPill`, `ConfirmPill`, `NotchToggle` carry
  `.keyFocus` (`.focusable` + own accent ring `NB.focusRing`, Space/Return
  run the action), so they are in the loop without macOS's Keyboard
  navigation setting; list rows are reached by ↑ ↓ instead. Under an
  approval `\.panelKeysOff` keeps every control out of focus (the
  decision buttons never had it), so no key can answer a request.
  Sidebars (reported Dec 2026: ↑ ↓ did nothing in Settings, Wellness and
  Agents › Usage, and Tab never reached a sidebar row): those pages set
  `Context.sidebar`, so ↑ ↓ are `.pane`: Settings steps `settingsSection`
  (`stepSettings`, clamped), Wellness opens All numbers and then steps the
  topics in the sidebar's order (`wellnessTopics`, set by the view; up
  from the first is Overview), Usage goes back to Sessions, and past the
  last session ↓ goes to Usage (as the mixer's rows do). Tab: the cause
  was that only the four controls above had `.keyFocus`; `SidebarRow`,
  Settings' section and search rows, `SegmentedPill`'s segments and the
  Wellness/Utilities overview cards now carry it too. Calendar: ↑ ↓
  walked event keys from the upcoming list, but the list draws a long
  event under each of its days (and ended and all-day ones), so one key
  lit several rows and some drawn rows were never reached; ids are now one
  per drawn row (`CalendarText.rowID`, `<day>/<key>`, from the same
  `days` grouping), the first ↓ starts at today, and a row off screen
  scrolls its day to the top. The Settings search field did not take Tab
  in the probe, so it was left alone. `SidebarKeyTests`; not yet tried in
  the running app.
  Clipboard's kind filter moved to `PanelState.clipFilter` so the keys walk
  the rows shown. A search field's editor stayed first responder after
  its page was gone, which turned every later page key into "typing";
  `takesTyping` now ignores a field editor whose field left the window.
  `ScenarioTests.testKeysWorkInsideEveryPage` drives it with real key
  events into a real `NotchPanel` (wired by `NotchPanel.attach`, as the
  controller does) and the random sequences press page keys; `violations()`
  adds: no request answered, every selection in its list, no keys sheet on
  a closed panel. Not tried in the running app: a click on a `.focusable`
  button (should still click), the ring's look, VoiceOver.
- **Shell layout.** Home (dashboard: now playing, timer, agents once one
  is connected or a session was heard, inbox), Music, Timer, Clipboard,
  Agents (Sessions | Usage), Calendar, Notes, Utilities are pages of the
  tab bar (`TabBar`, direction B, Dec 2026), which is the user's
  (`settings.tab_bar`, Settings › Look › Tab bar: eye and up/down arrows,
  no drag). Left: the pages in `pages` order minus `hidden`, as many as
  fit (`TabBar.fits`: 5 beside a camera housing in Attached, all 8
  otherwise), then a 2 × 2 grid button whose popover (`MoreMenu`, drawn
  inside the panel, not an `NSPopover`) holds the rest and "Edit tab bar".
  A page opened from it takes no place in the bar; the grid button shows
  it is selected. Calendar, Notes and Utilities are skipped while their
  feature is off, never removed. Right: up to three quick switches
  (`toggles`, default Keep awake; Focus = `pomodoro_toggle` is the only
  other one, since Hold alerts, Pause clips and Mute mic from the design
  are not in the core yet), then pin, Inbox and Settings, fixed. The
  defaults are today's tabs, so an existing user keeps every page; beside
  a notch Calendar, Notes and Utilities moved from the right side into the
  grid (six right-side icons overflowed 600 pt, a known failure in
  `OverflowTests`, now passing: 569 + 30 pt for a third switch). Dec 2026:
  the panel grew from 600 to 630 pt (one 26 + 4 pt slot, later 646) so six pages fit
  beside a notch and Calendar sits in the bar after Agents, at the owner's
  request; Island and no-notch already fit every page. Buttons
  are 26 pt with gap 4 and a 16 pt inset, not the mockups' gap 8 and 24 pt,
  which do not fit. ⌘1…9 and swipes follow bar, grid, Inbox, Settings
  (`swipeTabs`). The core repairs the lists (`TabBarConfig::normalized`:
  unknown and repeated entries dropped, missing pages appended, Home never
  hidden, at most `MAX_BAR_TOGGLES`).
  **Pin** (`PanelState.pinned`, not saved): the panel stays open when the
  pointer leaves or a click lands in another app; the accent pin shows it.
  Clicking it again, the tab-bar background, or Esc (the first Esc unpins
  and closes the grid, the second closes) ends it; closing drops it.
  **Edit keys** (reported Dec 2026): ⌘A ⌘C ⌘V ⌘X ⌘Z ⇧⌘Z did nothing in the
  panel's fields, because an accessory app has no main menu and those keys
  are the Edit menu's. `NotchPanel.performKeyEquivalent` now sends the
  standard actions to the first responder (by key code, like ⌘1…9, so
  other layouts work). Drag-select did nothing either: fields asked for the
  keyboard on a tap, i.e. on mouse up, so the press reached a panel that
  could not become key and no field editor started. `NotchPanel.sendEvent`
  now takes the keyboard on a press over an editable field or text view.
  Tab bar, pin and both fixes are unit-tested and seen in snapshots only,
  not yet in the running app.
  **Home tiles** (`settings.home.tiles`, `core::home`, Dec 2026): Home is
  an ordered list of stacks `{kinds, size, auto}` on a 4 × 2 grid (older
  saves of `{kind, size}` load as a stack of one, `RawTile`; gap 8; sizes Small
  1 × 1, Wide 2 × 1, Big 2 × 2, Strip 4 × 1, each kind offering only some,
  `TileKind::sizes`). The core repairs the list on load and save
  (`HomeConfig::normalized`: unknown kinds and repeats dropped, a kind once
  on Home, a size the first kind lacks becomes the largest it has that is
  no larger, later kinds of a stack lacking that size dropped (edit mode
  only offers sizes every card of the stack has, so this repairs hand-made
  files), the list alone, an old `card` tile turned into its stack, `auto` only with two kinds or more, tiles past 8 units
  dropped). The default is the Home of before the tiles, so an update
  changes nobody's Home (owner, Dec 2026): the big card and `list`
  ("Overview", Big only), the old right-hand list (timer, next event, day
  unless the card shows it, agents once one is connected, inbox) drawn by
  the same `HomeRow` in its row form (`\.homeInList`). The grid of the
  first tile builds (card plus timer, agents, notification, keep awake) is
  preset General. **Every tile is a stack** (the user's choice, Dec 2026):
  the big card stopped being a kind of its own (`card`, kept only so old
  files load, never offered) and is an ordinary stack of day, gauges and
  music (`home::card_stack` / `HomeTile.cardStack`); an old saved `card`
  becomes that stack on load, Auto, or with a fixed `day.home_card` that
  kind first and Auto off. Settings › Day's "Home's big card" picker is
  gone; which cards a tile flips through is chosen in Edit Stack.
  **Stacks**: a tile shows one kind of its stack at a
  time, with the card's dots (`AutoHidingDots`, now generic) and an up/down
  two-finger swipe over it (`homeStackFrames`, `PanelState.stepStack`);
  a pick holds until the panel closes (`homeStackHeld`, by the stack's
  first kind). With Auto, `StackPick.auto` runs the card's order (gauge
  under 20 %, new track for a minute, gauge under 50 %, day, music playing,
  gauges, now playing) over the stack's kinds, else its first, and a stack redraws at the same
  moments (`HomeCardPick.autoTimesMs`, no timer). Presets General, Developer, Focus, Music are core
  constants (`PRESETS`), mirrored in the shell (`HomeConfig.presets`,
  checked by `ParityTests` against `schema.json`'s `home`). Placement
  (`HomeGrid.place`): list order, each tile at the first spot, row by row,
  left to right, where all its units are free; one with no spot, or whose
  feature is off (`TileKind.needs`: Now playing, Calendar, Day progress,
  Water and stretch) or whose data is missing (day off today, no gauges),
  is not drawn but stays in the list. Built: card, now playing (Big = the
  Music tab's cover layout smaller: 100 pt artwork beside title, artist and
  player, the progress line with times and seek, the controls; Small and
  Medium = artwork inside the closed notch's `ProgressRing`, time left
  redrawn once a second only while playing and on screen; the 4 × 1 Wide
  music tile was removed at the user's request, Dec 2026, an old save loads
  as Big), timer (Big while the pomodoro shows: the countdown in `hero`,
  the round as dots, what comes next, `Format.pomodoroNext`, today's
  sessions and focus time, `pomodoroToday`, Skip and play), agents (Big:
  headline, up to five sessions waiting first with a dot and their state,
  each platform's limit as bars at the foot), body (Small and Medium: the
  Big card's tanks, `BodyTile`, a reading and a + button each), water,
  stretch and eye break (one wellness feature each, added Dec 2026 so each
  one the user turned on can be a widget; shown only while its feature is
  on; eye break shows its rhythm, the view model carries no time to it),
  day, usage (each platform's shortest window it knows, `Format.homeLimits`:
  Claude Code, Claude Desktop, Codex, each Antigravity group; a bar each
  from Medium up, three at most, a window past its reset reads 0 %), event,
  clipboard, notification, keep awake (on or off and what closed-lid mode
  does, `Format.awakeLid`; Medium adds the lid switch), wellness, titled
  Screen time (Small, Wide, Strip; today's screen time and the
  Wellness tab's top takeaway, `WellnessPages.pick`, redrawn once a minute;
  shown only while Wellness is on; added Dec 2026 at the owner's request,
  snapshots only). Not built (need data Home lacks): notes (last opened note)
  and disk; the core keeps them, the catalogue leaves them out.
  **Edit Home** (the grid popover's row, or right click on Home), redone
  macOS-widget style (Dec 2026, the user found the per-tile pill "‹ Big ▢ ›"
  and the stack menu hard to use): tiles keep their live content at
  `NT.editDimmed`, taking no clicks, with only the ⊖ badge on the corner
  (a tile hidden for now, feature off or no data, still shows its stand-in
  with the reason). An earlier round had dropped dimmed content because it
  sat under a pill of controls and read as broken; with the controls gone
  it reads as macOS's. A right click on any tile, edited or not
  (`TileMenu`): Size (Small / Medium / Big / Wide, only the sizes that keep
  every tile on the grid, `HomeGrid.sizes`; `wide` is titled Medium and the
  4 x 1 `strip` Wide, as macOS names widgets, raw values unchanged), Edit
  Stack…, Move Earlier / Later (the keyboard's stand-in for a drag),
  Remove, Edit Home. Drag (edit mode): onto a tile of the same size makes a
  stack, iOS style, anywhere else takes that tile's place
  (`HomeConfig.stacks` / `drop`; the Overview list never stacks), so two
  same-size tiles swap only through the menu. Edit Stack (`StackEditor`,
  `PanelState.homeStackEdit` by the stack's first kind) is a list page: ⊖,
  an up arrow and a drag per row (`HomeConfig.reorder`), Add to Stack, and
  Smart Rotate (the stack's `auto`). The + gallery (`HomeCatalogue`) draws
  each built kind live at every size it offers at 0.4 scale; a click adds
  it at that size (`HomeConfig.add(_:_:)`), greyed with On Home, Turn on X
  to add, or No room for that size. Its presets list was removed (Dec
  2026): with the Layout menu it was a second, confusing place for presets.
  A right click anywhere on Home, empty space included, offers Edit Home
  (the dashboard has a content shape for it; an empty grid gave none).
  **Layout** (the bar's menu while editing, `HomeLayout`): Classic (the
  Home of before the tiles, `HomeConfig.default`: card stack + Overview),
  Cards (the General preset: card stack + four small tiles), Custom
  (checked whenever Home matches neither; not pickable, it is what the user
  arranged). Picking one replaces Home and keeps what was there in
  `PanelState.homeUndo` for the menu's Undo Layout, until Done. While
  editing the bar's switches and the pin give way to Layout, + and Done:
  beside a notch a separate Undo icon pushed the bar past the panel (seen
  in a render). Drags are off in snapshots
  (`KindDrag` checks `isSnapshot`): `ImageRenderer` draws a `.draggable`
  view as a yellow "no" placeholder. Esc or closing the panel ends edit
  mode. Every change is one `set_settings`; nothing new in the core.
  Bench `homemusic` (wide music tile playing, panel open): 0.05–0.10 %,
  the same as `panel`. Checked with off-screen renders in the four layouts
  (edit, gallery, Edit Stack) and `OverflowTests`; drag, drop and the
  context menus are not yet tried in the running app.
  Settings is a sidebar of sections (`AppModel.settingsSection`,
  so other tabs can deep-link), grouped by task and ordered most used first
  since the last ones sit below the fold: General (launch at login, hover,
  displays, VoiceOver, tour, Quit, updates), Look (style, shrink,
  closed notch, theme, accent, panel), Notch (two at once, dot, countdown
  ring, order and preview, every "Briefly show" note), Agents (accounts,
  then "Limits & cost" and "Approvals"), Notifications, Timer & breaks
  (pomodoro, timer, sound), Wellness (eye break, water, stretch and wander, the
  line after a break, quiet in meetings, still working on a break; split
  from Timer at the owner's request, Dec 2026; then the Wellness tab's switch
  and history, when main's Wellness section was merged in; and since Dec 2026
what was Settings › Day, first in the section: two sections overlapped,
`SettingsSection.day` stays as a name for links), Music, Calendar, Clipboard, Keep awake, Notes, Utilities, Keyboard (every key LiteNotch
  listens for: the panel and clipboard shortcuts, moved there from General
  and Clipboard, which keeps a row linking to it; Dec 2026), Privacy &
  updates. Direction B (Dec 2026): the sidebar is 150 pt, a search field
  then 28 pt rows with a plain 15 pt icon (text3; white on `NB.control`
  when selected, radius 8); each group of rows on the right is a
  `panel { }` (`NB.tile`, radius 12, continuous) under a `header(_:)`
  (`SectionLabel`), captions in `NB.text2`. Notch's order editor and
  preview stay off a panel (it has its own preview card). Checked with
  snapshots in dark and light, not yet in the running app. Dec 2026: one long General list with every look choice
  (the user's earlier pick over a "More options" fold) had grown to about 22
  mixed rows, and the user chose this split. The colour eyedropper is in
  the Clipboard tab, where picked colours land. The first launch opens the
  panel once and starts the **guided tour** (`Tour.swift`, Dec 2026; it
  replaced a static welcome card on Home): a coach card (`TourCard`,
  bottom right over the page, 340 pt, popover look) with a title, one line,
  step dots, Back and Skip tour, that asks the user to do each thing and
  moves on when the panel sees it (`TourEvent`, fed by `PanelState.watchTour`
  from its own `@Published` state, `filesDropped` and the view model's
  running focus session). Steps: close and reopen, change tab, a sub-page
  (Timer/Agents/Utilities), "?" (or Show keys), start a focus session, drop a
  file on the Shelf, Cover/Lyrics on Music, a demo approval, Settings, done.
  Only the step's own event counts (early, late or repeated ones are
  ignored); Next shows only where nothing can be seen (the last card, Music
  with nothing playing). Shelf or Music off: the card says so and offers
  Turn on or Skip step. The demo approval is drawn in the card, marked Demo;
  its buttons only move the tour on, nothing reaches the core. Closing the
  panel pauses it (Esc too); the step is kept in `UserDefaults`
  (`tour.step`), so a quit resumes there without opening the panel; Skip or
  Finish sets `tour.over` and it never comes back by itself; Settings ›
  General › Start tour again (also in its search) starts over. Never in a
  benchmark run (the `Bench.enabled` guard in `main.swift`, checked by
  `TourTests`). A stand-in track for Music and a demo peek were not built:
  with nothing playing the Music card explains and offers Next. Checked with
  `TourTests` (state machine, persistence, detection through a real
  `PanelState`, renders of every step in the four layouts); not yet seen in
  the running app, with real swipes, a real file drop or with VoiceOver. Hover opens after a delay, a click opens at
  once, a click on the tab-bar background closes.
  Opening (hover or click) lands on the page of a banner that showed since
  the panel last closed (within 5 min; agent banners → Agents › Sessions,
  others without a tab → Inbox), else on Home once the panel has been
  closed 5 min, else on the last tab (`PanelState.landing`).
  Two notch styles (`appearance.notch_style`, Settings → Look): Attached
  (default, the original geometry; keep it pixel-identical for existing
  users on a display with a notch; without one it uses the one row above) and Island (called Floating before; saved settings with `floating` still load, `serde(alias)`), a capsule 3 pt from the top that ends 3 pt inside the
  menu bar, or 3 pt past a camera housing (`NotchLayout.capsuleBottom`,
  Dec 2026: ending inside the notch band left the housing's bottom showing
  below the capsule), with the toast and the panel 6 pt below the band or
  that capsule (`islandPanelDrop`; at 0 it looked hung from the bar).
  The taller capsule nests its artwork further in (`artworkInset`), so
  music's side beside a notch is widened to match; battery and
  still-working peek icons are wider than 16 pt and get their real room
  there too (`ClosedSpaceTests` holds every peek 7 pt off the camera).
  Checked with sample sheets (only Island beside a notch changed) and unit
  tests; not seen on a real notch.
  Toast placement (`NotchLayout.toastRowTop`, Dec 2026): Attached beside a
  notch the toast's row starts under the notch (unchanged); Attached
  without one it starts at the top edge, and the shape is only the row
  (`toastExtraHeight`) tall. It used to keep the notch-high gap there too,
  because the toast took `notch.height` as its top in both cases, and
  without a notch that is the 32 pt stand-in, so an empty black band sat
  above the text. Island: the toast starts where the panel
  does (`NotchLayout.top`); overlapping the band by 8 pt put it over
  the camera. Island without a notch does the same: overlapping the menu
  bar by 8 pt hid its middle (`islandToastLift`, removed).
  Checked with `scripts/sample-sheet.py --only banner --crop 220` and
  `LiteNotchUITests`; not yet seen in the running app.
  In Mission Control the panel is hidden by macOS (`.transient` in
  `NotchPanel`, Dec 2026); with `.stationary` it stayed on top of the
  Spaces bar. Shrinking it there instead was dropped: there is no public
  way to know Mission Control is open (only the Dock's private
  Accessibility notifications, or polling). Seen in the running app.
  Settings › Look › Shrink in full screen (`general.shrink_full_screen`,
  off by default): while a display shows a full-screen app, a video or a
  full-screen terminal alike, its closed notch shrinks as Shrink Always
  does (without a notch the 120 x 8 pt strip, beside one the bare notch;
  peeks, banners and approvals still show), through `PanelState.fullScreen`.
  It was offered only without a notch at first; the user wanted the bare
  notch in full screen too (Dec 2026). The first version of that changed
  only the layout: the controller still skipped notch displays when
  setting `fullScreen`, so a full-screen Netflix kept its wings (reported).
  `FullScreenSpaces` reads that from the private `CGSCopyManagedDisplaySpaces`
  (see Private and undocumented APIs) only while the setting is on: on every
  Space change (`activeSpaceDidChangeNotification`, which updates only the
  shrink, `updateFullScreen`, since re-placing the panels inside a
  full-screen Space could read a menu bar of 0) and at the end of
  `rebuild`, never on a timer.
  Tried first and dropped (Dec 2026): hiding the panel in full screen (the
  user wanted it findable, and left alone beside a notch). Dropping
  `.fullScreenAuxiliary` did nothing either: macOS still draws a
  non-activating panel over full-screen apps. Comparing other apps' window
  sizes with the screen (the public way) was not used: beside a notch a
  full-screen window sits below the camera band, and an auto-hidden menu
  bar fools it. Seen in the running app on a Mac without a notch (Dec
  2026): the shrink in a full-screen browser video, and leaving it.
  Island sizes derive from the measured menu bar height; all geometry
  lives in `NotchLayout` (`Geometry.swift`).
  The accent (`appearance.accent`) is `#RRGGBB`, `system` (macOS's accent,
  re-read on `NSColor.systemColorsDidChangeNotification`) or `mono` (the
  primary text colour of each scheme: white on dark, black on light).
  `NT.accent` is one global, so tests that change it must put it back.
  Settings offers system, mono, four presets and a hue strip (fixed
  saturation, `ColorMath.fromHue`) with the screen eyedropper beside it.
  The theme (`appearance.theme`) styles the open panel. The closed notch
  and the toast stay black unless `appearance.closed_notch` is `theme`
  (Settings → Look → Closed notch: Always dark | Match theme); the
  default keeps them pixel-identical to before. On a display with a
  hardware notch (`safeAreaInsets.top > 0`, `PanelState.hasNotch`)
  they are always black and that row is hidden, since the camera housing
  cannot turn white.
  `appearance.shrink` (Settings › Look › Shrink, also only without a notch):
  Off (default), WhenEmpty (nothing to show and no waiting dot) or Always
  (except during a peek, or while the usage gauges show) turns the closed shape into a 120 x 8 pt strip
  flush with the top edge, in either style (`NotchLayout.minimized`,
  decided by `NotchLayout.shrinks`). With a hardware notch only Always
  is offered and it means "nothing beside the notch while closed": the
  shrunk shape there is the bare notch, full height, because an empty
  notch already is just the notch and a strip thinner than the camera
  housing could not be found with the pointer. Peeks, banners and
  approvals still show. Without a notch the strip still shows the waiting
  dot, centred, while an agent waits (Shrink Always hid it entirely).
  Four layouts exist (camera housing or not, Attached or Island) and
  the user can choose either style on either machine. In each, what the
  closed notch draws must fit the shape `NotchLayout.size(for:content:)`
  gives it; `ClosedSpaceTests` measures the drawn content for every
  activity, pair and the dot in all four, and for the Settings preview.
  The preview once sized the shape by one rule and laid the content out
  by another, which put the icons outside the capsule. Without a notch the
  approval row's tool name is measured, not estimated per letter (the
  Island row ran about 4 pt past its shape). Beside a camera the approval
  wing is still estimated and `ClosedSpaceTests` does not cover long tool
  names there.
  `appearance.material` (Settings → Look → Panel): Solid (default) or
  Glass, macOS 26 Liquid Glass for the open panel. The closed notch and
  the toast are glass too whenever there is no hardware notch
  (`closedDrawsGlass`), and the glass then stays through opening and
  closing; with a notch they stay black to blend with the camera housing,
  and the Shrink strip stays solid. Closed notch only picks the scheme:
  Always dark is dark glass, Match theme follows the theme (Dec 2026:
  Always dark used to force solid black too; they are separate choices). Glass needs a
  build with the macOS 26 SDK (`#if compiler(>=6.2)`) and macOS 26 at run
  time (`GlassSupport`); otherwise the row is disabled with the reason and
  the panel draws Solid. `ImageRenderer` snapshots never show glass.
  Glass is always Apple's Frosted (`regular`) glass; there are no style or
  tint options (tried and dropped), so the system's own glass setting
  applies. It is darkened a little in the dark scheme
  (`NT.glassDarkTint`, `PanelFill`; Dec 2026): untinted dark glass let a
  bright window behind wash out the panel's text. In the light scheme it
  is lightened (`NT.glassLightTint`, white 15 %; 50 % looked opaque, not glass) and light tiles become
  white 30 % (`NB.setGlass`, set with the accent from each view model):
  untinted light glass over a dark desktop read grey, Terminal text showed
  through the tab bar and sidebar, and opaque white cards looked pasted on
  (Dec 2026; seen in bench-build screenshots, light, Attached and Island,
  before and after). Switches' knobs are white when on (`NT.knobOn`). The window's
  `appearance` follows the theme (`NotchPanelController.make`): glass reads
  the window's NSAppearance, not SwiftUI's colorScheme, so a Light theme on
  a Dark system drew dark glass. Checked in the running app on Sea's fork
  (macOS 27.2) with live renders of each look; snapshots never draw glass.
  While an approval or question is waiting, Glass stays glass with the
  panel colour laid over it (`NT.approvalScrim`): 90 % in dark, 92 % in
  light (Dec 2026; it used to switch to Solid). `ApprovalGlassContrastTests`
  holds every text colour of those pages (text1–3, accent text for each
  preset, deny, warning) to 4.5:1 on the page, a control and a tile over a
  white and a black wallpaper in both schemes, not counting the glass. In
  light a black wallpaper put accent text on option rows at 3.7:1 under a
  90 % scrim, so light was opaque at first; then the light accent text
  (made to read on `NB.lightScrimmedControlRGB`, a control on the 92 %
  scrim over black), warning (0.55, 0.31, 0 → 0.48, 0.27, 0) and deny
  (0.66, 0.10, 0.08 → 0.62, 0.09, 0.07) were darkened. 92 % is the lowest
  where `text3` on a control still reads (4.53:1; 4.46 at 90 %). Checked
  with live-glass `WindowShot` renders of all four layouts; not yet in the
  running app.
- **Every component follows theme and material** (Dec 2026): the open
  panel and everything on it (approvals and questions, popovers, the tour,
  the Notes editor, Settings), the ⇧⌘V clipboard popup and the Settings ›
  Notch preview take `appearance.theme` and `appearance.material` as the
  panel does (`PanelFill`, `NB.tile`, the window's NSAppearance). The
  preview once drew the closed notch black whatever the choice; it now
  uses the same rule as the real one (`ThemeFollowTests`). Exceptions,
  each on purpose: the closed notch, the toast and the level/peek HUD are
  black and dark unless Closed notch is Match theme, and always beside a
  hardware notch (the camera housing cannot change colour); the Shrink
  strip stays solid (glass on 8 pt is only its edge); pictures with their
  own colours (the office-hours sky, artwork) keep them. A new component
  must follow both settings or be added to this list with its reason.
- **Session activity and last reply** (Agents › Sessions, Dec 2026):
  a row opens the session's page (`PanelState.sessionPage`, back with
  the chevron, Esc or ←); its trailing `arrow.up.forward.app` button
  (on hover and on the selected row, VoiceOver action "Open terminal"),
  a double click or Return opens the terminal; ↑↓ select, Space or →
  open the page. A one-time "↗ opens the terminal" line sits above the
  list (`sessionTerminalHintSeen` in UserDefaults; never in a bench
  build). The row's second line is the latest step (`Bash · cargo
  test`), an idle row keeps its last words. The page: header (agent dot,
  project, status, age, Read again, Open terminal), the last reply as
  Markdown (`ReplyView`, `ReplyMarkdown`: headings, lists, code blocks in
  `NType.code` on `NB.tile`; links lose their target, images are never
  loaded) with Copy, labelled "previous turn" while a new prompt runs,
  then the steps folded. "No activity for 10m" is worked out from the
  newest entry at the last read (`readMs - lastMs`), never counted up.
  How it is read: `agent_activity {session_id}` (the page; that session
  is then read again on each of its hook events until
  `agent_activity_close`) or with none (the list, as it opens) makes
  `Effect::ReadActivity`; the runtime reads the last 256 KB
  (`activity::TAIL_BYTES`) of `~/.claude/projects/<dir>/<id>.jsonl` on a
  thread of its own (`transcripts::read_activity`): the id must be
  letters, digits and `-` (`valid_session_id`), the folder a real
  directory and the file a regular file (no links), so no path from a
  hook payload is ever used. `agent::activity::parse_tail` keeps 7 steps
  (one line each, `summarize`, sanitized) and the reply (sanitized, 4000
  chars, `reply_cut`). In memory only (`Core::activity`, the view model's
  `agents.activity`), never saved or in `litenotch status`. No timer and
  no new hooks: without `PreToolUse` the step is as of the last read.
  **Conversation history** on the page: the user's prompts and the
  agent's text replies, oldest first and opening at the bottom
  (`HistoryView`), tool calls as one dimmed line each (`Bash · cargo
  test`), with Copy as Markdown (`## You` / `## Claude`, the text and
  code fences as they were, tool calls left out;
  `SessionActivityText.markdown`), so the context can go into a new
  session. It rides on the same read: `Effect::ReadActivity { history }`
  is true only for the open page, the runtime then reads a 1 MB tail
  (`HISTORY_TAIL_BYTES`) instead of 256 KB, and
  `activity::parse_history` keeps at most 200 messages (`MAX_HISTORY`)
  and 200 000 chars (`MAX_HISTORY_CHARS`, the newest kept,
  `history_cut` says "latest part"), 8000 chars a message, skips lines
  over 256 KB, thinking, tool results, `isMeta`, `isSidechain`,
  compaction summaries (`isCompactSummary`, `type: summary`) and
  slash-command echoes, and sanitizes everything. Parsed in Rust with the
  rest of the transcript reading. `history` is in the view model only
  while the page is open: `agent_activity_close` clears it and a read
  landing after that keeps none. The transcript format is internal to
  Claude Code and may change. Codex and Antigravity pages say "History
  not available for <agent>" (their log formats are unverified for this). The finished
  notice's banner offers Read reply (`BannerAction::ReadReply`), which
  opens the page. Not built: the branch in the header (`platform::git`
  is not on this branch). Checked with unit tests, `OverflowTests` and
  snapshots (`agent-activity` fixture); not yet in the running app, and
  the read's cost not measured on a large `projects` folder (one
  directory listing per session read).
- **Agent integration** is Claude Code hooks → `litenotch hook` (reads the
  hook JSON on stdin) → Unix socket → runtime. A `PermissionRequest` is held
  open until the user clicks Allow/Deny in the notch, the request expires
  (120 s, below the 130 s hook timeout), the session ends, or the CLI
  disconnects. Printing nothing means "show the normal prompt", which is also
  what happens whenever the app is not running. Usage limits come from the
  status line JSON (`litenotch statusline`, the only documented source of
  `rate_limits`); today's token totals are read from the session transcripts,
  whose format is internal to Claude Code and may change.
  **Countdown ring** (`agent.approval_ring`, off by default, Settings ›
  Agents): the approval dot wears a thin ring draining to the request's
  expiry (`ApprovalDot` in `Artwork.swift`, one Core Animation `strokeEnd`
  on `ProgressRingNSView`, started again only when the expiry changes). Its
  total is the configured approval wait, not expiry minus creation, and a
  later expiry drains on from the level drawn (`countDown`), so anything
  that extends a request never refills the ring. With the ring on, the dot
  takes a 15 pt frame (`ClosedSpaceTests` checks it fits); off, unchanged. A pending approval always
  forces the panel open (`NotchPresentation.mode`), so what the user sees is
  the dot beside "Approval needed" ("Question" for a question) in the header; the closed notch's
  approval dot has the ring too (the core sends `total_secs` for it) but is
  only drawn by previews and samples. No bench scenario: a pending approval
  needs a hook on the socket, which the start-up commands cannot make.
  Snapshots only; not yet tried in the running app.
- **Questions** (`AskUserQuestion`): the `PermissionRequest` for that tool
  carries `questions` (`agent::Question`: header, text, `multi_select`,
  options), parsed and sanitized by `parse_questions`; a question, header or label
  that would be cut short (over 4 questions, 8 options, or the length caps)
  gives none and the prompt falls back to the plain detail view; an option's
  note over 1000 chars is only shortened with an ellipsis (the answer is the label);
  the shell shows 200 of it and a More / Less button (`QuestionDraft.shownNote`).
  The question text itself may be 2000 chars (Claude Code sets no limit and
  often adds a paragraph of context; at the old 300 a real question fell back
  to the raw input); over 200 the shell shows its start and an inline More /
  Less (`QuestionDraft.shownQuestion`), so the choices stay in sight. The shell answers with
  `agent_answer` (one list of labels or typed text per question); the core
  checks the shape and lengths (`Agents::answer`, no answer = request stays
  pending) and the CLI prints `allow` with `updatedInput` = the original input
  plus `answers` keyed by question text (`Response::Answer`; multi-select
  joins labels with ", "). The raw input stays in the core (`#[serde(skip)]`).
  Verified against a live Claude Code (Nov 2026): it accepts `updatedInput.answers`
  from the hook, for single, multiple and several questions, including typed
  answers of the user's own (single choice takes one; multiple choice up to
  `MAX_ANSWERS` = 16 in all). Its own question tool always has 2+ options, so the
  no-option (open) layout is only exercised with a hand-made hook payload.
  The shell form is `QuestionView.swift` (`QuestionDraft` holds the rules:
  single choice sends on click, several questions are a stepper, an open
  question is a typing box).
- **Plans** (`ExitPlanMode`): Allow sends the tool's own input back as
  `updatedInput` (`Agents::decide`), like an answered question. Claude
  Code's hooks reference says "allow" alone is not sufficient for this tool
  (or `AskUserQuestion`); with a bare allow an approved plan was never
  implemented (reported Dec 2026). No `setMode` is sent, so the session's
  edit mode is Claude Code's own choice. A long plan is `truncated` like any
  input, so the notch offers only Answer in Terminal for it. Not yet run
  against a live Claude Code session.
- **Answer in Terminal** (Pass) brings that session's terminal forward,
  its own tab where known, and closes the panel (`PanelState.send`), as a
  click on the session row does.
- **Other agents** (`core::agent::connector`): `litenotch hook --agent
  codex|antigravity [--event NAME]` turns that agent's payload into
  the Claude Code shape (`normalize`; session ids become `codex:<id>` so two
  agents never merge) and writes what the agent expects back, so the core,
  the dot and the session rows need no change. Only what each agent's
  documentation promises is claimed: **Codex** has the same
  `PermissionRequest` answer as Claude Code (Allow/Deny from the notch; an
  `updatedInput` is never sent, Codex fails closed on it). **Antigravity**
  has no "a prompt is showing" event, only `PreToolUse` before every tool
  call; LiteNotch registers it for `run_command` only (matcher, 130 s) and
  holds that as a `PermissionRequest` (the user's choice, Dec 2026: every
  tool would be too noisy). Allow prints `{"decision":"auto_approve"}`,
  Deny `deny`, anything else (Pass, timeout, app not running) `allow`,
  which only delegates to its own policy, so its prompt shows as before.
  So a command it would have run unasked also waits for the notch. It
  must always get JSON back (`default_output`). A live Antigravity (2.37)
  sends `hookEventName` and `cwd`, which the docs' examples lacked; the
  commands still carry `--event`. Payloads were captured from a live
  Antigravity with a logging hook (tool names `run_command`, `edit_file`,
  `write_file`, …; `CommandLine` in the args); Allow/Deny themselves have
  not yet been clicked against it. **Gemini CLI** was dropped (Dec 2026,
  deprecated in favour of Antigravity); an old `--agent gemini` hook left
  in `~/.gemini/settings.json` exits silently. Files: `~/.codex/hooks.json`
  (`CODEX_HOME`), `~/.gemini/config/hooks.json`
  (entry named `litenotch`). `litenotch hooks install|uninstall|status
  [--agent claude|codex|antigravity|all]` (`all` = the ones whose
  directory exists; plain `hooks install` is still Claude Code and prints
  what it always did). Tests run the documented payloads
  (`crates/core/tests/fixtures/connectors`, README there says which are
  quoted and which built from schemas) through the adapter into `Agents`,
  and check the installed files against each doc's layout. Settings ›
  Agents has a row per connector (Connect / Disconnect, `connector_install` /
  `connector_uninstall` with `agent` = the flag, handled in the runtime like
  `hooks_install`; `agents.connectors` in the view model: name, `present` =
  the agent's folder exists, `installed`, `approvals`), and a note naming the
  agents with no approval hook (`AgentsText`). The runtime refuses Claude
  Code and unknown names there, so nothing else reaches a file. Not yet
  done: a live run of Codex. Cursor, Copilot CLI
  and Qwen Code have Claude-style command hooks and would be the next
  connectors.
- **One copy's hooks only.** Each copy of the app registers its own CLI
  path, so test builds and moved installs used to pile up in
  `~/.claude/settings.json`: five hook processes per Claude Code event,
  all reporting to whichever LiteNotch was running, and the status line
  wrapped once per copy. Now `install` removes every other LiteNotch hook
  first (`'<any path>/litenotch' hook`), `install_statusline` wraps the
  user's own command after peeling off every LiteNotch layer, and
  uninstalling restores that command. `hooks_file::other_copies` lists the
  other copies found in hooks or status line and which no longer exist on
  disk; the runtime reports the count in `agents.other_copies` (and
  `_missing`), posts one notice at start, and `hooks_clean` (Settings ›
  Agents › Remove them) takes them out while leaving this copy and
  everything that is not LiteNotch's alone. A command counts as
  LiteNotch's only in exactly the form LiteNotch writes it.
- **Lyrics** (`settings.media.lyrics`, off by default, Settings › Music;
  `core::lyrics`, `platform::lyrics`, `MusicTab.swift`). A Cover | Lyrics
  switch beside the track's title swaps the Music page for the lyrics view
  (`PanelState.lyricsOpen`, not saved): the tab bar stays as it is, the
  switch stays at the top right above the words, the song on the left (72 pt artwork, title, artist,
  `MediaProgress`, controls), the words on the right. The tab bar was first
  replaced by a slim bar holding only the switch; the user asked to keep it
  (Dec 2026). Cover and Lyrics are Music's sub-pages (Dec 2026, asked for;
  `MusicPane`, `PaneRail` dots, `paneSlide`, `PanelState.stepSubPage`): a
  vertical two-finger swipe, ⌥↑ ⌥↓, the dots or the switch change them,
  only while something plays. In Lyrics the lines scroll first; the swipe
  switches over the dots or once they cannot scroll that way, as in Agents.
  `setLyrics` stays the one owner of the choice. Esc, the switch,
  another tab or closing the panel ends it (`setLyrics(false)` sends
  `lyrics_show`). The core carries `lyrics` in the view model only while
  the view is on screen. **When it asks:** only while the view is on screen
  and the setting is on, at most one request per track (title + artist +
  album; needs a title and an artist), one at a time (`Lyrics::wanted`,
  checked at the end of every `apply`). A track that plays with the view
  closed is never sent. Asking for every later track once the view had been
  opened, so it would be ready, was tried and dropped (security review,
  Dec 2026): it kept sending titles, browser tabs' included, with the panel
  closed. The reply is read through a capped pipe and curl is killed past
  256 KB plus headers (`output_capped`), since `--max-filesize` need not
  bind a reply with no length. Answers
  (lines, not found, instrumental) are kept in memory for the last 30 tracks
  (`CACHE_TRACKS`) and at most 1 MB of text and keys (`CACHE_BYTES`, oldest
  evicted first; one entry is at most 640 KB), never on disk (Dec 2026: was
  50 tracks with no byte cap). A failure is not retried until the user
  presses Try again or the track changes; a 429 blocks every request for
  `Retry-After` seconds, at least 60, at most an hour. **Search fallback**
  (Dec 2026, reported: "No lyrics found" for บอกตัวเอง by Room 39 although
  LRCLIB had it): `/api/get` is exact and gave 404 whenever the player's
  album ("… (feat. …) - Single"), title or length (over ~2 s off) differed
  from LRCLIB's entry. Now `lyrics::lookup` tries the get, then on 404 up
  to two `/api/search` requests (title with " (feat. …)", "[…]", " - Single",
  " - EP" stripped; the full artist, then the first before `,` `&` `feat.`
  ` x `), and `pick` keeps one candidate: same title (NFC, case-folded;
  feat./with/remaster/Single/EP dropped, any other bracket or " - X" kept
  as "(X)", so Live, Remix, Radio Edit must match on both sides), artist
  containing the first artist, no album with the word "live" unless the
  song asked for one (LRCLIB files Hell Freezes Over's live take under the
  plain title), length within 3 s (closest), synced before plain before
  instrumental; none is not found rather than another song's lyrics. Three
  requests at most, same curl rules and 256 KB cap; a search over the cap
  fails and the next, narrower one still runs. Validated on 51 real songs
  (Thai, Japanese, Korean, Spanish, English; feat., Single/EP, remasters,
  live, remix, radio edit, artist lists, absent songs) with
  `--example lyrics_eval` (one request a second): 45 right, 0 wrong, 6 not
  found, of which 3 are not on LRCLIB (2 made up), 1 a title LRCLIB glosses
  ("ทางของฝุ่น (Dust)") and 2 a search reply over 256 KB (Ditto, Savage
  Love). The recording, trimmed, is `crates/core/tests/fixtures/lyrics/
  cases.json`, replayed offline by `tests/lyrics_cases.rs`. A `[…]` strip
  of everything (first version) would have matched "[Live]" to the studio
  song. The get's own answer is taken as LRCLIB gives it (all 37 right); only the parsed pick is cached (the other
  candidates are dropped at once), not-found included, in the same 30.
  Track strings are sent NFC (`Track::of`). Checked live with
  `cargo run -p litenotch-app --example lyrics -- <title> <artist> <album> <secs>`
  (finds LRCLIB 31911495 at 228 and 230 s, none at 232); not yet seen in the
  running app. **Parsing** in the
  core: LRC `[mm:ss.xx]` stamps, several per line, `[offset:]` and other tags
  and unstamped lines skipped, sorted; else `plainLyrics`; else the
  `instrumental` flag; LRCLIB's `lyricsfile` comes first when present
  (Dec 2026: its word timings are only there, with `hasWordSync`, never in
  `syncedLyrics`; the user found it): a YAML document whose `lines` each
  have `text`, `start_ms` and `words` (`text`, `start_ms`), read by a small
  parser for exactly that shape (`lyricsfile_to_lrc`, no YAML dependency;
  double- and single-quoted or plain scalars, other keys skipped, a line or
  word with no start left out) into enhanced LRC, so it goes through the
  same parsing, sanitizing and caps; nothing usable falls back to
  `syncedLyrics`. `end_ms` is not used (a word ends at the next one's
  start). Mastermind (/api/get/1000) is 30 KB, well inside the 256 KB cap;
  each line sanitized (`agent::sanitize`), 400 lines of
  200 chars at most. **The shell** works out the current line from the
  position and redraws only at the next line's start (`ChangeSchedule` with
  future times only, none while paused). The lines are Core Animation
  (`LyricsStackNSView`, Dec 2026): a `CATextLayer` per line near the view
  (a song has 100+, the rest are not made), all inside one layer that a
  line change moves with one 0.4 s eased animation (`NMotion.lyricSecs`,
  `lyricCurve`), the line leaving and the line arriving scaling and
  recolouring in the same step; everything else is set still. Every line
  is laid out in the `.lyric` font and the others scaled to `.lyricDim`'s
  size (`SyncedLyrics.dimScale`), so nothing reflows. The current line sits
  30 % down (`target`). **Intro note** (asked for, Dec 2026): when the
  first line starts after 0 ms, `LyricsText.withIntro` puts an empty line
  at 0 ms in front, drawn as a ♪ lit like any current line (a grey one
  was tried first; the user found the step to the first line looked off
  next to a gap's lit ♪), so the intro shows
  the lyrics are working; the first line then glides in as any other.
  **Outro note** (asked for, Dec 2026, `withOutro`): a ♪ after the last
  line, 1 s after the last word's end with word timings, else a guess 8 s
  after the last line starts (a long last line may see it early), only
  with 5 s of the song left and not when the lyrics end on an empty line.
  Shell only, no extra wake-up. Gaps between lines get no note
  of their own, since the line end is not in the shell (`end_ms` is not
  sent) and LRC files already mark long gaps with an empty line, drawn the
  same. Tested (`LyricsTests`) and in an off-screen render; not seen in the
  running app. A two-finger scroll over the lines moves them by
  hand (`offset(by:)`) and holds them there, whatever lines come, until
  3 s pass with no scroll (`LyricsFollow.holdSecs`, one `asyncAfter` per
  pause, no timer) or the user taps a line, which also seeks to it
  (`mouseDown`, `media_seek`). Before (Dec 2026) the next line took them
  back while the user read. `room` tells
  the sub-page swipe whether they can still scroll. **Edges** (asked for,
  Dec 2026, as Apple Music's but clearer): the outer 22 % top and bottom
  (`LyricsStackNSView.edge`) fade to 15 % (a `CAGradientLayer` mask) and
  blur slightly (one layer with a 1.2 pt `CIGaussianBlur` in
  `backgroundFilters`, `layerUsesCoreImageFilters`), the blur's mask the
  fade's own stops turned over, in the view's own frame, so a line blurs
  exactly where it fades (two edge layers sized apart looked off, the user
  said);
  the current line (30 % down) and the band around it stay sharp, and the
  blur is off while the user holds the lines. All static: the window
  server redoes them only while the lines glide. Snapshots draw the fade,
  not the blur. The current line is `.lyric` 17 pt (was 15), the others
  still 13. Unit-tested; the blur not yet seen in the running app. Reduce Motion: they
  jump and only the colours cross-fade (0.2 s, `NMotion.fadeSecs`). Before,
  a SwiftUI `scrollTo` with a `.smooth` animation and a `scaleEffect` per
  line re-rendered the view every frame: the `lyrics` bench went from
  1.50 % to 8.2 %; cheaper SwiftUI animations measured 1.75–4.85 %, the
  layers 0.3–1.25 %. A font switch per line, before that, reflowed the list
  mid-glide, which the user found jerky (Dec 2026). The other lines are semibold now, as Apple Music. **Word by word**
  (Dec 2026): enhanced LRC `<mm:ss.xx>` tags inside a line give
  `SyncedLine.words` (text before the first tag starts with the line, a
  `<…>` that is not a time stays text, empty words such as A2's closing tag
  dropped, a repeated line's words shifted from its earliest stamp; no tags,
  no `words`). The current line is then `WordFillLayer` (MusicTab.swift), over its layer, which goes clear: words not sung yet are the
  other lines' grey and sung ones the accent, a little heavier (asked for,
  Dec 2026: with the whole line bright the fill was hard to see). Both
  copies are drawn from one TextKit layout, as are the mask's bars, so word
  edges line up (`testTheGreyAndSungCopiesLineUpWordForWord`; the grey was
  the `CATextLayer` before, laid out apart). The weight is a stroke
  (`NType.lyricSungStroke`, −3 % of the size), not a bolder font: a stroke
  leaves the advances alone, a heavier font would not line up with the grey.
  `NSLayoutManager` holds its text storage weakly (it was once freed and the
  fill drew nothing), so `layout` returns it too. An accent copy under a mask of one bar per word,
  each bar one Core Animation `transform.scale.x` animation over its span
  (`LyricsText.wordSpans`: to the next word, the last to the next line, at
  most 1.5 s), restarted only when position, play state, width or colours
  change; paused it stands still, Reduce Motion fades each word in at its
  start (`NMotion.fadeSecs`). The lyricsfile's `end_ms` still does not reach
  the shell. Checked in an off-screen render mid-line; in the bench app the
  stand-in lyrics stayed on "Looking up lyrics…" (Dec 26, not looked into),
  so the `lyrics`/`lyricswords` figures may not include the fill. Snapshots draw the plain line. LRCLIB's search for "Never Gonna
  Give You Up" by Rick Astley (20 results, Dec 2026) had no word tags in
  any `syncedLyrics`, nor did 160 results for eight more popular songs
  and "karaoke"/"enhanced" (Dec 26, 2026): the word timings were in
  `lyricsfile` all along (see Parsing). The real Mastermind answer parses to
  42 lines, all with words; not yet seen in the running app. Plain lyrics are a
  list the user scrolls. States: off (with the privacy sentence and Turn
  on), looking up, none found, failed (Try again), instrumental, nothing to
  look up. Text is `Text(verbatim:)`. The Cover | Lyrics choice sticks
  (Dec 2026, asked for): kept in `UserDefaults` (`musicLyrics`), through tab
  changes, closing the panel, a track with no lyrics and a restart, until
  the user picks Cover (or Esc); the core is told `lyrics_show` only while
  the panel is open on Music (`PanelState.syncLyrics`), so nothing is
  fetched with the panel closed. Deviations from the spec: the time is `MediaProgress`'s two ends rather than
  "1:42 / 3:58", and the lyrics start under the switch, not 36 pt down.
  Checked with snapshots, unit tests and the `lyrics` bench (stand-in
  lyrics from `LITENOTCH_BENCH_LYRICS`, read by `MacPorts::lyrics_file`
  from the start config, which only the bench shell fills in); never
  against the real lrclib.net, and not yet seen in the running app.
- **Progress ring** (`settings.media.progress_ring`, on by default, Settings ›
  Music): while a track with a known length plays, the closed notch's artwork
  sits inside a ring that fills clockwise from the top (`ClosedArtwork`,
  `ProgressRing`): a rounded square in Attached, a circle in Island. The ring
  takes its space from the artwork (artwork 20 pt → 15 pt inside the same 20 pt),
  so nothing around it moves. It is one Core Animation `strokeEnd` animation from
  where the song is to its end, started again only when the position, play state
  or length in the view model changes; no timer, no SwiftUI animation. Paused,
  it stands still. The core only keeps the choice.
- VoiceOver on the media controls: the transport buttons and the seek bar
  ("Position") are labelled, and the bar's value is elapsed of total. Not
  tried with VoiceOver.
- **Now playing** is system-wide (any app, including browser tabs). macOS
  answers MediaRemote queries only for Apple-entitled processes since 15.4,
  so the runtime starts `/usr/bin/perl` (which is entitled) with a small
  loader that pulls in our own `libnowplaying.dylib`
  (`crates/platform/src/nowplaying.rs`, `macos/NowPlayingHelper`). The
  helper prints one JSON line per change and exits when LiteNotch does;
  artwork is written to `<data dir>/artwork/art-<hash>` (the 8 newest are kept, so a track resumed without artwork, as a browser does after another tab played, still shows its own: `Media::set` remembers its path) and only the path
  travels in the view model. Transport commands start the same helper in
  `send` mode. `settings.media.enabled = false` stops the process. This is
  the same approach Notchy uses (via mediaremote-adapter); it depends on
  private API and may break in a macOS update, in which case nothing shows
  as playing and nothing else is affected.
  Artwork on resume (`Media::recent_art`): a browser resuming a track
  after another tab played often sends no artwork again, so the core
  fills it from the last 8 tracks' artwork (exact title and artist; an
  empty title neither remembers nor borrows). The first fix remembered one
  track, and Netflix in between sends its own artwork, which replaced the
  music's, so the cover was still gone (reported twice, Dec 2026). The
  helper keeps the 16 newest `art-*` files so a remembered one is still
  on disk; a file pruned anyway just draws no artwork. Unit-tested; not
  yet seen in the running app.
  **Seek**: a click, or the end of a drag, on the Music tab's progress bar
  (only there, and only while controllable with a known length) sends
  `media_seek {secs}` once; the core drops anything not finite or outside
  the track and the helper's send mode calls the private
  `MRMediaRemoteSetElapsedTime` (`LN_NP_SEEK`), doing nothing if the symbol
  is gone. The bar moves when the player reports its new position; nothing
  is assumed. Unit-tested, never tried against a real player.
- **Other apps' notifications** are read by the shell through the
  Accessibility API (`SystemNotificationObserver`: an `AXObserver` on the
  Notification Center process) and sent to the core as `notify_system`.
  Off by default (`settings.notify.system`); needs the Accessibility
  permission, which for an ad-hoc signed build must be granted again after
  every rebuild.
- **Calendar** (off by default, `settings.calendar`): the shell reads the
  system's calendars with EventKit (`CalendarObserver.swift`) and sends the
  events of the next 48 hours as one `calendar_events` command, which
  replaces the core's list. It reads again only when EventKit says the
  database changed, at midnight, after waking and when the setting turns
  on; there is no poll, and an unchanged list is not sent. The core
  (`core::calendar`) owns the alerts: a reminder `alert_minutes` before
  (0 to 60, 0 = none) and a notice at the start (not later than 2 minutes
  after it, so nothing stale follows a long sleep), both High priority so
  they pass a focus session, the second replacing the first. Which notices
  were given is kept per event id and start time, so a re-read repeats
  nothing and a moved event is announced again. A notice stays only
  while its event is kept and not ended: after every settle the core removes
  the others (inbox, banner and queue, `calendar::notice_group`,
  `NotificationCenter::remove_where`), so an ended, moved, deleted or
  switched-off event leaves none; before, a reminder stayed in the Inbox
  when `alert_at_start` was off, and after a move. Event ends are calendar
  deadlines already, so this added no wake-up. From the reminder to the
  start the closed notch shows `ActivityKind::Calendar` with the start as
  `ends_at_ms`. The view model lists up to 12 events with absolute times;
  the shell works out "in 5m" and skips ended ones itself. Cancelled and
  declined events are left out by the shell; all-day ones are read (the
  Calendar tab lists them) but the core keeps them out of this list, so
  they are never announced and never in the closed notch.
  Needs the calendar permission (`NSCalendarsFullAccessUsageDescription`,
  entitlement `com.apple.security.personal-information.calendars`); full
  access is the only level that allows reading. No event text is stored on
  disk.
  The **Calendar tab** (`CalendarTab.swift`, `PanelState.calendarPage`:
  list | event | edit | new):
  - *Its own window of days*, apart from the alerts' list, so browsing
    never touches a reminder. While the tab is shown
    (`PanelState.browseCalendar` / `endCalendarBrowse`, from the tab's
    appear and disappear) the shell reads every event from two weeks back
    to four ahead (`CalendarWindow`, local midnights) and sends it as
    `calendar_range`; the core sanitizes it like the rest
    (`calendar::set_range`, at most `MAX_RANGE_EVENTS` = 500, 120 days),
    keeps ended and all-day events, and shows it as `calendar.range` until
    `calendar_range_close`, so the view model carries it only while the
    tab is open. A calendar change re-reads it too.
  - *Loading more*: when a day within 7 of either end is on screen after
    the user scrolled, and the window asked for last has come
    (`reachFurther`), it grows two weeks
    that way, up to 8 weeks; full, it slides two weeks that way and drops
    as many at the other end (`CalendarWindow.extended`). It stopped at 16
    weeks at first, so scrolling into the past ended about 12 weeks back
    with nothing saying why; sliding 16 weeks in steps of 4 then cost up
    to 100 % CPU and 130–147 MB peaks while scrolling through months,
    since every read sends the whole window and rebuilds the list.
    Sending only the new weeks was considered and not done: decoding the
    full window takes 1.7 ms, the cost is SwiftUI rebuilding. A read goes
    at once; one right after another waits out the rest of 150 ms
    (`CalendarText.readDelay`), so a fling does not read back to back.
    Waiting for the list to stand still first was tried and dropped: it
    delayed every read. While days are on their way to an end, a spinner
    row stands there (`LoadingRow`), so the list does not look finished.
    Days arriving above keep the day that was at the top in place
    (`ListGeometry.anchor`), and no read goes out twice from the same
    first day on screen (`readFrom`): without both, the list showed the
    new oldest days, which were near the start again, and read on by
    itself, older and older (seen as the pill animating after scrolling
    stopped, and 45–80 % CPU; the 16-week cap had hidden it).
    Even so it sometimes read once too often on a busy Mac: for about
    50 ms after days came above, the oldest were on screen before SwiftUI
    put the list back. So it reads only where the days on screen match the
    day `scrollPosition` holds (`top`, right all along; Dec 2026).
    The rule is `CalendarText.readFurther`, unit-tested;
    `testScrollingToTheTopReadsOnceAndTheListStaysPut` also scrolls the
    real tab with wheel events (SwiftUI ignores a clip-view scroll) and
    holds the fake calendar's answer until the scrolling is over: counting
    reads while wheel events still came failed on CI, whose slower machine
    was still scrolling, and reading further, when the check ran. Today, once the window has slid away from today, reads the first
    window again and scrolls there when it comes (`recenterCalendar`,
    `pendingJump`); the list adds an empty today only when the window
    holds today.
    Measured with a full window (Nov 2026, release build): view model
    8 → 124 KB, decode 0.21 → 1.7 ms, paid only when the view model
    changes while the tab is open; grouping 500 events into days 0.28 ms.
    A fixed seven days read up front was tried first and dropped: the
    past could not be shown, and widening the alerts' list would have
    pushed reminders out of the core's 50.
  - *The list* (a `LazyVStack`, a line between days) is placed only once
    the window has come, on today (`scrollPosition`). Placing on the
    upcoming list instead opened it on tomorrow whenever today's events
    had ended. It comes back to its place from an event page
    (`calendarTopDay`, not published: it changes as the list scrolls).
    An event is listed under every day it covers, its start to its end
    (an end at midnight leaves that day out, at most 120 days,
    `CalendarText.days`); the event page still names the day it starts,
    or today while it runs. Before, an exam from 30 Nov to 11 Dec showed
    on 30 Nov only.
    Scrolling must not rebuild the list (Nov 2026: 35–53 % CPU while
    scrolling, the hover that closes the panel queued behind it, so the
    panel stayed open, and a 117–120 MB peak on leaving the tab). The
    grouped days are cached (`DaysCache`, again only when the events or
    the day change), the days on screen live in `LitDays`, which only the
    strip observes, and `DaySection` and `DateCircle` are `Equatable`, so
    a scroll redraws only circles whose lit state changes. After: 20–35 %
    while scrolling hard (what is left is SwiftUI drawing and laying out
    the moving list), main thread busy about a quarter of the time, peak
    84 MB. The next weeks are read when the days on screen are within 7
    of an end (`CalendarText.nearEnd`), not at the last one, so they come
    while the user still scrolls. The strip stays a plain `HStack`: a
    `LazyHStack` took all the height offered (a tall strip, a square pill)
    and saved nothing measurable. Two seconds after the panel closes,
    `PanelState.releaseFreedMemory` calls `malloc_zone_pressure_relief`:
    the allocator otherwise kept the freed pages and the footprint stayed
    at 50–73 MB; now about 40 MB (16 MB before the tab was opened). Short
    spikes of 85–92 MB remain while the tab opens and closes. Measured with
    `sample` on the release build. Bench `calendarscroll` now scrolls the
    real list with wheel events over a stand-in calendar (`CalendarBench`,
    ten events a day). The user measured +191 MB peak scrolling with real
    calendars (Dec 2026); the stand-in peaks at 73–85 MB, about 40 of it
    SwiftUI building the tab, so the rest came from what the stand-in does
    not do: `EventKitSource`'s reads ran on a queue with no autorelease
    pool per block, so each read's EKEvents stayed until the thread went
    idle, read after read while scrolling. Its queue now drains per block
    (`autoreleaseFrequency: .workItem`). Not measured against a real
    calendar (a bench run never asks for one).
    Today is always a day of the list and the strip, empty or not
    (`CalendarText.withToday`, "Nothing today"). Ended events are dimmed
    on their own day; one still running counts as today; all-day events
    say "All day" (the event page says "all day", and the days for
    several).
  - *The date strip* (`DateStrip`): a circle per day with events, today's
    with a ring, and a Today button left of it that brings the list and
    the strip back. One pill slides behind the days whose section is on
    screen (`CalendarText.shownDays`). Each section reports its own frame
    with `onChange` into `ListGeometry`, a reference so scrolling does not
    re-render; the lit set is worked out once per frame and state changes
    only when it does. A preference key was used first and was not
    delivered after the list jumped to today, so only today was lit on
    opening (`testOnOpeningTheStripLightsEveryDayOnScreen` hosts the real
    tab in a window to catch it; `PanelState.calendarLit` is there for
    it). The strip opens with today at its left edge, again after past
    days arrive (`lead`); once the user scrolls it moves as little as
    needed to keep the pill in view. The pill animates on the lit days,
    not their indices, so days arriving do not slide it. The strip is drawn twice, plain and lit, the lit copy masked by
    the pill, so colours flip right under its edge as it slides; animating
    each circle's colour cross-faded the text and looked blurred (Dec
    2026). Not yet seen in the running app. A click scrolls
    the list to that day. A sideways swipe over the strip scrolls it
    instead of changing tab (`calendarStripFrame`).
  - *The form* writes title, times, calendar, place, link and notes
    (`EventDraft.changes`: only what changed; a bare `meet.example/x`
    gets `https://`; notes cut short on the event page are not editable
    there, so nothing is lost). It cannot invite anyone: EventKit can read
    attendees but has no public way to add them, and events with guests
    belong to Calendar anyway; the form says so.
  Opening an event makes the shell read that occurrence in full from EventKit
  (`CalendarEditing.open`, an occurrence is id + start, since a repeating
  event's occurrences share an id) and send it as `calendar_detail`; the
  core sanitizes and caps it (`calendar::EventDetail`: notes keep their line
  breaks, each line sanitized, 40 lines / 2000 chars; 30 attendees and a
  count) and shows it as `calendar.detail` until `calendar_detail_close`,
  the event leaving both lists (an ended one stays open while the tab's
  window holds it), or the calendar turning off. A calendar
  notice's target is the Calendar tab with pane `<start>-<id>`, so a click
  opens that event; Home's calendar row does the same. The shell writes
  events itself (EventKit is Swift-only, like the reads): New event, Edit
  (title, start, end, place, link, notes; moving the start keeps the
  length) and a
  two-step Delete, always `.thisEvent`. `EventDraft` holds the rules and
  writes only the fields the user changed, since the form shows the core's
  cleaned-up text. Someone else's invitation or a read-only calendar
  (`EventKitSource.canEdit`, checked again at write time) gets Open
  Calendar instead, and so does any event with guests: changing or
  deleting one's own meeting makes the server mail every guest, and
  Calendar asks about that properly. An occurrence that two events match
  is not touched. An event's link is shown with Copy, never opened.
- **Notes** (`settings.notes.enabled`, off by default, Settings › Notes,
  which also lists the editor's shortcuts and what stays read-only; the tab sits right, after Calendar): every Apple Note, one open
  in a rich editor. A list row shows the time today, "Yesterday", else the
  short date (`NotesText.rowDate`); a failed read shows why with Try
  again. The shell does it all (`AppleNotes.swift`, `NoteRich.swift`,
  `RichNoteEditor.swift`, `NotesStore`); the core keeps only the choice.
  Notes has no public API and no change notification, so `OsaNotesSource`
  runs fixed JavaScript for Automation scripts through `osascript` (ids and
  bodies as arguments) and syncs on events only, never a timer (the user's
  choice, Dec 2026, over polling while the tab is open): the tab opening,
  1 s after typing stops, leaving a note or the tab, and Notes.app leaving
  the front. A sync compares three versions (`NotesSync.decide`: at the last
  sync, the editor's, Notes'), as content with formatting (`NoteLine`s:
  runs of styled text, list kind and depth, table cells; `NoteSnapshot`),
  so a style-only change is saved too: one side changed, it wins; both, a
  conflict, and nothing is written until the user picks Keep mine, Keep
  Notes' or Keep both (the editor's version becomes a new note) with the two side by side, Notes' left and the editor's right (`NoteDiff`, `NoteDiffView`: lines matched as `git diff` does, `−` only in Notes', `+` only in the editor's, a change's lines paired with blanks on the shorter side, unchanged runs folded to two lines of context; a single +/− column was the first version, the user preferred side by side). A note
  deleted in Notes keeps the text and offers Save as new note. Delete (two
  steps) moves the open note to Recently Deleted. Scripting has no flag for
  that folder, so the scripts skip it by name in eight languages
  (`OsaNotesSource.recentlyDeleted`, sent as ASCII `\u` escapes because
  `osascript` runs with no locale); the localized names are not checked on a
  Mac in those languages. "No notes" shows only when the list was read
  without an error. The editor's header says
  "Saving…" while a sync's write runs and "Saved" after it, until the next
  key (`NotesStore.saving` / `saved`, no timer).
  The list's search field filters the names already read, ignoring case and
  accents (`NotesText.matching`, no new `osascript`); the query goes when
  the tab closes. Not yet tried in the running app. After each write the note
  is read back and Notes' own rewrite becomes the base (`settle`): Notes
  adds a `/` to links, turns a subheading plain bold, so without it the next
  sync saw a change in Notes, and typing meanwhile a conflict.
  **Search** finds names at once and, once typing pauses 0.4 s with 2+
  characters, notes by their text (`NotesText.searchContent`, the view's
  `.task(id:)` cancels it on the next key): one `osascript` run of the fixed
  `searchScript`, the query as an argument, case and accents folded, locked
  and deleted notes skipped, at most 200 ids, 20 s timeout. Text matches
  follow the name matches in list order; "Searching…" stands in the count
  meanwhile. No snippet. Unit tests (script run in `JSContext` against a
  stub); not yet run against the real Notes or in the running app.
  **What scripting gives** (every Aa-menu style written to scratch notes and
  read back, Dec 2026): bold, italic, underline, strikethrough, text colour,
  Title (24 px), Heading (18 px), Monostyled (Courier + `tt`), links, the
  three lists and tables survive a write. Subheading reads but is written
  back as plain bold; highlight and block quote are dropped; a checklist
  reads as a plain `<ul>` with no tick (so it shows as `• `); pictures, files
  and drawings are not in the HTML at all and any write deletes them (the
  attachment has no data or path; `save` fails). So notes with a picture
  (`NoteBody.pictures`: attachments minus tables, since Notes counts each
  table as an attachment) and locked notes stay read-only, each saying why
  (`NotesText.readOnlyReason`). The editor offers only what survives.
  Text is decoded in one pass (`NotesText.unescape`: `&amp; &lt; &gt; &quot;
  &apos; &nbsp;` and every numeric entity); only named entities were
  decoded before, so `&#62;` showed as typed. `amp lt gt quot nbsp` are also
  read without their `;`, as HTML does: Notes writes some that way, and
  read literally they were escaped again on every save (`=>` became
  `=&gt`, then `=&ampampgt`; reported Dec 2026, a real note). Notes already
  damaged that way are not repaired: `&ampampgt` is also what a user could
  type, so it is left for the user to fix by hand. The editor's text view
  is built by hand and needs `maxSize` set, or it never grew past the
  scroll view and a long note's last lines were unreachable. **Model** (`NoteDoc`): each top-level `div`/`h1`–`h6` is a line, each list
  item a line, each `<div><object><table>` one line; a write keeps the HTML
  of every line whose content did not change (matched by common ends, then
  longest common subsequence) and writes the rest in Notes' markup
  (`NoteRich.html`). Two lists of different kinds side by side stay two
  lists (they were merged into one before). `edit(_ text:)` (plain lines
  with `• `/`– `/`1. ` markers) is kept for tests and keeps a changed
  one-run line's styling.
  **Editor** (`RichNoteEditor`): an AppKit text view on TextKit 1 (only it
  lays out `NSTextTable`); each character carries its `NoteStyle`
  (`.noteStyle`) and fonts and colours are only drawn from it, so pasted
  fonts are not saved. List markers carry `.noteMarker`: only they make an
  item, since a real note had a plain line starting `1. https://…` that the
  text rule turned into a list. Typing `- `, `* ` or `1. ` at the start of a plain line makes it a
  list item, as in Notes (live typing only, never on load; not under marked
  text). Return continues a list (on an empty item
  ends it), Tab / Shift-Tab nest, Return after a title goes back to body.
  Links are drawn, never opened. Toolbar (`RichNoteController`): Aa menu
  (Title, Heading, Body, Monostyled), B I U S, bulleted / dashed / numbered
  list (again: plain), table menu (insert 2 × 2, add or remove a row or
  column, remove the table). Notes' keys work while typing there
  (`NoteTextView.performKeyEquivalent` → `RichNoteController.shortcut`):
  ⌘B ⌘I ⌘U, ⇧⌘X strike, ⇧⌘T/H/B/M title/heading/body/mono, ⇧⌘7/8/9 lists.
  Buttons light in the accent while the selection (all of it) or the
  typing has that style (`current`, `currentList`, from selection
  changes). A title or heading may be unbolded (`<span 24px>` with no `<b>`
  stays so in Notes; checked). Checklists cannot be made: Notes turned
  every candidate (`Apple-checklist` class, a ticked item, an `<input>`)
  into a plain `<ul>` (Dec 2026). Restyling waits while text is being composed
  (Thai, Japanese input). Numbers are redrawn only when lines are reloaded.
  **Copy as Markdown** (the editor's clipboard button, `NoteMarkdown`): the
  open note with unsaved changes, GitHub-flavoured for Notion and Obsidian:
  the first line a `#` title, Notes' Title/Heading/Subheading styles as
  `#`/`##`/`###`, bold, italic, strikethrough, Monostyled (Courier) as code,
  links, nested and numbered lists, tables; pictures and other attachments
  are left out, underline has no Markdown. Works on read-only notes too.
  **End-to-end** (`NotesE2ETests`, skipped unless `LITENOTCH_NOTES_E2E=1`,
  needs the Automation permission): against the real Notes, (1) a scratch
  note edited through `NotesStore`, a change made in Notes taken, a
  conflict kept both ways, Markdown, deleted in Notes and saved again;
  (2) every supported feature, driven like a user in the real editor
  (`testEverySupportedFeatureThroughTheRealNotes`): text typed and
  deleted, ⌘-key events into the text view (bold, italic, underline,
  strike, title unbolded, heading, monostyled, body, three lists), Return
  continuing and ending lists, Tab nesting, a red word and a link kept
  through edits, a table from the menu (cells typed and bolded, rows and
  columns added and removed, a second table inserted and removed), saved,
  read back from Notes line for line, stable on the next sync, as Markdown,
  then deleted. It found two editor bugs, both fixed with unit tests: Tab
  moved the caret to the line's start (the next Return split the item),
  and text typed below a table that ends the note joined its last cell;
  (3) every note on the Mac read only: each
  editable one writes back unchanged, through the editor too. Test notes
  are deleted (Recently Deleted keeps them 30 days). Run Dec 2026 on the
  user's Mac: all pass, 26 editable, 3 read-only with pictures. Known gap:
  an edit made in Notes between the read and the write of one sync is
  overwritten (Notes has no compare-and-set). Not yet tried in the running
  app: typing, the toolbar, Delete.
- **Utilities tab** (`settings.mac.enabled`, off by default, Settings ›
  Utilities › Show Utilities tab; called the Mac tab until Dec 2026, and the
  code and saved settings keep `mac`; renamed so sound devices could live there; the icon sits right, after Notes).
  Settings › Utilities is one group per utility (Sound devices, Startup
  disk, Updates, Clean up; Dec 2026, the one list was cramped), each with
  its own controls, the projects folder for build folders included
  (`MacTab.chooseBuildRoot`, shared with the tab's strip).
  Layout (Dec 2026, the user's wish, like Wellness and Settings): the tab
  opens on **Overview**, a card per utility (four to a row, two rows,
  Wellness' `wellnessCard` and `CardPress`; the figure and the line under it
  are `MacPane.summary`, a dash or an ellipsis while nothing is read); a
  card opens its utility. A utility's page has a **sidebar** on the left
  (`SidebarRow`, shared with Wellness › All numbers, `NPanel.topicListWidth`):
  Overview first (an up arrow), then every utility shown. Swipes, ⌥↑ ⌥↓ and
  plain ↑ ↓ (`PageAction.pane`, only on Utilities' own pages) step that
  order (`PanelState.stepSubPage`), stopping at the ends; a swipe that
  began over the sidebar only scrolls it (`utilitySidebarFrame`). Esc goes
  back to Overview (`BackStep.utilityOverview`), and closing the panel
  starts over there. Between two utilities the page slides (`paneSlide`);
  to and from Overview it moves like Wellness'. The `PaneRail` dots are
  gone from this tab. Sound shows only with the devices read, Build
  folders only while its setting is on (`UtilityPane.shown`); a page turned
  off while shown gives way to Overview (`UtilityPane.current`).
  **Adding a utility**: a case of `UtilityPane`
  with its title and symbol, its page in `MacPane.utility`, its card's
  figure in `MacPane.summary`; the sidebar, the overview, the keys and the
  swipes follow. Eight cards fill the overview (eight today: a ninth needs
  a third row or a scroll). Every utility's page is one style, the volume
  mixer's (`MacPane.subpage`: title row, rows on one tile in a
  `NotchScroll`); Sound, Startup disk and Updates were tiles of their own
  until Dec 2026, which the user found mixed. Sidebar titles must fit the sidebar in its bold
  weight (`MixerTests.testSidebarTitlesFit`): "Large downloads" was cut to
  "Large downloa…", now "Downloads".
  **Volume mixer** (`Mixer.swift`, `VolumeMixer`, Dec 2026): the output's
  **Freeze, reported Dec 2026** ("a music peek showing and I press the
  volume key"): a `sample` of the user's app (0.3.0-beta, 1af3d8a,
  symbolicated with an unstripped build of that commit) showed the main
  thread 100 % busy for the whole sample, every frame inside a Core Audio
  listener block (`watchObjects`' output volume/mute listener) →
  `VolumeMixer.read()` → `processes()` (a mach call per process object)
  and `NSRunningApplication` lookups. Core Audio queues one block on main
  per change, a held key sends dozens, each ran a full read, and the queue
  outgrew the thread. `CoreAudioMixer.watch` now goes through `Coalesced`:
  any number of changes in one turn of the main queue give one read after
  them (`CoalescedTests`). The listeners are held whenever any app has a
  saved level or mute, so this hit with the mixer page closed. Not yet
  checked by pressing keys in the running app.
  volume (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`, a
  slider, clamped 0–1; none for a device without one) and mute (a device
  with no mute control shows its real state, unmuted, and the button is
  disabled with the reason; it used to show Muted while sound played), then each
  app making sound. Apps are Core Audio process objects
  (`kAudioHardwarePropertyProcessObjectList`) with
  `kAudioProcessPropertyIsRunningOutput`, grouped under their app
  (`MixerText.group`): a Dock app itself, else the running app whose bundle
  id prefixes the process's (Chrome's `…helper.Renderer`), else the nearest
  Dock app among its parents (`sysctl`, 8 levels), else the process alone
  (Safari's sound comes from the shared `com.apple.WebKit.GPU`, so it shows
  under that name). LiteNotch's own processes are left out; names are
  cleaned like device names. Mute per app is a private process tap
  (`CATapDescription(stereoMixdownOfProcesses:)`, `muteBehavior = .muted`,
  macOS 14.2+) over every process of the app, made only while it is
  muted. It is read by per-app volume's aggregate device at gain 0
  (`scale(objects, gain: 0)`): at first the tap was made and never read,
  and Mute did nothing (reported Dec 2026; a muted tap silences its
  processes only while a running device reads it, which is why per-app
  volume worked). Confirmed only so far as the real device starts at gain 0
  without an error (`MixerE2ETests`); that the app falls silent was not
  heard. Removed on unmute,
  on LiteNotch's quit (`VolumeMixer.stop`; a private tap dies with its
  process anyway), and when the app's processes are gone. It is remade when
  the app gains or loses a process (a new helper) and when the default
  output changes (Bluetooth), and if that remake is refused the app shows
  unmuted with the reason. A muted app stays listed while silent. Taps
  need the system audio recording permission (`NSAudioCaptureUsageDescription`
  in `Info.plist`); there is no public way to ask whether it is granted, so
  the first mute ever shows what it means first (`pendingMute`, remembered
  as `mixerExplained` in `UserDefaults`), and a refused tap says where to
  allow it with an Open button, the card saying "Permission needed".
  Listeners (process list, default output, each process's running state,
  the output's volume and mute) are held only while the page or the
  overview card is on screen (`show`/`hide`, counted) or a tap exists, so
  an app quitting while muted is still noticed; nothing with the panel
  closed and nothing muted. No timer, so no bench scenario. Keys on the page:
  ↑ ↓ walk the output and the apps and past either end go to the next page,
  Space mutes or unmutes the selected row (the output when none).
  **Remembered per app** (Dec 2026): level and mute are kept by bundle id
  in `settings.mixer.apps` (`MixerConfig`: oldest change first, at most 50,
  the oldest dropped; a corrupt entry is dropped alone, `lenient_apps`; no
  bundle id, a `pid:` key or the defaults are not kept). Apps without a
  bundle id are set for the run only. `VolumeMixer.prefs` is the choice,
  `reconcile` makes the taps match it: nothing runs for an app until it
  plays (or already has a tap), then its taps are made with whatever pid
  it has now. They survive the app quitting, the player stopping and a
  restart (`load` from every view model, acting only on a change; `onSave`
  sends the list). A saved mute or level applies from launch: `load` reads
  the processes when anything is saved, without the page having opened
  (it used to wait for `show()`, so a restart played everything at 100 %
  until the mixer was opened); nothing saved, no read, tap or listener. While anything is set the listeners stay on (property
  listeners, no polling) so an app is caught when it starts playing. A row's
  Reset (↺, only on a set app) goes back to 100 %, unmuted, and drops the
  entry. A saved mute that macOS refuses is undone and saved so.
  **EQ presets and per-app EQ** (Dec 2026; replaced an "Applies to"
  picker with per-app Custom bands, which the user found confusing):
  Utilities › Equalizer is a preset library. Five built-ins (Flat, Bass
  boost, Vocal, Treble boost, Loudness; ids fixed, `EqPreset`, read-only)
  and the user's own (`settings.eq.presets`: id, name, 10 bands; New,
  Rename, Duplicate, Delete in two steps, `PanelState.eqDelete`). At the
  top **All apps**: Off or one preset (`eq.all`, nil = Off). Below it the
  library is a menu, not a list, with the graph under it (`EQGraph`):
  220 pt cannot hold a list beside a graph tall enough to drag, and a menu
  holds 100 long names without growing. Dragging a built-in keeps an
  unsaved edit (`PanelState.eqDraft`) and offers "Save as new preset"
  ("Bass boost copy"); the built-in never changes. Editing one of the
  user's sends it at once. Keys: ← → pick a point, ↑ ↓ move it 1 dB
  (`PageKeys` `.eqPoint`/`.eqNudge`, only on that page; elsewhere ← →
  still change tab, so `.arrow` now reaches `PageKeys` first). Each
  mixer row has a menu: Same as all apps (default), Off, any preset but
  Flat (the same sound as Off), and Edit "<preset>" (`openEQ(preset:)`,
  slides to the page with it shown and a Back to the mixer,
  `eqFromMixer`). The mixer's rows: microphone, then speaker, then apps.
  **Core** (`core::eq`): ids are `[A-Za-z0-9_-]`, at most 40, never a
  built-in, `same`, `off` or `custom` (the shell makes `u-` + 20 hex);
  bands made 10 and clamped; names: control characters to spaces,
  sanitized, trimmed, at most 40 Unicode scalars (the shell cuts the same way, `EqLibrary.cut`; it counted characters, so a Thai name was cut differently), unique (case ignored, " 2" added); at
  most 100 presets (the first kept). A choice naming an unknown preset
  falls back: Off for All apps, Same for an app (then the app entry, at
  defaults, is dropped). **Migration** of the earlier settings: `eq.enabled`
  + `preset` become All apps = that preset (off stays off); Custom bands
  (or a preset this build never knew) become a preset "Custom"; an app's
  Custom bands a preset named after its bundle id (`com.spotify.client`
  → "Spotify", deduplicated "Spotify 2"); an app's `flat` becomes `off`;
  null becomes `same`. The old fields are read once and never written.
  **Audio**: `VolumeMixer.setLibrary` from every view model; each app's
  path takes the bands of what it resolves to (`bands(_:)`: all apps'
  for Same, none for Off, else the preset's), and a library change
  reloads every path (no remake). Off needs no tap: its processes are only
  left out of the global tap. A preset needs a per-app tap even at 100 %
  (`needsScale(ownEQ:)`), so the global tap never takes it twice. All apps
  Off and every app on Same or Off at 100 %, unmuted: nothing runs.
  **Up to 120 %, one slider column** (Dec 2026, the user's asks): an app's
  slider runs 0–120 % with a tick at 100 % (`MixerText.levelMax`; the core
  keeps `MIXER_MAX_LEVEL` = 120, a saved 150 loads as 120). The level →
  gain mapping is unchanged (squared: 1.44, about +3 dB at the top). 100 %
  still makes no tap; any other level does. The speaker and microphone
  stay 0–100 % (hardware volumes), drawn on the first 100/120 of the same
  column so 20 % sits at the same x on every row. Every row has the same
  slider width (`MixerText.sliderWidth`) and the same trailing room (EQ
  menu and Reset, kept empty where absent), so a long name is cut instead
  of narrowing its slider (`testEverySliderSitsInTheSameColumn`, a hosted
  window, `SliderFrames`).
  **Protection chain** (Dec 2026, `lneq.c`), in every LiteNotch path (the
  global EQ, each app's: gain ≠ 100 %, a preset, mute): EQ → gain and
  pre-gain → look-ahead true-peak limiter → soft clipper. Limiter:
  feed-forward, gain computed in dB (Giannoulis, Massberg & Reiss, JAES
  2012), ceiling −1 dBTP (EBU R 128, AES TD1008), 1.5 ms look-ahead in a
  preallocated ring (512 frames × 16 channels covers 192 kHz), linked (one
  gain for all channels); the target's sliding minimum over the look-ahead,
  an exponential ~100 ms release, then a box average over the look-ahead,
  so full reduction is reached exactly when the peak plays. Output is
  delayed by `lneq_latency` (look-ahead + 5; 77 frames, 1.6 ms, at 48 kHz).
  True peak per ITU-R BS.1770-5 Annex 2: 4× by a 49-tap Blackman-windowed
  sinc in 3 phases of 12 (designed once in `lneq_new`; phase 0 is the
  sample), detection only. Blocks whose sample peak is under −6 dBFS skip
  the oversampling (an inter-sample over is about 3 dB above the sample
  peak at worst for real signals, a sine at fs/4; 5 dB of margin). Then
  `lneq_soft_clip` as the backstop: unity for |x| ≤ 0.9, above it 0.9 +
  0.1·tanh((|x|−0.9)/0.1), bounded by 1, monotonic, NaN and inf to 0;
  in tests it never acts on the limiter's output (`lneq_clip_count`).
  Always on, whatever Match loudness says: it is speaker protection, and
  macOS itself only hard-clips at the device (MacBook speaker protection
  is Apple's own, out of the app's reach). Realtime: no allocation, lock
  or runtime call; the state is reset on the audio thread when a new rate
  arrives (`lneq_set_rate`, picked up at the next buffer); FTZ set for each
  buffer and put back (left on, it changed SwiftUI layout in a test calling the IOProc on the main thread); bands at 0 dB are skipped. Channels past 16 get the gain and
  clipper undelayed (shortcut, in the code). Cost (`LimiterTests
  .testWhatTheChainCosts`, release build, 48 kHz stereo, 512-frame blocks,
  Bass boost; "EQ only" still runs the delay line): before the
  optimizations EQ 56 ns/frame (0.27 % of a core), + true peak 78–80
  (0.38 %); after (identity bands skipped, quiet blocks not oversampled)
  EQ 25 ns/frame (0.12 %), + sample-peak limiter 26–27, + true peak 26
  quiet and 49 loud (0.23 %). vDSP was not needed. `EqualizerE2ETests` /
  `MixerE2ETests` (Dec 2026, one run, debug build, a quiet `afplay`, the
  whole test process): the global EQ 2.62 % without the limiter, 2.70 %
  with it; one app at 120 % with Bass boost 1.93 %; scaled to 50 % 1.07 %.
  **Silent apps** (Dec 2026): every app with a Core Audio process object is
  listed (`VolumeMixer.apps`), not only those playing, so Spotify can be set
  before Play. Playing, tapped or set apps sit above a "Show all (N silent)"
  fold (`shown`, `folded`, `showAll`, not saved), the rest below it, so the
  list stays short in the 220 pt panel; ↑ ↓ walk only the rows shown.
  **Microphone** (Dec 2026): after the output, a row for the default input
  device: its name, a slider (input-scope
  `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`) and a mute
  (input-scope `kAudioDevicePropertyMute`), Space on it mutes. A device
  whose volume macOS cannot set (`AudioObjectIsPropertySettable`; some USB
  and Bluetooth mics) shows no slider and says so; no input device, no
  row. A refused change says "Could not change the microphone." The
  default input device, its volume and mute join the same listeners
  (`watch`), no polling. Unit-tested with the fake; not tried in the
  running app or with a real mic.
  **Per-app volume** (Dec 2026): a slider per app (`VolumeMixer.setLevel`,
  `levels`, kept as Remembered per app above). Away from 100 % and not muted (`MixerText.needsScale`)
  the app gets a muted private tap like Mute's, added to a private
  aggregate device whose main sub-device is the current output
  (`CoreAudioMixer.scale`, tap drift-compensated); a C IOProc copies the
  tap's buffers to the output's times the gain (`MixerText.gain`: level
  squared, so the middle sounds about half as loud), reading the gain as a
  plain aligned Float through its client pointer: no allocation, lock or
  runtime call on the audio thread. Dragging only writes that Float
  (`setGain`). At 100 %, when muted (the mute tap replaces it, unmute brings
  it back at the level) or when the app quits, the tap, the aggregate and
  the IOProc go (`unscale`: stopped first, then the gain freed), so nothing
  runs for an app at full level. Remade on an output change or a new helper,
  like the mute tap; refused, the row says "Could not change the volume of
  …" with the same Open button. A scaled app stays listed while silent.
  Buffers are paired in order as Float32, so an output whose layout differs
  from the tap's stereo mix would not match (shortcut, in the code). The
  tap is the aggregate's last input buffer: an output device with input
  streams of its own (a headset's or USB interface's microphone) lists them
  first, and pairing from the first played the microphone (Dec 2026,
  `testTheTapIsTheLastInputBufferNotTheOutputDevicesMicrophone`).
  **A tap that hears nothing** (reported Dec 2026, "when I enable the
  equalizer the sound is gone", built-in speakers, every preset, Match
  loudness either way, and an app's volume too; the app had just been
  signed "LiteNotch Local", a new identity to TCC): without the system
  audio recording permission a tap gives only zeros while its mute still
  silences the apps, and no call fails. The IOProc now records whether the
  tap's input ever held a sample that is not 0 (`lneq_heard`; the input,
  so a mute at gain 0 still hears). 1 s after the EQ starts, or after an
  app's volume tap is made, a tap that heard nothing while something it
  taps plays (`kAudioProcessPropertyIsRunningOutput`) is undone and the
  page shows the permission message with Open (`Equalizer.checkHeard`,
  `VolumeMixer.checkHeard`). Not retried on its own: the EQ waits for its
  setting to change, an app for the user's next change to it. Mute taps
  are never judged (silent on purpose). Limits: a player that keeps its
  output running while sending digital silence for that second turns the
  EQ off with that message; the permission itself was not confirmed on the
  user's Mac (TCC.db is not readable). The offline chain was ruled out: a
  fresh `lneq` at 44.1/48/96 kHz, 1/2/8 channels, 512/4096 frames, with
  and without `lneq_set_rate`, plays at full level after its latency.
  Unit-tested with fakes; not tried in the running app.
  `MixerE2ETests` (skipped unless `LITENOTCH_MIXER_E2E=1`; needs the audio
  recording permission, plays a quiet tone) scales a real `afplay` to 50 %
  through `CoreAudioMixer`: Dec 2026, the test process's CPU 0.01 % before,
  1.42 % while scaled (debug build, so an upper bound). Not checked: that
  the sound really got quieter (no tap-free reading of the output).
  **Equalizer** (`Equalizer.swift`, `settings.eq`, Dec 2026): Utilities ›
  Equalizer, All apps Off by default; ten bands (32 Hz–16 kHz) of ±12 dB
  in whole dB (see EQ presets above; `schema.json` `eq` holds the measured
  limits). Audio: while All apps is on a preset with a band away from 0 dB
  (`EqLibrary.allBands`), one muted private global tap
  (`stereoGlobalTapButExcludeProcesses`) into a private aggregate on the
  output, whose IOProc is C (`macos/Sources/CAudioEQ/lneq.c`): ten RBJ
  peaking biquads (Q 1.41, transposed direct form II) per channel, state
  for 16 channels, after a static pre-gain (below), then the app's gain,
  then the limiter. **Pre-gain, "Match loudness"** (`eq.match_loudness`,
  on by default, a switch on the page): on, each preset is matched to
  Flat's loudness per ITU-R BS.1770-5 (Annex 1 K-weighting, its published
  48 kHz stage-1 shelf and stage-2 high-pass): pink noise (equal weight
  per point of a 400-point log grid, 20 Hz–20 kHz) through the preset's
  biquads, evaluated analytically, against the same without them;
  compensation −(L_eq − L_flat), clamped to −12…+6 dB
  (`EQMath.compensationDB`). Computed once per preset and rate, off the
  audio thread, so it cannot pump and costs nothing per sample; flowEQ
  meters BS.1770 loudness live before and after its EQ instead, which we
  chose not to do. Ten +6 dB bands give −7.2 dB (the overlapping peaks
  ripple above 6). Off: minus the largest boost, 0 with none (eqMac's
  "Peak Limiter"). Either way the limiter and soft clipper (Protection chain
  above) still run last, unconditionally: it is speaker protection, not a sound choice.
  Coefficients are computed in Swift (`EQMath.coefficients`) and
  handed over with `lneq_load`: two slots and an atomic index, no lock,
  allocation or runtime call on the audio thread (two loads within one
  buffer could rewrite the slot in use: one click at worst, a shortcut in
  the code). A new default output remakes it; a sample-rate change reloads
  the coefficients (listeners only while it runs). Off or flat: nothing
  exists. **With the mixer**: the EQ tap leaves out LiteNotch's own process
  (else it would tap its own output; no own process object, no start) and
  every process the mixer has a tap on (`VolumeMixer.onTaps`, restarting
  the EQ when that set changes). Tapping those again would play a scaled
  app twice and a muted one aloud. Instead an app with a tap of its own
  plays its EQ choice in that tap (see EQ presets and per-app EQ); a muted one is silent
  anyway. A restart that fails (the output gone, a refused tap) keeps the
  device listener, so the EQ comes back with the device; it used to stop
  listening first and stay off. The Overview has no card for it (eight fill it). Refused,
  the page says why with the mixer's Open button. `EqualizerE2ETests`
  (skipped unless `LITENOTCH_EQ_E2E=1`): Dec 2026, a quiet `afplay`, the
  test process's CPU 0.00 % before, 1.58–1.91 % with Loudness on (debug build,
  48 kHz). Not checked: that the sound really changes (nothing reads the
  output past the tap); not tried in the running app.
  **Listening ports** (`Ports.swift`): the TCP ports in LISTEN state of the
  user's own processes (lsof run unprivileged sees no others), with name,
  pid, port and whether only this Mac can reach it. `/usr/sbin/lsof -nP
  -iTCP -sTCP:LISTEN -F pcn`, fixed path and arguments, off the main
  thread, 5 s cap (`SystemMacProbe.output`); about 30 ms here, so libproc
  was not needed. Exit 1 with no output means nothing listens, not a
  failure. `PortsText.parse` is pure: v4 and v6 on one port are one row
  (local only if both are), names made visible (`MacText.visible`) and cut
  to 60, at most 200 rows. Read only when the overview or the page shows
  and on its Refresh button, never more than every 3 s
  (`MacStore.readPorts`), no timer, so no bench scenario. Nothing kills a
  process. The lists are pages themselves (title,
  total on the right, 36 pt rows on one tile); only Homebrew's list is a
  page of its own (`MacPage.brew`, back chevron, Esc). Before, summary
  tiles filled the 220 pt and each list opened as a page. Fixture `utilities` turns every part on; its
  readings in snapshots are `MacStore.sample()` (`StandInMacProbe`: nothing
  on this Mac is read, see Project site) and a stand-in audio
  system (`StandInAudio`); a `Menu` (the device pickers) draws as a
  placeholder there. Contents: the startup disk's free
  space, whether macOS has an update (`softwareupdate -l`, at most every
  6 h, 60 s cap; the button opens System Settings › Software Update; the
  line under it says "Checked 3h ago", worked out when drawn, with a
  Refresh button (hidden while reading) or Try again after a failure;
  `parseUpdates` matches `softwareupdate`'s English lines, which are fixed
  C strings in the binary and not in its localisation tables), what
  can be cleaned (`CacheSpot.all`: Xcode build data, Simulator
  caches, iOS device support, npm, Cargo and Gradle downloads; and
  `~/Library/Caches` one row per app, `AppCache` (Dec 2026, asked for so one
  app's cache can go alone): each folder one level inside it, a bundle-id name
  shown as the app LaunchServices finds for it (`MacProbe.appName`), a plain
  folder with exactly that app's name joining it (`Spotify` beside
  `com.spotify.client`; `Google/Chrome` is not guessed), anything else under its
  own name (`MacText.visible`); largest first, 30 rows of 1 MB or more, the
  rest summed in "N smaller" (`MacText.shownCaches`). Never listed or moved
  (`MacText.isCleanableCache`): `com.apple.*` and a few Apple services'
  folders (CloudKit, GeoServices, FamilyCircle, Metadata, PassKit, SiriTTS,
  com.crashreporter), since macOS keeps state there that is slow or risky to
  rebuild; LiteNotch's own (`dev.litenotch.app`); hidden names; links and
  loose files. An app's row waits while that app runs ("Quit Spotify first").
  Its Move to Trash moves the app's folders, never Caches itself, only names
  the scan found, checked again at the click. App icons are not shown (an
  icon read per row in `body` would need a cache); pip's, Homebrew's
  and Yarn's caches are rows there too, so they are not listed apart) with the Trash opened in Finder,
  and the five largest files over 100 MB in Downloads (Show in Finder; bidi and invisible
  characters in a name show as U+FFFD, `MacText.name`).
  The walks (`SystemMacProbe.size`, `bigFiles`, `buildFolders`) drain an
  autorelease pool per file: without it every file's URL and resource values
  stayed until the walk of `~/Library/Caches` ended, so showing the tab with
  the developer's real home peaked at 113-133 MB, again at each re-measure
  (Dec 2026, bench build with a copy of the real data dir). The open
  panel's own ~105 MB peak stayed (Liquid Glass, below).
  Chosen by persona review (Dec 2026) from eight candidates seen in other
  notch and utility apps (NotchNook, TopOff, ClearDisk, MacWrench): Homebrew
  updates (one persona of five, left out then and added later behind a
  switch), App Store updates (needs `mas`), a live
  CPU/memory monitor (all five against, and the CPU budget) and a file shelf
  were left out. Nothing is deleted: Move to Trash (two clicks,
  `ConfirmPill`) moves a cache's contents (the folder stays, an app may hold
  it open) or the file found by the scan; a folder reached through a link (itself or any
  folder under home on the way, checked right before listing) is never
  followed, links inside a cache are left, Xcode's three folders (build data, Simulator caches, device support) wait
  while Xcode runs (Simulator caches also while the Simulator does), and a path not
  from the fixed list or the scan is refused (`MacStore`, `MacTests` against
  a temp home). Sizes are read off the main thread when the tab opens, again
  only after 5 minutes; no timer. The Trash's own size is not shown (reading
  `~/.Trash` needs Full Disk Access). The shell does it all; the core keeps
  the choice. Unit tests and an off-screen render only; not yet used in the
  running app.
  **Homebrew** (`mac.brew`, off by default): the last section lists what
  `brew outdated --json=v2` reports (pinned formulae left out; names and
  versions sanitized, 50 rows), with Copy for the fixed text `brew upgrade`;
  nothing is ever upgraded. brew is run directly from `/opt/homebrew/bin` or
  `/usr/local/bin` (no `PATH` lookup, no shell of ours) with an environment
  built from scratch (system `PATH`, `HOME`, `HOMEBREW_NO_AUTO_UPDATE`,
  `_NO_ANALYTICS`, `_NO_ENV_HINTS`; nothing inherited), 20 s (output is
  capped as it is read, and a timeout or too much kills the child's whole
  process group, as for `softwareupdate` and `system_profiler`), when
  the tab opens and at most every 6 h; hidden when brew is not installed. It
  reads brew's cache, but it can reach the network (so Privacy's "Sent
  out" names formulae.brew.sh): with that cache missing or empty, brew
  downloads its package list from formulae.brew.sh even with auto-update off
  (`Homebrew::API.fetch_api_files!`). The list is only as new as the last
  `brew update`.
  **Battery health** (`mac.battery_health`, off by default): "Battery: 93 %
  capacity, 203 cycles" under the disk bar, no colour or advice; hidden
  without a battery. Read each time the tab opens. The percentage is macOS's
  own "Maximum Capacity" from `system_profiler SPPowerDataType -json` (about
  60 ms, 5 s cap), which matches System Settings; without it, IOKit's
  `NominalChargeCapacity` else `AppleRawMaxCapacity` over `DesignCapacity`
  (that alone read 91 % where macOS said 93 %). `CycleCount` comes from
  `AppleSmartBattery` (inside `BatteryData` on macOS 27, beside it before).
  Its `MaxCapacity` is not health: on Apple silicon it is always 100, the
  scale of `CurrentCapacity`. The real reads are not unit-tested.
  **Build folders** (`mac.build_folders`, off by default; `mac.build_root`,
  chosen with an `NSOpenPanel` from the tab; the app is not sandboxed, so the
  path alone is kept, and the core drops one that is not a clean absolute
  path): `node_modules` beside a `package.json`, `target` beside a
  `Cargo.toml`, `.build` beside a `Package.swift`, with sizes, the 20
  largest. Walked off the main thread when the tab opens (again after 5
  minutes, or at once for a new folder) and on Refresh; no timer. No links,
  no packages, no other hidden folders, nothing in `~/Library`, `/System`,
  `/Library` or `/Applications`, at most 6 levels, and nothing inside
  a found folder. Show and Move to Trash (two clicks), checked again at the
  click: still one of those folders, no link on the way down, and no agent
  session that has not ended working in it, above it or below it (compared
  without case; the row says so instead of the button). Unit tests against a
  temp tree and an off-screen render only; the folder picker over the notch
  panel has not been tried in the running app.
- **Screenshot shelf** (`clipboard.screenshots`, off by default, Settings ›
  General; 3 of 5 personas, Dec 2026): the newest screenshot or recording
  of the last 10 minutes sits at the top of the Clipboard tab (not the ⇧⌘V
  window) with Copy (picture + file), Show and drag out. `ScreenshotWatcher`
  watches the folder in `com.apple.screencapture location` (else Desktop)
  with a kernel vnode source, no polling; names must start `Screenshot`,
  `Screen Shot` or `Screen Recording` or carry macOS's `kMDItemIsScreenCapture` / `kMDItemIsScreenRecording` mark (any language). Anyone can put a file there under that name or
  mark, so only png, jpg, heic and tiff up to 50 MB (checked through a
  link) and `.mov` recordings are shown, the thumbnail decodes only those
  formats by content, and Copy puts the file's own bytes and URL on the
  pasteboard without decoding it. Reading
  the Desktop may make macOS ask once. Unit-tested; not yet tried in the
  running app.
- **Shelf** (`settings.shelf.enabled`, off by default, Settings ›
  Utilities › Show Shelf tab; the tab is last in the bar's order, so beside
  a hardware notch it is usually under "more"): files dragged onto the notch
  are kept at hand. All of it is the shell's (`FileShelf.swift`); the core
  keeps only the choice. A drag carrying file URLs over the shape
  (`NotchHostingView`'s dragging methods, `.fileURL` added to SwiftUI's own
  registered types) opens the panel on the Shelf (`PanelState.fileDragEntered`), which draws a still dashed drop zone ("Drop to add to Shelf", `ShelfDropZone`, `fileDragging`) until the drop or the drag leaves; no animation, so it costs nothing while held;
  a drop anywhere on the open panel adds them (`filesDropped`); text, web
  links and Home's tile drags go to SwiftUI as before; with the Shelf off a
  file drag is refused and nothing opens. A drag that leaves without
  dropping closes a panel it opened, as after a hover. **References, not
  copies**: each item is a bookmark plus the last known path in
  `<data dir>/shelf.json` (`FileShelfStore`), so a moved or renamed file is
  followed and its new path saved; a deleted one, or one in the Trash, shows
  as Missing until taken off. Copying was considered for files in temporary
  places and not done: the screenshot thumbnail and Photos hand over file
  promises, not URLs, and are not accepted at all; a file dropped from a
  temporary folder simply goes Missing when the system cleans it. The same
  file twice (any symlink to it, any spelling of the path) is one entry; at
  most `FileShelf.cap` = 50, the rest of a drop refused with a line saying
  so. A corrupt store file is an empty shelf, replaced at the next change.
  Remove and Clear (two-step) only take items off; nothing ever deletes,
  moves or copies a file. Tiles: the Finder icon, name, size (or Folder,
  App, Package, Missing); click picks one, ⌘ adds, ⇧ a range
  (`FileShelf.select`). AirDrop (`NSSharingService .sendViaAirDrop`),
  Share (`NSSharingServicePicker`) and Show in Finder take the selection,
  or every file when none is picked, never missing ones, and are disabled
  when that is nothing. Dragging a tile out starts an AppKit dragging
  session with every picked file (SwiftUI's `onDrag` carries one). Keys
  (`PageKeys`): ↑ ↓ walk the tiles, Return opens, ⌫ ⌫ takes one off. No
  network code of LiteNotch's own. No count in the closed notch: the
  shelf is not something running with a deadline like the rest of
  `LIVE_ORDER`, and a static count would hold the closed notch open for as
  long as files sit there. No steady work, so no bench scenario.
- **Clipboard files**: copied images (`img-*`) and the formatting of rich
  text (`rich-*`, RTF or HTML) are saved in `<data dir>/clips`, named by a
  hash of their content. The runtime deletes any such file the history no
  longer refers to (`Core::clip_file_paths`). Copying a rich item back
  writes the text plus its formatting; `clip_copy_plain` writes text only.
- **Clipboard shortcut** (`clipboard.shortcut`, off by default since it
  takes the keys from every app; `clipboard.shortcut_key`, default
  `shift+cmd+v`, Settings › Keyboard with a key recorder): like
  Windows' Win+V. `ClipboardPopupController` (`ClipboardHotKey.swift`)
  registers a Carbon hot key (no permission) and shows `ClipboardPopupView`
  in a non-activating borderless panel at the pointer, so the app in front
  stays in front. The window is the Clipboard tab itself (`ClipboardTab` with
  `afterCopy`, its own `PanelState`), so search, colours, pin, plain text,
  preview and delete all work there; its search is the tab's (`clip_query`),
  shared with the notch's tab. Type to filter, ↑ ↓, Return or a click picks:
  `clip_copy`, then, only with the Accessibility permission, a posted ⌘V
  after 0.2 s (the core writes the pasteboard on its own thread). Without
  it the item is only copied, and the window says so under the list
  (`PasteHint`, its Open button goes to the Accessibility settings); the
  permission is read once, each time the window is shown. The core accepts a key only as modifiers out
  of ctrl/opt/shift/cmd (one besides shift) plus a letter or digit
  (`clipboard::normalize_shortcut`), else the default. Unit tests and an
  off-screen render only; the hot key, the panel and the paste have not been
  tried in the running app.
  **Return opened the colour picker** (reported Dec 2026, ⇧⌘V ↓ Return
  over images from Discord; a `#26272D` from Discord in the history is the
  picker's result): when the search did not hold the focus, ↓ moved
  SwiftUI's focus to the first `.keyFocus` control, the eyedropper, and
  Return pressed it. Reproduced in a test only by keeping the search
  from taking the focus; why it lost it in the running app is not known.
  Now the window sets `\.panelKeysOff` (no control takes the focus there)
  and `KeyPanel.keyDown` gives a key nothing took back to the search, so
  ↓ and Return pick wherever the focus was
  (`testDownAndReturnWithTheFocusOffTheSearchPastesNotThePicker`). Tab no
  longer walks the window's buttons. Not yet tried in the running app.
  The window is drawn like the open panel (Dec 2026, it was always dark
  and solid): the theme, the accent and Solid or Liquid Glass, through the
  panel's own `PanelFill` and `Theme.scheme`. Off-screen render only.
- **Panel shortcut** (`general.panel_shortcut`, off by default, Settings ›
  Keyboard; `panel_shortcut_key`, default `ctrl+opt+n`; 5 of 5 personas, Dec
  2026, the PM on a no-notch Air had no hover target): a Carbon hot key
  (`PanelHotKeyController`, no permission) opens or closes the first panel
  (built-in or main display). Both LiteNotch hot keys share one signature
  and each handler answers only its own id (`HotKeyID`); before, the
  clipboard handler took every hot-key event. The core cleans the keys like
  the clipboard's and refuses the clipboard's own keys (one of the two
  would not register). Unit tests only; not pressed in the running app.
  A kind filter (All / Text / Files / Image, `ClipFilter`; the core's only
  kinds) sits beside the search, on its own row in the narrower shortcut
  window. Shell only, not saved, and it filters the 60 newest matches the
  view model carries. Not tried in the running app.
- **Click targets**: each notification in the view carries `open`
  (`notify::OpenTarget`): another app by bundle id or name, or a tab and
  pane. The core picks it from the source (`Core::open_target`). Agent
  notifications and session rows open the session's terminal, whose bundle
  id the CLI adds to each hook payload as `litenotch_app` (from
  `__CFBundleIdentifier`). Other apps' banners get a unique group starting
  with NUL, which the socket path strips, so nothing else can pose as one.
  The CLI also adds the session's terminal device as `litenotch_tty`
  (`ttys003`; its own or the nearest ancestor's, from `proc_pidinfo`), and
  the target carries it as `tty`. For Terminal and iTerm2 the shell asks the
  app, by AppleScript through `osascript`, to raise the window and tab on
  that device (`TerminalWindow.swift`); macOS asks the user once whether
  LiteNotch may control the terminal. Other terminals have no such
  interface: there, and whenever the script fails or is not allowed, only
  the app is activated.
- **Launch at login** (Settings › General, `LoginItem.swift`): the shell only,
  through `SMAppService.mainApp`; the core and saved settings know nothing
  of it, because the user can also change it in System Settings › Login
  Items and macOS is the one source of truth. `AppModel.launchAtLogin` is
  re-read whenever the row appears, and a failed register shows what the
  system really reports. Off by default and never registered by the app on
  its own (a benchmark run cannot enrol anything). `requiresApproval`
  shows an Open button for Login Items. macOS may refuse a copy outside
  /Applications (`.notFound`); not yet tried with a real login, and it is
  tied to the app's path, so a Homebrew upgrade that replaces the bundle
  in place keeps it.
- **Accessibility and ad-hoc signing**: an ad-hoc signed app's identity is
  its cdhash, so every rebuild loses the Accessibility permission even
  though System Settings still shows it on. "Reset and ask again" runs
  `tccutil reset Accessibility dev.litenotch.app` and asks again.
- **Usage history**: the transcript scanner reads the last 30 days of
  session transcripts off the core thread and passes only compact
  `UsageRecord`s (a transcript line can be hundreds of kilobytes), in
  batches of 4096 (`BATCH` in `runtime.rs`): going from 7 to 30 days with one
  `Vec` of the month's records left the process about 4 MB larger (freed but
  dirty malloc pages; measured with bench.sh, which reads the developer's
  real transcripts, 1.35 GB here). The core
  keeps per-day totals, today's totals by model and project, and writes the
  one-sentence summary (`usage::Usage::snapshot`). "Tokens" there means
  input + output; cache tokens are tracked separately in `today`.
  The scanner also reads Codex's session logs (`token_count` events,
  `parse_codex_record`: a running total that did not grow is a repeat and
  skipped; OpenAI counts cached input inside `input_tokens`, so it is moved
  to `cache_read`) and Antigravity's transcripts
  (`brain/<id>/.system_generated/logs/transcript_full.jsonl`, `source: MODEL`
  lines, `parse_antigravity_record`; undocumented, found in 2.37). Each
  `UsageRecord` carries its `agent`; each day of `week` splits tokens and an
  estimated cost by agent (`DayUsage.agents`, `cost_micros`), and models and
  projects carry cost too. Cost is tokens times the API list price
  (`usage::PRICES`, first prefix match, dollars per million tokens, so the
  product is micro-dollars; no fast-mode or long-context surcharge).
  Antigravity's Gemini names carry an effort suffix (`gemini-4-hydrogen-xhigh`)
  and match by prefix; their prices (Dec 2026) are from Google's pricing
  page and secondary sources that partly disagree. Before they were added,
  most Antigravity spend showed as $0.
  The idea and the prices come from vorssaint-utils (GPL, nothing copied;
  prices are from Anthropic's and OpenAI's pricing pages, Nov 2026).
  Agents › Usage shows one section at a time (the user's choice, Dec 2026,
  from a demo they reviewed; both side by side felt too crowded to all five
  persona reviewers): a Now | 7 days | 30 days switch in the tab's header
  (`PanelState.usagePeriod`). Now is today's tokens and estimated cost,
  then every limit in one grid, an agent (or Antigravity group) per row with
  its 5-hour and 7-day window ("42% used", reset time, the bar with the
  reset line). 7 and 30 days are one view (Dec 2026: the owner found three stacked
  switches, captions under them and repeated totals confusing): a line with
  the period's tokens and "≈" estimated cost (the only place it is called an
  estimate, in that figure's tooltip and hint) and the chart's legend, which
  is also the split by agent (hover or click one to dim the others); a bar a
  day by cost, by tokens when no price is known (`WeekChart`, 30 bars dated
  every seventh day back from today, `WeekChart.label`; hovering a bar puts
  its day in the line above); then one list, Projects | Models as plain
  words (`TextSwitch`, `UsageGroup`, `PanelState.usageGroup`, not saved),
  most expensive first (`UsagePane.rows`), with no total row. Checked with
  tests and snapshots only; hover and click not tried in the running app.
  A cost-per-1M-tokens
  column was left out: two of five reviewers did not understand it. The
  core keeps 30 days (`HISTORY_DAYS`; `week` is the last `WEEK_DAYS` = 7,
  `month` all 30 and empty when none has any use, so an idle view model
  stays small; `month_models` / `month_projects`; at most `TOP_NAMES` = 8
  names each). Costs show in dollars or baht (`agent.currency`,
  `agent.thb_per_usd`, the user's own rate, 10 to 100, default 33; no rate
  is fetched, Settings › Agents › Show cost in). Per-session lists were not
  built: the project and model lists already say where the use went. Now's
  "Today" is zero once the last listed day is 24 h old (`UsagePane.today`),
  so an idle core cannot show yesterday's figure as today's. If `month`
  were missing while the week has use, 30 days shows the week and says so
  (`UsagePane.shown`; this core always sends both together).
  Checked with snapshots only, not yet in the running app with real
  Codex/Antigravity logs.
  Codex's limits (`usage.codex`, `AgentLimits`) come from its own session
  logs (`<CODEX_HOME>/sessions/YYYY/MM/DD/rollout-*.jsonl`, the last
  `token_count` event with `rate_limits`), read on the same thread at the
  same moments as the transcripts (`CodexLimitsReader`: the tail of the
  newest log, older ones when it has none, never again while the newest is
  unchanged). That format is internal to Codex, like Claude Code's
  transcripts. Antigravity's limits (`usage.antigravity`, `agent.antigravity_usage`,
  set by its Connect) come from its own `language_server` on this Mac:
  `AntigravityQuota.swift` takes the `~/.gemini/antigravity/daemon/hub_*.json`
  whose pid is alive (stale files stay behind; reading one was the first
  failure), POSTs `RetrieveUserQuotaSummary` to `127.0.0.1:<httpPort>` with
  its `csrfToken` and sends only the body (`antigravity_quota`); the token
  is never stored or sent on, and `GetUserStatus` (name, email, plan) is never
  called. Read when Antigravity comes to the front, on Connect and when
  Agents › Usage opens, at most once a minute. The answer has model groups
  ("Gemini", "Claude and GPT"), each with a 5-hour and a weekly window
  (`usage::parse_antigravity_quota`); Agents › Usage and Settings › Agents
  show every group. The closed notch shows both: one gauge per group,
  first left and second right (`LimitGauge.mark` "G" / "C" in the ring
  instead of "5" / "W"; `UsageGauge.sides`), each its window nearest the
  limit (a window past its reset counts as unused). Showing only the
  closest group was the first version; the user wanted both in sight.
  Antigravity reports what is left (`remainingFraction`); the core turns it
  into use (`used_pct` = 100 − left) and every view shows use, as for
  Claude and Codex, so the meaning never changes between agents. Showing
  what is left, as Antigravity's own app does, was tried and dropped: the
  user preferred one meaning everywhere.
  **Subagents**: each Antigravity subagent is a conversation of its own
  (`brain/<parent>/.system_generated/subagents/<id>.json`); the CLI finds
  the parent next to the folder the payload names (`antigravity_parent`, a
  directory listing, no file read) and sets `litenotch_parent` (dropped
  from incoming payloads first). The connector then counts the subagent's
  tool calls under the parent and ignores its start, model calls and stop,
  which had shown as "finished" while the parent still worked.
  Approvals name the agent from the session id (`ApprovalPresentation
  .agentName`; they all said "Claude Code") and say "Antigravity" where
  others say "terminal"; `run_command`'s `CommandLine` is shown first like
  Bash's `command`.
  **Turbo**: Antigravity's permission preset (`GetPermissionSettings`,
  `globalPreset`, read with the quota and once 2 s after start) is sent as
  `antigravity_permissions`; on `AGENT_PERMISSION_PRESET_TURBO` it runs every
  command unasked, so the core turns its `PermissionRequest` back into
  activity (`Core::hook`): answered at once, no dot. Request review, Auto,
  the others and an unread preset are held as before (under Auto Antigravity
  decides per command, which cannot be seen from outside). Reported: on
  Turbo every command waited in the notch. Undocumented; found by
  asking the running app (Dec 2026, Antigravity 2.37). Gemini CLI keeps no
  limits on disk and asking would be a second outgoing request. The Agents tab names each session's
  agent from its id prefix (`Format.agentName`).
- **Usage gauges** (`agent.usage_gauges`, off by default, Settings ›
  Agents › Limits in the notch: Off / Ring / Bar; proof of concept): the
  shell reports the frontmost app's bundle id (`front_app`, on
  `didActivateApplicationNotification` in `AgentAttentionObserver`, never
  polled; kept in memory only). `Core::gauge_agent` picks whose limits to
  show: Claude for Claude Desktop (`CLAUDE_APPS`), Codex for OpenAI's app
  (`CODEX_APPS`, only with `codex_usage`), and for any other app the agent
  of its most recent session (`litenotch_app`); a terminal or editor
  with no session heard from there shows none. It used to fall back to
  Claude for a known terminal (`TERMINAL_APPS`, still mirrored in the
  shell for the login reading, checked by `ParityTests`), which put
  Claude's gauges over every terminal (reported Dec 2026). In a terminal
  the gauges also follow the front tab: for Terminal and iTerm2 the shell
  asks which tab is in front (`AgentAttentionObserver.askFrontTab`, the
  same script and no-prompt check as `agent_seen`, only while a live
  session there has a device) and resends `front_app` with its `tty`
  (`ttys` + 1–4 digits, checked in shell and core); the core then counts
  only a live session on that tab, so a plain shell tab beside a Claude
  tab shows the normal notch. Asked again when the app comes forward and
  when sessions start or end, never on a timer. Where the tab cannot be
  told (another terminal, control not yet allowed) the app-level rule
  stays. Switching tabs inside a terminal already in front is not noticed
  (the same limit as `agent_seen`). VS Code (`EditorWindow.apps`, plain
  and Insiders) has no tab or device to ask, so only when Accessibility is
  already allowed (`AXIsProcessTrusted`, never asked) the shell reads its
  focused window's title, finds the folder name a live VS Code session's
  `project` (the cwd's last component) appears as between separators
  (`EditorWindow.folder`: ` — `, ` - `, ` | `, … and the `●` dirty marker;
  a `[SSH: box]`, `[Dev Container: …]` or ` (Workspace)` suffix is dropped,
  and a name with a separator in it, `my - app`, matches as a whole,
  longest first)
  and resends `front_app` with `window` (that name, or `""` for a window
  with none of them). The core drops a window over 60 chars or with
  control, bidi or invisible characters (then the app rule applies), keeps
  it in memory only, and counts only sessions whose `project` equals it;
  `""` shows the normal notch. A heuristic: two windows on folders of the
  same name both match, and a custom title that leaves the folder out
  shows no gauges. Read on activation and when sessions change; switching
  VS Code windows while it stays in front is not noticed (no AX observer,
  no polling). The closed notch then
  shows `ActivityKind::Usage` alone: two gauges, the short window left and
  the long one right (`UsageGauge.swift`), a ring with the percentage or a
  bar (`gauge_style`), each marked with its window (`UsageGauge.mark`:
  "5" inside the ring or before the bar for the five-hour window, "W" for
  the weekly one; two equal rings did not say which was which; the reset
  line was shortened to stay on the ring), coloured by `gauge_colors`: the accent, red from
  90 % (default), or by usage: green while the fill is behind the reset
  line, orange past it, red when full (`UsageGauge.usageTint`; the closed
  notch only, the panel's bars keep their own colours; a line under the
  percent or around the bar only at a real warning, 100 % by usage or 90 %
  with the accent: being ahead of pace was marked too and was dropped, Dec
  2026, the colour already says it), each with a line for how
  far the window is toward its reset, moved once a minute. It ranks after
  a meeting or an event about to start, before everything else (a running
  timer included: that is why it is off by default), is never the second
  place, and keeps the notch open under Shrink Always.
  Gemini.app (`com.google.GeminiMacOS`) shows none: it once showed
  Antigravity's Gemini group as a stand-in, but the Gemini app has its own
  quota pool, so those bars were not its usage (removed Dec 2026). Its own
  quota is only behind gemini.google.com's undocumented web calls with a
  Google sign-in; not built. It is not in
  `notch.order`. No limits known, no gauges.
  **One display only** (Dec 2026, reported: the gauges showed on every
  display while Claude was in front on one): with gauges in `compact` the
  core also sends `compact_elsewhere`, the ranking without them; the
  panel controller marks the display under the centre of the front app's
  frontmost normal window (`FrontDisplay`, `CGWindowListCopyWindowInfo`
  bounds, no permission; read 0.15 s after each app switch, on rebuilds,
  and when the gauges appear), and every other display's `PanelState.view`
  swaps in `compact_elsewhere`. No window found: the primary display only.
  A window dragged to another display without switching apps is not
  noticed until the next switch. Unit-tested; not yet seen on two real
  displays.
  The core wakes once at each shown window's reset (`usage_wake` in
  `next_deadline`), so the gauge drops to 0 % then with no new reading;
  without it a 97 % ring stayed until something else redrew (0.2.9 audit).
  A window already past its reset gives way to a later source that has
  the new one (`terminal_windows`).
- **Where the numbers come from**: each source belongs to one account and
  never lends numbers to another. A terminal: its status line and the
  Claude Code login reading, a login reading from the last 10 minutes
  first, the status line filling its gaps (idle sessions re-send old
  numbers). Claude Desktop: its own sign-in, then its own status line (the
  CLI marks each status line `litenotch_source` from
  `CLAUDE_CODE_ENTRYPOINT`; the desktop app runs none today). Codex: its
  session log, read again when Codex comes to the front. Claude Code leaves
  a status line window out once its `resets_at` passes; `Usage::on_statusline`
  keeps it as 0 % with the next reset unknown. `usage::parse_claude_web`
  reads both servers' answers: `five_hour` / `seven_day` (`utilization`,
  `resets_at`) or the newer `limits[]` rows (`kind` `session` / `weekly_all`,
  `percent`); a window with no figure is 0 % (not started). Readings are in
  memory only. Agents › Usage shows Claude Code, Claude Desktop and Codex.
- **Settings › Agents is one list** (`AgentSettings.swift`, `AgentList`):
  one row per agent with what it gives, its limit bars once read, and one
  button. Connect sets up everything the agent can give and Disconnect
  takes it all away: Claude Code = hooks + status line + the login reading
  (`oauth_usage`, so Connect also means a Keychain read and requests to
  api.anthropic.com); Claude Desktop = web account `claude-app` (limits
  only; its sessions come through Claude Code's hooks); Codex = connector
  + `codex_usage` (tagged Beta); Antigravity = activity, terminal-command approvals and limits per model group
  ("keeps no limits"). One button per agent (the user's choice, Dec 2026, confirmed by three
  persona reviewers): an agent connected before limits existed says so
  (`AgentsText.olderConnection`) and its one button reads Add limits instead
  of Connect (a caption telling the user to Connect again, beside a Connect
  button, was harder to follow), and the Keychain question still comes only
  from a click. Claude Code and Claude Desktop say "macOS asks for the Keychain"
  in their line before connecting and carry an info button that says what
  allowing it means (`AccountsText.permission`). A connected Claude Code,
  Codex or Antigravity with no session in the list reads "Connected · start
  a new <agent> session" (`AccountsText.connected`): a session already
  running at Connect does not report, so "sessions, approvals, limits" over
  an empty list looked broken. It returns after the last session leaves the
  list (tested and snapshots only). Antigravity's per-group
  bars are on Agents › Usage only (they were shown twice). Below the list: Limits in
  the notch, the usage alert, agent activity, and the approval wait.
- **Claude Desktop's sign-in** (`ClaudeAppSignIn.swift`; the only web
  account the shell can read, id `claude-app` in `agent.web_accounts`): at
  each reading the shell decrypts Claude Desktop's own `sessionKey` and
  `lastActiveOrg` cookies from `~/Library/Application Support/Claude/Cookies`
  (Chromium: `v10`, AES-128-CBC, key PBKDF2-SHA1 of the Keychain item
  `Claude Safe Storage` read with `/usr/bin/security`, salt `saltysalt`,
  1003 rounds; database version 24+ prefixes 32 bytes of domain hash),
  read-only (`immutable=1`, so a write in progress may give the previous
  key), and asks `claude.ai/api/organizations/{lastActiveOrg}/usage`, else
  each organization in turn (`ClaudeWeb.fetch`: ephemeral `URLSession`, no
  cookie store, HTTPS, claude.ai only, 64 KB cap). Only the body reaches the
  core (`claude_web_usage`). Read when Claude Desktop comes to the front, at
  start, on Connect and on Refresh, at most once a minute; never on a timer.
  Undocumented, so it may break.
- **Claude Code login reading** (`agent.oauth_usage`, `ClaudeCodeLogin`):
  the shell reads Claude Code's token from Keychain item `Claude
  Code-credentials` with `/usr/bin/security`, calls
  `api.anthropic.com/api/oauth/usage` (`anthropic-beta: oauth-2025-04-20`)
  and sends only the body (`claude_oauth_usage`). Never renews the token
  (refresh tokens are single-use; renewing would sign Claude Code out); an
  expired one waits for Claude Code. When a terminal running Claude Code
  comes to the front, when Agents › Usage opens, and on Connect, unless the
  status line has a current reading from the last 3 minutes; at most every
  3 minutes; after a 429 at least 5 minutes, doubling to 30, whatever
  `Retry-After` says. Undocumented, so it may break.
- **Both requests** refuse redirects (`NoRedirects`), so a key never follows
  one to another host. When the Keychain cannot be read (a Deny, which macOS
  does not remember for `security`, or nothing signed in), automatic
  readings stop until the user presses Connect or Refresh, so
  macOS does not ask on every app switch.
- **Lid choice and battery limit** (`caffeine::CaffeineConfig`): `lid_closed`
  is a saved setting, not an action. Turning keep awake on (`activate` from off)
  brings the lid with it when it is set (`apply_lid`), turning it off takes
  both away, and changing the choice while keep awake is on applies at once;
  while it is off, changing it only saves it. Picking another duration is not
  turning it on, so it never asks for the password again. One
  `battery_floor_pct` covers every mode (0 = no limit); there is no lid-only
  limit and no AC-only switch (settings saved with `lid_battery_floor_pct` or
  `lid_requires_ac` still load, the keys are ignored). The `caffeine_lid`
  command sets the choice. A failed or cancelled password prompt (`LidResult { ok: false }`
  while pending) turns the saved choice off too, so the switch does not stay
  on (reported Dec 2026). The two modes are labelled System and screen
  (`display`) and System only (`system`), each with a hover explanation
  (`SegmentedPill.helps`); they said Mac and screen / Mac only before.
- **Closed-lid keep-awake** needs root (`pmset -a disablesleep 1`). One admin
  prompt per run of LiteNotch starts a root shell loop, the helper, which
  sets the flag and then sleeps in `read` on a named pipe that LiteNotch
  holds open. A line `0` restores sleep and `1` disables it again, so
  turning the mode off and on asks for no second password. The helper
  restores sleep and exits when the pipe closes (LiteNotch quit or crashed:
  at once), when the LiteNotch process (pid + start time) is gone (checked
  every 30 s, for the case of something else holding the pipe), after
  25 h 10 min in one stretch with sleep disabled (measured on the shell's
  clock from the last off-to-on change, so repeating `1` does not stretch
  it), or when it reads anything but `0` or `1`. It opens the pipe before
  it first sets the flag, so a failure there changes nothing. The core
  ends the mode itself after `caffeine.lid_limit_hours` (Settings ›
  Keep awake › Lid mode ends after: 4, 8, 12 default, 24 h; core keeps
  1 to `LID_MAX_HOURS` = 24) with the lid shut or nobody at the Mac, with a
  notification. The count starts over when the lid closes or opens, and
  while it is open an hourly check (`Caffeine::on_idle`, the same one idle
  reading as the break check, through `Core::wants_idle`) restarts it from
  the last keyboard or mouse use if that was within the hour; with nobody
  there (screen asleep) it runs on. Opening and each successful check send
  the helper `0` then `1`, which restarts its backstop (repeating `1` alone
  still does not); closing does not, since off then on with the lid shut
  could let the Mac sleep in between, so the core also ends the mode 25 h
  after the helper's last restart (`HELPER_SPAN_MS`), before the helper's
  25 h 10 min (`MAX_MINUTES`). "Never" is not offered: the helper needs a
  fixed cap, set once per password. Reported Dec 2026: the cap was 12 h
  from turning the mode on, so a day of opening and closing the lid ended
  it and the next close slept the Mac. Only with no external display
  (otherwise the lid is never counted as shut). Unit-tested, not yet seen with a real lid. In normal use the helper's cap never fires and the
  helper stays for the next enable. If the helper is gone anyway, two
  things notice: closing the lid (the runtime checks the flag once, then
  `Input::LidLost` ends the mode with a notification), and the next enable
  (the flag does not change within 2 s, so it asks for the password
  again). The pipe is in the user's private temp
  dir with a fresh name per helper, and the value to restore is read once
  per process; both matter (see the comments in `crates/platform/src/lid.rs`).
  **Leak after a restart** (reported Dec 2026: `SleepDisabled 1` after a
  reboot with LiteNotch not running; not proven LiteNotch set it, another
  tool on that Mac can too). The helper had no trap, so the SIGTERM of a
  shutdown killed it with sleep disabled, and the flag is saved across
  reboots; worse, the next run read 1 as the value to restore and kept it.
  Now the helper traps TERM and HUP and restores. For what no trap catches
  (SIGKILL, power loss) LiteNotch writes `lid-sleep-marker` in its data
  dir before asking for sleep to be disabled (previous value, time, pid;
  parsed strictly, four fixed lines), removes it once the flag is back
  (mode off, quit) or when the prompt fails, and the value to restore is
  `pmset -g`'s flag, lowered to 0 by a leftover marker that says 0 but never
  raised by one (`lid::original`: a forged `previous 1` cannot keep the Mac
  awake afterwards; review, Dec 2026). At launch `lid::check_stale`:
  no marker, or the marker's process alive, or the flag unreadable: nothing;
  a marker set before the last boot (`kern.boottime`) or whose pid now
  belongs to a process started after it counts as dead (`kill(pid, 0)`
  alone trusted a reused pid, so the restore was never offered);
  flag 0, a marker that says the flag was 1 before, or a corrupt file: the
  marker is removed silently; flag 1 and previous 0: the runtime posts a
  High notice "Your Mac cannot sleep" whose banner has Restore
  (`BannerAction::RestoreSleep` → `restore_sleep`). Only that click asks for
  the password, running the fixed text `/usr/bin/pmset -a disablesleep 0`
  after checking the marker again (an unreadable flag is reported as a
  failure, never as "Sleep restored", `restore_wanted`); nothing from the marker reaches a
  command. Missed banner: it is offered again at the next launch (the
  inbox has no button). Limit: a marker left by a quit that could not wait
  for the flag, followed by another tool setting it to 1, is offered too.

- **Direction B on every panel page** (Dec 2026, phase 5): the shared
  components and the remaining pages draw from `NB` (tiles #1c1c1e radius
  16, controls #2c2c2e, buttons 8 pt squircles, the Timer/Meeting hero 30
  semibold). Visual only; checked with `LiteNotchSnapshot` renders dark and
  light, not yet in the running app. The closed notch and toasts were left
  alone (Attached beside a notch must stay pixel-identical). Not done: the
  type scale (body 12, title 13.5 kept, since 13/15 would push pages past
  220 pt), and Agents › Usage still has two segmented switches.

## Project site

`docs/index.html` (+ `styles.css`) is the project site, served from `docs/`.
Its previews are the README's GIFs; `scripts/previews.sh` also writes a
`<name>-island.gif` of each (Island, no notch), and the page picks one from
the screen's shape (a notched MacBook is about 0.648 as tall as wide) with a
Notch / No notch switch that is remembered. The previews are drawn in Liquid
Glass (Dec 2026): `PreviewRenderer` sets the material to glass and
`SnapshotRenderer.write(liveGlass:)` hosts each frame in a window past the
edge of the displays and captures it (`WindowShot`, the `CardShots` trick),
since `ImageRenderer` draws no glass; without macOS 26 they come out Solid.
The closed notch beside a camera stays black, as in the app. A capture now
and then catches the glass still settling, so a GIF can come out several MB
(once 6.6 MB against 0.34 MB); render again when one is over about 1.5 MB.
Scenes for Wellness, Utilities (stand-in readings) and the Shelf were added
then; Notes has none (it needs Apple Notes), nor do keyboard and swipes.
**All media of the app come from the app's own views; only the surrounding
frame is drawn** (the user's rule, Dec 2026). The README GIFs, the social
card and the video show the panel, the notch, the tab bar, icons and cards
only as the app renders them: live glass captured from a window
(`WindowShot`, `CardShots`, appearance from the theme) or `ImageRenderer`
where there is no glass, composited as-is. HTML, canvas and film.js may draw
only what is not the app: background, wallpaper, headline and tagline,
badges, captions, the MacBook frame and its camera housing.
**Dark previews showed light glass** (reported Dec 2026): `WindowShot`'s
window had no `appearance`, and glass reads the window's NSAppearance, not
SwiftUI's colorScheme, so it followed the system's setting. The window now
takes the theme as the panel does (`WindowShot.window`, tested in
`PreviewDataTests`); System draws dark there. **Stand-in data only**: the
Utilities scene once showed this Mac's own disk (58 of 494 GB), 25
listening ports, Downloads and "Updates … Checking", because
`MacStore.sample()` set stand-ins but kept the real probe, and the tab's
`.task` refreshed from it while the window was captured. Every Utilities
store in previews, snapshots, the card and the video now comes from
`SnapshotRenderer.standInUtilities` (`StandInMacProbe`, `StandInAudio`,
`StandInMixer`, `StandInEqualizer`), settled (each reading dated, so no
"Checking"); `PreviewDataTests` checks that a forced refresh reads only
those. Never give a preview path a real reader.
**Previews looked lighter and purpler than the app** (reported Dec 2026,
against a screenshot of the running app): two causes. The capture window
was an inactive window, and Liquid Glass draws inactive grey frost there;
the open panel claims the active look (`NotchPanel._hasActiveAppearance`),
so `WindowShot.window` is now a `ShotWindow` that claims it too while it
can never become key or main (`PreviewDataTests`). And the backdrop was a
light lilac gradient that the glass blurred into the panel; it is now a
dark desktop (`PreviewRenderer.backdrop`). The selected tab's solid
`NB.control` pill read as a hard box on the light glass; on dark glass it
is the subtle grey the app shows. The tab bar differs from a user's on
purpose: the fixtures keep Calendar off (its default), so Utilities sits
in the bar and the grid holds the rest; with Calendar on, Utilities moves
into the grid. Checked by side-by-side frames, not in the running app. A capture of the wrong
size or none is asked again (a short frame once ended a GIF early, and one
of 680 x 321 slipped in), and a frame still missing fails the render.
An interactive demo
(`demo.html`) was built and not published (Dec 2026): it did not work well
enough. Checked in Chrome at 1512 px and in a 390 px frame; previews sit two to a row (three made the panel text unreadable), and on phones say they enlarge on tap.

**Launch video** (Dec 2026): the README's poster links to
`docs/video/litenotch.mp4` on the project site, because GitHub does not play a
video file from the repository inside a README. The skill
`.claude/skills/marketing-video` holds its whole source and begins with
`scan.sh`, which lists what changed since the release named by `VERSION` in
`film.js`, so a new video is not made from old news. The hooks the video needs in
the views are a patch applied in a throwaway worktree, not app code: shipping
them would put marketing switches in the drawing path. The price is that the
patch must be refreshed when those lines move. Full-quality files are not
committed; each web copy adds about 8 MB to history. `run.mjs` lets the
page load nothing but its own local server. **Redone for 0.3.0-beta** (Dec
2026): 88.5 s instead of 50 (the user wanted almost every feature shown), with
20 feature beats of 2–3 s in chapters between the approvals and the "NEW IN"
scene, then the idle figures (12 MB, 0.00 % CPU, CI run 52257187233) and the
install command. The 0.2.13-beta video imitated the app in film.js (painted
Liquid Glass over a blurred wallpaper, the notch's shape morphing between
states with its own fills, redrawn equaliser bars and water wave, glass slabs
under carousel cards); all of that is gone. Every layer is now the app's own:
`ImageRenderer` where there is no glass; live glass from a window past the
screen's edge (`WindowShot.window`, dark appearance) over the film's own
wallpaper slice, so the capture sits in register on the MacBook's screen; the
equaliser and the wave as 60 frames at 30 fps from that live window; the
feature beats from `PreviewRenderer.scenes` (the README previews' shots) plus
a few extra shots. Changes of state are cross-fades or wipes between captures.
film.js draws only the frame (room, MacBook, camera housing, wallpaper,
terminals, captions, tiles). `ImageRenderer` draws AppKit menus and sliders as
yellow blocks, so the Utilities layers are window captures. The skill's table
says where each layer comes from. Checked by frames extracted from the render,
not by watching it with sound.

**Social preview** (Dec 2026): `assets/social-preview.png`, the card GitHub
shows for a shared link, is drawn by the launch video's page (`make.sh
<dir> layers`, then `card`; the project skill `.claude/skills/social-preview`
has the steps and the rules). A flat CSS MacBook with CSS glass, then the
video's painted glass, were tried first and looked unreal; now
`CardShots.swift` captures the live view from an off-screen window, so macOS
draws the glass. `CGWindowListCreateImage` captures an app's own window even
past the edge of the displays; `ImageRenderer` never draws glass. Redrawn
for 0.3.0-beta as one flat MacBook screen with the closed notch enlarged
under it and Open / Closed captions; the user preferred the first layout,
so it is back (Dec 2026): the name, tagline, badges and repository on the
left, a monitor at the top right with Home open (Island, no notch) and a
MacBook in front, lower, with the notch closed under its menu bar, in
the 3D scene (`cardNotch`). No captions or labels at all (the user's
choice). The captures use `WindowShot.window`, so the glass is dark and
active as in the app. It shows Home, not an approval, so LiteNotch does not look like a
tool for coding agents only, and has no memory or CPU figure and no list of
agents, so it rarely needs redrawing.

## Releasing

- `rust-toolchain.toml` pins the compiler for local and CI builds (Dependabot
  bumps it); `rust-version` in `Cargo.toml` is the oldest one that must build
  (CI `msrv` job, `cargo check`). `deny.toml` configures `cargo deny` (CI job
  `deny`, also weekly). The release zip gets a build-provenance attestation
  (`gh attestation verify <zip> --repo tangnatta/LiteNotch`) and the build job
  runs `scripts/bench.sh --check`.

- `.github/workflows/ci.yml` runs on every push and pull request: fmt,
  clippy, tests under coverage, the app build, Swift tests, the footprint
  budget, and keeps the built app as an artifact for 14 days.
- `.github/workflows/codeql.yml` is code scanning (Actions, C, Rust, Swift)
  of `main` only, weekly (Mondays) and on demand from the Actions tab
  (run it by hand before a release). Pull requests are not scanned
  (Dec 2026): the scans ran on every pull request and the Swift one takes
  about 19 minutes, too much runner time for the owner. A change is first
  scanned in the next weekly run after merging, so run it by hand after a
  risky merge.
  The workflow exists because GitHub's
  default CodeQL setup cannot build the Swift shell: that needs the Rust
  static library first, which this workflow builds before CodeQL starts
  tracing. Default setup has to stay off, or GitHub rejects these results.
- `.github/workflows/release.yml` runs on a `v*` tag. The tag must equal the
  `version` in the root `Cargo.toml`. It tests, builds, zips
  `LiteNotch-<version>-arm64.zip`, publishes a GitHub pre-release, then
  rewrites `version` and `sha256` of the tap repository
  `tangnatta/homebrew-litenotch` and pushes that: a plain version updates
  `Casks/litenotch.rb` (stable), one with a suffix (`-beta`) updates
  `Casks/litenotch@beta.rb` (created from the stable cask the first time; the
  two `conflicts_with` each other). Beta: `brew install --cask
  tangnatta/litenotch/litenotch@beta`.
- `main` is protected: every change goes through a branch and a pull request
  that passes CI (`rust`, `app`) and is reviewed; never push to `main`.
- To release: bump `version` in `Cargo.toml` and add a `## <version>` section to
  `CHANGELOG.md` (what is new, improved, fixed) in a pull request; the release
  fails early without the section and copies it into the GitHub release notes. Merge it,
  then tag the merged commit:
  `git fetch origin && git tag v<version> origin/main && git push origin v<version>`.
- The cask lives in the tap repository (`brew install --cask
  tangnatta/litenotch/litenotch`). The release job writes to it with a
  deploy key that can reach only that repository (secret `TAP_DEPLOY_KEY`;
  to rotate it, add a new write deploy key to the tap and replace the
  secret). Edit the cask there by hand except `version` and `sha256`.
  It removes the quarantine flag in `postflight` because the app is not
  notarized; notarization needs a Developer ID certificate.
- Only Apple silicon is built: every Mac with a notch is Apple silicon.
- The app shows its full version, suffix included (`CFBundleShortVersionString` =
  `0.3.0-beta`, Dec 2026, the user's choice); only `CFBundleVersion` drops the
  suffix, since macOS wants plain numbers there (`build-app.sh`).
- **Signing** (Dec 2026): `build-app.sh` signs with `LITENOTCH_SIGN_ID` (a
  code-signing identity in the keychain; a self-signed certificate is enough),
  else ad-hoc. macOS keeps permissions per signing identity: an ad-hoc build's
  is its cdhash, so every release and every local rebuild asked again for
  Calendar, Automation, audio capture and Accessibility. The release job imports
  one fixed self-signed certificate from secrets `SIGNING_P12` (base64 .p12) and
  `SIGNING_P12_PASSWORD` into a throwaway keychain, checks the signature is no
  longer cdhash-bound, and deletes the keychain; without the secrets the job fails (Dec 2026: once
  releases are signed, one ad-hoc release would reset everyone's permissions). The first release signed this way asks users once more;
  after that, never for an update. Losing the key means one more round for every
  user; a leaked key lets someone sign an app macOS treats as LiteNotch for those
  permissions, so it lives only in the secret and the owner's password manager.
  Use a different certificate for local test builds. Gatekeeper is unchanged
  (still not notarized; the cask still removes quarantine). Not yet run in CI.

## End-to-end scenarios

`macos/Tests/LiteNotchFFITests/ScenarioTests.swift` (Dec 2026) runs the
app's own `AppModel` and one to three `PanelState`s (one per display) on
top of the real core through `ln_start`/`ln_send`, each panel's
`NotchRootView` hosted in a borderless window at alpha 0 that ignores the
mouse (no click is ever posted; views appear and disappear as in the
app). Actions go through the shell's entry points: hover, strip click (a
click outside for the others), the panel shortcut
(`PanelHotKeyController.toggle`), Esc, arrows, swipes, tabs, lyrics, Home
edit, stack pages, pomodoro, timer, a notification, pin, displays added
and removed. After every step `settle` sends a marker
(`set_utc_offset`, read back in `settings.pomodoro`) and waits for it, so
the check sees the core's answer to that step; checking without it
passed on the view model from before the step. Then `violations()`: lyrics
on in the core exactly while some panel shows them, a closed panel holds
no keyboard, pin, more menu, Home edit or stack page, at most one
unpinned panel holds the keyboard, an open panel's tab is in its bar, the
core refused no command. Deterministic tests replay three reported bugs
(lyrics with two displays, the shortcut's display, a stack after editing
Home; each checked to fail with its fix reverted), and
`testRandomSequencesKeepEveryRule` runs seeds 1–3 × 150 steps (~35 s; the
seed and last steps are in the failure). No sound (turned off first), no
lrclib (`lyrics_file`), no keep-awake, approvals or Notes; the data
directory is `/tmp/ln-e2e-*`. In CI through `scripts/swift-coverage.sh`.
**The rule behind those bugs:** state the core holds once but several
panels change (lyrics showing, the panel opened, the keyboard) goes
through one place in `AppModel` that tracks every panel, never straight
from one panel to the core. Add a new such state to `violations()`, and
a new user action to the random steps.

## Core and shell are held to each other

`core::schema` writes `macos/Fixtures/schema.json` with the fixtures: the
limits the core really keeps (measured by saving extreme values through
`SetSettings`), the sounds, and every enum's variants (listed with an
exhaustive `match`, so a new variant does not compile until listed).
`ParityTests` (Swift) compares the shell with it: the same enum values, sounds
from the core, every Settings control inside what the core keeps
(`SettingsLimits`, the one place the ranges are written), every setting the
core writes surviving a decode and encode unchanged, and every top-level
view-model field known to the shell. A core setting with no control must be in
`ParityTests.withoutControl` with a reason. Regenerate with the fixtures
command after changing the core.

### Adding a setting

1. Core field with its default (and a serde default, so saved files without
   it still load).
2. Limits: clamp it where `set_settings` (`Command::SetSettings`) keeps it
   (the module's `set_config` or `normalized`), and add a ranged value to
   `limits()` in `core::schema`.
3. Regenerate the fixtures and `schema.json` (command above).
4. Shell: decode and encode it (`Models.swift`), then add a control with its
   range in `SettingsLimits`, or a reason in `ParityTests.withoutControl`.
5. Add the row's label to `SettingsSearch.labels` (`SettingsTab.swift`;
   `SettingsSearchTests` catches misses).
6. Rows behind a switch: turn the switch on in `OverflowTests.everythingOn`.
7. User-facing: describe it in `docs/guide.md`.
8. Note it in this file, with what was and was not checked in the running app.

- **AutoFill is off** (`NSAutoFillHeuristicsEnabled`, `…PanelEnabled`,
  `…SystemInsertMenuEnabled`, `NSEnableTextInputContextBasedAutoFill`,
  `NSCreditCardAutoFillEnabled` registered false in `main.swift`, Dec 2026; the
  first try used `NSAutoFillHeuristicControllerEnabled`, a name AppKit does not
  read, so the service still appeared — names taken from AppKit's own strings): no LiteNotch field takes a password or address, and
  AppKit otherwise started the system AutoFill service (~23 MB, shown as
  "AutoFill (LiteNotch)") the first time a field got the keys. Undocumented
  defaults; not yet confirmed in Activity Monitor that it stops the
  service, and no test can show it. AirDrop and Share's services start only on their
  buttons (`ShelfShare`), and macOS keeps them a while after.

## Rules that are easy to break

- **Settings wording** (Dec 2026): a brief closed-notch note reads "Briefly
  show ...", a notification "Notify me ...", and a caption is one line with
  no internals. Privacy, permission and security text is not trimmed.
- **UI follows `DESIGN.md`** (its picture, `docs/design-system-*.png`, is
  drawn from the tokens; `DesignTokenTests` fails on a hand-set font,
  colour, spacing or radius outside `Theme.swift` and lets the Dec 2026
  leftovers only go down; asked for by the user for contributors). Before changing anything the user sees in the
  SwiftUI shell, read `DESIGN.md`: the tokens in `Theme.swift` (`NType`,
  `NT`, `NGlyph`, `NSpace`, radii), the panel templates and the
  components to reuse. Never type a value by hand; if no
  token fits, add one in `Theme.swift` and to `DESIGN.md` in the same pull
  request, with the reason. Which spacing step, size, radius or template a
  place uses is a default: depart when the content reads better, with a
  one-line reason in the code (`DESIGN.md` › How strict this is). Agents kept picking new fonts and
  spacing before this existed (Dec 2026 interface inventory: 15 spacing
  values, three lead-card widths).
- Shell views read "now" from `@Environment(\.clock)` (`clock.ms()`,
  `NotchClock`), never `Date()`: snapshots freeze it. It was an offset added
  to the wall clock before, so how long a render took showed ("1m ago" /
  "2m ago", a countdown a second apart): about 25 of 639 PNGs differed
  between two runs of the same code; now none (checked Dec 2026).
- Core modules take `now_ms: u64` and never read a clock; tests rely on it.
  The runtime's `SteadyClock` follows wall time but never goes backwards.
- No `unwrap`/`expect`/`panic!` outside tests (release builds use
  `panic = "abort"`).
- **Security invariants** (each has a test; do not weaken them):
  - The socket protocol (`core::ipc::Request`) has no request that answers an
    approval or changes settings. Decisions come only from the shell.
  - An approval shows the whole tool input (`agent::describe`: main argument,
    then every other field), sanitized (`agent::sanitize`: control, invisible
    and bidi characters become U+FFFD). If it cannot be reviewed in full —
    over 4000 chars or 60 lines, or padded with blank lines — it is
    `truncated` and cannot be allowed from the notch: the core turns Allow
    into Pass, and the shell hides the button. An `AskUserQuestion` is
    the exception: a long question set is `truncated` in normal use, and
    it is answered from the form, which shows every question and option in
    full; the input goes back with only `answers` added. Refusing it was
    tried in the 0.2.8 audit and dropped, as it broke real questions. The shell renders such text
    with `Text(verbatim:)`.
  - Notifications arriving over the socket are capped in length, limited to
    High priority and a 60 s ttl. Text captured from other apps' banners and
    now-playing titles (a web page chooses its own) is sanitized and capped
    the same way. So is calendar event text: anyone can send an invitation.
    A calendar notification only opens its event's page in the Calendar
    tab (a read); no link from an event is followed. `litenotch status`
    describes the closed notch by kind and timing only, never its text.
  - An artwork path is passed to the shell only if it is an `art-*` file
    directly inside the data directory's `artwork` folder.
  - Only validated integers and a `[A-Za-z0-9/._-]` path are interpolated into
    the root helper command. The helper reads the pipe four characters at a
    time and only compares them with `0` and `1`; it never runs what it
    read, and anything else ends it with sleep restored. What remains: while
    LiteNotch runs and after the user gave the password once, another
    process of the same user could write to the pipe and keep the Mac awake
    with the lid closed (by switching it off and on it can do so beyond the
    cap, which guards against forgetting, not against such a process). It
    cannot do more than that.
  - Copies the clipboard history would not keep (off, concealed, excluded
    app) never reach disk; files of dropped copies are pruned at once, and
    with "Keep on restart" off the clips folder is emptied on quit.
  - Socket notifications cannot use the core's own sources (`agent`,
    `litenotch`, …) or the captured-banner group; they get "(script)".
  - Calendar events are written (added, changed, deleted) only by the
    shell's `CalendarEditing` calls from the Calendar tab's own buttons,
    one occurrence at a time, and only where `canEdit` holds at write
    time. No core command, socket request or notification target can
    cause a write; a target only selects a page. Links in events are
    never opened.
  - The app and CLI are signed with the hardened runtime (no `DYLD_*`
    injection to borrow the Accessibility permission). Keep it on. The app
    has two entitlements: `com.apple.security.automation.apple-events`, so
    macOS can ask whether it may control the terminal, and
    `com.apple.security.personal-information.calendars`, so it can ask
    whether LiteNotch may read the calendars.
  - With that permission LiteNotch could tell the terminal to do anything,
    so the scripts it sends are fixed text that only select a tab and raise
    a window, or only read which tab is in front (no `do script`, no
    `write text`; tested). The terminal device
    is accepted only as `ttys` plus one to four digits, in the core and
    again in the shell, and is passed to `osascript` as an argument, never
    written into a script. The CLI drops any `litenotch_tty` already in a
    payload and adds its own.
  - **Weakened on purpose for usage limits (needs the owner's agreement):**
    connecting Claude Code or Claude Desktop makes LiteNotch read another
    app's secret (Claude Code's login, Claude Desktop's cookie key) through
    `/usr/bin/security`. If the user answers Always Allow, that permission
    belongs to the `security` tool, not to LiteNotch, so any process of the
    same user can then read the item without a prompt; for `Claude Safe
    Storage` that unlocks all of Claude Desktop's cookies, not only the
    `sessionKey`. The info buttons say so before the click. Reading the
    Keychain from LiteNotch itself would keep the permission to LiteNotch
    but asks again after every ad-hoc rebuild; that becomes the better
    choice once the app has a Developer ID. The secrets themselves never
    reach the core, the view model, the FFI JSON, disk or a log, and are
    sent only to claude.ai / api.anthropic.com.
  - **Weakened on purpose (needs the owner's agreement):** with `mac.brew`
    on, LiteNotch runs Homebrew's `brew` script, which the user (and so any
    process of theirs) can rewrite, as its child, and the child inherits
    LiteNotch's TCC grants (Calendar, Automation, Accessibility). It gets a
    minimal environment, and the switch is off by default. The alternatives
    are disclaiming responsibility through `posix_spawn` (private API) or
    dropping the feature.
  - The socket lives in a 0700 directory with mode 0600; server and CLI both
    check the peer uid. A request line must arrive within 5 s in total.
- **A view that never finishes building hangs the whole app** (main
  thread pegged, memory climbing to gigabytes, the notch stuck open, the
  Mac sluggish) and only `pkill -x LiteNotch` ends it. It happened once
  (Nov 2026): a convenience `init` on `SegmentedPill` passed its closure
  under the same label, so it called itself forever; the compiler gave no
  warning. Rules: a convenience `init` that forwards to another must use
  a label only the target has (`optionIcon:`, not `icon:`); never do
  heavy work (`ImageRenderer`, file reads) in a `body` without a cache
  (`GlyphCache` in `DayMotion.swift`); and a control shown only behind a
  switch must be reached by a test: `OverflowTests.everythingOn` turns
  every such switch on, so add new ones there. CI's Swift tests have a
  15-minute timeout so a hang fails instead of running for hours. Before
  pushing Swift changes, run `swift test` and open the built app on the
  changed screen with the feature on.
- Shared page patterns (Dec 2026, UI review): a `NotchScroll` fades its
  last 16 pt and has that much space under its content; a page whose
  feature is off is `OffState` (accent Turn on, in place), and those pages
  are listed dimmed in the "more" grid; an approval's Answer in Terminal is
  a small pill left of Deny and Allow, never between them. Checked with
  snapshots and tests only, not in the running app (scrolling, VoiceOver,
  the sidebar's scroll to the selection).
- **Every async wait shows the shared `Spinner`** (`Theme.swift`) where
  the answer will appear, and a button whose own work runs is
  `TextPill(loading:)`, so it cannot be pressed twice. It appears only after
  150 ms (`Spinner.delay`, so quick work never flickers) and is removed when
  the wait ends or the view leaves, so nothing spins while the panel is
  closed. First for lyrics (`LyricsText.isLoading`: no answer yet or
  `.loading`, since lrclib.net is outside our control), then Utilities'
  checks, Notes' reading and saving, Settings' update check, the calendar
  form's Save (Dec 2026, `LoadingTests`). Not yet: usage readings, Shelf,
  artwork and clipboard previews (no in-flight state to show).
- Every tab must fit the space the open panel gives it (220 pt high);
  anything longer scrolls inside a `NotchScroll`. A fixed column that is
  too tall pushes the whole tab past the bottom edge, and the scroll view
  beside it then cannot reach its last rows: the Settings section list
  did this once it had ten entries. `OverflowTests` checks every tab,
  pane and Settings section; add new ones there.
  It checks width too (too wide, a tab is clipped on both sides: a label
  beside a pill in Settings › Notch did that, Dec 2026).
- Anything that moves continuously in the shell (the equaliser bars, the
  scrolling title of a track-change peek, `MarqueeText`, the eye-break
  face's blink, `BlinkingFaceNSView`) must be
  a Core Animation layer animation, not a SwiftUI animation: the SwiftUI
  version re-rendered the notch every frame and cost 9 % CPU while music
  played. `scripts/bench.sh` only measures idle, so check by hand with
  something playing after touching the closed-notch views.
- Reduce Motion: the scrolling title, the equaliser, the eye-break face, the
  progress ring (still, redrawn every 5 s), the day icon and the liquid wave
  observe `ReduceMotion.shared` (the system's change notification, no
  polling) and draw still while it is on; a long title is cut with an
  ellipsis. Unit tested with a stand-in notification; not tried in the
  running app with the system setting.
- Read only pasteboard types the copying app declared (its first item's
  `types`). Asking for another type (PNG when it copied TIFF, RTF when it
  copied HTML) makes the system convert the data, which cost seconds of CPU
  on large content.
- The CLI must stay cheap and silent: it runs on every hook. It depends on
  `core` and `files` only (not `platform`/`app`, which link AppKit), exits 0
  and prints nothing on any failure in `hook`/`statusline`.
- **Saving `state.json` keeps keys this version does not know** (Dec 2026,
  ADR 0060): an older build saved a newer build's file back without its
  new sections, which then showed defaults. `store::load_keeping` records
  the keys serde ignored (`serde_ignored`) with their values;
  `store::save_keeping` puts each back where its parent object is still
  written and the key is not (the current state wins; arrays are written
  whole, so nothing inside one is kept; a section the state dropped is not
  rebuilt around them). They live in the runtime only (`Loop.unknown`),
  never in the core, the view model, `SetSettings` or the FFI. **Retiring
  a key:** a field still read on load (`skip_serializing`, e.g.
  `peek.move_mins`, the old EQ fields) is consumed, so it is never kept;
  a field deleted from the struct becomes "unknown" and would be carried
  forever, so add its path to `store::RETIRED_KEYS` (`*` matches one map
  key, as in `wellness.days.*.refills`) with a test. Other files: hooks
  files are edited as JSON values and keep everything; `shelf.json`
  (Swift `Codable`) would drop per-item fields a newer build adds, not
  fixed since it holds only id, path and bookmark; clip files are content.
- Tests must not write to the user's real pasteboard, `~/.claude`, or
  `~/Library/Application Support/LiteNotch`; use `store::temp_dir` and the
  `FakePorts` harness in `crates/app/src/runtime.rs`.
- **Outgoing requests: lrclib.net once Lyrics is on (Settings › Music, off by default; owner-approved Dec 2026): `GET https://lrclib.net/api/get` with `track_name`, `artist_name`, `album_name` and `duration` (whole seconds, when known), through `/usr/bin/curl` (`platform::lyrics`; `-q` first, here and in the update check, so no `~/.curlrc` can add a proxy or redirects): HTTPS only, no redirects followed, TLS 1.2+, 10 s, 256 KB (`--max-filesize` and checked again on what came back), values passed as separate `--data-urlencode name=value` arguments (curl encodes them; never through a shell; `name=` keeps a value starting with `@` from being read as a file), user agent `LiteNotch (https://github.com/tangnatta/LiteNotch)` and nothing about the user or the build. 200 = lyrics, 404 = none found, 429 = wait `Retry-After` (at least 60 s), anything else = failed; never retried in a loop (see Lyrics above). Settings › Privacy lists it under Talks to the internet (`PrivacyText.online`: every option here that is on, each a link to the section with its switch, never a second switch (Dec 2026, the user's choice); a new outgoing request goes there too). The update check, claude.ai once Claude Desktop is connected, and api.anthropic.com once Claude Code is connected from Settings › Agents; Apple's software update and Homebrew (formulae.brew.sh, only when its cache is missing) from the Utilities tab, each only when its switch is on** (Connect is the consent; see the usage notes). The update check (`core::update`,
  `platform::update`): `Effect::CheckUpdate` runs `/usr/bin/curl` (HTTPS only,
  10 s, size-limited, a generic user agent, no identifier or version sent) against
  GitHub's releases API for this repository only, from the "Check for updates"
  button or the opt-in `general.check_updates` daily check (off by default). What
  comes back is only data: `update::checked` accepts a version and a release page
  under `RELEASES_PAGE` with a plain character set, and the shell opens only such a
  page and copies only its own fixed `brew update && brew upgrade --cask
  litenotch && open -a LiteNotch` or, on the beta channel, the same with
  `litenotch@beta` (it opens LiteNotch because the upgrade quits it and
  Homebrew 7 runs a cask's steps where no app can be started) (the core's
  `BREW_COMMAND` / `BREW_COMMAND_BETA`, checked by `ParityTests`).
  **Channels:** a build's channel comes from its own version
  (`update::Channel::of`: a label such as `-beta` means beta, a plain
  version stable), which is how the release workflow files the casks
  (`litenotch` / `litenotch@beta`). The request asks for the 20 newest
  releases and `platform::update::parse_latest` takes the newest whose tag is
  of the build's channel (the tag, not GitHub's `prerelease` flag); the core
  also refuses a release of the other channel (`finish_on`), so a stable
  build is never offered a beta nor a beta build a stable one. A beta build
  is not told when a stable release appears: the beta cask only receives
  labelled versions. Nothing is downloaded or run; the "update" notification source is reserved.
  There is no in-app updater (a Developer ID and notarization come first).
- Analytics record feature-use counters per day only (`analytics::Feature`
  enum; no free-form strings). Uploading is opt-in and not implemented.
- Clipboard history is in memory unless `general.persist_clipboard` is on.
  Files and images are stored as descriptions, not data.

## Budgets (checked by `scripts/bench.sh --check` and `scripts/coverage.sh`)

`scripts/bench.sh` runs the app in fixed scenarios, each in its own empty
data directory, measures CPU over a 20 s window after an 8 s settle, and
the physical memory footprint. The scenarios run side by side (one process
each, CPU counted per process), so a full run takes about 35 s instead of
about 5 minutes; a scenario that comes out over budget is measured again
alone and only that result counts. `--serial` runs them one at a time:

| Scenario | What runs | CPU | Memory |
|---|---|---|---|
| idle | nothing; also a peak budget of 80 MB (Dec 2026: 25 MB peak empty, 28-30 MB with a copy of the developer's real data dir and real transcripts) | ≤ 0.5 % | ≤ 30 MB |
| timer | countdown running (digits redraw each second) | ≤ 1.0 % | ≤ 30 MB |
| music | a stand-in track playing (`scripts/bench/nowplaying-fake.c`) | ≤ 1.0 % | ≤ 30 MB |
| panel | the panel open on Home | ≤ 1.5 % | ≤ 40 MB |
| island | the Island style with a countdown running | ≤ 1.0 % | ≤ 30 MB |
| glass | the panel open on Home, drawn with Liquid Glass. Opening it peaks at ~103 MB even on an empty data dir (Solid: ~30 MB): ~58 MB of graphics memory (vmmap "Owned physical footprint (graphics)") the system's glass takes while the shape grows, freed within a second; no peak budget for it | ≤ 1.5 % | ≤ 40 MB |
| glassisland | the panel open on Home in the Island style, drawn with Liquid Glass | ≤ 1.5 % | ≤ 40 MB |
| calendar | an event about to start (the closed notch counts down to it) | ≤ 1.0 % | ≤ 30 MB |
| pair | two countdowns side by side in the closed notch | ≤ 1.0 % | ≤ 30 MB |
| body | the panel open on Home showing the water and stretch gauges (wave animating) | ≤ 1.5 % | ≤ 40 MB |
| bodyclosed | the closed notch showing the water gauge (redrawn once per percent) | ≤ 1.0 % | ≤ 30 MB |
| lyrics | the panel open on Music in the lyrics view, a stand-in track with stand-in synced lyrics (a line every 4 s; no network). Dec 2026: 0.65 %, 28 MB; 8.2 % with the SwiftUI glide, 0.30–1.25 % and 25–33 MB with the Core Animation one (load 7–11) | ≤ 1.5 % | ≤ 40 MB |
| lyricswords | the same, every line with word timings (a word every 0.5 s, a line every 4 s), so the word-by-word fill runs all the time. Its stand-in is a `lyricsfile` answer. Dec 2026: 0.30–1.25 %, 27 MB (load 7–11) | ≤ 1.5 % | ≤ 40 MB |
| homemusic | the panel open on Home with a wide music tile playing (progress ring, time left each second). Dec 2026: 0.05–0.10 %, 26 MB | ≤ 1.5 % | ≤ 40 MB |
| dayover | the closed notch on day progress after the day ended (every icon change past; `ChangeSchedule` hands SwiftUI only times to come, `.explicit` with past ones redrew nonstop) | ≤ 1.0 % | ≤ 30 MB |
| notes | the panel open on the Notes tab, a 200-line note (styles, three lists, a table; `BenchNotesSource`, never the real Notes) in the editor, keyboard held as after a click. Dec 2026: 0.05 %, 28 MB | ≤ 1.5 % | ≤ 40 MB |
| notestyping | the same, typing a key every 0.15 s (a Return every 40, `LITENOTCH_BENCH_NOTES_TYPE`). Dec 2026: 4.9–5.6 %. The 28 MB first noted here was not typing on screen: typing into the visible part measures 85–92 MB, over budget and not yet fixed. The extra is Core Animation buffers of the text view's visible area (1188 × 320 px, about 2 MB each, some 19 held at once) made anew as keys are drawn. Ruled out with the panel shown: text attributes and tables (plain text alike), restyling and the view model, Returns, masks, `drawsAsynchronously`, `allowsNonContiguousLayout`, the scroller, undo, and SwiftUI (the same scroll view moved into a plain `NSPanel` also measures 86 MB); a stand-alone `NSTextView` typing the same way measures 16 MB. The clip view's x origin was a fraction of a point (the text view 598.5 pt wide at x −0.16); pinning it to whole points (clip view and text view overrides) did not change the memory, so that lead is closed. Narrowed down (Dec 2026, display on): a stock `NSTextView` with plain text in the same editor slot types at 95 MB on TextKit 1 (`usingTextLayoutManager: false`) and 44 MB on TextKit 2, so the buffers come from TextKit 1's drawing (`IOSurfaceCreate` from `CABackingStoreUpdate_` in `CA::Layer::display_`, 1188 × 320 px each), not from the note, the rich text or the panel. Also no change: the panel opaque, at `.floating` level or with no collection behaviour, the text view layer-backed with `.onSetNeedsDisplay`, the clip view or the scroll view drawing its subviews into its own layer. TextKit 2 for notes without tables was built and dropped (Dec 2026, the user's choice: stay on TextKit 1). It worked, a table insert swapping the view to TextKit 1 in place, but TextKit 2 draws strikethrough, underlines and links, the selection's edge and a mixed Thai/Japanese/emoji line (about 2 px) a little differently, and the user preferred the look unchanged to the memory. Only TextKit 1 lays out `NSTextTable`. The work is in a git stash ("textkit2-hybrid (declined)") if this is ever revisited; it was never measured in the app. So notestyping stays over its memory budget, a known issue. Runs while the display is off (`pmset -g log`) draw nothing and read ~35–42 MB, so check it before trusting a low number. Restyling the whole note on each key measured 16.8 %, so only the edited paragraphs are restyled (`RichNoteText.restyle(_:in:)`). CI's runner then measured 8.05 % alone and 20 % beside the others; most of it was SwiftUI rebuilding the Notes pane on every key, because typing republished the open note. Typing now publishes only when the title line (the header) changes (`NotesStore.changed`): 1.5–2.3 % here. Without the keyboard held the panel closed whenever the pointer was elsewhere and the run measured nothing | ≤ 8.0 % | ≤ 40 MB |
| tabs (by name only, not in CI) | the panel open, changing to the next tab every second (the page slide and the tab bar's pill running all the time; `LITENOTCH_BENCH_TABS`). Dec 2026, alone: main's fade 6.1–6.6 %; the slide via `.push` on `NMotion.base` 21 %, on `NMotion.fast` 8.3 %; `TabPush` (offset in `visualEffect`, `fast`) 5.8 %. The pill alone costs nothing measurable. Often measures a panel that is not open (~0.3 %, 21–26 MB), so it is left out of the default list and `--check`; read only the runs with ~30 MB | ≤ 10.0 % | ≤ 40 MB |
| subpages (by name only, not in CI) | the panel open, another sub-page every second the way ⌥↑ ⌥↓ does: eight on Agents › Sessions/Usage, then eight on Music › Cover/Lyrics with the stand-in track (`LITENOTCH_BENCH_SUBPAGES`, keyboard held so the panel stays open). Dec 2026, alone: the slide on `NMotion.base` 11–21 %, on `NMotion.fast` (`PanelState.showPane`, like the tabs) 5.0–8.3 %, 30 MB | ≤ 10.0 % | ≤ 40 MB |
| calendarscroll | the Calendar tab on a stand-in calendar (`CalendarBench`, ten events a day), its list scrolled with the wheel through months and back (`LITENOTCH_BENCH_CALENDAR_SCROLL`). Peak footprint ≤ 100 MB too. Dec 2026: peak 73–85 MB, ~40 of it at opening. Needs the display awake: with the screen locked SwiftUI draws nothing and the list never moves (CPU ~0.4 %, no reads) | ≤ 60 % | ≤ 90 MB |
| notesbrowse | the Notes tab on 100 stand-in notes of 200 to 3800 lines, another opened every 3 s while typing (`LITENOTCH_BENCH_NOTES_BROWSE`). Peak ≤ 120 MB. Dec 2026: peak 99–102 MB, of which ~40 MB is graphics memory ("owned unmapped (graphics)", 2 MB buffers) that appears when typing starts and is gone 10 s later; `notestyping` has it too. Not from the note's size and not malloc; its cause is not found (limiting the text view's prepared content did not change it). Malloc stayed under 25 MB. CPU: CI measured 15.2 % alone (Dec 2026); each key still built the whole note's text and opening a note parsed its HTML four times. Now typing sets only `lines` (`Open.text` is worked out when read, the header uses `Open.title`), the HTML is parsed once per read and a sync reuses the open note's parse when Notes' HTML is unchanged: alone, release bench, 6.40–6.55 % → 4.85–5.40 %, main thread busy 938 → 786 samples in 20 s; what is left is TextKit layout and SwiftUI | ≤ 15 % | ≤ 120 MB |
| settingsbrowse | Settings, another section every 0.5 s (`LITENOTCH_BENCH_SETTINGS`). Peak ≤ 80 MB. Dec 2026: peak 60–64 MB, 45 MB after closing | ≤ 20 % | ≤ 60 MB |
| wellness | the panel open on Wellness › Overview | ≤ 1.5 % | ≤ 40 MB |
| closedglass | the closed notch drawn with glass (Island, Match theme, light) and a countdown; needs a display without a notch | ≤ 1.0 % | ≤ 30 MB |

The peak budgets (only those three) read vmmap's "Physical footprint
(peak)"; the user's own measurements with real data (Dec 2026, release
build: start 104 MB peak, Calendar scrolling 295, Notes typing 342,
Settings 345) were far above what the stand-ins reach, so the gap is in
real data the benches do not have (EventKit, Notes' HTML through
`osascript`, real settings sections). Not yet measured again with real data
after the autorelease-pool changes.

Bundle ≤ 15 MB (measured on `dist/LiteNotch.app`); Rust line coverage ≥ 90 %;
Swift line coverage ≥ 86 % of `macos/Sources/LiteNotchUI` minus what no unit
test can run (`scripts/swift-coverage.sh` lists each file with its reason:
the snapshot/preview/sample tooling, the real `NSPanel`, and the
EventKit, Accessibility and AppleScript wrappers, which need permissions).
Keep logic out of those files. The budget only goes up. Views are drawn
off-screen (`OffscreenViewTests`: `ImageRenderer`, every fixture, tab and
pane), never in a window that clicks: a click sweep over a real window
was tried (Dec 2026) and opened a real pop-up menu on the developer's
screen that took over the Mac. What is left uncovered is mostly button
actions and focus handling, which need a real click; raise the budget
with targeted tests of the logic behind them (Dec 2026: 72 % → 86.5 %).
The scenarios run `dist/LiteNotch-bench.app` (`build-app.sh --bench`,
`-DLITENOTCH_BENCH`), the only build that reads `LITENOTCH_DATA_DIR` and the
`LITENOTCH_BENCH_*` variables (start-up commands, open the panel, a stand-in
now-playing library); see `Bench` in `macos/Sources/LiteNotch/main.swift`.
They were in every build until 0.2.8-beta: the start-up commands go through
the user's own click path (settings, hook install), which the socket is
built never to reach, and the library would be loaded into the entitled
perl, so any process of the user's that relaunched LiteNotch with its own
environment could use them. `build-app.sh` fails a normal build whose
binary still names them; CI and the release build both variants. Add a scenario here when a feature
adds steady work (a timer, an animation, a poll). RSS is about 65 MB but
mostly shared framework pages, so the budget is on physical footprint.
A loaded machine also inflates memory: at load ~30 (several builds and agents running) glass measured 43 MB and lyrics 41 MB, at load ~5 34 and 33 (Dec 2026); check `uptime` before trusting an over-budget result. The b/phase5 redesign raised glass from 22 to 34 MB against main; within budget but worth a look. Single runs occasionally show a short burst (an outside event such as a
copy landing in the window); a real regression repeats. Measured Nov 2026
on an M-series MacBook: idle 0.05–0.30 % and 15–16 MB, timer 0.15–0.35 %,
music 0.45 %, panel 0.70 % and 22 MB, island 0.35 %, glass 0.25 % and
28 MB, glassisland 0.05–0.20 % and 25–27 MB, calendar 0.20–0.25 % and 16 MB, bundle 6.5 MB (EventKit added 0.2). (One run right after a build showed idle at 2.9 % and
timer at 5.5 %; two repeats of each did not.) Glass is measured over a
still desktop only, not over moving content.

Release check for 0.2.14-beta (28 Dec 2026, this Mac with its lid shut on
an external display, other apps in use): `calendarpanel` 0.10–0.15 %,
`body` 0.05–0.10 %, `bodyclosed` 0.05–0.10 % CPU, all in budget, alone and
side by side (an earlier run had them at 2.55, 3.00 and 1.15 %; not
repeated, so a disturbed run, nothing to fix). Over alone, on this branch
and equally on the docs branch before phase 5 was merged (so not phase 5):
`notestyping` memory 45–48 MB (≤ 40; the known Core Animation buffers
above), `notesbrowse` CPU 16.8–17.7 % (≤ 15) and `calendarpanel` memory
44–45 MB (≤ 40; 38.8 MB side by side). Not fixed; the budgets are left as
they are.
Review-fix run (28 Dec 2026, the screen locked, so every window occluded):
alone `notestyping` 48.4 MB, `notesbrowse` 17.8 %, `calendarpanel` 45.0 MB,
and also `glass` 42.1 MB, `glassisland` 41.7 MB, `settingsbrowse` 61.8 MB
(≤ 60), which were in budget in the release check with the screen on; not
repeated with the screen on. A `sample` of `notesbrowse` (8 s): the main
thread's own work is mostly case-insensitive string search
(`CFStringFindWithOptionsAndLocale`, `__CFStringFoldCharacterClusterAtIndex`,
`characterAtIndex`, `Substring.index`) and text layout; the release binary
has no Swift symbols, so the caller was not named.
Bench-fix run (28 Dec 2026, screen unlocked, `LITENOTCH_NO_STRIP=1
scripts/build-app.sh --bench` keeps the symbols for `sample`). Alone, before
→ after: `notesbrowse` CPU 21.3 % → 10.4 % (16.8 % with the first fix
only), `notestyping` CPU 5.3 → 3.8 %, `calendarpanel` memory 30.6–44.8 MB
(41.5 typical) → 39.2–39.3 MB in three runs; `glass` 32–38.5, `glassisland`
32–38.8, `settingsbrowse` 46.7–49.3 MB (peak 63–66) in those runs. The
`bench.sh --check` that followed (load ~4, every figure a few MB higher:
timer 25 MB) failed: `glass` and `glassisland` 41.8 MB, `calendarpanel`
45.6 MB, `notestyping` 93 MB; `notesbrowse` 14.7 % passed (stripped build),
`settingsbrowse` 45 MB. So glass and calendarpanel memory still swing
across the 40 MB line from run to run, not only with the screen locked.
- `notesbrowse`: every key parsed the whole note into lines
  (`RichNoteText.lineRanges`) for `NotesStore.edit(lines:)`, and each run's
  `replacingOccurrences(of: "\u{FFFC}")` was the case-folding string search
  the sample showed. Now runs strip U+FFFC with a UTF-16 scan, and the
  editor keeps its last parse: a key inside one plain paragraph reads that
  line again and shifts the ranges after it (`lineRanges(_:after:length:
  edited:)`; a newline, a table, an empty line, undo or redo read it all).
  `testAnEditInOneLineReadsOnlyThatLine` holds it to the full parse. The
  store's own compare and `NoteDoc.text` of the whole note per key remain.
- `calendarpanel`: about 16 MB of 25–28 MB malloc is live after the tab is
  built; the rest is pages freed while building the list. The tab now calls
  `malloc_zone_pressure_relief` 2 s after a new window arrives, as the panel
  does on close; xzone malloc still kept ~9 MB fragmented, so it helps
  little. Not reliably under the budget (39.3 three times, 45.6 once): the list's
  SwiftUI graph itself (165k allocations, `PropertyList`, `DisplayList`)
  is most of what is live, and some runs build less of it (31–32 MB).
- `notestyping` memory is not fixed: 82–94 MB alone. 40 MB is "owned
  unmapped (graphics)", 31 regions, only while keys arrive; tried without
  change: inline predictions, spelling, grammar, completion and
  replacement off, `canDrawSubviewsIntoLayer` on the scroll view, no
  insertion point. Untested guess: layer tiles of the whole text view
  (31 tiles of about 1.3 MB fit a 200-line view at 2x). Budget unchanged.

A feature was removed for cost: bars that followed the music through a
Core Audio tap cost about 3 % CPU and 7 MB while playing, against 0 % for
the plain animation.

## Private and undocumented APIs (open issues: re-check on every macOS update)

Each of these can break without notice. None may take anything else down
with it: when one fails, only its own feature goes quiet. So private
functions are looked up at run time (`dlsym`) and never linked by name
(`@_silgen_name` or an `extern` declaration): a symbol a macOS update
removed would stop the app from launching. Add every new
one here with where it lives, what breaks, and how to check it.

Apple private or undocumented:
- **MediaRemote** (`/System/Library/PrivateFrameworks/MediaRemote.framework`,
  `MRMediaRemoteGetNowPlayingInfo`, `…RegisterForNowPlayingNotifications`,
  `…SendCommand`, the `kMRMediaRemote…` keys) in `macos/NowPlayingHelper/nowplaying.m`,
  loaded into the entitled `/usr/bin/perl` because macOS 15.4+ answers only
  Apple-entitled processes. Breaks: now playing, the progress ring, track
  peeks, transport buttons. Check: play something in a browser tab.
- **`responsibility_get_pid_responsible_for_pid`** (private libsystem, `dlsym`)
  in `nowplaying.m`, to name the app behind a helper process. Breaks: the
  wrong app named as the player.
- **`CGSMainConnectionID` / `CGSCopyManagedDisplaySpaces`** (private
  CoreGraphics/SkyLight, `dlsym`) in `FullScreenSpaces.swift`; reads
  the keys `Display Identifier`, `Current Space`, `ManagedSpaceID`, `Spaces`,
  `TileLayoutManager`, `type` (4 = full screen). Breaks: "Shrink in full
  screen" stops shrinking (the notch shows as usual). Check: turn it on, on
  a Mac without a notch, and make a video full screen.
- **`AppleClamshellState`** (an undocumented `IOPMrootDomain` property) in
  `crates/platform/src/display.rs`. Breaks: closed-lid mode cannot tell the
  lid is shut.
- **`com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`** (undocumented
  distributed notifications) in `ScreenPresence.swift`. Breaks: reminders
  and the gauges count time while the screen is locked.
- **Notification Center's accessibility tree** (`com.apple.notificationcenterui`,
  its banner subroles and identifiers) in `SystemNotificationObserver.swift`.
  Breaks: other apps' banners stop appearing. Never yet run against the real
  one (see Not done yet).
- **DisplayServices** (`/System/Library/PrivateFrameworks/DisplayServices.framework`,
  `DisplayServicesGetBrightness` / `DisplayServicesSetBrightness`, `dlopen` +
  `dlsym`) in `LevelSystem.swift`, built-in display only. Breaks: the
  brightness keys go back to macOS's own overlay. Check: turn on Volume and
  brightness in the notch and press the brightness keys.
- **`x-apple.systempreferences:` URLs** in `Bridge.swift`. Breaks: the
  "Open System Settings" buttons open the wrong pane or nothing.

Other vendors' undocumented formats and endpoints (see How it works):
- Claude Code session transcripts (today's token totals; with wellness on
  also `promptId`, `permissionDecision`, `toolUseResult`, `isSidechain` and
  the `subagents` folder), Codex session logs (`rollout-*.jsonl`, Codex
  limits, prompts and work). If a field goes, wellness shows less.
- `claude.ai/api/organizations/{org}/usage` and Claude Desktop's cookie
  store layout (Chromium `v10`, the `Claude Safe Storage` key).
- `api.anthropic.com/api/oauth/usage` with `anthropic-beta: oauth-2025-04-20`
  and the `Claude Code-credentials` Keychain item.

## Decisions and why

- UI parts have one set of names (`DESIGN.md` › Names, Dec 2026), in four
  layers: tokens, components, containers, templates. Reason: the base layout
  will change more often, and a card mixed up with what is in it made every
  layout change a change to the content too. Names follow Apple's (tab bar,
  sidebar, gauge); "menu bar" is kept for macOS's own. Documentation only:
  the duplicated views it lists are not merged yet.
- `DESIGN.md` has three levels, fixed, default and free (Dec 2026), instead
  of one "never invent a value" rule. Reason: a closed list of templates and
  exact sizes blocked layouts that read better, while the code already
  departed from them (30 pt controls in Clipboard). Values still come from
  tokens (`DesignTokenTests`); what protects reading and trust stays fixed.
- One look for the parts tabs share (Dec 2026). Lists have one text edge,
  hairlines that start at it, the row's hover 8 pt outside it, and a chevron
  on rows that open. Settings, Wellness and Utilities share `SidebarRow` at
  Settings' size (`NB.sidebarWidth`); the price is about one row fewer in
  sight in the last two, and the mixer cuts "Google Chrome" short. A detail
  page's title is `.title` with the back button at the same place. A
  disabled accent button is grey, not faded orange. Green fills only Allow
  and sending an answer, so "Next" and "Copy update command" are the
  accent. The inbox's unread dot is before the time: in the gutter left of
  the title the scroll view cut it off in renders. Reason: each tab had
  drifted a few points from the next, so the panel did not read as one app.
  Seen in the running app (Attached, no notch): Inbox, Calendar, the
  Utilities and Wellness overviews (light), Settings (dark). In still images
  only: the sidebars beside a Utilities or Wellness page, detail pages, the
  disabled button. `bench.sh` had `wellness` over its CPU budget and
  `calendarpanel` over its memory on a Mac in use, with `main` measuring the
  same in turns, so not from this change.
- Lyrics come from LRCLIB (Dec 2026, owner-approved): free, no key, synced
  LRC. The request goes through `/usr/bin/curl` like the update check, so
  no HTTP library is added; parsing is in the core so it is tested without
  the network. Fetched once the view has been opened in the run, not only
  while it is on screen, so the next song's words are there when the user
  looks; before the first opening nothing leaves the Mac. Kept in memory
  only (50 tracks): lyrics are someone else's text and need no history.
- The tab bar lines up with the page content (Dec 2026, the owner's
  choice): its inset is the content's `ear + 14` (`TabBar.inset`), so the
  first button starts at the content's left edge and Settings ends at its
  right edge, with 24 pt around the camera (12 each side). Aligning only
  the glyphs (`ear + 10`) and a 20 pt camera gap were tried first and
  dropped. Six pages beside a notch then need 645 pt (`OverflowTests`), so
  the panel grew from 630 to 646 pt (content 598) rather than shrinking
  icons or gaps. Checked with snapshots of all four layouts, not in the
  running app.
- Home's day card draws its sky again (Dec 2026, reported): the opaque
  `NB.tile` fill of Direction B's `Card` covered the `DaySky` behind it;
  `Card(tile:)` leaves the fill out under the sky
  (`testTheDayCardWithSunIconsDrawsTheSky`).

- SwiftUI shell instead of a Rust GUI toolkit or Tauri: the notch needs an
  `NSPanel` above the menu bar with native animation, and a webview would
  cost more memory than the whole budget. The shell holds no logic, so a
  Windows shell can reuse the core unchanged.
- No async runtime: one thread and channels are enough and keep the binary
  and idle footprint small.
- Other apps' notifications have no public API. Reading the banners off
  the screen with Accessibility was chosen over reading the Notification
  Center database, which needs Full Disk Access.
- Now playing goes through the perl-hosted helper rather than per-app
  AppleScript (the first version, Spotify and Music only), because most
  listening happens in a browser.
- Notifications are a priority queue (higher preempts, lower waits; focus
  time holds anything below High), in contrast to Notchy's "newest wins".
- The Calendar tab browses its own window of days, read as the user
  scrolls, instead of widening the alerts' list: past days and months
  ahead would push reminders out of the core's 50 and would cost
  view-model size even with the panel closed (Nov 2026; numbers in How it
  works).
- CodeQL scans `main` weekly only, not pull requests (Dec 2026; see
  Releasing). Scanning pull requests, Swift only when it changed, was
  tried in Nov 2026 and dropped for its runner cost.
- Pages divide in the golden ratio of the width there is (Dec 2026, a
  contributor's review; `GoldenSplit`, DESIGN.md › Dividing a page). Home
  divided at 50 %, Timer at 39, Music at 27 and Wellness at 54, from fixed
  widths (226, 150, 129 pt) made for a 552 pt page; when the panel grew to
  598 the edges no longer lined up and Wellness cut its numbers. One middle
  line, 3 : 5 and a big row over small ones were drawn and not chosen.
  Island without a camera is back to 600 pt (552 of page): the 598 is only
  needed for six tabs beside a camera. Home's list and tiles follow it when
  one big tile fills a half (`HomeGrid.columns`, `.rows`); the lower row is
  then 81 pt, so a small tile's artwork shrinks and a gauge drops its
  "Drank 20m ago" line. Tested at both widths (`OverflowTests`,
  `GoldenSplitTests`, which looks for paint in the gap above the lower
  row); `OverflowTests` frees each view it measures, since twice as many
  filled SwiftUI's graph and aborted. Drawn off-screen, not checked in the
  running app.
- Wellness cards: the bars are the card's background again, from under the
  title to its edges, with the numbers on them (Dec 2026, a contributor's
  choice; `card(back:)`, `NPanel.insightTitle`). That was the first version;
  then title, bars and numbers got a row each so that no text was on a bar.
  In the golden parts those rows left the bars about half the card, and in
  the low row they had to stand beside the number. The price is text over a
  bar; past days' bars are faint and today's fades out downwards.
  `WellnessBarsTests` holds it. Drawn off-screen in dark and light, not
  checked in the running app here.
- Spacing in the panel is on one scale, `NSpace` (2, 4, 6, 8, 12, 16, 24,
  `Theme.swift`), and the measures tabs share are `NPanel` (12 pt
  beside the lead card, 20 pt under every tab and the approval; the card's
  own width, 226 then, is now a share of the page) (Dec 2026). Before, stacks and padding used 15 loose values
  from 1 to 18 and the lead card was 220, 226 or 236. Off-scale values were
  snapped down on a tie (3→2, 5→4, 7→6, 10→8, 14→12, 18→16; 1→2), so
  nothing grows past a tab's 220 pt; Home's card got 10 pt narrower, Usage
  limits 6 pt wider, Settings rows 2 pt tighter. Left alone on purpose:
  the closed notch (its gaps are measured to the camera, `NotchGeometry`),
  the panel's `ear + 14` side inset, fractional and negative insets that
  line one thing up with another, and a few large one-off offsets (24, 26,
  40). Checked with before/after renders of every fixture
  (`LiteNotchSnapshot`) and `OverflowTests`; not yet seen in the running app.
- Liquid Glass draws its active look only in a window with the active
  appearance, normally the key window, and grey frost otherwise; the
  panel is rarely key, so `NotchPanel` overrides AppKit's private
  `_hasActiveAppearance` (and `…IgnoringKeyFocus`) to claim it while open
  or showing a toast; the closed notch stays inactive (Dec 2026,
  checked on macOS 27.2: the same pixels as a key window). Making the
  panel key while open was tried and dropped: it took the keyboard from
  the app the user was typing in. Undocumented, so a macOS update may
  rename it; then the glass is grey again and nothing else breaks
  (`NotchPanelTests` checks the selectors are still answered).

## Not done yet

- **Over budget at 0.3.0-beta (Dec 2026, shipped as known issues; no budget
  was raised).** Measured alone with the display on:
  - `notestyping` memory 85–101 MB (budget 40): TextKit 1 drawing keeps
    about 20 Core Animation surfaces of the editor's visible area while
    keys arrive. The only fix found, TextKit 2 for notes without tables,
    was built and dropped because it draws strikethrough, underlines,
    the selection edge and mixed-script lines slightly differently (stash
    "textkit2-hybrid (declined)"; details in the Budgets table). Next try:
    a cheaper way to make TextKit 1 reuse its surfaces, or TextKit 2
    again if a pixel-identical setting is found.
  - `calendarpanel` memory 39–46 MB (budget 40): mostly the list's SwiftUI
    view state (~165k allocations) plus freed pages xzone malloc keeps;
    `malloc_zone_pressure_relief` after a window arrives helps little.
    Next try: build fewer day sections up front.
  - `glass`, `glassisland`, `notes`, `settingsbrowse`, `dayanim`,
    `treeanim` were 1–5 MB over in one run on a loaded Mac (idle itself 3 MB
    higher) and within budget in earlier runs; not confirmed as real.
    Re-measure on an idle Mac before working on them.
  - Fixed then: `notesbrowse` CPU (17.8 % → 6.6–14.7 %, budget 15) by
    reparsing only the edited line.

- A session page's conversation history and its Copy as Markdown are
  unit-tested with made-up transcripts (`crates/core/tests/fixtures/
  transcripts`) and drawn off-screen (`agent-history` fixture); not yet
  tried in the running app or against a real Claude Code transcript.

- Before a public release (security review, Nov 2026): downsample now-playing artwork and bound pasteboard text
  before converting it, Developer ID signing + notarization (then drop the
  cask's quarantine removal). (`cargo deny check` runs in CI and weekly and
  covers RustSec advisories, so a separate `cargo audit` is not needed.)
- Closed-lid mode asks for the password once per run of LiteNotch. Asking
  only once ever needs a launchd daemon via SMAppService, which needs a
  Developer ID; it would replace the prompt and the helper.

- Volume and brightness in the notch: unit-tested with fakes (keys
  decoded, step maths, permission, a tap that fails, writes that fail, the
  real tap's event path fed synthetic events) and sample sheets of the four
  layouts. Not yet tried in the running app: the real tap taking the keys,
  CoreAudio and DisplayServices actually changing the level, the listener
  on a Control Centre change, the tap being disabled and re-enabled by the
  system, the Accessibility prompt, and keyboards whose brightness keys
  arrive as F-keys or through a vendor driver.
- Two activities in the closed notch, the waiting dot, the Pause focus
  button and Settings › Notch are covered by unit tests and snapshots
  only; none has been used in the running app.
- The calendar: the core's alerts and the observer's logic are unit-tested
  (the observer against a fake store, including detail, save and delete).
  Not exercised: macOS's permission question and a real event coming due
  in the running app. A benchmark run with start-up commands does not start the
  observer, so it never raises that question. Not built: a "Join" button for
  the meeting link and choosing which calendars count. An event over
  several days on each of its days is unit-tested; not yet seen in the
  running app. The Calendar tab's list and strip are tested with
  snapshots and one real window (the lit days on opening). Seen in the
  running app (Nov 2026): opening on today, the strip with today's ring,
  all-day events. Not yet seen there: the lit range on opening after its
  fix, and loading earlier days while scrolling up (snapshots cannot
  scroll).
- Reading other apps' notifications (`SystemNotificationObserver`) is
  unit-tested against a fake accessibility tree only. It has never run
  against the real Notification Center, because that needs the user to grant
  Accessibility; the banner subroles and identifiers it looks for may need
  adjusting on a given macOS version.
- Hover-to-open and hover-to-close were checked in the real window; clicking
  (open, close on the tab-bar background, buttons) is covered by `AppModel`
  tests but not by a real click.
- Media transport commands (play/pause/next) are sent through the helper but
  were not exercised against a real player.
- Raising a session's own terminal window: the Terminal script was run by
  hand (it finds a tab by its device and raises it), and the CLI finds the
  device. Not exercised: the click in the real app, macOS's "LiteNotch wants
  to control Terminal" question (which, like Accessibility, an ad-hoc signed
  build has to be asked again after an update), and the iTerm2 script
  (written from its scripting dictionary, never run).
- The Island notch style has been seen on a Mac without a notch only, not
  on one with a notch.

- Unverified against a live Claude Code session: whether the terminal's own
  permission dialog is delayed while the hook waits for the notch.
- The sleep-leak fix (trap, marker, Restore) is tested with the fake
  `pmset` and a fake runtime port; the real admin prompt for Restore, a
  real restart or shutdown with the mode on, and a SIGKILLed real helper
  have not been exercised.
- Closed-lid mode's helper is tested as the real shell loop with `pmset`
  swapped for a log (on, off, on again, pipe closed, process gone, junk, the
  cap, a pipe that cannot be opened). The real admin prompt and the real flag have not been exercised
  since the helper moved from a polled sentinel file to the pipe.
- In-app updates and the analytics backend. Releases already go to GitHub
  Releases with a Homebrew cask (see Releasing); in-app updates would read a
  static JSON manifest (version, URL, sha256, minimum OS) next to those
  archives. Analytics upload needs an HTTPS endpoint that accepts
  `analytics::UploadBatch`. Both want a Developer ID certificate and
  notarization first; today the app is ad-hoc signed.
- Closed-lid mode turns the display off when the lid closes. The lid is
  not polled: `platform::display::LidWatcher` listens for the power
  manager's clamshell-changed message, only while the mode is on. Checked
  with a fake lid in tests and the watcher's start/stop on this Mac, not yet
  with a real lid closing.
- Usage limits (branch `poc/usage-gauges`), tried in the running app: the
  Claude Desktop's sign-in (real claude.ai answer, Team plan), Claude Code's
  login reading (real Anthropic answer), the gauges in the closed notch for
  both, the Agents list. Not tried: Codex gauges in the notch with a real
  Codex session (tagged Beta in Settings), a real 429 from Anthropic (the
  backoff), a redirect from either server, the Keychain asking again after
  Claude Code renews its login (reported every ~8 h, unverified), several
  Claude Code profiles (`CLAUDE_CONFIG_DIR`, treated as one account), and
  the info buttons in the real panel.
- Volume mixer: unit-tested against a fake (`MixerTests`, `PageKeyTests`)
  and drawn off-screen only. Not tried in the running app: a real tap
  muting an app, macOS's audio recording question and a denial, a
  Bluetooth switch while muted, the browser helper grouping on real
  processes, the slider against a real device, and per-app volume's
  aggregate device and IOProc (whether the sound really gets quieter, a
  multi-channel output, a Bluetooth switch while scaled).
- The EQ preset library, the graph editor and per-app presets:
  unit-tested and drawn off-screen only (Dec 2026); not tried in the
  running app (dragging, the menus, Rename's field), and Off was not heard
  to bypass all apps' EQ.
- Mixer up to 120 %, Match loudness and the limiter: unit-tested on
  synthetic signals and measured once through real Core Audio (CPU only);
  nobody has listened to them, nor seen the slider's 100 % tick, in the
  running app.
- Equalizer: unit-tested (the math, the C filter on a sine, the controller
  against a fake) and run once through the real Core Audio path in
  `EqualizerE2ETests`; not tried in the running app, and nobody has
  listened to whether the sound changes.
- Usage gauges following the front terminal tab are unit-tested only
  (core and shell); not yet tried in the running app with real Terminal
  or iTerm2 tabs.
- Usage gauges following the front VS Code window are unit-tested only
  (title parsing and the observer with fakes, the core's rule); the real
  Accessibility read of VS Code's title has not been tried in the running app.
- Shortlist from the Notchy comparison, deliberately not built to keep the
  app small: none left. (Listening ports were built in Utilities and the
  file shelf at the owner's request, both Dec 2026; see Shelf above.)
- The Shelf (Dec 2026) is unit-tested and drawn off-screen only. Not tried
  in the running app: a real drag from Finder onto the closed notch (that
  the transparent part of the panel lets drags through to the apps below,
  that SwiftUI keeps the `.fileURL` type registered next to Home's own
  drags), dragging tiles out to another app, AirDrop, the share menu,
  the context menu, and the hover close after a drag that left. Not
  built: Quick Look on Space (needs a `QLPreviewPanel` data source in the
  responder chain of a panel that is rarely key), a count in the closed
  notch (see Shelf), and LocalSend / Quick Share for Android and Windows
  (the owner is reviewing the protocols).
