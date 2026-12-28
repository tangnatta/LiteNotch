# The notch: layouts and geometry

All geometry lives in `NotchLayout` (`Geometry.swift`) and `NotchGeometry`.

## Four layouts

Two styles (`appearance.notch_style`) on two kinds of display give four
layouts, and the user can choose either style on either machine:

| | Display with a camera housing | Display without one |
|---|---|---|
| **Attached** (default) | The original geometry, kept pixel-identical for existing users ([ADR 0037](../adr/0037-attached-pixel-identical.md)). Wings either side of the camera. | One row, no gap in the middle (`NotchLayout.oneRow`, `NotchGeometry.rowWidth`). As tall as the measured menu bar (`closedHeight`; 32 pt when hidden). |
| **Island** (once called Floating; `floating` still loads) | A capsule 3 pt from the top that ends 3 pt past the camera housing (`capsuleBottom`). | A capsule ending 3 pt inside the menu bar. |

In Island the toast and panel sit 6 pt below the band or capsule
(`islandPanelDrop`). Island sizes derive from the measured menu bar height.

Every UI change must be checked in all four. `ClosedSpaceTests` measures the
drawn content for every activity, pair and the dot in all four layouts, and
for the Settings preview (which once sized the shape by one rule and laid out
content by another). `scripts/sample-sheet.py` draws before/after PNG sheets of
the closed notch in the four layouts.

## What the closed notch shows

See [ADR 0044](../adr/0044-notch-order.md). A pending approval, then a banner,
then a peek take it alone; otherwise activities are ranked by `notch.order`,
the first shown (and the second with `notch.two_places`). The waiting dot
means an agent session waits.

- One activity: icon left, value right. Two: icon and time on each side, the
  second dimmed (`ClosedActivityView`, `NotchGeometry.wingWidth`).
- Beside a notch a peek has wings of its own widths (`NotchLayout.wings`,
  `peekWings`): the text side up to `peekTextMax` (170, Island 110), past
  which it scrolls; the shape then shifts (`NotchLayout.shift`) so the camera
  stays between the wings. Without a notch a row's line is up to
  `rowPeekTextMax` (200).
- The time-left peek's text side is sized for `00:00 left` so it does not
  twitch.
- Music playing, Attached beside a notch, keeps the artwork as far from the
  outer ends as from the bottom (`NotchLayout.mediaEdge`, 6 pt on a 32 pt
  notch).

## Toast placement

`NotchLayout.toastRowTop`: Attached beside a notch the toast's row starts
under the notch; Attached without one it starts at the top edge. Island: the
toast starts where the panel does. Overlapping the band by 8 pt put it over
the camera or hid the menu bar's middle.

## Shrink

`appearance.shrink`: Off, WhenEmpty or Always turns the closed shape into a
120 × 8 pt strip flush with the top (`NotchLayout.minimized`). With a hardware
notch only Always is offered and it means the bare notch, full height: a strip
thinner than the camera housing could not be found with the pointer. Peeks,
banners and approvals still show. "Shrink in full screen" does the same on a
display showing a full-screen app
([ADR 0036](../adr/0036-mission-control-and-full-screen.md)).

## The open panel

646 × 280 pt, content 598 × 220 at inset `ear + 14`
([ADR 0038](../adr/0038-tab-bar-aligned.md)). Every tab must fit 220 pt high
and the width; anything longer scrolls inside a `NotchScroll`.
`OverflowTests` checks every tab, pane and Settings section. Opening lands on
the page of a recent banner, else Home after 5 minutes closed, else the last
tab (`PanelState.landing`). In Mission Control the panel is hidden (`.transient`).

## Design rules

Read `DESIGN.md` before changing anything visible
([ADR 0012](../adr/0012-design-tokens-only.md)). The closed notch's gaps are
not on the `NSpace` scale: they are measured to fit the camera.
