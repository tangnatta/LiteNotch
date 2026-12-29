# 0020. Sign releases with one fixed self-signed certificate

- **Status:** Accepted
- **Date:** Dec 2026

## Context

macOS keeps permissions per signing identity. An ad-hoc build's identity is its cdhash, so every release and every local rebuild asked again for Calendar, Automation, audio capture and Accessibility.

## Decision

`build-app.sh` signs with `LITENOTCH_SIGN_ID` when set, else ad-hoc. The release job imports one fixed self-signed certificate from secrets `SIGNING_P12` and `SIGNING_P12_PASSWORD` into a throwaway keychain, checks the signature is no longer cdhash-bound, and deletes the keychain. Without the secrets the job fails.

## Consequences

- The first release signed this way asks users once more; after that, never for an update.
- Once releases are signed, one ad-hoc release would reset everyone's permissions, hence the hard failure.
- Losing the key means one more round for every user; a leaked key lets someone sign an app macOS treats as LiteNotch for those permissions. It lives only in the secret and the owner's password manager. Local test builds use a different certificate.
- Gatekeeper is unchanged: not notarized; the cask still removes quarantine.

## Alternatives tried and dropped

- Ad-hoc signing (before): permissions lost on every update.
- Developer ID: not available yet.
