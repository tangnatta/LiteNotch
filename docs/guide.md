# LiteNotch guide

Details you may want later. Installing, getting started and permissions are
in the [README](../README.md).

**Contents**

1. [The closed notch](#1-the-closed-notch)
2. [Calendar](#2-calendar)
3. [Coding agents](#3-coding-agents)
4. [Heads-ups and reminders](#4-heads-ups-and-reminders)
5. [Appearance](#5-appearance)
6. [Permissions and privacy](#6-permissions-and-privacy)
7. [Notes](#7-notes)

---

## 1. The closed notch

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

## 2. Calendar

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

## 3. Coding agents

Which agent supports what is in the [README](../README.md#coding-agents).

### Connecting

**Settings › Agents › Connect**, then start a new session. Running sessions
pick it up at their next prompt. **Disconnect** undoes it.

Connecting adds LiteNotch's hooks to the agent's own settings file:

| Agent | File |
|---|---|
| Claude Code | `~/.claude/settings.json` (backup: `settings.json.litenotch-backup`) |
| Codex | `~/.codex/hooks.json` |
| Antigravity | `~/.gemini/config/hooks.json` |

From the command line:

```sh
litenotch hooks install --agent codex     # or claude, antigravity, all
litenotch hooks status
litenotch hooks uninstall --agent codex
```

### Sessions

**Agents › Sessions** lists every session, waiting ones first. Click one for
its page: what it last did, and for Claude Code the conversation so far with
**Copy as Markdown** (your prompts and its replies; tool calls left out), to
start a new session with the same context.

### Permission requests

- **Allow** waits a moment after a request appears, so a click already on
  its way can't approve something you haven't read.
- **Settings › Agents › Wait for my answer** sets how long a request waits
  before the agent asks in its terminal instead.
- If LiteNotch isn't running, every agent behaves exactly as before.

### Usage limits

- **Claude Code**: **Connect** adds LiteNotch to Claude Code's status line,
  keeps the one you had, and reads the limits with Claude Code's own sign-in.
- **Codex**: read from Codex's own session logs. After a quiet spell they
  show as reset until Codex's next reply.
- **Antigravity**: read from the Antigravity app running on this Mac, for
  each model group.

### Good to know

- Connect only one copy of LiteNotch. If you ran others (a test build, a copy
  in another folder), LiteNotch says so at start and **Settings › Agents**
  offers **Remove them**.
- Claude Code sessions from the Claude desktop app's Code tab should appear
  too (not yet tried). Ordinary Claude Desktop chats have no hooks.
- Antigravity: only terminal commands wait for Allow / Deny, and every one
  does, even those it would run on its own, unless Antigravity is set to
  Turbo. **Answer in Antigravity**, or no
  answer, leaves the choice to Antigravity's own prompt.
- Gemini CLI is no longer supported (replaced by Antigravity).

---

## 4. Heads-ups and reminders

For a few seconds the closed notch shows one thing, then goes back. These
never land in the inbox.

### The list

| Heads-up | When | Where to set it |
|---|---|---|
| **Time left** | A focus session or countdown has 1, 3, 5 or 10 minutes left | Settings › Timer & breaks |
| **New song** | The track changes | Settings › Notch |
| **A few words after a break** | A break ends (not when you skip it) | Settings › Timer & breaks |
| **Still working?** | A break is running and you're using the keyboard or mouse | Settings › Timer & breaks |
| **Eye break** (off by default) | Every few minutes at the screen | Settings › Timer & breaks |
| **Water** and **Stretch** (off by default) | A gauge falls below 20 %, and again when empty | Settings › Timer & breaks |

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

### The Utilities tab

Off by default: **Settings > Utilities > Show Utilities tab**. It has the speaker and
microphone pickers, shows free disk
space, whether macOS has an update, caches you can move to the Trash and the
largest files in Downloads.

**Homebrew updates** (under it, also off) lists what `brew outdated` reports
and copies `brew upgrade` for you to run. LiteNotch never upgrades anything.

**Battery health** (also off) shows the battery's maximum capacity, the same
figure as System Settings, and its charge cycles.

**Build folders** (also off): choose the folder your projects are in, and the
tab lists the largest `node_modules`, Rust `target` and SwiftPM `.build`
folders in it. **Show** opens one in Finder; **Move to Trash** (two clicks)
moves it, unless an agent is working in that project.

**Volume mixer**: the output, the microphone, and a slider (0–120 %) and
mute per app; apps that are silent now sit behind **Show all**. Levels and
mutes are kept per app. Each app also has an EQ menu: **Same as all apps**,
**Off**, or a preset.

**Equalizer**: **All apps** is Off or one preset. Built-ins (Flat, Bass
boost, Vocal, Treble boost, Loudness) cannot change; drag one and **Save as
new preset**. Your own presets can be renamed, duplicated and deleted.
On the graph, ← → pick a point and ↑ ↓ move it 1 dB. **Match loudness**
(on by default) lowers a preset to Flat's loudness; a limiter at −1 dBTP
always runs after it. The mixer and the Equalizer need the audio recording
permission the first time; nothing is recorded.

## 5. Appearance

All in **Settings › Look**. The defaults are the original look.

| Setting | Choices |
|---|---|
| **Theme** | System, Dark or Light, for the open panel. |
| **Accent** | macOS's accent colour, black/white, four presets, or any colour (the rainbow swatch). |
| **Notch** | **Attached** hangs from the top edge. **Island** is a capsule inside the menu bar. |
| **Closed notch** | Without a hardware notch only: **Always dark**, or **Match theme**. |
| **Shrink** | Makes the closed notch smaller when there is nothing to show, or always. |
| **Shrink in full screen** | Without a hardware notch only: shrinks the closed notch while that display shows a full-screen app. Off by default. |
| **Panel** | **Solid**, or **Glass** (macOS 26's Liquid Glass). |

Without a hardware notch, both styles show what's running in one row.
Permission requests always use Solid so they stay readable.

---

## 6. Permissions and privacy

### Permissions

LiteNotch works without any permission. These optional features ask for one:

| Feature | Permission | Notes |
|---|---|---|
| Other apps' notifications | Accessibility | macOS forgets it after every update: **Settings › Notifications › Reset and ask again**. |
| Raising a session's terminal tab | Control of Terminal or iTerm2 | Asked on the first click. Without it, the terminal still comes forward. |
| Calendar | Full Access to calendars | LiteNotch writes only when you add, edit or delete an event. |
| Keep awake with the lid closed | Your administrator password | Once each time LiteNotch starts. Turns itself off after 4, 8, 12 (default) or 24 hours with the lid closed or nobody at the Mac (**Settings › Keep awake › Lid mode ends after**). |
| Clipboard shortcut | Accessibility | Only to paste for you. Without it, the item is copied. |
| Notes | Control of Notes | Reads your notes; writes only what you edit, add or delete. |
| Volume mixer (per-app volume, mute, EQ) and Equalizer | Audio recording | Nothing is recorded; macOS's audio taps ask for this permission. |
| Usage limits for Claude Code / Claude Desktop | Keychain access to that app's sign-in | Only after **Connect**. See the [README](../README.md#privacy). |

### What stays on your Mac

Everything except the requests listed in the
[README](../README.md#privacy). Clipboard history is kept in memory unless you turn on **Keep
after restart**. **Settings › Privacy** shows how often each feature was
used (counts only, never what you copy, play or type); nothing is sent.
Wellness keeps 90 days of numbers; delete them in **Settings › Wellness**.

### The update check

**Check for updates**, or
**Check automatically** (off until you turn it on), asks `api.github.com`
for the newest release. It sends no version or identifier.

---

## 7. Notes

Off until you turn on **Settings › Notes**, which also lists the shortcuts.

- **Saving**: LiteNotch saves about a second after you stop typing. It reads
  Notes again when you open the tab or come back from the Notes app.
- **Changed in both places**: nothing is written until you choose **Keep
  mine**, **Keep Notes'** or **Keep both**.
- **Delete** moves the note to Recently Deleted in Notes.
- **Read-only**: locked notes, and notes with pictures or files, because
  saving from another app would remove those.
- **Not available**: making checklists, highlights and block quotes. A
  checklist in a note shows as a plain list. If you edit a note that has
  highlights or block quotes, the lines you change can lose them.
