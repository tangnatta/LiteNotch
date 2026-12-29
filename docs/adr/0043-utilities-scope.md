# 0043. Utilities: what is in, what is out, and nothing is deleted

- **Status:** Accepted
- **Date:** Dec 2026

## Context

A persona review weighed eight candidates seen in other notch and utility apps (NotchNook, TopOff, ClearDisk, MacWrench).

## Decision

In: sound devices, startup disk, macOS updates, what can be cleaned, large downloads, listening ports, build folders, battery health, Homebrew (behind a switch). Out: App Store updates (needs `mas`), a live CPU/memory monitor (all five personas against, and the CPU budget). Nothing is deleted: Move to Trash (two clicks) moves a cache's contents or a found file; links are never followed; paths not from the fixed list or the scan are refused. Nothing kills a process.

## Consequences

- No timers: everything is read when the tab opens or on Refresh.
- The Trash's own size is not shown (needs Full Disk Access).

## Alternatives tried and dropped

- A live CPU/memory monitor.
- App Store updates.
