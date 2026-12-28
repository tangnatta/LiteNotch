# 0045. Launch at login belongs to macOS

- **Status:** Accepted
- **Date:** Nov 2026

## Context

The user can change login items in System Settings as well as in LiteNotch.

## Decision

Launch at login is shell-only through `SMAppService.mainApp`; the core and saved settings know nothing of it. The row re-reads the state whenever it appears. Off by default and never registered by the app on its own.

## Consequences

- macOS is the one source of truth.
- macOS may refuse a copy outside /Applications.

## Alternatives tried and dropped

None recorded.
