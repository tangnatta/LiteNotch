---
name: social-preview
description: Use when asked to create, update, redraw or restyle LiteNotch's social preview, Open Graph or link-share card (assets/social-preview.png), the image GitHub shows when the repository is shared.
---

# Social preview card

`assets/social-preview.png`, 1280 x 640, under 1 MB: Home open on a monitor at
the top right, and a MacBook in front of it with the notch closed. The code lives in the `marketing-video`
skill, because the card is a still of the video's 3D scene. Edit it there; do
not start a new renderer.

## Build

```sh
M=.claude/skills/marketing-video/make.sh; W=<scratchpad>/video
$M $W layers    # about 2.5 min: first time, and after CardShots, VideoAssets or the app changes
$M $W card      # seconds: after any other edit; writes the PNG
```

- `layers` draws the app from the last commit: commit app changes first.
- Do not edit `make.sh` while it runs, or pipe it into `tail`: the pipe hides a failure.
- Needs macOS 26, a 2x display, Xcode, `ffmpeg`, `node`, and Chrome or a
  Playwright Chromium. If `CardShots` gets no picture, check the terminal's Screen
  Recording permission (untested without it).

## Edit

All in `.claude/skills/marketing-video/`.

| To change | Where |
|---|---|
| Words, pills, footer, captions | `cardText()` in `film.js` |
| The screen and the closed crop: size, place, frame | `cardText()` in `film.js` (DESIGN.md tokens in `DT`) |
| What the screens show (tab, style, menu bar) | `CardShots.swift`, then `layers` |

`film.js`, `run.mjs` and `VideoAssets.swift` also make the launch video. After
changing code there that is not only for the card, run
`$M $W still 9.3 24 37.6` and look at the sheet.

## What the card must be

- **General**: the Home panel, not an approval, so LiteNotch does not look like a
  tool for coding agents only.
- **Lasting**: no memory or CPU figure, version, or list of agents.
- **Real**: both screens are captures of the live app, with macOS's own glass. Draw
  nothing on them but the black camera housing a MacBook has (no outline round
  the closed notch: the app has none).
- **Clear**: both states in view, open on a monitor at the top right, closed on a MacBook in front with a real notch; no captions or labels.
- Demo data only: no real names, songs or notes.

## Check and hand over

`card` fails when a word or notch leaves the 40 px margin, a word runs under the
panel, or the file is too big. Then open the PNG and look: right font (SF, not
Helvetica), nothing cut off, and still readable at 600 px wide.

Tell the user the path, dimensions and size, and that they upload it by hand:
GitHub > Settings > General > Social preview. Never quit or relaunch their
LiteNotch. Record a changed decision in `CLAUDE.md` (**Social preview**).
