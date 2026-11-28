# LiteNotch guide

The [README](../README.md) shows what LiteNotch does. This page has the
details: the rules behind the closed notch, every appearance option, coding
agents, and what LiteNotch asks of macOS.

Point at the notch to open it, move away to close it. In the open panel a
two-finger swipe left or right changes tab; over Home's big card, up or
down moves between the day, the gauges and now playing.

- [The closed notch](#the-closed-notch)
- [Heads-ups and reminders](#heads-ups-and-reminders)
- [Calendar](#calendar)
- [Appearance](#appearance)
- [Coding agent details](#coding-agent-details)
- [Permissions and privacy](#permissions-and-privacy)
- [Installing without Homebrew's checks](#installing-without-homebrews-checks)

## The closed notch

With several things running, the closed notch shows the most pressing one on
the left and the next, dimmed, on the right. The order out of the box: a
meeting agenda you are running, an event about to start, a countdown, a focus
session, music, keep awake, a working agent, then the work day.

- A permission request or a notification takes the whole notch while it is up.
- A dot means a Claude Code session is waiting for you.
- During a focus session only what cannot wait comes through: permission
  requests, calendar reminders, finished timers and the last usage warning.
  The rest arrives in the break.

**Settings › Notch** reorders the list, keeps an activity on Home only, shows
one activity instead of two, or turns the dot off. Its preview shows the
result for a few typical situations.

## Heads-ups and reminders

For a few seconds the closed notch can show one thing, then go back. These
never land in the inbox. They are set in **Settings › Timer** (the new song in
**Settings › Music**; eye break, water and stretch in **Settings › Day**):

| Heads-up | When |
|---|---|
| **Heads-up before it ends** | A focus session or countdown has 1, 3, 5 or 10 minutes left. |
| **A new song** | The track changes. |
| **A few words after a break** | A break ends (not when you skip it). |
| **Eye break** (off by default) | Every few minutes at the screen: a blinking face and "Look away". |
| **Water** and **Stretch** (off by default) | A gauge falls below 20 %, and again when it runs empty. |
| **Still working on a break** | A break is running and the keyboard or mouse is in use. |

Water and stretch are two gauges that run down while you are at the Mac.
Fill water with **Drank**: a 200 ml cup fills half the tank, and a cup right
after another counts as 50 ml, so spacing them out (15 minutes) counts more.
Fill stretch by tapping **Stretch** once per movement. Show them on Home with
**Settings › Day › Home's big card: Body** (water alone, or water and stretch
side by side). **Auto** shows the gauges when one is low (below 20 %), a new
song for a minute, the gauges again below 50 %, then the day or music. They
replace the older Move reminder; its setting carries over.

Eye break and the gauges count only minutes you are at the Mac: screen on and
unlocked, lid open (or an external display connected). The eye break starts
over and the gauges stand still when you lock the screen, the Mac sleeps or
the lid closes.

## Calendar

Turn it on in **Settings › Calendar**. Reminders come a few minutes before an
event (you choose how many, or none) and when it starts; the closed notch
counts down in between. All-day events are listed but never announced.

The **Calendar** tab (beside the inbox) opens on today and scrolls back into
past days and ahead into the coming weeks, reading more as you reach either
end (up to 16 weeks). Finished events are dimmed.

- **The dates along the top**: one circle per day that has events. Today's has
  a ring. The days you can see in the list are highlighted together; click a
  circle to jump to that day, or **Today** to come back. Scroll the dates
  sideways with two fingers.
- **An event**: click it for everything in it: time, place, link (shown and
  copied, never opened), guests and their answers, notes.
- **New event** and **Edit**: title, start, end, calendar, place, link and
  notes. For a repeating event a change applies to that occurrence only.
  Inviting people, and changing an event that has guests, is done in
  Calendar: macOS lets apps read guests but not add them, and changing a
  meeting sends every guest an update, which Calendar asks you about.

## Appearance

All in **Settings › General**; the defaults are the original look.

| Setting | Choices |
|---|---|
| **Theme** | System, Dark or Light, for the open panel. |
| **Accent** | macOS's accent colour, black/white to match the theme, four presets, or any colour (the rainbow swatch opens a strip and an eyedropper). |
| **Notch** | **Attached** hangs from the top edge in the notch's shape. **Island** is a small capsule inside the menu bar, with notifications and the panel just below it. Without a notch, both show what's running in one row. |
| **Closed notch** | Without a notch only: **Always dark**, or **Match theme** so it turns white in the light theme. A real notch is always black. |
| **Shrink** | With a notch: **Always** keeps the sides of the notch clear while closed. Without one: **When empty** or **Always** turns the closed notch into a thin strip at the top edge. Peeks, notifications and requests still show. |
| **Panel** | **Solid**, or **Glass** for macOS 26's Liquid Glass. Permission requests always use Solid so they stay readable. |

## Coding agent details

Which agent supports what is in the [README](../README.md#coding-agents).

- Connecting adds LiteNotch's hooks to the agent's own settings file:
  `~/.claude/settings.json` (with a backup, `settings.json.litenotch-backup`),
  `~/.codex/hooks.json`, `~/.gemini/settings.json`, or
  `~/.gemini/config/hooks.json` for Antigravity. Sessions already running
  pick it up at their next prompt.
- The command line does the same as **Settings › Agents**:
  `litenotch hooks install|uninstall|status --agent codex` (or `claude`,
  `gemini`, `antigravity`, `all`).
- Codex's usage limits are read from its own session logs, which it updates
  with every reply. After a quiet spell they show as reset until Codex's next
  reply. That log format is Codex's own and may change; if it does, the limits
  stop showing and nothing else is affected.
- **Allow** stays inert for a moment after a request appears, so a click
  already on its way can't approve something you haven't read.
- **Settings › Agents › Wait for my answer** sets how long a request waits
  before the agent asks in its terminal instead.
- Only one copy of LiteNotch should be connected to Claude Code. If you ran
  others (a test build, a copy in another folder), LiteNotch says so at start
  and **Settings › Agents** offers **Remove them**.
- Claude Code sessions started from the Claude desktop app's Code tab use the
  same settings file, so they should appear too (not yet tried). Ordinary
  Claude Desktop chats have no hooks.
- Gemini CLI may need hooks turned on in its settings in some versions.
  Antigravity's connector is built from its documentation and has not been
  run against the real app yet.

## Permissions and privacy

LiteNotch works without any permission. Four optional features need one:

- **Other apps' notifications** (Settings › Notifications): Accessibility, in
  **System Settings › Privacy & Security › Accessibility**. macOS forgets it
  after every LiteNotch update; **Reset and ask again** restores it.
- **Raising a session's terminal tab**: the first click on a session asks
  whether LiteNotch may control Terminal or iTerm2. Without it, the terminal
  app still comes forward.
- **Calendar**: macOS asks when you turn it on. If you said no, choose **Full
  Access** under **Privacy & Security › Calendars**. LiteNotch writes to a
  calendar only when you add, edit or delete an event in its Calendar tab.
- **Keep awake with the lid closed**: your administrator password, once each
  time LiteNotch starts. It turns itself off after 12 hours and when
  LiteNotch quits.

Everything stays on your Mac. Clipboard history is kept in memory unless you
turn on **Keep after restart**. **Settings › Privacy** shows how often each
feature was used (counts only, never what you copy, play or type); nothing is
sent anywhere.

The one exception is the update check: **Check for updates**, or **Check
automatically** (off until you turn it on), asks `api.github.com` for the
newest release. It sends no version or identifier, and never downloads or
installs anything.

## Installing without Homebrew's checks

Recent Homebrew (7 and later) loads a third-party tap only after
`brew trust tangnatta/litenotch`; without it, install and upgrade stop with
"Refusing to load cask … from untrusted tap". The beta cask
(`litenotch@beta`) replaces the stable one, so uninstall one before
installing the other; `brew upgrade` never moves you between them. After an
install or upgrade the cask opens LiteNotch.

Without Homebrew: download the zip from the
[latest release](https://github.com/tangnatta/LiteNotch/releases), drag
**LiteNotch** into **Applications** and open it. The first time macOS
refuses: click **Open Anyway** in **System Settings › Privacy & Security**.

The app isn't notarized yet, so the Homebrew cask removes macOS's "downloaded
from the internet" flag after installing (recent Homebrew warns that this
`postflight` step is deprecated; it still works). To check the download
yourself, compare `shasum -a 256` of the zip with the `.sha256` file on the
release page, or build from source. `brew uninstall --cask --zap litenotch`
also deletes settings and history.
