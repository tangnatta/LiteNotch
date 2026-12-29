# 0019. Media show only what the app itself renders

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The README GIFs, the social card and the launch video show the panel and notch. A painted imitation of glass, the notch's shape and animations looked unreal and drifted from the app.

## Decision

All media of the app come from the app's own views; only the surrounding frame is drawn (the user's rule). Live glass is captured from an off-screen window (`WindowShot`, `CardShots`), or `ImageRenderer` where there is no glass. HTML, canvas and film.js may draw only the background, wallpaper, headline, captions, badges and the MacBook frame. Previews use stand-in data only (`SnapshotRenderer.standInUtilities`), never a real reader.

## Consequences

- The launch video was not redone for 0.3.0-beta because it still imitates the app in `film.js`; it stays the 0.2.13-beta video until those parts are captures.
- A preview once showed the developer's own disk, ports and Downloads because a stand-in kept the real probe; `PreviewDataTests` now checks that.

## Alternatives tried and dropped

- A flat CSS MacBook with CSS glass, then the video's painted glass, for the social card: looked unreal.
