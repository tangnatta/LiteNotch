# 0055. Releases: tagged builds, Homebrew casks, Apple silicon only

- **Status:** Accepted
- **Date:** Nov 2026

## Context

LiteNotch needs a repeatable release with a trustworthy archive.

## Decision

A `v*` tag equal to `version` in `Cargo.toml` runs `release.yml`: tests, build, zip, a GitHub pre-release with a build-provenance attestation, then `version` and `sha256` of the tap `tangnatta/homebrew-litenotch` (stable `litenotch.rb`, suffixed versions `litenotch@beta.rb`) via a deploy key that reaches only the tap. A release needs a `CHANGELOG.md` section for its version. `main` is protected. Only Apple silicon is built.

## Consequences

- The cask removes the quarantine flag because the app is not notarized.
- Every Mac with a notch is Apple silicon.

## Alternatives tried and dropped

None recorded.
