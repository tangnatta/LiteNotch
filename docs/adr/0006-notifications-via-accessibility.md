# 0006. Read other apps' notifications through Accessibility

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Other apps' notifications have no public API.

## Decision

The shell reads banners off the screen with an `AXObserver` on the Notification Center process (`SystemNotificationObserver`) and sends them as `notify_system`. Off by default; needs the Accessibility permission.

## Consequences

- An ad-hoc signed build must be granted Accessibility again after every rebuild (see ADR 0020).
- The banner subroles and identifiers are undocumented and may change with macOS. It has never run against the real Notification Center, only a fake tree.
- Captured text is sanitized and capped like socket notifications.

## Alternatives tried and dropped

- Reading the Notification Center database: needs Full Disk Access.
