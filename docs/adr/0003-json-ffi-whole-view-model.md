# 0003. JSON over three C functions; the whole view model per change

- **Status:** Accepted
- **Date:** Nov 2026

## Context

The SwiftUI shell has to drive a Rust static library and render what it decides.

## Decision

The shell and core talk JSON over `ln_start(config, callback, ctx)`, `ln_send(command_json)` and `ln_stop()` (`crates/app/src/ffi.rs`, header in `macos/Sources/CLiteNotch`). Commands are `state::Command` (`{"cmd":"pomodoro_toggle"}`) plus `hooks_install` / `hooks_uninstall`. The callback delivers the whole view model whenever it changes.

## Consequences

- One narrow, testable boundary; `LiteNotchFFITests` drives the real core through it.
- The view-model callback runs on the core's Rust thread, so the shell decodes inside an `autoreleasepool` (see ADR 0048).
- Core and shell must agree on the JSON; `core::schema` and `ParityTests` hold them to each other.

## Alternatives tried and dropped

None recorded.
