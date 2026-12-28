---
name: marketing-video
description: Make or update LiteNotch's launch video (1080p60 MP4 with sound, drawn from the app's real views) for a release, starting with a scan of what changed since the last video. Use when asked for a marketing, launch, promo, trailer or release video, or to refresh the video in the README.
---

# Marketing video

The video is code: `film.js` (Three.js scene, camera, captions, timeline),
`audio.py` (music and sounds, same timeline) and layers drawn by the app's own
SwiftUI views (`VideoAssets.swift`). Edit these files; do not start over.
`make.sh` does the building. Give it a work dir in the scratchpad.

## 1. Scan for changes, every time

```sh
.claude/skills/marketing-video/scan.sh
```

It compares with `VERSION` in `film.js`, the release the last video was about,
and prints the changelog since then, merges, screens touched, the README's
claims and every caption. From that:

- **New scene**: pick the two or three changes a user would notice most and
  replace the "NEW IN …" scene (28.6–33.8 s) with them. Last release's news moves
  to the carousel or goes. Keep the length at 50 s.
- **Old scenes**: a screen that changed is redrawn by step 3, but read each caption and
  fix any that is no longer true (agents supported, limits, macOS version).
- **Numbers**: memory and CPU come from the release's own CI benchmark
  (`gh run view <Release run> --log | grep -iE 'idle|MB'`), and are labelled *idle*.
  Never show a figure or feature you did not find in the repo.
- Set `VERSION`. The caption and the install command (stable or `@beta`)
  follow it. `make.sh video` refuses if `Cargo.toml` differs.

Tell the user in a few lines what you will change before rendering.

## 2. Edit

| To change | Where |
|---|---|
| Captions | `titles()` in `film.js`: `cap(t, from, to, y, text)` |
| What the notch shows, when | `events` in `film.js` (time, layer) |
| Camera | `KEY` in `film.js` |
| A new screen | `add("name", viewModel, tab: …)` in `VideoAssets.swift`, then use `name` in `film.js` |
| A sound at a new time | the foley block in `audio.py`; it has its own copy of the times |

Demo data only: no real names, notes, projects or songs.

## 3. Build and look

```sh
M=.claude/skills/marketing-video/make.sh; W=<scratchpad>/video
$M $W layers                      # needed once, and after VideoAssets or the app changes
$M $W still 1.8 9.3 13.5 23.9 29.6 32 37.6 42 47.5   # writes $W/sheet.jpg
$M $W video ~/Movies/LiteNotch-<version>.mp4         # about 10 min: run in background
$M $W web ~/Movies/LiteNotch-<version>.mp4           # docs/video: site copy and poster
```

`layers` builds the last commit, so commit app changes first. Look at the still
sheet before the full render: text cut off, captions over the panel, a caption
missing, blur where the subject is. After the render look at `contact.jpg` and
fix any `black_start` or `freeze_start` it prints (the fade at the very end is
fine). You cannot hear the sound: say so and ask the user to listen.

Needs `ffmpeg`, `node`, `uv`, Xcode, and Chrome or a Playwright Chromium.

The social preview card uses the same scene (`make.sh <dir> card`): see the
`social-preview` skill.

## 4. Publish

Put `docs/video/` and the skill's edits in one pull request. The README's poster
links to `https://tangnatta.github.io/LiteNotch/video/litenotch.mp4`, whose
address never changes. Each web copy adds about 8 MB to the repository for good, so commit
only the final one. Do not commit the full-quality file. Check that the beta or stable
cask has the version before the user posts the video.

## When it breaks

- `app.patch` does not apply: the app's drawing code moved. The patch adds three
  hooks (a `--video` switch, a clear panel for the glass shots, dry water tanks);
  put them back in a worktree and save `git diff` over the file. They stay out of the app
  on purpose: only the video needs them.
- Liquid Glass, the notch's morph, the equaliser bars and the water's wave are
  still imitated in `film.js`. That breaks CLAUDE.md's rule that every picture
  of the app is the app's own rendering: replace them with captures
  (`WindowShot`) before the next render.
- Never quit or relaunch the user's LiteNotch; nothing here needs it running.
