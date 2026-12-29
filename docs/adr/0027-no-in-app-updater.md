# 0027. No in-app updater

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Users install through Homebrew. An updater that downloads and runs code needs strong trust in what it fetches.

## Decision

Nothing is downloaded or run. The update check only says a new version exists, opens the release page and copies the brew command. Updating is `brew upgrade --cask`.

## Consequences

- A future in-app updater would read a static JSON manifest (version, URL, sha256, minimum OS) next to the release archives.
- Developer ID signing and notarization come first.

## Alternatives tried and dropped

None recorded.
