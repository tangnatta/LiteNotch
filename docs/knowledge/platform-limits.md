# Platform API limits and gotchas

Each private or undocumented API can break without notice; none may take
anything else down with it. Private functions are looked up at run time with
`dlsym`, never linked by name ([ADR 0050](../adr/0050-private-apis-dlsym.md)).
Re-check this list on every macOS update. CLAUDE.md's "Private and
undocumented APIs" is the source of truth; add new ones there.

## Apple private or undocumented

| API | Where | What breaks | How to check |
|---|---|---|---|
| MediaRemote (`MRMediaRemoteGetNowPlayingInfo`, notifications, `SendCommand`, `SetElapsedTime`), loaded into the entitled `/usr/bin/perl` | `macos/NowPlayingHelper/nowplaying.m` | Now playing, progress ring, track peeks, transport, seek | Play something in a browser tab |
| `responsibility_get_pid_responsible_for_pid` | `nowplaying.m` | The wrong app named as the player | |
| `CGSMainConnectionID` / `CGSCopyManagedDisplaySpaces` | `FullScreenSpaces.swift` | "Shrink in full screen" stops shrinking | Turn it on without a notch, make a video full screen |
| `AppleClamshellState` (IOPMrootDomain property) | `crates/platform/src/display.rs` | Closed-lid mode cannot tell the lid is shut | |
| `com.apple.screenIsLocked` / `…Unlocked` | `ScreenPresence.swift` | Reminders and gauges count time while locked | |
| Notification Center's accessibility tree | `SystemNotificationObserver.swift` | Other apps' banners stop appearing | Never yet run against the real one |
| DisplayServices brightness | `LevelSystem.swift` | Brightness keys go back to macOS's overlay | Press the brightness keys with the level HUD on |
| `x-apple.systempreferences:` URLs | `Bridge.swift` | "Open System Settings" opens the wrong pane | |
| `_hasActiveAppearance` | `NotchPanel` | Glass is grey again | `NotchPanelTests` |
| Process taps and private aggregate devices | `Mixer.swift`, `Equalizer.swift` | Mixer and EQ | `MixerE2ETests`, `EqualizerE2ETests` |

## Other vendors' undocumented formats

- Claude Code session transcripts (token totals, activity, history), Codex
  session logs, Antigravity transcripts and its local `language_server`.
- `claude.ai/api/organizations/{org}/usage` and Claude Desktop's cookie store
  (Chromium `v10`, the `Claude Safe Storage` key).
- `api.anthropic.com/api/oauth/usage` and the `Claude Code-credentials`
  Keychain item.

## Gotchas found the hard way

- **Ad-hoc signing** loses permissions on every rebuild (identity = cdhash);
  System Settings still shows them on.
- **Keychain Deny** is not remembered for `/usr/bin/security`; LiteNotch stops
  automatic readings until the user clicks, so macOS does not ask on every app
  switch.
- **Pasteboard:** read only types the copying app declared. Asking for another
  type makes the system convert the data, costing seconds of CPU.
- **Accessory apps have no main menu,** so ⌘A/C/V/X/Z do nothing in fields
  unless the panel sends the standard actions itself
  (`NotchPanel.performKeyEquivalent`). Fields must take the keyboard on mouse
  down, or drag-select does nothing.
- **Glass** reads the window's NSAppearance, not SwiftUI's `colorScheme`, and
  draws its active look only in a key-like window.
- **`ImageRenderer`** never draws glass, and draws a `.draggable` view as a
  yellow "no" placeholder.
- **SwiftUI `clipShape`** does not reach a hosted NSView; such views clip
  themselves.
- **`NSLayoutManager`** holds its text storage weakly.
- **`TimelineView(.explicit)`** with past dates redrew nonstop; hand it only
  times to come (`ChangeSchedule`).
- **Mission Control** has no public "is open" signal.
- **Brightness** changes made elsewhere have no notification without polling.
- **EventKit** can read attendees but cannot add them; full access is the only
  level that allows reading.
- **Apple Notes** has no API, no change notification and no compare-and-set;
  writes delete pictures.
- **`osascript`** runs with no locale; non-ASCII literals are passed as
  `\u` escapes.
- **Threads with no run loop** (the core's callback thread, GCD queues without
  `.workItem`) do not drain autorelease pools; freed memory then stays with the
  process.
- **The audio recording permission** has no public way to ask whether it is
  granted.
- **A muted process tap** silences only while a running device reads it.
- **`softwareupdate -l`** lines are fixed English C strings, not localised.
- **A Unix socket path** over 104 bytes fails.
- **`SMAppService`** may refuse a copy outside /Applications.
