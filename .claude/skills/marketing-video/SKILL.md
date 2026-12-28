---
name: marketing-video
description: Make or update LiteNotch's launch video (1080p60 MP4 with sound, every picture of the app captured from its real views) for a release, starting with a scan of what changed since the last video. Use when asked for a marketing, launch, promo, trailer or release video, or to refresh the video in the README.
---

# Marketing video

The video is code: `film.js` (Three.js scene, camera, captions, timeline),
`audio.py` (music and sounds, same timeline) and layers drawn by the app's own
SwiftUI views (`VideoAssets.swift`). Edit these files; do not start over.

**Every picture of the app is the app's own rendering** (CLAUDE.md, Project
site). film.js draws only the frame: the room, the MacBook and its camera
housing, the wallpaper, the hook's terminals, captions, tiles, the camera.
Where each layer comes from (`make.sh layers`, all off-screen, stand-in data):

| Layer | How |
|---|---|
| Panels and closed notches without glass (`home`, `ask-*`, `closed-g5w`, `i-home`, …) | `ImageRenderer`, 4x |
| Glass (`glass-i-home`, every `p-*` and `v-*` frame, `body`) | a live window past the screen's edge (`WindowShot.window`, dark unless the theme is light) over the film's own wallpaper slice (`wallbar.png`, `VIDEO_WALL`), captured with `CGWindowListCreateImage`, 2x |
| The equaliser (`closed-media`, `i-closed`) and the water's wave (`body`) | the same live window, 60 frames at 30 fps, looped by film.js |
| Feature chapters (`p-<scene>-<n>`) | `PreviewRenderer.scenes`, the README previews' own shots, one frame per clock second |
| `v-lyrics` (word timing added), `v-held` (the core's "While you were focusing" notice), `v-history`, `v-eq`, `v-caffeine`, `v-popup` (the ⇧⌘V window), `v-notes` | extra shots in `VideoAssets.render` |

Changes of state are cross-fades or wipes between captures; nothing morphs a
shape, paints glass, or redraws bars or water. Utilities come from
`SnapshotRenderer.standInUtilities`; songs are stand-ins ("Slow Orbit").
`make.sh` does the building. Give it a work dir in the scratchpad.

## 1. Scan for changes, every time

```sh
.claude/skills/marketing-video/scan.sh
```

It compares with `VERSION` in `film.js`, the release the last video was about,
and prints the changelog since then, merges, screens touched, the README's
claims and every caption. From that:

- **Length and structure** (88.5 s since 0.3.0-beta, the user's choice: almost
  every feature): the hook and approvals (0–21.3 s), then the feature chapters
  (`BEATS` in film.js: 20 beats of 2–3 s, a chapter label and one caption each,
  21.3–66.9 s), then the old 50 s cut's ending moved by `DL`: "NEW IN …",
  Attached / Island / light / glass, the idle figures, the install command.
  `O(t)` / `OT(t)` turn film time into that cut's time; `audio.py` has its own
  copy of `BEATS` and `L(t)`.
- **New scene**: pick the two or three changes a user would notice most and
  replace the "NEW IN …" scene (cut time 28.6–33.8 s) with them. A beat for a new
  feature goes in `BEATS`; keep the chapters at 19 bars (45.6 s) or change
  `CH` in both files.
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
| What the notch shows, when | `EV` and `BEATS` in `film.js` (time, layer) |
| Camera | `KEY` in `film.js` |
| A new screen | `still("v-name", …)` (glass) or `add` (no glass) in `VideoAssets.swift`, then use the name in `film.js` |
| A sound at a new time | the foley block in `audio.py`; it has its own copy of the times |

Demo data only: no real names, notes, projects or songs.

## 3. Build and look

```sh
M=.claude/skills/marketing-video/make.sh; W=<scratchpad>/video
$M $W layers                      # needed once, and after VideoAssets or the app changes
$M $W still 1.8 13.5 23 29 37 45 53 58 65 70 76 82   # writes $W/sheet.jpg
$M $W video ~/Movies/LiteNotch-<version>.mp4         # about 20 min: run in background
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

- `app.patch` does not apply: the app's drawing code moved. The patch adds two
  hooks (a `--video` switch, and `SnapshotRenderer.write` drawing
  `VideoAssets.wall` behind the view); put them back in a worktree and save
  `git diff HEAD` over the file. They stay out of the app on purpose.
- "no picture of …": the window server gave no capture; run `layers` again.
- A layer that shows yellow blocks was drawn by `ImageRenderer`, which cannot
  draw AppKit controls (menus, sliders): capture it with `still` instead.
- Never quit or relaunch the user's LiteNotch; nothing here needs it running.
