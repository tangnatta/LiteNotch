# 0035. The panel never activates LiteNotch; hover never takes the keyboard

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The notch panel opens on hover while the user types in another app.

## Decision

The panel is a non-activating panel. It holds the keyboard only after a text field asks for it, when the panel shortcut opened it, or (with "On click too") after a click. Hover alone never takes the keys. One panel holds the keys at a time.

## Consequences

- Esc and ⌘1…9 work only while the panel holds the keyboard.
- An accessory app has no main menu, so ⌘A/C/V/X/Z are routed by `NotchPanel.performKeyEquivalent`.

## Alternatives tried and dropped

- Making the panel key while open (for glass): took the keyboard from the app in front (ADR 0018).
