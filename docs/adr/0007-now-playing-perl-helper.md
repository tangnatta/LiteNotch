# 0007. Now playing through a perl-hosted MediaRemote helper

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Most listening happens in a browser. Since macOS 15.4, MediaRemote answers only Apple-entitled processes.

## Decision

The runtime starts `/usr/bin/perl` (which is entitled) with a small loader that pulls in LiteNotch's own `libnowplaying.dylib` (`macos/NowPlayingHelper`, `crates/platform/src/nowplaying.rs`). The helper prints one JSON line per change and exits with LiteNotch; transport commands start it in `send` mode. Artwork is written to `<data dir>/artwork/art-<hash>` and only the path travels.

## Consequences

- Now playing is system-wide, browser tabs included.
- It depends on private API; a macOS update may break it, and then nothing shows as playing and nothing else is affected.
- The same approach Notchy uses (via mediaremote-adapter).
- Bench switches must never reach this helper in a normal build (ADR 0021).

## Alternatives tried and dropped

- Per-app AppleScript (the first version, Spotify and Music only): misses browsers.
