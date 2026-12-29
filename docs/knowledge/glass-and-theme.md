# Glass and theme

Decisions: [ADR 0018](../adr/0018-liquid-glass-rules.md),
[ADR 0037](../adr/0037-attached-pixel-identical.md).

## Settings involved

| Setting | Values | Notes |
|---|---|---|
| `appearance.theme` | the panel's theme | Styles the open panel. |
| `appearance.closed_notch` | Always dark, Match theme | Picks the scheme of the closed notch and toast. With a hardware notch they are always black and the row is hidden. |
| `appearance.material` | Solid (default), Glass | Glass is macOS 26 Liquid Glass. |
| `appearance.accent` | `#RRGGBB`, `system`, `mono` | `system` is re-read on `NSColor.systemColorsDidChangeNotification`; `mono` is the primary text colour of each scheme. |

`NT.accent` is one global, so tests that change it must put it back.

## When glass is drawn

- Needs a build with the macOS 26 SDK (`#if compiler(>=6.2)`) and macOS 26 at
  run time (`GlassSupport`); otherwise the row is disabled with the reason and
  the panel draws Solid.
- The closed notch and toast are glass only without a hardware notch
  (`closedDrawsGlass`), and stay glass through opening and closing. Beside a
  notch they stay black. The Shrink strip stays solid.
- While an approval waits, the panel is Solid: its text is contrast-tested
  against the solid colour only.

## How it is drawn

- Always Apple's Frosted (`regular`) glass; no style or tint options.
- Darkened a little in dark (`NT.glassDarkTint`), lightened with white 15 % in
  light (`NT.glassLightTint`); light tiles become white 30 % (`NB.setGlass`).
  Switch knobs are white when on (`NT.knobOn`).
- Glass reads the window's NSAppearance, not SwiftUI's `colorScheme`, so the
  window's `appearance` follows the theme (`NotchPanelController.make`).
  Without it a Light theme on a Dark system drew dark glass, and dark previews
  showed light glass.
- Glass draws its active look only in a window with the active appearance.
  `NotchPanel` overrides the private `_hasActiveAppearance` while open or
  showing a toast; `NotchPanelTests` checks the selectors are still answered.

## Testing glass

`ImageRenderer` snapshots never show glass. Previews and the social card
capture a live window placed past the edge of the displays (`WindowShot`,
`CardShots`, `CGWindowListCreateImage`). A capture sometimes catches the glass
still settling; render again when a GIF is over about 1.5 MB.

## Cost

The `glass` bench scenario: opening the panel peaks at about 103 MB even on an
empty data directory (Solid about 30 MB): about 58 MB of graphics memory the
system's glass takes while the shape grows, freed within a second. Glass is
measured over a still desktop only. See [benchmarks](benchmarks.md).

## Direction B

The open-panel pages draw from `NB` ("cards on black": tiles #1c1c1e radius 16,
controls #2c2c2e, 8 pt squircle buttons). The closed notch and toasts were left
alone. Details and every token are in `DESIGN.md`.
