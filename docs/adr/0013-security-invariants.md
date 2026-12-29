# 0013. Security invariants, each with a test

- **Status:** Accepted
- **Date:** Nov 2026

## Context

LiteNotch takes input from hook payloads, a local socket, other apps' banners, now-playing titles, calendar invitations and the pasteboard, and can approve agent tool calls, run a root helper and control terminals.

## Decision

These invariants hold and each has a test:

- The socket protocol (`core::ipc::Request`) has no request that answers an approval or changes settings; decisions come only from the shell.
- An approval shows the whole tool input, sanitized (control, invisible and bidi characters become U+FFFD). Input that cannot be reviewed in full (over 4000 chars or 60 lines, or padded with blank lines) is `truncated` and cannot be allowed from the notch (the core turns Allow into Pass). `AskUserQuestion` is the exception (ADR 0031).
- Socket notifications are capped, High at most, 60 s ttl, and cannot use the core's own sources. Captured banners, now-playing titles and calendar text are sanitized and capped the same way. `litenotch status` never shows notch text.
- Artwork paths reach the shell only as `art-*` directly inside the data directory's `artwork` folder.
- Only validated integers and a `[A-Za-z0-9/._-]` path go into the root helper command (ADR 0022).
- Copies the clipboard would not keep never reach disk.
- Calendar events are written only by the Calendar tab's own buttons, one occurrence at a time, where `canEdit` holds at write time.
- The app and CLI use the hardened runtime. Entitlements: Apple Events (to ask about controlling a terminal) and calendars.
- Terminal scripts are fixed text that only select a tab, raise a window or read the front tab; the device is accepted only as `ttys` plus one to four digits and passed as an argument.
- The socket lives in a 0700 directory, mode 0600; server and CLI check the peer uid; a request line must arrive within 5 s.

## Consequences

- Do not weaken one without the owner's agreement. Two are weakened on purpose and recorded: ADR 0014 and ADR 0015.
- What remains for the lid helper: after the password, another process of the same user could write to the pipe and keep the Mac awake with the lid closed; it cannot do more.

## Alternatives tried and dropped

- Refusing a truncated `AskUserQuestion` (0.2.8 audit): broke real questions.
