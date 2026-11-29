# LiteNotch guide

The [README](../README.md) shows what LiteNotch does. This page explains how
to install it and how each part works.

**Contents**

1. [Install and update](#1-install-and-update)
2. [Getting around](#2-getting-around)
3. [The closed notch](#3-the-closed-notch)
4. [Heads-ups and reminders](#4-heads-ups-and-reminders)
5. [Calendar](#5-calendar)
6. [Appearance](#6-appearance)
7. [Coding agents](#7-coding-agents)
8. [Permissions and privacy](#8-permissions-and-privacy)

---

## 1. Install and update

LiteNotch needs an Apple silicon Mac with macOS 14 or later. There are two
channels; pick one.

| Channel | What you get | Cask name |
|---|---|---|
| **Stable** | Tested releases | `litenotch` |
| **Beta** | New features first, may have rough edges | `litenotch@beta` |

### Before you start (once)

Homebrew 7 and later loads casks from another person's tap only after you
trust it:

```sh
brew trust tangnatta/litenotch
```

Without this, Homebrew stops with *"Refusing to load cask … from untrusted
tap"*.

### Stable channel

Install:

```sh
brew install --cask tangnatta/litenotch/litenotch
```

Update:

```sh
brew update && brew upgrade --cask litenotch
```

Uninstall (add `--zap` to also delete settings and history):

```sh
brew uninstall --cask litenotch
```

### Beta channel

Install:

```sh
brew install --cask tangnatta/litenotch/litenotch@beta
```

Update:

```sh
brew update && brew upgrade --cask litenotch@beta
```

Uninstall (add `--zap` to also delete settings and history):

```sh
brew uninstall --cask litenotch@beta
```

### Switching channels

Only one channel can be installed at a time, and `brew upgrade` never moves
you from one to the other. To switch, uninstall the one you have, then
install the other. Your settings are kept.

```sh
# stable → beta
brew uninstall --cask litenotch && brew install --cask tangnatta/litenotch/litenotch@beta

# beta → stable
brew uninstall --cask litenotch@beta && brew install --cask tangnatta/litenotch/litenotch
```

### After installing or updating

LiteNotch opens by itself. If it doesn't, open it from **Applications**.
There is no Dock icon: quit it from **Settings › General**.

**Settings › General › Check for updates** tells you when a new version of
your channel is out and copies the update command for you. It never
downloads or installs anything itself.

### Without Homebrew

1. Download the zip from the
   [releases page](https://github.com/tangnatta/LiteNotch/releases).
2. Drag **LiteNotch** into **Applications** and open it.
3. The first time, macOS refuses. Click **Open Anyway** in **System
   Settings › Privacy & Security**.

### Why Gatekeeper doesn't check it

The app isn't notarized by Apple yet. So the Homebrew cask removes macOS's
"downloaded from the internet" flag after installing. To check the download
yourself, compare `shasum -a 256` of the zip with the `.sha256` file on the
release page, or build from source (see the README).

---

## 2. Getting around

- **Open**: point at the notch, or click it.
- **Close**: move the pointer away.
- **Change tab**: two-finger swipe left or right in the open panel.
- **Home's big card**: two-finger swipe up or down to move between the day,
  the gauges and now playing.
- **Quit**: **Settings › General › Quit**.

The first time it starts, the notch opens once to show you around.

---

## 3. The closed notch

### What it shows

When several things run, the most pressing one is on the left and the next,
dimmed, on the right. The order out of the box:

1. A meeting agenda you are running
2. An event about to start
3. A countdown
4. A focus session
5. Music
6. Keep awake
7. A working agent
8. Your work day, then water and stretch

A permission request or a notification takes the whole notch while it is up.
A **dot** means a coding agent is waiting for you.

### During a focus session

Only what can't wait comes through: permission requests, calendar
reminders, finished timers and the last usage warning. Everything else
waits for the break.

### Changing it

**Settings › Notch** lets you:

- reorder the list,
- keep an activity on Home only,
- show one activity instead of two,
- turn the dot off.

Its preview shows the result for a few typical situations.

---

## 4. Heads-ups and reminders

For a few seconds the closed notch shows one thing, then goes back. These
never land in the inbox.

### The list

| Heads-up | When | Where to set it |
|---|---|---|
| **Time left** | A focus session or countdown has 1, 3, 5 or 10 minutes left | Settings › Timer |
| **New song** | The track changes | Settings › Music |
| **A few words after a break** | A break ends (not when you skip it) | Settings › Timer |
| **Still working?** | A break is running and you're using the keyboard or mouse | Settings › Timer |
| **Eye break** (off by default) | Every few minutes at the screen | Settings › Day |
| **Water** and **Stretch** (off by default) | A gauge falls below 20 %, and again when empty | Settings › Day |

### Water and stretch

Two gauges that run down while you are at the Mac.

- **Water**: click **Drank** after a drink. A cup fills half the tank. A cup
  right after another counts less, so spacing them out (15 minutes or more)
  counts most.
- **Stretch**: click **Stretch** once per movement.
- **On Home**: **Settings › Day › Home's big card › Body** shows the tanks.
  **Auto** shows them when one runs low.

There is no daily total to reach.

### Only screen time counts

The eye break and the gauges count only minutes you are at the Mac: screen
on and unlocked, lid open (or an external display connected). When you lock
the screen, the Mac sleeps or the lid closes, the eye break starts over and
the gauges stand still.

---

## 5. Calendar

### Turning it on

**Settings › Calendar**. macOS asks for permission; choose **Full Access**.
LiteNotch follows the calendars in the Calendar app (iCloud, Google,
Exchange…).

### Reminders

- A few minutes before an event (you choose how many, or none).
- When it starts, with a **Pause focus** button if a focus session runs.
- In between, the closed notch counts down.

All-day events are listed but never announced.

### The Calendar tab

The calendar icon beside the inbox. It opens on today.

- **Scroll** back into past days or ahead into the coming weeks; more loads
  as you reach either end (up to 16 weeks). Finished events are dimmed.
- **The dates along the top**: one circle per day with events. Today's has a
  ring. Click a date to jump there, or **Today** to come back.
- **Click an event** to see everything: time, place, link, guests and their
  answers, notes. Links are shown and can be copied, never opened.

### Adding and editing

- **New event** and **Edit**: title, start, end, calendar, place, link and
  notes.
- **Delete** asks once more before it acts.
- For a repeating event, a change or delete applies to that one occurrence.
- Events with guests open in Calendar instead. macOS doesn't let apps add
  guests, and changing a meeting emails everyone, which Calendar asks you
  about.

---

## 6. Appearance

All in **Settings › General**. The defaults are the original look.

| Setting | Choices |
|---|---|
| **Theme** | System, Dark or Light, for the open panel. |
| **Accent** | macOS's accent colour, black/white, four presets, or any colour (the rainbow swatch). |
| **Notch** | **Attached** hangs from the top edge. **Island** is a capsule inside the menu bar. |
| **Closed notch** | Without a hardware notch only: **Always dark**, or **Match theme**. |
| **Shrink** | Makes the closed notch smaller when there is nothing to show, or always. |
| **Panel** | **Solid**, or **Glass** (macOS 26's Liquid Glass). |

Without a hardware notch, both styles show what's running in one row.
Permission requests always use Solid so they stay readable.

---

## 7. Coding agents

Which agent supports what is in the [README](../README.md#coding-agents).

### Connecting

**Settings › Agents › Connect**, then start a new session. Running sessions
pick it up at their next prompt. **Disconnect** undoes it.

Connecting adds LiteNotch's hooks to the agent's own settings file:

| Agent | File |
|---|---|
| Claude Code | `~/.claude/settings.json` (backup: `settings.json.litenotch-backup`) |
| Codex | `~/.codex/hooks.json` |
| Gemini CLI | `~/.gemini/settings.json` |
| Antigravity | `~/.gemini/config/hooks.json` |

From the command line:

```sh
litenotch hooks install --agent codex     # or claude, gemini, antigravity, all
litenotch hooks status
litenotch hooks uninstall --agent codex
```

### Permission requests

- **Allow** waits a moment after a request appears, so a click already on
  its way can't approve something you haven't read.
- **Settings › Agents › Wait for my answer** sets how long a request waits
  before the agent asks in its terminal instead.
- If LiteNotch isn't running, every agent behaves exactly as before.

### Usage limits

- **Claude Code**: click **Show usage limits**. It adds LiteNotch to Claude
  Code's status line and keeps the one you had.
- **Codex**: read from Codex's own session logs. After a quiet spell they
  show as reset until Codex's next reply.

### Good to know

- Connect only one copy of LiteNotch. If you ran others (a test build, a copy
  in another folder), LiteNotch says so at start and **Settings › Agents**
  offers **Remove them**.
- Claude Code sessions from the Claude desktop app's Code tab should appear
  too (not yet tried). Ordinary Claude Desktop chats have no hooks.
- Gemini CLI may need hooks turned on in its settings in some versions.
- Antigravity's connector is built from its documentation and has not been
  tried with the real app yet.

---

## 8. Permissions and privacy

### Permissions

LiteNotch works without any permission. Four optional features ask for one:

| Feature | Permission | Notes |
|---|---|---|
| Other apps' notifications | Accessibility | macOS forgets it after every update: **Settings › Notifications › Reset and ask again**. |
| Raising a session's terminal tab | Control of Terminal or iTerm2 | Asked on the first click. Without it, the terminal still comes forward. |
| Calendar | Full Access to calendars | LiteNotch writes only when you add, edit or delete an event. |
| Keep awake with the lid closed | Your administrator password | Once each time LiteNotch starts. Turns itself off after 12 hours. |

### What stays on your Mac

Everything. Clipboard history is kept in memory unless you turn on **Keep
after restart**. **Settings › Privacy** shows how often each feature was
used (counts only, never what you copy, play or type); nothing is sent.

### The update check

The only request LiteNotch makes to the internet. **Check for updates**, or
**Check automatically** (off until you turn it on), asks `api.github.com`
for the newest release. It sends no version or identifier.
