<div align="center">

<img src="macos/Icon/icon-256.png" width="128" alt="LiteNotch icon: a feather inside a screen with a notch">

# LiteNotch

Your MacBook's notch as a small control centre for music, focus, your day
and your coding agents. Light on memory, quiet on the CPU.

<a href="https://github.com/tangnatta/LiteNotch/releases"><img src="https://img.shields.io/github/v/release/tangnatta/LiteNotch?filter=!*-*&label=stable" alt="Latest stable release"></a>
<a href="https://github.com/tangnatta/LiteNotch/releases"><img src="https://img.shields.io/github/v/release/tangnatta/LiteNotch?include_prereleases&filter=*-beta&label=beta" alt="Latest beta release"></a>

<p align="center">
<a href="https://tangnatta.github.io/LiteNotch/">Website</a> ·
<a href="#install">Install</a> ·
<a href="#features">Features</a> ·
<a href="#privacy">Privacy</a> ·
<a href="CHANGELOG.md">Changelog</a> ·
<a href="CONTRIBUTING.md">Contributing</a>
</p>

<p align="center">
<a href="https://github.com/tangnatta/LiteNotch/releases"><img src="https://img.shields.io/github/v/release/tangnatta/LiteNotch?include_prereleases&label=release" alt="Latest release"></a>
<a href="https://github.com/tangnatta/LiteNotch/releases"><img src="https://img.shields.io/github/downloads/tangnatta/LiteNotch/total" alt="Downloads"></a>
<a href="https://github.com/tangnatta/LiteNotch/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/tangnatta/LiteNotch/ci.yml?branch=main&label=CI" alt="CI"></a>
<img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-black" alt="macOS 14+, Apple Silicon">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--only-blue" alt="License: GPL-3.0-only"></a>
</p>

<a href="https://tangnatta.github.io/LiteNotch/video/litenotch.mp4"><img src="docs/video/poster.jpg" width="680" alt="Play the LiteNotch video: the panel open under the notch of a MacBook"></a>

*The 90-second video, with sound.*

</div>

## What it is

LiteNotch lives in the notch at the top of your screen. Closed, it shows the
one or two things that matter right now: the song playing, a timer, your
next meeting, an agent waiting for you. Point at it or click it and a panel
opens with the rest. On a display without a notch it sits in the menu bar
as a small black shape or a floating capsule.

It is an early beta for Apple silicon Macs with macOS 14 or later. Most
features are off until you turn them on in Settings.

<img src="docs/preview/overview.gif" width="680" alt="The closed notch showing what's playing, then the panel opening on Home, Timer and Clipboard, then a Claude Code permission request">

## Lightweight

The app is a Rust core with a thin SwiftUI shell. Nothing polls in the
background except the clipboard's change counter, and a running timer
does not wake the core each second. Every build is checked against these
budgets ([how](CLAUDE.md#budgets-checked-by-scriptsbenchsh---check-and-scriptscoveragesh)):

| | Budget | Last measured |
|---|---|---|
| Memory, idle | 30 MB | 15–16 MB |
| CPU, idle | 0.5 % | 0.05–0.30 % |
| CPU, panel open | 1.5 % | 0.70 % |
| App size | 15 MB | 6.5 MB |

Measured on an M-series MacBook (Nov 2026).

## Features

### Home

Home gathers now playing, the timer, your agents and the latest
notification on one page. Arrange it as you like: **Classic** or **Cards**,
or drag tiles into your own layout and stack several in one place.

### Music and lyrics

<img src="docs/preview/music.gif" width="680" alt="The closed notch showing artwork in a progress ring, the Music tab, then synced lyrics beside the song">

Whatever is playing, in any app or browser tab, with play, pause and skip.
The artwork in the closed notch sits in a ring that fills as the song
plays. Turn on **Lyrics** in Settings › Music for synced lyrics from
lrclib.net, filled word by word where the timing is known.

### Timer and focus

<img src="docs/preview/timer.gif" width="680" alt="A focus session in the closed notch and on the Timer tab, a meeting agenda, an item running over, then a countdown">

Focus sessions with breaks, a meeting agenda that tells you when an item
runs over, and a plain countdown. While you focus, only urgent notices get
through; the rest wait in a short summary.

### Clipboard

<img src="docs/preview/clipboard.gif" width="680" alt="Clipboard history, the preview of a copied image, and recent colours">

Everything you copy, searchable, with a colour picker. Copies from password
managers are skipped. **Settings › Clipboard › Shortcut** (off by default)
opens the history at the pointer with a key such as ⇧⌘V.

### Coding agents

<img src="docs/preview/approvals.gif" width="680" alt="A Claude Code permission request with Deny, Answer in Terminal and Allow, then one too long to review, with Allow withheld">

**Settings › Agents › Connect**, then start a new session. Allow or deny an
agent's requests and answer its questions from the notch; a dot means a
session needs you. A request too long to read in full can only be answered
in the terminal.

| Agent | Sessions | Allow / Deny | Questions | Usage limits |
|---|:---:|:---:|:---:|:---:|
| **Claude Code** | ✓ | ✓ | ✓ | ✓ |
| **Codex** | ✓ | ✓ | | ✓ |
| **Antigravity** | ✓ | ✓ (terminal commands) | | ✓ |

<img src="docs/preview/questions.gif" width="680" alt="Three questions answered one at a time: a single choice, a multiple choice with an answer typed in, and an open question">

<img src="docs/preview/agents.gif" width="680" alt="Sessions from Claude Code and Codex, the waiting dot in the closed notch, and the limits of both on the usage page">

**Sessions** lists every session, the ones waiting for you first, with what
it last did and, when it finishes, how many files it changed. A
session's page shows the conversation so far, with **Copy as Markdown**
to carry it into a new session (Claude Code). **Usage**
shows tokens and an estimated cost per day, agent, model and project.
**Limits in the notch** (Settings › Agents, off by default) puts two
gauges in the closed notch while Claude Code, Claude Desktop or Codex is in
front: how much of the five-hour (**5**) and weekly (**W**) windows you
have used.

More on settings files and the command line: [guide](docs/guide.md#3-coding-agents).

### Calendar

<img src="docs/preview/calendar.gif" width="680" alt="The Calendar tab listing the coming days, one event in full with its guests and notes, the edit form, the closed notch counting down to the event, and the notification with a Pause focus button when it starts">

Turn on **Settings › Calendar** for reminders, a countdown to your next
event in the notch, and a tab to browse, add and edit events. Events with
guests open in Calendar instead. [Details](docs/guide.md#2-calendar).

### Notes

Turn on **Settings › Notes** to read and edit your Apple Notes from the
notch: styles, lists, tables, Notes' own shortcuts, and **Copy as
Markdown**. If a note changed in both places you choose which to keep.
Notes with pictures and locked notes are read-only, because saving them
from outside Notes would lose the pictures. [Details](docs/guide.md#7-notes).

### Wellness

<img src="docs/preview/wellness.gif" width="680" alt="The Wellness tab with the day in numbers, then the page for time agents ran on their own">

<img src="docs/preview/body.gif" width="680" alt="The closed notch showing the stretch gauge, Home with the water and stretch tanks, then the settings that turn them on">

Everything here is off until you turn it on, and none of it judges your
time: no quotas, no overtime warnings.

- **Day progress**: how far through your working hours you are, as a sun
  or a growing tree.
- **Water and stretch**: two tanks that empty over screen time; tap Drink
  or Stretch to fill them.
- **Eye break**: every few minutes of screen time a small face blinks in
  the notch.
- **Wellness tab**: your day in numbers beside your usual (screen time,
  breaks, app switches, how long your agents ran without you), kept on
  this Mac for 90 days.
- **After a break**: a short line when a break ends, and a nudge if you
  keep typing through one.

Reminders stand still while the screen is locked or the Mac sleeps.

<img src="docs/preview/day.gif" width="680" alt="The closed notch showing how far through the day it is, with a sun, then a tree growing from a seed; then Home's day card with the tree, and with the sun on a sky for the time of day">

### Utilities

<img src="docs/preview/utilities.gif" width="680" alt="The Utilities overview, the volume mixer with a slider per app, listening ports, the startup disk, then the volume shown in the notch">

Turn on **Settings › Utilities** for a tab of small Mac tools:

- **Sound**: pick the output and input device.
- **Volume mixer**: a slider per app from 0 to 120 %, mute per app, the
  output and the microphone. Each app's level and mute are remembered.
- **Equalizer**: ten bands with built-in presets and your own, edited by
  dragging points on a graph. One preset for all apps, and another (or Off)
  for any app in the mixer. **Match loudness** (on by default) keeps a
  preset from sounding louder than Flat, and a limiter always keeps the
  output from clipping.
- **Startup disk**, with battery health if you want it.
- **Updates**: pending macOS updates and outdated Homebrew packages (read
  only; you get the command to copy).
- **Clean up**, **Downloads** and **Build folders**: what takes space and
  can go.
- **Listening ports**: which of your programs listen on which port.

Volume and brightness can also show in the notch instead of macOS's own
overlay (Settings › Notch).

### Shelf

<img src="docs/preview/shelf.gif" width="680" alt="The empty Shelf, then four files kept on it">

Drag files onto the notch to keep them at hand (the panel opens on the
Shelf with a drop zone), then drag them out where
you need them. The Shelf keeps a reference, not a copy, and follows a file
that moves. Turn it on in **Settings › Utilities**.

### Inbox and keep awake

<img src="docs/preview/inbox.gif" width="680" alt="A notification dropping from the notch, then the inbox">

Notifications from LiteNotch, your agents, other apps and your own scripts
(`litenotch notify "Deploy finished"`). The **cup** keeps the Mac awake,
even with the lid closed.

### The closed notch

<img src="docs/preview/notch-priority.gif" width="680" alt="The closed notch counting down to a meeting with the focus session beside it, then Settings › Notch with its preview">

It shows what matters most, two at a time; **Settings › Notch** sets the
order. For a few seconds it also shows a new song, a timer about to end or
a reminder:

<img src="docs/preview/peeks.gif" width="680" alt="One after another: a new song, five minutes left, the eye-break face, a reminder to stretch, a line after a break">

### Appearance

<img src="docs/preview/appearance.gif" width="680" alt="The attached notch, the island capsule, one row on a display without a notch, the light theme and another accent colour">

Dark or light, an accent colour, the **Island** style and Liquid Glass (on
macOS 26), all in **Settings › Look**. [Every option](docs/guide.md#5-appearance).

### Keyboard and swipes

- **Open and close**: point at the notch or click it; move away to close.
  **Settings › Keyboard** can add a shortcut (⌃⌥N by default).
- **Tabs**: two-finger swipe left or right; with the panel opened by its
  shortcut, also ←/→ or ⌘1…⌘9.
- **Pages within a tab** (Home's big card, Music's lyrics, Wellness,
  Utilities): two-finger swipe up or down, or ⌥↑/⌥↓.
- **Esc** closes the panel. The pin keeps it open.

The previews above are drawn by the app's own views from test data; the
glass in them is macOS's own.

## Install

You need an Apple silicon Mac with macOS 14 or later, and Homebrew. There
are two channels; install one of them only.

| Channel | What you get | Cask |
|---|---|---|
| **Stable** | Tested releases | `litenotch` |
| **Beta** | New features first, may have rough edges | `litenotch@beta` |

Once, first (Homebrew 7 and later asks you to trust a tap):

```sh
brew trust tangnatta/litenotch
```

```sh
# Stable
brew install --cask tangnatta/litenotch/litenotch && open -a LiteNotch
brew update && brew upgrade --cask litenotch && open -a LiteNotch    # update
brew uninstall --cask litenotch                                      # uninstall

# Beta
brew install --cask tangnatta/litenotch/litenotch@beta && open -a LiteNotch
brew update && brew upgrade --cask litenotch@beta && open -a LiteNotch
brew uninstall --cask litenotch@beta
```

An update quits LiteNotch and Homebrew cannot start it again, hence the
`open -a LiteNotch`. Add `--zap` to an uninstall to also delete settings
and history. `brew upgrade` never moves you between channels: uninstall
one and install the other; your settings are kept.

**Without Homebrew**: download the zip from the
[releases page](https://github.com/tangnatta/LiteNotch/releases), drag
**LiteNotch** into **Applications** and open it. The first time macOS
refuses; click **Open Anyway** in System Settings › Privacy & Security.
The app is not notarized by Apple yet, which is why. To check a download,
compare `shasum -a 256` of the zip with the `.sha256` file on the release
page.

**First steps**: the first time, the notch opens once to show you around.
There is no Dock icon; quit from **Settings › General › Quit**. **Check for
updates** is at the end of Settings › General.

## Privacy

Everything stays on your Mac. LiteNotch works without any permission; these
optional features ask macOS for one:

| Feature | Asks for |
|---|---|
| Other apps' notifications, volume and brightness in the notch | Accessibility (asked again after each update: **Settings › Privacy**) |
| Clipboard shortcut pasting for you | Accessibility (without it the item is only copied) |
| Raising a session's terminal tab | Control of Terminal or iTerm2 |
| Calendar | Full access to calendars |
| Notes | Control of Notes |
| Per-app volume, mute and EQ, and the Equalizer | Audio recording (nothing is recorded; they use the same system interface) |
| Keep awake with the lid closed | Your password, once each time LiteNotch starts |
| Usage limits for Claude Code or Claude Desktop | Keychain access to that app's sign-in |

It talks to the internet only for these, each off until you turn it on:

| Request | To | What is sent |
|---|---|---|
| Update check, on **Check for updates** or daily if you allow it | `api.github.com` (this repository's releases) | Nothing about you or your Mac. Nothing is downloaded or installed. |
| Lyrics (Settings › Music) | `lrclib.net` | Title, artist, album and length of the song, only while the lyrics are on screen |
| Claude Code's limits, after **Connect** | `api.anthropic.com` | Claude Code's login token from the Keychain |
| Claude Desktop's limits, after **Connect** | `claude.ai` | Claude Desktop's sign-in cookie |
| Updates in Utilities, when turned on | Apple's software update, Homebrew | What macOS and Homebrew send themselves |

Keys go only to their own server and are never stored, logged or followed
through a redirect. If you answer **Always Allow** when macOS asks for the
Keychain, the permission belongs to the `security` tool, so other programs
of yours could read that item too. Clipboard history stays in memory
unless you turn on **Keep after restart**. Feature use is counted per day
on your Mac (**Settings › Privacy**) and never sent.

**Known limits**: Apple silicon only; not notarized yet. Now playing and a
few other features use private macOS interfaces and may break in a macOS
update.

## Build from source

You need Xcode and Rust through `rustup`:

```sh
brew install rustup        # once; the compiler version is pinned in rust-toolchain.toml
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
git clone https://github.com/tangnatta/LiteNotch.git && cd LiteNotch
scripts/build-app.sh && open dist/LiteNotch.app
```

Quit any installed LiteNotch first. The build is ad-hoc signed, so macOS
asks again for any permission after each rebuild.

## Contributing

Bug reports with a screenshot and your display (with or without a notch,
Attached or Island) help most: [open an issue](https://github.com/tangnatta/LiteNotch/issues).
For code, read [CONTRIBUTING.md](CONTRIBUTING.md), then [CLAUDE.md](CLAUDE.md),
which explains how everything works and why.

<a href="https://github.com/tangnatta"><img src="docs/contributors/tangnatta.png" width="64" height="64" alt="tangnatta" title="tangnatta"></a>
<a href="https://github.com/defmylife"><img src="docs/contributors/defmylife.png" width="64" height="64" alt="defmylife" title="defmylife"></a>

## License

[GNU General Public License v3.0 only](LICENSE).
