# Releasing and signing

## CI

- `ci.yml` on every push and pull request: fmt, clippy, tests under coverage,
  the app build (normal and bench), Swift tests, the footprint budget, `msrv`
  (`cargo check` on `rust-version`) and `deny` (`cargo deny`, also weekly).
  `rust` and `app` are required to merge. The built app is kept 14 days.
- `codeql.yml` scans `main` only, weekly and on demand
  ([ADR 0010](../adr/0010-codeql-weekly-main-only.md)). Run it by hand before a
  release and after a risky merge. GitHub's default CodeQL setup must stay off.
- `rust-toolchain.toml` pins the compiler (Dependabot bumps it).
- `main` is protected: every change goes through a branch and a reviewed pull
  request that passes CI.

## Cutting a release

1. In a pull request: bump `version` in the root `Cargo.toml` and add a
   `## <version>` section to `CHANGELOG.md` (new, improved, fixed). The release
   fails early without the section and copies it into the release notes.
2. Merge, then tag the merged commit:

   ```sh
   git fetch origin && git tag v<version> origin/main && git push origin v<version>
   ```

3. `release.yml` checks the tag equals the version, tests, builds, signs, zips
   `LiteNotch-<version>-arm64.zip` with a build-provenance attestation
   (`gh attestation verify <zip> --repo tangnatta/LiteNotch`), runs
   `scripts/bench.sh --check`, publishes a GitHub pre-release, and updates the
   tap ([ADR 0055](../adr/0055-release-via-tags-and-casks.md)).

## Homebrew

The tap `tangnatta/homebrew-litenotch` holds `Casks/litenotch.rb` (plain
versions) and `Casks/litenotch@beta.rb` (versions with a suffix such as
`-beta`); the two conflict with each other. The release job writes only
`version` and `sha256` with a deploy key that reaches only the tap (secret
`TAP_DEPLOY_KEY`; rotate by adding a new write deploy key and replacing the
secret). Edit the rest of the cask by hand. It removes the quarantine flag in
`postflight` because the app is not notarized.

## Versions

The app shows its full version, suffix included (`CFBundleShortVersionString`,
for example `0.3.0-beta`); `CFBundleVersion` drops the suffix because macOS
wants plain numbers there. The update check follows the build's channel
([ADR 0026](../adr/0026-update-channels.md)); there is no in-app updater
([ADR 0027](../adr/0027-no-in-app-updater.md)).

## Signing ([ADR 0020](../adr/0020-stable-signing-certificate.md))

- `build-app.sh` signs with `LITENOTCH_SIGN_ID` (a code-signing identity in the
  keychain; self-signed is enough), else ad-hoc.
- The release job imports one fixed self-signed certificate from
  `SIGNING_P12` and `SIGNING_P12_PASSWORD` into a throwaway keychain, checks the
  signature is not cdhash-bound, and deletes the keychain. Without the secrets
  the job fails.
- Use a different certificate for local test builds.
- The app and CLI use the hardened runtime; `scripts/smoke.sh` checks the
  signature, hardened runtime and entitlements.
- An ad-hoc build's identity is its cdhash, so every rebuild loses
  Accessibility (System Settings still shows it on). "Reset and ask again" runs
  `tccutil reset Accessibility dev.litenotch.app`.
- Not notarized. Developer ID signing and notarization are listed before a
  public release.

## Platform

Only Apple silicon is built: every Mac with a notch is Apple silicon.
