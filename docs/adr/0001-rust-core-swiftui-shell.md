# 0001. Rust core with a thin SwiftUI shell

- **Status:** Accepted
- **Date:** Nov 2026

## Context

LiteNotch draws a notch / dynamic island above the macOS menu bar with a measured memory and CPU budget (idle at most 0.5 % CPU and 30 MB). Windows is a later goal.

## Decision

All logic lives in a Rust core (`crates/core`: no I/O, no clock, no threads, `forbid(unsafe)`). The macOS shell is SwiftUI in an `NSPanel` and only draws: "Rust owns everything except pixels". The shell talks to the core through three C functions (see ADR 0003).

## Consequences

- The notch gets an `NSPanel` above the menu bar with native animation.
- The shell holds no logic, so a future Windows shell can reuse the core unchanged.
- Logic is tested in Rust without a UI; the shell is tested with fixtures the core generates.

## Alternatives tried and dropped

- A Rust GUI toolkit or Tauri: the notch needs an `NSPanel` above the menu bar with native animation, and a webview would cost more memory than the whole budget.
