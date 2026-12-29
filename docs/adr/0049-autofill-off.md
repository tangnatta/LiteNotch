# 0049. AppKit AutoFill is turned off

- **Status:** Accepted
- **Date:** Dec 2026

## Context

AppKit started the system AutoFill service (about 23 MB, "AutoFill (LiteNotch)") the first time a field got the keys. No LiteNotch field takes a password or address.

## Decision

`main.swift` registers `NSAutoFillHeuristicsEnabled`, its panel and insert-menu keys, `NSEnableTextInputContextBasedAutoFill` and `NSCreditCardAutoFillEnabled` as false.

## Consequences

- Undocumented defaults; not yet confirmed in Activity Monitor that the service stays stopped, and no test can show it.

## Alternatives tried and dropped

- `NSAutoFillHeuristicControllerEnabled`: a name AppKit does not read.
