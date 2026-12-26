<img src="macos/Icon/icon-256.png" width="128" alt="LiteNotch icon: a feather inside a screen with a notch">

# LiteNotch

Your MacBook's notch as a small control centre: music, a focus timer, your
next meeting, clipboard history, notifications, and your coding agents'
sessions and approvals. Point at the notch to open it.

<img src="docs/preview/overview.gif" width="680" alt="The closed notch showing what's playing, then the panel opening on Home, Timer and Clipboard, then a Claude Code permission request">

> **Early beta** for Apple silicon, macOS 14+. About 15 MB of memory and
> under 0.5 % CPU while idle.

## Testing this preview branch

> This is the `preview/phase5` branch: a test build for colleagues, not a
> release. Settings it saves still load in the released app.

**What is new here:** Home widgets you can arrange and stack (Classic and
Cards layouts), a Wellness tab (water, stretch, eye break), synced lyrics on
the Music tab (from lrclib.net, off until you turn it on), a rich Notes
editor for Apple Notes, a Utilities tab, keyboard control (Settings ›
Keyboard), sub-pages you switch with a vertical swipe or ⌥↑/⌥↓, a Privacy
page, and a lighter Liquid Glass light theme.

**Build and run** (Apple silicon, macOS 14+, Xcode, and Rust through
`rustup`):

```sh
git clone -b preview/phase5 https://github.com/tangnatta/LiteNotch.git
cd LiteNotch
scripts/build-app.sh          # → dist/LiteNotch.app
open dist/LiteNotch.app
```

Quit any installed LiteNotch first. The build is ad-hoc signed, so macOS asks
again for any permission (Accessibility, Calendars, Automation) after each
rebuild.

**Still being worked on:** lyrics use more CPU than they should while a line
changes, typing in a long note uses more memory than it should, and
word-by-word lyrics are coming. Please report anything odd with a screenshot
and which display you use (with or without a notch, Attached or Island).

## Install

You need an Apple silicon Mac with macOS 14 or later, and Homebrew. There are
two channels; install one of them only.

| Channel | What you get | Cask |
|---|---|---|
| **Stable** | Tested releases | `litenotch` |
| **Beta** | New features first, may have rough edges | `litenotch@beta` |

First, once (Homebrew 7 and later asks you to trust a tap):

```sh
brew trust tangnatta/litenotch
```

### Stable

```sh
# install
brew install --cask tangnatta/litenotch/litenotch && open -a LiteNotch

# update
brew update && brew upgrade --cask litenotch && open -a LiteNotch

# uninstall
brew uninstall --cask litenotch
```

### Beta

```sh
# install
brew install --cask tangnatta/litenotch/litenotch@beta && open -a LiteNotch

# update
brew update && brew upgrade --cask litenotch@beta && open -a LiteNotch

# uninstall
brew uninstall --cask litenotch@beta
```

Add `--zap` to an uninstall to also delete settings and history.

### Switching channels

`brew upgrade` never moves you between channels. Uninstall one, then install
the other; your settings are kept.

```sh
# stable → beta
brew uninstall --cask litenotch
brew install --cask tangnatta/litenotch/litenotch@beta && open -a LiteNotch

# beta → stable
brew uninstall --cask litenotch@beta
brew install --cask tangnatta/litenotch/litenotch && open -a LiteNotch
```

### Without Homebrew

1. Download the zip from the [releases page](https://github.com/tangnatta/LiteNotch/releases).
2. Drag **LiteNotch** into **Applications** and open it.
3. The first time, macOS refuses: click **Open Anyway** in **System Settings ›
   Privacy & Security**.

The app isn't notarized by Apple yet, so the Homebrew cask removes macOS's
"downloaded from the internet" flag. To check a download yourself, compare
`shasum -a 256` of the zip with the `.sha256` file on the release page.

## Getting started

An update quits LiteNotch, and Homebrew can't start it again, so the
commands above end with `open -a LiteNotch`. The first time, the notch
opens once to show you around.

- **Open**: point at the notch, or click it. **Close**: move away.
- **Change tab**: two-finger swipe left or right in the open panel.
- **Home's big card**, **Wellness pages**: two-finger swipe up or down.
- **Quit**: there is no Dock icon; use **Settings › General › Quit**.
- **Updates**: **Settings › Privacy & updates › Check for updates** tells you when
  your channel has a new version and copies the update command for you.

## Coding agents

<img src="docs/preview/approvals.gif" width="680" alt="A Claude Code permission request with Deny, Answer in Terminal and Allow, then one too long to review, with Allow withheld">

**Settings › Agents › Connect**, then start a new session. Allow or deny
requests and answer questions from the notch; a dot means a session needs
you.

| Agent | Sessions | Allow / Deny | Questions | Usage limits |
|---|:---:|:---:|:---:|:---:|
| **Claude Code** | ✓ | ✓ | ✓ | ✓ |
| **Codex** | ✓ | ✓ | | ✓ |
| **Antigravity** | ✓ | ✓ (terminal commands) | | |

<img src="docs/preview/questions.gif" width="680" alt="Three questions answered one at a time: a single choice, a multiple choice with an answer typed in, and an open question">

<img src="docs/preview/agents.gif" width="680" alt="Sessions from Claude Code and Codex, the waiting dot in the closed notch, and the limits of both on the usage page">

**Usage limits in the closed notch** (Settings › Agents › Limits in the
notch: Ring or Bar, off by default): while Claude Code, Claude Desktop or
Codex is in front, two gauges show how much of the five-hour (**5**) and
weekly (**W**) windows you have used, with a mark for how far each window
is toward its reset.

Settings files, the command line and usage limits: [details](docs/guide.md#3-coding-agents).

## Music

<img src="docs/preview/music.gif" width="680" alt="The closed notch showing artwork in a progress ring, then the Music tab">

Whatever is playing, in any app or browser tab, with controls.

## Timer

<img src="docs/preview/timer.gif" width="680" alt="A focus session in the closed notch and on the Timer tab, a meeting agenda, an item running over, then a countdown">

Focus sessions with breaks, a meeting agenda, a countdown.

## Calendar

<img src="docs/preview/calendar.gif" width="680" alt="The Calendar tab listing the coming days, one event in full with its guests and notes, the edit form, the closed notch counting down to the event, and the notification with a Pause focus button when it starts">

Turn on **Settings › Calendar**: reminders, a countdown to your next event,
and a tab to browse, add and edit events.
[Details](docs/guide.md#2-calendar).

## Clipboard

<img src="docs/preview/clipboard.gif" width="680" alt="Clipboard history, the preview of a copied image, and recent colours">

Everything you copy, searchable, plus a colour picker. Password-manager
copies are skipped.

## Inbox and keep awake

<img src="docs/preview/inbox.gif" width="680" alt="A notification dropping from the notch, then the inbox">

Notifications from LiteNotch, your agents, other apps and scripts
(`litenotch notify "Deploy finished"`). The **cup** keeps the Mac awake,
even with the lid closed.

## Your day: optional reminders

Everything here is off until you turn it on, and none of it judges your
time: no quotas, no overtime warnings.

- **Day progress** (Settings › Wellness): how far through your working hours
  you are, as a sun or a growing tree.
- **Water and stretch gauges** (Settings › Timer & breaks): two tanks that empty over
  screen time; tap Drink or Stretch to fill them. The notch says so once
  when one runs low and once when it is empty.
- **Wellness** (Settings › Wellness): a tab with your day in numbers beside
  your usual: screen time, breaks, app switches, and how long your agents
  ran without you. Swipe down for all of them. Kept on this Mac only.
- **Wander gauge** (Settings › Wellness): the other way round. It runs down at
  the Mac and only time away fills it, so there is nothing to tap.
- **Eye break** (Settings › Wellness): every few minutes of screen time a small
  face blinks in the notch with "Blink", "Relax" or "Look away".
- **A line after a break** and **Still working?** (Settings › Timer & breaks): a
  short quote when a focus break ends, and a gentle nudge if you keep
  typing through a break.

Reminders stand still while the screen is locked or the Mac sleeps.

<img src="docs/preview/day.gif" width="680" alt="The closed notch showing how far through the day it is, with a sun, then a tree growing from a seed; then Home's day card with the tree, and with the sun on a sky for the time of day">

<img src="docs/preview/body.gif" width="680" alt="The closed notch showing the stretch gauge, Home with the water and stretch tanks, then Settings › Day with Water and Stretch turned on">

## The closed notch

<img src="docs/preview/notch-priority.gif" width="680" alt="The closed notch counting down to a meeting with the focus session beside it, then Settings › Notch with its preview">

Shows what matters most, two at a time; **Settings › Notch** sets the order.
For a few seconds it also shows a new song, a timer about to end or a
reminder:

<img src="docs/preview/peeks.gif" width="680" alt="One after another: a new song, five minutes left, the eye-break face, a reminder to stretch, a line after a break">

## Appearance

<img src="docs/preview/appearance.gif" width="680" alt="The attached notch, the island capsule, one row on a display without a notch, the light theme and another accent colour">

Theme, accent colour, the **Island** style and Liquid Glass, all in
**Settings › Look**. [Every option](docs/guide.md#5-appearance).

## Permissions and privacy

LiteNotch works without any permission. Five optional features ask macOS for
one:

| Feature | Asks for |
|---|---|
| Other apps' notifications | Accessibility (macOS forgets it after each update: **Settings › Notifications › Reset and ask again**) |
| Raising a session's terminal tab | Control of Terminal or iTerm2 |
| Calendar | Full Access to calendars |
| Keep awake with the lid closed | Your password, once each time LiteNotch starts |
| Usage limits for Claude Code / Claude Desktop | Keychain access to that app's sign-in |

Everything else stays on your Mac. LiteNotch makes only these internet
requests:

| Request | To | When | What is sent |
|---|---|---|---|
| Update check | `api.github.com` (HTTPS GET, this repository's releases) | When you press **Check for updates**, or once a day with **Check automatically** on (off by default) | Nothing about you: no identifier, no version, a generic user agent. Nothing is downloaded or installed. |
| Claude Code usage limits | `api.anthropic.com` | Only after **Connect** in Settings › Agents; when a terminal running Claude Code comes to the front, at most every 3 minutes | Claude Code's login token, read from the Keychain |
| Claude Desktop usage limits | `claude.ai` | Only after **Connect** in Settings › Agents; when Claude Desktop comes to the front, at most once a minute | Claude Desktop's sign-in cookie |

The keys go only to their own server and are never stored, logged or
followed through a redirect. If you answer **Always Allow** when macOS asks
for the Keychain, it is granted to the `security` tool, so other programs of
yours could read that item too.

## Known limits

- Apple silicon only; not notarized yet.
- Now playing uses a private macOS interface and may break in a macOS update.

[Open an issue](https://github.com/tangnatta/LiteNotch/issues) ·
[Changelog](CHANGELOG.md)

## Build from source

```sh
brew install rustup                                # once; the compiler version is pinned in rust-toolchain.toml
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
scripts/build-app.sh && open dist/LiteNotch.app
```

See [CONTRIBUTING.md](CONTRIBUTING.md) and [CLAUDE.md](CLAUDE.md).

## Contributors

<a href="https://github.com/tangnatta"><img src="docs/contributors/tangnatta.png" width="64" height="64" alt="tangnatta" title="tangnatta"></a>
<a href="https://github.com/defmylife"><img src="docs/contributors/defmylife.png" width="64" height="64" alt="defmylife" title="defmylife"></a>

## License

[GNU General Public License v3.0](LICENSE).
