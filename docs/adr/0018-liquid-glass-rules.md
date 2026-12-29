# 0018. Liquid Glass: when and how it is drawn

- **Status:** Accepted
- **Date:** Dec 2026

## Context

macOS 26 Liquid Glass draws its active look only in a window with the active appearance, normally the key window, and grey frost otherwise. The panel is rarely key. Glass reads the window's NSAppearance, not SwiftUI's colorScheme.

## Decision

- Glass is a Settings choice (Solid default), needs the macOS 26 SDK and macOS 26 at run time, else Solid.
- `NotchPanel` overrides AppKit's private `_hasActiveAppearance` (and `…IgnoringKeyFocus`) while open or showing a toast; the closed notch stays inactive.
- Always Apple's Frosted (`regular`) glass, no style or tint options, so the system's own glass setting applies.
- Darkened a little in dark (`NT.glassDarkTint`) and lightened with white 15 % in light (`NT.glassLightTint`), light tiles white 30 %.
- The window's `appearance` follows the theme.
- The closed notch and toast are glass only without a hardware notch; beside a notch they stay black to blend with the camera housing; the Shrink strip stays solid.
- While an approval waits the panel is Solid: its text is contrast-tested against the solid colour only.

## Consequences

- Undocumented selector: a macOS update may rename it; then the glass is grey again and nothing else breaks (`NotchPanelTests` checks the selectors are still answered).
- `ImageRenderer` snapshots never show glass; previews capture live windows instead.

## Alternatives tried and dropped

- Making the panel key while open: took the keyboard from the app the user was typing in.
- Glass style and tint options: tried and dropped.
- Untinted glass: a bright window behind washed out dark text; in light it read grey over a dark desktop and opaque white cards looked pasted on. 50 % white looked opaque.
- Always dark forcing solid black: now only the scheme; dark glass is allowed.
