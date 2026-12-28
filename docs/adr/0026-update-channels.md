# 0026. The update check follows the build's channel

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Releases come in two Homebrew casks, `litenotch` (stable) and `litenotch@beta`. A user should be offered only what their cask will install.

## Decision

A build's channel comes from its own version (`update::Channel::of`: a label such as `-beta` means beta). The check asks GitHub for the 20 newest releases and takes the newest whose tag is of that channel (the tag, not GitHub's `prerelease` flag); the core also refuses a release of the other channel. The check is `/usr/bin/curl`, HTTPS, 10 s, size-limited, a generic user agent, nothing about the user or the build. What comes back is only data: a version and a release page under `RELEASES_PAGE`. The shell opens only such a page and copies only its own fixed brew command.

## Consequences

- A stable build is never offered a beta nor a beta build a stable one.
- A beta build is not told when a stable release appears.
- Off by default as a daily check; the button always works.

## Alternatives tried and dropped

None recorded.
