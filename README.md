<img src="macos/Icon/icon-256.png" width="128" alt="LiteNotch icon: a feather inside a screen with a notch">

# LiteNotch

Your MacBook's notch as a small control centre: music, a focus timer, your
next meeting, clipboard history, notifications, and your coding agents'
sessions and approvals. Point at the notch to open it.

<img src="docs/preview/overview.gif" width="680" alt="The closed notch showing what's playing, then the panel opening on Home, Timer and Clipboard, then a Claude Code permission request">

> **Early beta** for Apple silicon, macOS 14+. About 15 MB of memory and
> under 0.5 % CPU while idle.

## Install

You need Homebrew and an Apple silicon Mac. First, once:

```sh
brew trust tangnatta/litenotch
```

### Stable

```sh
brew install --cask tangnatta/litenotch/litenotch      # install
brew update && brew upgrade --cask litenotch           # update
```

### Beta (new features first)

```sh
brew install --cask tangnatta/litenotch/litenotch@beta   # install
brew update && brew upgrade --cask litenotch@beta        # update
```

Install one channel only. LiteNotch opens by itself after installing or
updating; quit it from **Settings › General**. Switching channels,
uninstalling and installing without Homebrew are in the
[guide](docs/guide.md#1-install-and-update).

## Coding agents

<img src="docs/preview/approvals.gif" width="680" alt="A Claude Code permission request with Deny, Answer in Terminal and Allow, then one too long to review, with Allow withheld">

**Settings › Agents › Connect**, then start a new session. Allow or deny
requests and answer questions from the notch; a dot means a session needs
you.

| Agent | Sessions | Allow / Deny | Questions | Usage limits |
|---|:---:|:---:|:---:|:---:|
| **Claude Code** | ✓ | ✓ | ✓ | ✓ |
| **Codex** | ✓ | ✓ | | ✓ |
| **Gemini CLI** | ✓ | | | |
| **Antigravity** | ✓ | | | |

<img src="docs/preview/questions.gif" width="680" alt="Three questions answered one at a time: a single choice, a multiple choice with an answer typed in, and an open question">

<img src="docs/preview/agents.gif" width="680" alt="Sessions from Claude Code and Codex, the waiting dot in the closed notch, and the limits of both on the usage page">

[More in the guide](docs/guide.md#7-coding-agents).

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
[More](docs/guide.md#5-calendar).

## Clipboard

<img src="docs/preview/clipboard.gif" width="680" alt="Clipboard history, the preview of a copied image, and recent colours">

Everything you copy, searchable, plus a colour picker. Password-manager
copies are skipped.

## Inbox and keep awake

<img src="docs/preview/inbox.gif" width="680" alt="A notification dropping from the notch, then the inbox">

Notifications from LiteNotch, your agents, other apps and scripts
(`litenotch notify "Deploy finished"`). The **cup** keeps the Mac awake,
even with the lid closed.

## Your day

<img src="docs/preview/day.gif" width="680" alt="The closed notch showing how far through the day it is, with a sun, then a tree growing from a seed; then Home's day card with the tree, and with the sun on a sky for the time of day">

How far through your working day you are, and water and stretch gauges.
All off until you turn them on in **Settings › Day**.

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
**Settings › General**. [More](docs/guide.md#6-appearance).

## Privacy

Everything stays on your Mac, and nothing needs a permission to work. The
only internet request is the update check, when you ask for it.
[Details](docs/guide.md#8-permissions-and-privacy).

## Known limits

- Apple silicon only; not notarized yet.
- macOS forgets the Accessibility permission after every update: **Settings ›
  Notifications › Reset and ask again**.
- Now playing uses a private macOS interface and may break in a macOS update.

[Open an issue](https://github.com/tangnatta/LiteNotch/issues) ·
[Changelog](CHANGELOG.md)

## Build from source

```sh
brew install rustup && rustup default stable
export PATH=/opt/homebrew/opt/rustup/bin:$PATH
scripts/build-app.sh && open dist/LiteNotch.app
```

See [CONTRIBUTING.md](CONTRIBUTING.md) and [CLAUDE.md](CLAUDE.md).

## Contributors

<a href="https://github.com/tangnatta"><img src="docs/contributors/tangnatta.png" width="64" height="64" alt="tangnatta" title="tangnatta"></a>
<a href="https://github.com/defmylife"><img src="docs/contributors/defmylife.png" width="64" height="64" alt="defmylife" title="defmylife"></a>

## License

[GNU General Public License v3.0](LICENSE).
