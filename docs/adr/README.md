# Architecture decision records

One file per decision, numbered in order. Each says what was decided, why, what it costs, and what was tried and dropped. Sources: CLAUDE.md, DESIGN.md and the git history.

A new decision gets an ADR in the same pull request as its CLAUDE.md note. A decision that replaces an earlier one marks the old ADR `Superseded by NNNN`; old ADRs are not deleted.

| # | Title | Status |
|---|---|---|
| 0001 | [Rust core with a thin SwiftUI shell](0001-rust-core-swiftui-shell.md) | Accepted |
| 0002 | [No async runtime](0002-no-async-runtime.md) | Accepted |
| 0003 | [JSON over three C functions; the whole view model per change](0003-json-ffi-whole-view-model.md) | Accepted |
| 0004 | [The runtime sleeps until the next deadline; end times, not seconds left](0004-deadlines-not-ticks.md) | Accepted |
| 0005 | [Core modules take `now_ms` and never read a clock](0005-core-never-reads-clock.md) | Accepted |
| 0006 | [Read other apps' notifications through Accessibility](0006-notifications-via-accessibility.md) | Accepted |
| 0007 | [Now playing through a perl-hosted MediaRemote helper](0007-now-playing-perl-helper.md) | Accepted |
| 0008 | [Notifications are a priority queue](0008-notification-priority-queue.md) | Accepted |
| 0009 | [The Calendar tab browses its own window of days](0009-calendar-tab-own-window.md) | Accepted |
| 0010 | [CodeQL scans `main` weekly only](0010-codeql-weekly-main-only.md) | Accepted |
| 0011 | [Panel spacing on one scale (`NSpace`) and shared measures (`NPanel`)](0011-spacing-scale.md) | Accepted |
| 0012 | [UI uses design tokens only (`DESIGN.md`)](0012-design-tokens-only.md) | Accepted |
| 0013 | [Security invariants, each with a test](0013-security-invariants.md) | Accepted |
| 0014 | [Read Claude Code's and Claude Desktop's secrets through `/usr/bin/security` (weakened on purpose)](0014-usage-secrets-via-security.md) | Accepted |
| 0015 | [Run Homebrew's `brew` as a child (weakened on purpose)](0015-homebrew-child-process.md) | Accepted |
| 0016 | [The Notes editor stays on TextKit 1](0016-notes-textkit-1.md) | Accepted |
| 0017 | [Apple Notes synced on events, three-way, through fixed scripts](0017-notes-sync-on-events.md) | Accepted |
| 0018 | [Liquid Glass: when and how it is drawn](0018-liquid-glass-rules.md) | Accepted |
| 0019 | [Media show only what the app itself renders](0019-media-from-app-views.md) | Accepted |
| 0020 | [Sign releases with one fixed self-signed certificate](0020-stable-signing-certificate.md) | Accepted |
| 0021 | [Bench switches exist only in the bench build](0021-bench-switches-bench-build-only.md) | Accepted |
| 0022 | [Closed-lid keep-awake through a root shell helper on a named pipe](0022-closed-lid-root-helper.md) | Accepted |
| 0023 | [EQ presets matched to Flat's loudness with a static BS.1770 pre-gain](0023-eq-match-loudness.md) | Accepted |
| 0024 | [A look-ahead true-peak limiter and soft clipper on every audio path](0024-true-peak-limiter.md) | Accepted |
| 0025 | [Drop the Gemini CLI connector](0025-drop-gemini-cli.md) | Accepted |
| 0026 | [The update check follows the build's channel](0026-update-channels.md) | Accepted |
| 0027 | [No in-app updater](0027-no-in-app-updater.md) | Accepted |
| 0028 | [Anything that moves continuously is a Core Animation layer animation](0028-continuous-motion-core-animation.md) | Accepted |
| 0029 | [Lyrics from LRCLIB, asked only while the view is on screen](0029-lyrics-from-lrclib.md) | Accepted |
| 0030 | [Antigravity: hold `run_command` only; Turbo passes](0030-antigravity-run-command-only.md) | Accepted |
| 0031 | [Answer questions and approve plans with `updatedInput`](0031-ask-user-question-exception.md) | Accepted |
| 0032 | [One copy of LiteNotch owns the hooks](0032-one-copy-hooks.md) | Accepted |
| 0033 | [Usage numbers: each source belongs to one account](0033-usage-sources-one-account.md) | Accepted |
| 0034 | [Never renew Claude Code's login token](0034-never-renew-claude-token.md) | Accepted |
| 0035 | [The panel never activates LiteNotch; hover never takes the keyboard](0035-panel-never-takes-keys-on-hover.md) | Accepted |
| 0036 | [Mission Control and full screen](0036-mission-control-and-full-screen.md) | Accepted |
| 0037 | [Attached beside a notch stays pixel-identical; the notch stays black](0037-attached-pixel-identical.md) | Accepted |
| 0038 | [The tab bar lines up with the page content](0038-tab-bar-aligned.md) | Accepted |
| 0039 | [Settings: one General list instead of a "More options" fold](0039-settings-one-general-list.md) | Superseded by 0040 |
| 0040 | [Settings split into sections by task](0040-settings-sections.md) | Accepted |
| 0041 | [Wellbeing features never judge or set quotas](0041-wellbeing-principles.md) | Accepted |
| 0042 | [The Shelf keeps references, not copies](0042-shelf-references.md) | Accepted |
| 0043 | [Utilities: what is in, what is out, and nothing is deleted](0043-utilities-scope.md) | Accepted |
| 0044 | [What the closed notch shows: a fixed ranking the user can reorder](0044-notch-order.md) | Accepted |
| 0045 | [Launch at login belongs to macOS](0045-launch-at-login-shell-only.md) | Accepted |
| 0046 | [The Calendar form cannot invite, and leaves events with guests to Calendar](0046-calendar-no-invites.md) | Accepted |
| 0047 | [No music visualiser from a Core Audio tap](0047-removed-audio-tap-visualiser.md) | Accepted |
| 0048 | [Autorelease pools for ObjC work off the main thread](0048-autorelease-pools-off-main.md) | Accepted |
| 0049 | [AppKit AutoFill is turned off](0049-autofill-off.md) | Accepted |
| 0050 | [Private APIs are looked up at run time and fail alone](0050-private-apis-dlsym.md) | Accepted |
| 0051 | [Views are tested off-screen, never by clicking a real window](0051-offscreen-tests-no-clicks.md) | Accepted |
| 0052 | [State shared by several panels goes through `AppModel`](0052-shared-panel-state-through-appmodel.md) | Accepted |
| 0053 | [Volume and brightness keys: take only what LiteNotch can handle](0053-level-hud-event-tap.md) | Accepted |
| 0054 | [Per-app mute, volume and EQ through private process taps, only while needed](0054-mixer-taps-only-while-needed.md) | Accepted |
| 0055 | [Releases: tagged builds, Homebrew casks, Apple silicon only](0055-release-via-tags-and-casks.md) | Accepted |
| 0056 | [Agents › Usage shows one period at a time](0056-usage-one-period.md) | Accepted |
| 0057 | [Settings › Agents: one row and one button per agent](0057-one-button-per-agent.md) | Accepted |
| 0058 | [The focus tomato ripens from the bottom by area](0058-tomato-ripens-by-area.md) | Accepted |
| 0059 | [Lyrics: shallow edge fade and blur, and a scroll that holds](0059-lyrics-edges-and-follow-hold.md) | Accepted |
| 0060 | [Saves keep keys a newer version wrote](0060-keep-unknown-state-keys.md) | Accepted |
