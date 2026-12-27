#!/bin/sh
# What changed since the last video. Run first, every time.
set -eu
here=$(cd "$(dirname "$0")" && pwd); cd "$here/../../.."
git fetch -q --tags origin || echo "WARNING: could not fetch; this may be out of date"
last=$(sed -n "s/^const VERSION='\(.*\)';/\1/p" "$here/film.js")
now=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
echo "Last video: $last   This checkout: $now   origin/main: $(git show origin/main:Cargo.toml | sed -n 's/^version = "\(.*\)"/\1/p' | head -1)"
git rev-parse -q --verify "v$last" >/dev/null || { echo "No tag v$last: compare by hand"; exit 1; }
echo; echo "== Changelog lines added since v$last"
git diff -U0 "v$last" -- CHANGELOG.md | sed -n 's/^+\([^+]\)/\1/p'
echo; echo "== Merged since v$last (may be missing from the changelog)"
git log --oneline "v$last..HEAD"
echo; echo "== Screens touched (fixtures added or removed, views, tabs)"
git diff --name-status --diff-filter=AD "v$last" -- macos/Fixtures
git diff --stat "v$last" -- macos/Sources/LiteNotchUI | cat
echo; echo "== Claims in the README now (the video must not say more)"
grep -nE 'MB|CPU|macOS 1|permission\.|^\| \*\*' README.md
echo; echo "== Every line of text in the video (check each is still true)"
grep -oE "cap\(t,[^']*'[^']+'|\['[^]]*'\]\.forEach|const tiles=.*'\]\]" "$here/film.js"
