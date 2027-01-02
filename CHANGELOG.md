# Changelog

What changed in each release. The release workflow copies the section whose
heading is the version (`## 0.2.4`) into the GitHub release notes, so add
the section in the pull request that bumps the version in `Cargo.toml`.

## 0.3.0-beta

LiteNotch is now signed with a stable certificate when the release has
one, so macOS keeps the permissions you gave it (Calendar, Accessibility,
audio, control of Terminal) across updates. The first release signed this
way asks once more.

### New
- **Utilities tab** (off by default, Settings › Utilities): an overview of
  cards and a page per tool: sound devices, the volume mixer, the
  equalizer, startup disk, pending updates, clean up, Downloads, build
  folders and listening ports.
- **Volume mixer**: a slider per app up to 120 %, mute per app, the output
  and the microphone. Silent apps wait behind Show all, and each app's level
  and mute are remembered.
- **Equalizer**: ten bands with five built-in presets and your own, edited
  on a graph (drag, or ← → and ↑ ↓). One preset for all apps, and Off or
  another preset per app from the mixer. **Match loudness** (on by default)
  keeps a preset as loud as Flat, and a limiter at −1 dBTP always keeps
  the output from clipping.
- **Shelf** (Settings › Utilities): drag files onto the notch to keep them
  at hand; the panel opens on the Shelf with a drop zone while you drag.
- **Session history**: a Claude Code session's page shows the conversation
  so far, with Copy as Markdown to carry it into a new session.
- **Lyrics** (Settings › Music): synced lyrics from lrclib.net beside the
  song, filled word by word where the timing is known.
- **Home layouts**: Classic, Cards, or your own grid of tiles and stacks.
- **Volume and brightness** can show in the notch instead of macOS's
  overlay.
- **Settings search** and **Settings › Privacy**: every permission and
  every request that goes out, in one place.
- **Keyboard**: a shortcut opens the panel, arrows walk tabs and rows,
  Return presses, Esc closes; a guided tour on first launch.

### Improved
- Home, Timer, Music and Wellness divide the same way, and nothing is cut off: the artwork is larger, and today's Wellness numbers always show in full. The Island panel is a little narrower on a display without a notch.
- Wellness cards: the bars fill the card down to its bottom edge again, with the numbers on them.
- **Lyrics** fade and soften at the top and bottom, as in Apple Music, while the lines around the one being sung stay sharp. Scrolling by hand now holds the lines until you stop for 3 seconds or tap a line, which jumps the song there. The current line is a size larger.
- **Utilities › Can be cleaned** lists app caches one app at a time, largest
  first, each with its own Move to Trash. An app's cache waits while the app
  runs ("Quit Spotify first"). Apple's own caches and LiteNotch's are never
  listed; caches under 1 MB are summed in one line.
- Approvals and questions now stay on Liquid Glass when you chose Glass, in dark and light, with a scrim under the text so it reads over any wallpaper. Light accent text, warnings and Deny are a little darker to keep that contrast.
- Every part of the app follows your theme and material: the Settings › Notch preview now draws the closed notch as the real one does (Match theme, Glass) instead of always black.
- The preview GIFs, the social card and the launch video show the glass as the app draws it: active and dark.
- **Icons**: the selected tab and sidebar rows show filled icons, the larger
  icons on Home and Utilities cards have two-tone shading, and icon sizes
  follow one scale.
- The tab bar puts Shelf before Wellness by default.
- Limits in the notch follow the terminal tab or VS Code window in front,
  not the whole app.
- Utilities, Wellness and Settings scroll alike: past a page's end the
  next swipe steps to the next one.
- AppKit's AutoFill is off (no field takes passwords), which saves its
  background service.

### Fixed
- **Settings from a newer version are kept.** An older LiteNotch opening a
  state file written by a newer one used to save it back without every
  section it did not know, so the newer build then showed defaults. Keys
  it does not know are now written back untouched.
- **Equalizer and per-app volume** no longer silence everything when macOS
  has not let LiteNotch record system audio: a tap that hears nothing while
  apps play is undone, and the page asks for the permission. The tap is
  also read from the right input when the output has a microphone of its
  own.
- **Lyrics** are found when the player's album, title ("feat. …") or
  length differ slightly from LRCLIB's: an exact lookup that finds nothing
  falls back to a search that only accepts the same song (within 3 s).
- A Home row or Wellness card under the pointer keeps all four corners and no longer touches the tile beside it.
- Swipes keep working while the panel has the keyboard; only a text field
  being typed in holds them.
- A click in a panel opened by hovering now gives it the keyboard.
- Closed-lid keep-awake restores sleep if its helper is stopped, and
  offers Restore if it was killed.
- A resumed track keeps its artwork after another app played.
- Shrink in full screen works on Macs with a notch.

### Known issues
- Typing in a long note uses more memory than our budget (about 90 MB
  while typing, back down after). It comes from macOS's TextKit 1 text
  engine, which the editor needs for tables.
- The Calendar tab and Settings can use a few MB more memory than their
  budgets on a busy Mac.

## 0.2.13-beta

### New
- **Notes tab** (off by default, Settings › Notes): read and edit your
  Apple Notes from the notch, with styles, lists, tables, Notes' own
  shortcuts and Copy as Markdown. If a note changed in both places you see
  the difference and choose which to keep. Notes with pictures and locked
  notes are read-only.
- **Wellness tab** (off by default, Settings › Wellness): your day in
  cards beside your usual, with every number a swipe down. The history
  stays on this Mac and can be deleted in Settings.
- **Wander gauge** (off by default, Settings › Day): runs down while you
  are at the Mac and fills while you are away. With Wellness on, it also
  shows how your day went.
- **Shrink in full screen** (off by default, Settings › General, on a
  display without a notch): the closed notch shrinks while a full-screen
  app is showing.

### Improved
- **Tab bar**: Calendar and Notes moved to the left with the other pages.
  Five show at a time and move along with the page you are on.
- Water and stretch levels survive a restart.
- The notch hides in Mission Control, where it covered the Spaces bar.
- With Glass: full blur while the panel is open, and on a display without
  a notch, Closed notch: Always dark is dark glass instead of solid black.

### Fixed
- **Glass follows the theme**: a Light theme on a Dark Mac drew dark
  glass; the panel's glass now follows the theme chosen in LiteNotch. Dark
  glass is darkened a little so its text stays readable over a bright
  window behind.

## 0.2.12

The second stable release this month. It brings everything from
0.2.11-beta and 0.2.12-beta; those sections below have the details.

### New
- **Lid mode limit** (Settings › Keep awake › Lid mode ends after): 4, 8,
  12 or 24 hours, counted only while the lid is closed or nobody is using
  the Mac.
- **Antigravity limits** in Agents › Usage and the closed notch, and
  **spend by agent** with a Tokens | Cost switch.
- **Clipboard shortcut** (off by default, Settings › Clipboard): a key
  such as ⇧⌘V opens your clipboard history at the pointer.
- **Tab changes slide** from the side of their tab.

### Improved
- Approvals name the agent that asked; Antigravity on Turbo no longer
  holds every command in the notch.

### Fixed
- **Keep awake with the lid closed** ended 12 hours after it was turned
  on, even if the lid had been opened and used since.

### Removed
- **Gemini CLI**, now replaced by Antigravity.

## 0.2.12-beta

### Improved
- **Day is part of Wellness** in Settings: day progress, office hours and
  icons sit with the gauges and the eye break.
- Wellness cards give their numbers a row of their own, and the wander chart
  uses the card's width.
- Reduce Motion now also stills the progress ring and the day icon.
- Session states and usage gauges near their limit are marked by shape as
  well as colour.
- **Settings by task**: General, Look, Notch, Agents, Notifications, Timer &
  breaks and so on, with a header over each group. Look choices have their
  own section, every "Briefly show" note is in Notch, and eye break, water
  and stretch are in Timer & breaks.
- **The Mac tab is now Utilities**, with the speaker and microphone pickers at
  the top (in Settings › Utilities while the tab is off).
- **Settings › Notch** shows the preview first, then the order with an eye on
  each row. The microphone and camera have one switch each, there.
- **Microphone and camera in use rank first**, so a meeting or an event
  cannot push them out of the closed notch.
- **Clearer Settings**: brief notes start "Briefly show", alerts "Notify
  me", captions are one line; General's "Notch" row is now "Style" and the
  big card choice "Body" is "Water and stretch".
- A question from an agent is headed "Question", not "Approval needed".
- Settings > Notch shows its switches first; "Gauge colour" shows only while
  limits are in the notch.
- An agent connected without limits has an "Add limits" button, and the
  Music tab's "Turn on" turns now playing on where you are.
- The Inbox offers other apps' notifications only while it is empty.
- **A calmer Agents > Usage**: 7 and 30 days are one view, a bar a day over
  a list by project or model; the legend shows each agent's cost and picks
  it out of the bars.

### New
- **Office hours as a strip** (Settings › Day): drag the two handles over
  a day-and-night sky, or focus one and press ← / →.
- **Lid mode limit** (Settings › Keep awake › Lid mode ends after): 4, 8,
  12 or 24 hours. It counts only while the lid is closed or nobody is
  using the Mac; opening the lid or typing starts it over.
- **Tab changes slide**: the page slides in from the side of its tab and
  the highlight in the tab bar slides with it.

### Fixed
- **Keep awake with the lid closed** ended 12 hours after it was turned
  on, even if the lid had been opened and used since, so the next close
  put the Mac to sleep.

## 0.2.11-beta

### New
- **Antigravity limits**: once connected, each model group's five-hour and
  weekly use shows in Agents › Usage, Settings › Agents and, one gauge per
  group, in the closed notch.
- **Spend by agent** in Agents › Usage: today's and the week's estimated
  cost, bars stacked by agent, and a Tokens | Cost switch.
- **Clipboard shortcut** (off by default, Settings › Clipboard): a key
  such as ⇧⌘V opens your clipboard history at the pointer.

### Improved
- **Antigravity on Turbo** no longer holds every command in the notch, and
  its subagents count under the session that started them.
- Approvals name the agent that asked.

### Removed
- **Gemini CLI**, now replaced by Antigravity. An old hook left behind does
  nothing.

## 0.2.10

The first stable release since 0.2.5. It brings everything from
0.2.6-beta to 0.2.10-beta; each of those sections below has the details.

### New
- **A Calendar tab**: scroll back and ahead with a date strip, open an
  event, add or edit your own (with link and notes).
- **Water and stretch gauges**, **day progress**, and a **two-finger
  swipe** between tabs and Home's cards.
- **Usage limits in the closed notch** (off by default) for Claude Code,
  Claude Desktop and Codex, and **Settings › Agents as one list** with a
  Connect button per agent.
- **Codex, Gemini CLI and Antigravity** sessions in the notch.
- **A welcome** on first launch.

### Improved
- One spacing scale and a consistent look across the panel; on a display
  without a notch the closed notch matches the menu bar's height.
- Peeks and pop-ups fit their text; smoother Calendar scrolling.
- Updates know about both Homebrew channels (stable and beta).

### Fixed
- Banners no longer leave a black band without a notch or cover the
  camera in the Island style.
- Approving a plan from the notch lets Claude implement it; Answer in
  Terminal brings the terminal forward.
- Updating no longer ends with "The application cannot be opened".
- Usage gauges drop to 0 % when their window resets; day progress no
  longer costs CPU in the evening; long questions show as a form.

## 0.2.10-beta

### Improved
- **One spacing scale across the panel**: tabs, cards and Settings rows
  line up the same way everywhere. Home's big card is a little narrower,
  the usage bars a little wider, Settings rows slightly tighter.
- **A consistent look**: text, icon and button sizes, tags, the Back
  button, disabled controls and empty rows follow one set of rules
  (`DESIGN.md`). Animations are shorter and turn off with Reduce Motion.
- **Without a notch, the closed notch is as tall as the menu bar** in the
  Attached style, instead of a fixed height.

### Fixed
- **Banners sit in the right place**: flush with the top edge on a display
  without a notch (no more empty black band above), and below the menu
  bar in the Island style instead of covering the camera.

## 0.2.9-beta

### New
- **Usage limits in the closed notch** (Settings › Agents › Limits in the
  notch: Off, Ring or Bar; off by default). While Claude Code, Claude
  Desktop or Codex is in front, two gauges show how much of the five-hour
  (**5**) and weekly (**W**) windows is used, with a line for how far each
  window is toward its reset. Colour by the accent, red from 90 %, or by
  usage.
- **Settings › Agents is one list**: one row per agent, what it gives, its
  limit bars, and one Connect / Disconnect button. Connecting Claude Code
  or Claude Desktop also reads its limits (see Permissions and privacy in
  the README).

### Improved
- **Peeks fit their text everywhere**: with the waiting dot, the
  five-minutes-left warning, and on a display without a notch.
- **Smoother Calendar scrolling**, using less CPU and memory.
- **Stretch: one tap per movement**, three fill the gauge.

### Fixed
- **Updating no longer ends with "The application cannot be opened".**
  Homebrew can't start apps from a cask, so the cask no longer tries. The
  update command (also the one **Check for updates** copies) now ends with
  `open -a LiteNotch`, since an update quits it.
- **Approving a plan from the notch now lets Claude implement it.** Before,
  Allow on a plan was not taken as approval and Claude stayed in plan mode.
- **Answer in Terminal brings the terminal forward**, on the session's own
  tab in Terminal and iTerm2.
- **Usage gauges drop to 0 % when their window resets**, instead of
  showing the old figure until something else changed.
- A server asking LiteNotch to wait can no longer stop limit readings for
  longer than 30 minutes.
- Quitting LiteNotch with `kill` or Ctrl-C right after it starts now saves
  and quits cleanly.

## 0.2.8-beta

### Improved
- **Calendar tab: scroll back and ahead, with a date strip.** The tab
  opens on today and scrolls into past days and further ahead, reading
  more as you go, with a line between days and finished events dimmed.
  Along the top, a circle per day that has events; one highlight slides
  over the days you are looking at, and a click jumps to that day. Today
  has a ring, and a **Today** button brings you back. All-day events are
  listed too (never announced).
- **New event and Edit take a link and notes.** Inviting people is still
  done in Calendar: macOS lets apps read guests but not add them.
- **Pop-ups beside the notch fit what they say.** A short line such as
  "Relax" makes a small shape, and a new song's artwork sits right beside
  the camera instead of across an empty gap; long text still scrolls.
- **Even spacing around music** in the closed notch: the artwork and the
  bars sit as far from the ends as from the bottom.
- **Settings › General is one list again**, with notch style, closed
  notch, Shrink and Panel shown without a "More options" fold.

### Fixed
- A past event's page no longer stays open after the Calendar tab closes.
- The update check refuses a redirect away from HTTPS.

### Security
- The benchmark switches (`LITENOTCH_DATA_DIR`, `LITENOTCH_BENCH_*`) are
  no longer in the app: another program could relaunch LiteNotch with them
  to change settings or Claude Code's hooks without a click. Only a
  separate benchmark build has them now.

## 0.2.7-beta

### New
- **A Calendar tab.** With Settings › Calendar on, a calendar icon sits
  beside the inbox. It lists the next two days by day; click an event to see
  everything in it: when and how long, the calendar, the place, its link,
  the organizer, who is coming and who has not answered, and the notes.
  - **New event, Edit and Delete** change your calendar from the notch:
    title, start, end, calendar and place. Moving the start keeps the length.
    For a repeating event, a change or delete applies to that one occurrence.
    Delete asks once more before it acts.
  - An event with guests (yours or someone else's invitation), or one in a
    calendar that cannot be changed, shows **Open Calendar** instead: changing
    a meeting sends every guest an update, which Calendar asks you about.
  - Clicking a calendar reminder, or the event on Home, opens that event.
  - A link in an invitation is shown with a **Copy** button; LiteNotch never
    opens it.
- **Water and stretch gauges** (Settings › Day, each off by default). They
  run down while you are at the Mac and stand still while it is locked,
  asleep or shut. Click the tank (or **Drank** / **Stretch**) to fill it: a
  cup adds 200 ml to a 400 ml tank, or as little as 50 ml right after the
  last one, so spaced-out cups count more. The notch says so once below
  20 % and once when empty. Home's big card can show them (**Body**: water
  alone, or water and stretch), and the closed notch can show the one that
  empties first (Settings › Notch). No daily total, no warning colours.
  They replace the **Move** reminder; its setting carries over.
- **Two-finger swipe** in the open panel: left or right moves one tab (round
  from Settings back to Home); up or down over Home's big card moves between
  the day, the gauges and now playing, with page dots on the card. A page you
  picked, or a tap on Drank, Stretch or a music button, keeps that card until
  the panel closes.
- **Day progress**: the day now turns over at 03:00, so a late night still
  counts as the day it started. With the sun icon, Home's day card is a sky
  for the time of day. **Animate** (Settings › Day) lets the sun turn and the
  tree sway, and the icon choice shows its icons.
- **Codex's usage limits** in Agents › Usage, read from Codex's own session
  logs (no request leaves your Mac).
- **A welcome on first launch**: the panel opens once and says how to open,
  close and quit LiteNotch.

### Improved
- Settings lists its sections most-used first, and General folds the choices
  that need explaining under **More options**. **Settings › Day** holds day
  progress, the eye break, water, stretch and Home's big card; the separate
  Home section is gone.
- The eye break's face is `O-O`, blinking to `>-<`.
- The colour eyedropper moved to the Clipboard tab, where picked colours land.
- The README is shorter, with the details in a separate guide.

### Fixed and under the hood
- **Day progress cost about 3 % CPU every evening.** Once the work day had
  ended, the closed notch's sun, moon or tree kept redrawing until the next
  day started. It now redraws only when the icon changes. A new benchmark
  scenario measures a day that is already over.
- **A question with a paragraph of context showed as raw text** in the notch
  instead of the question form: questions over 300 characters were refused.
  Now any up to 2000 characters is a question; a long one shows its start with
  an inline **More / Less**, so the choices stay in sight.
- Calendar text from invitations (notes, links, names) is cleaned of
  invisible and direction-changing characters and capped before it is shown,
  like event titles already were.
- The macOS permission prompt for calendars now says LiteNotch can change
  events, and when.
- `litenotch status` no longer includes the text the closed notch shows
  (a notification's or an event's title), only what kind of thing it is:
  any program of yours could ask it, including ones without the calendar or
  Accessibility permission.
- Reading Codex's logs skips anything that is not a plain file, and a log
  dated in the future no longer holds back the real limits.
- The README's previews show the Calendar tab and the gauges, in one locale
  whatever the Mac's (a Thai Mac drew Buddhist-era years in the edit form),
  and a long Settings page in a preview no longer squeezes its rows together.
- Hover tests wait for the panel instead of a fixed time; one failed on a busy
  CI runner.

## 0.2.6-beta

### New
- **Codex, Gemini CLI and Antigravity in the notch.** Each shows its sessions
  like Claude Code does: working, waiting for you, finished, with a click to
  bring the terminal forward. Connect them in Settings › Agents (a row each,
  with Connect / Disconnect), or from the terminal with
  `litenotch hooks install --agent codex|gemini|antigravity` (or `--agent all`
  for every one that is installed); `uninstall` and `status` take the same
  option. Plain `litenotch hooks install` is still Claude Code.
  - **Codex** also gets Allow / Deny in the notch: it answers a permission
    request the way Claude Code does.
  - **Gemini CLI and Antigravity** have no hook that can answer an approval
    from outside, so the notch shows activity and "needs input" only; their
    own prompts stay in charge. Installing says so.
  - Your own hooks in those files are kept, and the first backup of each file
    is left beside it. Settings › Agents says which agents have no approval
    hook, so nobody looks for buttons that are not there.

### Improved
- **Updates know about both Homebrew channels.** Settings › General › Check
  for updates now follows your own channel: a beta build looks for the newest
  beta and copies `brew upgrade --cask litenotch@beta`; a stable build looks
  for the newest stable release and copies `brew upgrade --cask litenotch`.
  Before, a stable build would have been offered a beta it could not install,
  and a beta build a command for the wrong cask.
- **Long answer notes in questions are kept.** A choice's note over the old
  limit is no longer dropped: the notch shows the first 200 characters with an
  inline More / Less.

### Fixed and under the hood
- Tests check every connector against the payloads and config layouts in each
  agent's documentation.

## 0.2.5

### New
- **Launch at login.** Settings › General › Launch at login starts LiteNotch
  when you log in (off by default). macOS's own Login Items list stays in
  charge: a change made there shows up here too, and if macOS wants your
  approval the row offers a button to open Login Items.
- **Glass for the closed notch on a display without a notch.** With Panel:
  Glass and Closed notch: Match theme, the closed notch and the toast are
  Liquid Glass too, and the glass stays through opening and closing instead
  of fading out and back. With a hardware notch, Always dark or the default
  settings nothing changes; an approval is still drawn on the solid colour,
  and the Shrink strip stays solid.

### Fixed and under the hood
- The footprint benchmark covers two more cases (the closed notch in glass,
  and the panel open in the Island style with glass) and runs its scenarios
  side by side, so a full run takes about 35 s instead of about 5 minutes.
- README: new previews for 0.2.4-beta, a Day progress section and a
  Contributors section.

## 0.2.4-beta

### New
- **Progress ring around the music artwork.** While a song plays, the closed
  notch's artwork sits inside a ring that fills as the song goes: a rounded
  square in Attached, a circle in Island. It takes its space from the artwork,
  so nothing around it moves. Settings › Music › Progress ring turns it off
  (on by default).
- **Day progress has its own Settings section**, with an Icon choice: the sun
  and moon by the time of day, or a tree that grows through the day (seed,
  leaves, sapling, young tree, full tree; it never withers).

### Improved
- **Clipboard rows say they can be copied.** Under the pointer a row shows a
  pointing hand and "Copy" in place of its age.
- **Clear history also clears the colours you picked** from the screen. The
  button stays available when only colours are left.

### Fixed and under the hood
- Building the app uses Xcode's Swift when the selected tools are too old for
  Liquid Glass, and records the real SDK version.
- A socket server test no longer fails on a slow CI runner.
