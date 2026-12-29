# 0029. Lyrics from LRCLIB, asked only while the view is on screen

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Synced lyrics need an outside source. A request sends the track's title, artist and album off the Mac.

## Decision

Lyrics come from LRCLIB (free, no key, synced LRC), owner-approved. Off by default. The request goes through `/usr/bin/curl` like the update check (no HTTP library), HTTPS only, no redirects, 10 s, 256 KB, values as separate arguments. It is made only while the lyrics view is on screen and the setting is on, at most once per track. Parsing is in the core so it is tested without the network. Answers are kept in memory only, for 50 tracks. A 429 blocks requests for `Retry-After`, at least 60 s.

## Consequences

- A track that plays with the view closed is never sent.
- Settings › Privacy lists it under Talks to the internet.

## Alternatives tried and dropped

- Asking for every later track once the view had been opened, so lyrics would be ready: dropped in the security review (Dec 2026); it kept sending titles, browser tabs' included, with the panel closed.
