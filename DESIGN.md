# DESIGN.md

The visual standard for the SwiftUI shell. Read it before any change to what
the user sees. A change that needs a new token, template or component updates
this file in the same pull request, with the reason.

## Rule zero

Never invent a font, size, colour, spacing or radius. Use the tokens in
`macos/Sources/LiteNotchUI/Theme.swift`. If none fits, add a token there
first, with a one-line reason, then use it.

## Tokens

| Kind | Use | Values |
|---|---|---|
| Type | `.nfont(NType.x)` | caption 10.5 · captionStrong 10.5 semibold · body 12 · bodyMedium 12 medium · emphasis 12 semibold · title 13.5 semibold · heading 17 semibold · display 26 semibold · badge 9 bold · wing 12 semibold (closed notch, peeks) · hero 52 light + heroUnit 26 · heroSmall 36 + heroSmallUnit 18 (half-width card) |
| Colour | `NT.x` | text1 · text2 · text3 · fill · fillHi · hairline · panel · glassDarkTint (Liquid Glass in the dark scheme only) · accent (user's) · allow (green) · deny (red) · warning · grow · agent(claude/codex/antigravity) (the usage chart's series: orange, teal, blue) · topic(x) (one hue per wellness topic, its bars) · cheer / invite (a takeaway's tone) · levelFull / levelLow (wander's day) |
| Glyph | `.glyph(NGlyph.x)` | tiny 9 · small 11 · regular 12 · large 20 · wing 11.5 semibold (closed notch, peeks) |
| Radius | `NT.radiusX` | container 14 · control 8 |
| Disabled | `.opacity(NT.disabledOpacity)` | 0.4 for anything that cannot be used right now |
| Motion | `withAnimation(NMotion.x)`, `.animation(NMotion.x, value:)` | fast 0.15 s ease-out (hover, toggles, tabs) · base 0.25 s snappy (slides, scrolls) · spring (the notch opening) · grow(i) 0.45 s, 25 ms later per bar (a chart rising, once); all `nil` under Reduce Motion |
| Spacing | `NSpace.x` | xxs 2 · xs 4 · s 6 · m 8 · l 12 · xl 16 · xxl 24 |
| Control height | `NControl.x` | small 22 (pills in rows, Settings controls) · regular 24 (segmented controls, toolbars; the pills' default) · decision 34 (approval and question buttons) |
| Panel | `NotchGeometry`, `NPanel` | 600 × 280 · inset ear + 14 · top 8 · bottom `NPanel.bottomInset` 20 · content 552 × 220 · lead card `NPanel.leadCardWidth` 226, gap `NPanel.leadCardGap` 12 · wellness: text inset `insightInset` 11/14/8/12, bars `insightChartHeight` 70, small card `smallCardWidth` 129, topic list `topicListWidth` 146 |

Text: SF Pro only. Hierarchy from size, weight and text1/2/3; never capitals
or letter spacing. Labels in sentence case. Strings from the view model go
through `VText` / `Text(verbatim:)`.

## Panel templates

Pick one; an eighth needs a reason.

1. **Lead card + list:** card 226 wide, gap 12, rows on the right (Home, Timer, Meeting, Usage).
2. **Full-width list:** top row of controls 24 high, rows with icon 20 + gap 8 (Sessions, Inbox, Clipboard, Calendar).
3. **Sidebar + pane:** sidebar 132, hairline, pane with title + caption + control rows (Settings).
4. **Detail with label column:** `BackButton` header, labels 62 wide in caption text3 (Calendar detail and edit).
5. **Media hero:** artwork 150, heading 17 title (Music).
6. **Decision sheet:** replaces the tab bar; content box radius 14; three equal buttons 34 high (Approval, Question).
7. **Insight cards:** two rows, gap 12: wide cards of half the width, a small
   card and a list of a quarter each. A card is one topic and one takeaway,
   and a button to its detail (template 3). Four topics or fewer: all wide.
   A page that answers "what matters today?" fits none of the six
   (Wellness › Overview).

## Components to reuse

`BackButton` (the one way back from a page in a tab), `StatusTag` (a state word in a capsule; tones neutral, strong, accent, accentOutline, warning, cheer, invite), `NotchToggle`, `IconButton`, `TextPill`, `ConfirmPill`, `SegmentedPill`,
`MiniStepper`, `ProgressBar`, `SectionLabel`, `Card`, `Hairline`,
`EmptyState` (a whole tab) and `EmptyRowText` (a row with nothing to show), `WarningText`, `NotchScroll`, `.rowHover()`, `.controlHover()`.

`DayBars` (a week as bars, today last): today in the topic's colour fading to
38 % at its foot, earlier days 26 %; with `labels` the weekday under each, its
value on hover and a dashed line at the usual. No data has no bar, zero a
3 pt sliver. `WanderChart` is a level through one day, like the Battery chart: a
bar per 15 min, green, orange at 20 % and under; times away shaded 16 %,
unknown time empty. A page passes a topic, never a colour. A takeaway is a
`StatusTag` of at most 18 characters: green good news, blue an invitation,
never red; in a list it is a 6 pt dot, green or amber. Green there is not
Allow; it is never on a button.

## States

Read from the code (Dec 2026); none of it is drawn twice. Buttons use
`.buttonStyle(.plain)`, so nothing has a pressed look, and the panel never
takes key focus except while a number is being typed.

| Component | Hover | Pressed | Focus | Disabled |
|---|---|---|---|---|
| List row (`.rowHover()`) | `NT.fill` behind, 6 pt past the edges, `NMotion.fast` | none | none | not used |
| `IconButton`, `BackButton` | `NT.fill` circle (`.controlHover`) | none | none | `NT.disabledOpacity` where a screen sets it |
| `TextPill` | `NT.fill` capsule | none | none | `NT.disabledOpacity` (e.g. Reset) |
| `ConfirmPill` | `NT.fill` capsule; first click arms it (red text, red tint) | none | none | `enabled: false`: text3, no action |
| `SegmentedPill` | `NT.fill` on an option | none | none | `NT.disabledOpacity` on the row |
| `NotchToggle` | none | none | none | `NT.disabledOpacity` on the row |
| `MiniStepper` | `NT.fill` on − / + | none | while typing: the field has the keyboard; Escape restores, a click elsewhere ends it | not used |
| Approval and question buttons | none | none | none | `NT.disabledOpacity`, never hidden except Allow on a truncated request |

A wellness card is a button as a whole: it grows 1.2 % on hover and gives 1 %
when pressed (`NMotion.fast`), as nothing else would show it can be clicked.

A new pressed or focus look would be the first one: add it here and to the
component, not to one screen.

## Why the values are what they are

- **Spacing:** 15 loose values (1 to 18) were snapped onto the scale in
  Dec 2026, rounding down on a tie (3→2, 5→4, 7→6, 10→8, 14→12, 18→16;
  1→2) so no tab grows past 220 pt. The closed notch's gaps are not on it:
  they are measured to fit the camera (`NotchGeometry`, `NotchLayout`).
  Fractional and negative insets that line one thing up with another stay
  as they are.
- **Lead card:** was 220, 226 or 236 by tab; 226 is the middle one.
- **Closed notch:** icons were 11, 11.5 or 12 by activity; now one size.
  Its height without a hardware notch follows the measured menu bar
  (`NotchLayout.closedHeight`).
- **Hero numbers:** the day and gauge cards set 52/26 and 36/18 light by
  hand; now named.
- **Control heights:** pills were 22, 24 or 28 by hand. Settings keeps
  `small` for every control, Settings › Notch included, so its rows line
  up; the meeting's next-item button went from 28 to `regular`.
- **Glyphs:** the scale said 10 / 12 / 20 while the code used 9 and 11 by
  hand about 35 times; the scale now follows the code (9 · 11 · 12 · 20).
  `small` grew from 10 to 11; 8, 9.5 and 10 went to the nearest step, 13 to 12.
- **Back:** Calendar used a chevron, the clip preview a "‹ Back" pill;
  both are `BackButton` (the chevron) now.
- **Disabled:** was 0.35 (Settings › Notch arrows), 0.4 (approval and
  question buttons) or 0.5 (Reset, Settings rows); 0.4 everywhere now.
- **Motion:** eight durations from 0.12 to 0.3 s became fast and base;
  some of them ignored Reduce Motion, which every token now honours.
  Continuous motion (equaliser, marquee, the wave) stays Core Animation.
- **Status tags:** the agent status chip and the "Beta" tag were two
  views; both are `StatusTag`. Beta is now caption-strong in text3, like
  Idle (it was caption in text2).

## Not settled yet

- The usage gauge's window mark ("5", "W") is 6.5 pt inside a 12 pt ring.
  At the 9 pt minimum the ring must be 16 pt, which no longer fits the
  closed notch's gauge wings (`ClosedSpaceTests`); widening the wings is a
  layout decision of its own.
- Settings › Notch was reported to look wider than the other pages; in the
  snapshots its pane ends where the others' do, so the cause is not found.
