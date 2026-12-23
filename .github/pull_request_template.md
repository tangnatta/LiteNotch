## What and why

<!-- One or two sentences on what changes and why. Link the issue if there is one: Fixes #123 -->

## CLAUDE.md

<!-- Keep one line. Decisions, trade-offs, CI or design changes go in, with the reason. -->
Updated: yes / not needed because…

## Checked in the running app

<!-- What you checked there, and what you did not. "Not checked" is a fine answer. -->

## Checklist

Tick what applies; strike out what does not.

- [ ] `cargo fmt --all`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`
- [ ] `swift test --package-path macos` and `swift format lint --strict --recursive macos/Sources macos/Tests` (if the shell changed)
- [ ] A bug fix has a test that fails without the fix
- [ ] View-model change: fixtures regenerated (`cargo run -p litenotch-core --example fixtures -- macos/Fixtures`)
- [ ] UI change: sample sheet of the four layouts, Attached/Island × notch/no notch (`scripts/sample-sheet.py --out <dir>`)
- [ ] Steady work added (timer, animation, poll): benchmark scenario added and `scripts/bench.sh --check` passes
- [ ] User-visible change: entry added under the next version in `CHANGELOG.md`, and `docs/guide.md` updated
- [ ] Touches approvals, the socket, the root helper or other security invariants in `CLAUDE.md`? Say so here

## Commands run

<!-- The commands you ran and their result, including any not in the list above. -->
