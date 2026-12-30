# DESIGN.md

The visual standard for the SwiftUI shell. Read it before any change to what
the user sees. A change that needs a new token, template or component updates
this file in the same pull request, with the reason.

## How strict this is

The goal is that every page reads as one app, not that every page is the
same. Three levels:

- **Fixed.** Values come from the tokens in
  `macos/Sources/LiteNotchUI/Theme.swift`; if none fits, add one there with
  a one-line reason (`DesignTokenTests` fails on a font, colour, spacing or
  radius typed by hand). Text stays readable (4.5:1), a state is never colour
  alone, Reduce Motion is honoured, a page fits 220 pt or scrolls, and the
  decision sheet keeps its rules (template 6).
- **Default.** Which token a place uses: spacing step, radius, control
  height, card size, template. Start from what is written here. Depart when
  the content reads better that way, and say why in one line where you do. A
  second page wanting the same departure means the default should change.
- **Free.** The inside of a drawing (a ring, a chart, a tank, an icon), a
  nudge that lines things up by eye, and prototypes until they are proposed
  for `main`.

Every component follows the user's theme (dark or light) and material
(Solid or Glass), the way the open panel does: draw backgrounds with
`PanelFill` / `NB.tile` / `NT` tokens, never a fixed black or a forced
`.dark` scheme. Exceptions, each for a reason: the closed notch, the toast
and the peeks in it stay black and dark unless Closed notch is Match theme,
and always beside a hardware notch (the camera housing cannot change); the
Shrink strip stays solid; opaque pictures (the sky, artwork) keep their
own colours. Approvals keep glass under `NT.approvalScrim`.

## The picture

![LiteNotch design system, dark](docs/design-system-dark.png)

Light: [docs/design-system-light.png](docs/design-system-light.png).
Drawn by the app's own tokens and components (`DesignGallery.swift`);
after changing a token or a component, write it again with
`swift run --package-path macos LiteNotchSnapshot --design docs`.
`DesignTokenTests` fails on a font, colour, spacing or radius set by hand
outside `Theme.swift`, naming the line; the few left from before it are
counted per file and may only go down.

## Tokens

| Kind | Use | Values |
|---|---|---|
| Type | `.nfont(NType.x)` | caption 10.5 · captionStrong 10.5 semibold · body 12 · bodyMedium 12 medium · emphasis 12 semibold · title 13.5 semibold · heading 17 semibold · display 30 semibold (the B hero: Timer and Meeting countdowns) · badge 9 bold · wing 12 semibold (closed notch, peeks) · hero 52 light + heroUnit 26 · heroSmall 36 + heroSmallUnit 18 (half-width card) · code 10.5 monospaced (an agent's reply: code blocks on `NB.tile`, inline code) · lyric 17 semibold + lyricDim 13 (the lyrics view's current and other lines; the current line was 15 and asked to be a step larger, Dec 2026; its edges fade and blur over the outer `LyricsStackNSView.edge` = 22 %) · lyricSungStroke −3 (a sung word's extra weight, a stroke so the advances stay) |
| Colour | `NT.x` | text1 · text2 · text3 · fill · fillHi · hairline · panel · glassDarkTint / glassLightTint (Liquid Glass darkened in dark, lightened with white 15 % in light: at 50 % it read as an opaque sheet, not glass (Dec 2026)) · approvalScrim(dark:) (the panel colour over the glass while an approval or question waits: 90 % dark, 92 % light, so its text holds 4.5:1 over a white or black wallpaper) · knob (a switched-off toggle) · knobOn (a switched-on toggle: white on any accent as macOS draws it; onAccent for mono) · skyInk and skyShade (stars, words, handles and dunes on the office-hours sky, the same in both schemes because the picture is opaque) · accent (user's; a fill only, with onAccent on it; accentText for every text, icon, dot and stroke: mixed toward white or black until 4.5:1 on a control (light: on `NB.lightScrimmedControlRGB`, a control on an approval's scrimmed glass over black, the darkest light surface); accentEdge is the 1 pt light-scheme edge of an accent fill under 3:1, `.accentEdged`; foundWash, the accent at 18 %, behind the Settings row a search result opened) · allowFill (the Allow button, under black text) · allow (green marks and gauges, darker on light) · warningFill (amber gauge rings) · deny (red) · warning · denyRGB, warningRGB (the same two as numbers, for contrast tests) · grow · agent(claude/codex/antigravity) (the usage chart's series: orange, teal, blue) · topic(x) (one hue per wellness topic, its bars) · cheer / invite (a takeaway's tone) · levelFull / levelLow (wander's day) |
| Glyph | `.glyph(NGlyph.x)` | tiny 9 · small 11 · regular 12 · large 20 · wing 11.5 semibold (closed notch, peeks) |
| Symbol state | `.activeSymbol(on)`, `.cardSymbol()` | filled while selected or on (tab bar, more, Settings and Utilities sidebars), outlined otherwise; hierarchical on card and tile icons (Home tiles, Utilities cards, mixer), monochrome in the closed notch. Never a hand-set `.font(.system(size:))` on a symbol |
| Radius | `NT.x` | radiusContainer 14 · radiusControl 8 · radiusBar 3 (chart bars: a control's radius would round a thin one away) |
| Opacity | `NT.x` | secondaryDim 0.7 (the second activity in the closed notch) · ringTrack 0.2 (the unfilled part of a progress ring) |
| Chart dim | `NT.chartDim` | 0.25 for chart series or bars other than the one hovered or picked (was 0.45 by hand in the usage chart; too close to lit to read a single agent) |
| Disabled | `.dimmedWhenDisabled(x)`, or `.opacity(NT.disabledOpacity)` when the control stays usable | 0.4 for anything that cannot be used right now |
| Edit dim | `NT.editDimmed` | 0.6 for Home's live tiles while Home is edited (macOS widgets' edit look; brighter than disabled, they still read) |
| Motion | `withAnimation(NMotion.x)`, `.animation(NMotion.x, value:)` | fast 0.15 s ease-out (hover, toggles, tabs) · base 0.25 s snappy (slides, scrolls) · spring (the notch opening) · grow(i) 0.45 s, 25 ms later per bar (a chart rising, once); all `nil` under Reduce Motion (`reduced`) · float (1.1 s, `floatSecs`, a gauge's "+200 ml" rising) · riseSecs 0.6 s (the water after a tap) · lyricSecs 0.4 s with lyricCurve, an ease (the lyrics gliding to the next line, Core Animation) · fadeSecs 0.2 s (its Reduce Motion colour change). `ReduceMotion.shared` publishes changes; Core Animation views draw still while it is on |
| Spacing | `NSpace.x` | xxs 2 · xs 4 · s 6 · m 8 · l 12 · xl 16 · xxl 24 |
| Control height | `NControl.x` | small 22 (pills in rows, Settings controls) · regular 24 (segmented controls, toolbars; the pills' default) · decision 34 (approval and question buttons) · valueColumn 32 (width of a right-aligned value after a slider, the mixer's percent; its icon buttons are `small` square and an app's icon `NGlyph.large`) |
| Direction B | `NB.x`, `squircle(r)` | "Cards on black" (Dec 2026), now on every open-panel page (Dec 2026, phase 5: `Card`, `TextPill`, `ConfirmPill`, `SegmentedPill`, `SearchField`, `ProgressBar`, `Hairline`, `StatusTag` draw from it, and the Timer, Meeting, Music, Clipboard, Inbox, Approval, Question, Calendar and Notes pages use `NB.tile`/`NB.control`; buttons are 8 pt squircles, segmented switches stay capsules; the decision sheet's content box is `NB.radiusCell`; big artwork `NB.radiusTile`). The closed notch and the toast are not changed. Dark: panel #000 · tile #1c1c1e · control #2c2c2e (selected tab, hovered row, hairline) · border #48484a · text1 #fff · text2 #b8b8bd · text3 #94949a; light: panel #F2F2F4 · tile white with the 8 % hairline NB.edge (`.tileBackground`, since white on that panel barely parts); under light glass the tile is white 55 % (`NB.setGlass`, set with the accent from each view model), since opaque white slabs on glass read as pasted on · control black 10 %. With Increase Contrast, text3 reads as text2, and fills, hairlines, control and border are stronger. Radii tile 16 · popover 12 (with `NB.popoverShadow` at `NB.popoverShadowRadius` 12, so it lifts off the page under it) · Settings panel 12 · cell 10 · button 8, always `.continuous` corners (`squircle`). Bar button 26 (the grid 24 wide), its glyph 13, popover row 32. Why: opaque greys read the same over any wallpaper and under glass, where white at low alpha did not |
| Panel | `NotchGeometry`, `NPanel` | 646 × 280 (600, then 630, Dec 2026: six pages beside a notch with the tab bar lined up with the content and 24 pt around the camera) · inset ear + 14 · top 8 · bottom `NPanel.bottomInset` 20 · content 598 × 220 · Island without a camera 600 wide (`islandWidth`), content 552 × 220 · a page divides with `GoldenSplit`, gap `NPanel.leadCardGap` 12 (see Dividing a page) · wellness: card inset `insightInset` 11/14/8/12 around the text; the bars are the card's background from under the title (`insightTitle` 34) to its edges, the numbers on them |

Text: SF Pro only. Hierarchy from size, weight and text1/2/3; never capitals
or letter spacing. Labels in sentence case. Strings from the view model go
through `VText` / `Text(verbatim:)`.

## Names

Use these words in wireframes, requests, pull requests and code. Four
layers, each built only from the ones above it:

1. **Tokens**: colour, type, spacing (above).
2. **Components**: what is shown or clicked. They fill the width they are
   given and do not know which page they are on.
3. **Containers and navigation**: where components sit.
4. **Templates**: how containers fill a page (below).

A layout change should touch layers 3 and 4 only. If it keeps needing changes
inside a component, that component knows too much about its page.

### Containers and navigation

| Name | What | Use it for | In code |
|---|---|---|---|
| Tab bar | the pages, left of the notch, with the grid of more pages at its end | moving between pages. Not "menu bar": that is macOS's | `TabBar`, `MoreMenu` |
| Utility group | the switches (keep awake and others), pin, Inbox, Settings, right of the notch | what is reached from any page and is not one of them. Not the Utilities page | `TabBar.right`, `pinButton` |
| Sub-menu | two or three names at the top of a page | a page with a few sub-pages (Timer, Agents) | `SegmentedPill` with `PaneRail` |
| Sidebar | a column of sections beside a pane | more sections than a sub-menu holds (Settings, Wellness, Utilities) | `SidebarRow` |
| Tile grid | Home's 4 × 2 units, which the user arranges | glancing at several features. A tile may be a **stack** of kinds, flipped one at a time | `HomeTile`, `TileSize` |
| Card L | the small golden part of the width, full height, usually one, on the left | the page's main thing (template 1's lead card) | `Card` |
| Card M | either golden part of the width, one row high | one topic with a chart | `wide` in `WellnessTab` |
| Card S | a small golden part of a part (Wellness), a quarter of the width (Utilities) | one topic with one number (Wellness, Utilities) | `wellnessCard`, `CardPress` |
| Panel | rows of one group on one tile | settings, a utility's list | `panel` in `SettingsTab`, `MacPane.subpage` |
| Popover, sheet | something laid over the page | a menu, the keys, a tour step | `MoreMenu`, `KeysSheet`, `TourCard` |

A Home tile's sizes are named as in the app: Small (a quarter), Medium (half),
Big (half, two rows) and Wide (one full row); in code `small`, `wide`, `big`,
`strip`. A tile is a card the user can move. A card holds one subject. Several rows of
the same kind are a list, not several cards.

### Components

What each looks like and when it is used is under Components to reuse.

| Name | What it answers | In code |
|---|---|---|
| List, row | "which one?": things of one kind to scan or open; a row is one thing | `SessionListRow`, `HomeRow`, `LoadingRow`, `EmptyRowText`, `Hairline`, `Chevron`, `.rowHover()`, `.keySelected()` |
| Form, setting row | "what should it be?": title, caption, control on the right; never for reading a value | `row`, `wideRow`, `toggle`, `stepper` in `SettingsTab` |
| Button | "do it" | `TextPill`, `ConfirmPill` (asks twice), `IconButton`, `roundButton` (a page's main play or start), `BackButton` |
| Choice | "which of these?" | `SegmentedPill`, `TextSwitch`, `NotchToggle` |
| Input | "type or set it" | `SearchField`, `MiniStepper`, `DayHoursPicker` (two times), `EQGraph` (a curve), `ShelfDropZone` (files) |
| Chart | "how has it been?": many values over time | `DayBars`, `WeekChart`, `WanderChart` |
| Gauge | "how much now?": one value against its full amount, as a tank, a ring or a bar | `GaugeColumn`, `UsageGauge`, `CountdownRing`, `ProgressBar` |
| Feedback | "what is going on?" | `StatusTag`, `ApprovalDot`, `CountBadge`, `Spinner`, `WarningText`, `EmptyState`, `OffState` |
| Reading | long text to scroll | `ReplyView`, `HistoryView`, `LyricsPage` |
| Structure | what holds the rest together | `SectionLabel`, `Hairline`, `NotchScroll` |

A part of a page made of these needs no name of its own: the left of
Agents › Usage is a Card L with bar gauges under section labels.

### Notch surfaces

Outside the open panel: **closed notch** (`ClosedActivityView`), **peek**
(the same view, about 4 s), **banner** (`ToastView`), **decision sheet**
(`ApprovalView`, `QuestionForm`; template 6).

## Panel templates

Starting points, not a closed list. Begin with the nearest one and bend it to
the content; add one here once a second page needs it. The numbers are
defaults, except in template 6, where a wrong click costs most.

1. **Lead card + list:** the card in the small golden part, gap 12, rows bare on the right (Timer, Meeting, Music's artwork; Usage has widths of its own).
   Home is a **tile grid** instead: 4 × 2 units, gap `NSpace.s`, even unless one big tile fills a half (then golden both ways, `HomeGrid.columns`, `.rows`: the big tile narrow, the upper row 131 pt, the lower 81; a tile must fit 81), tiles on `NB.tile` with `NB.radiusTile`, padding `NSpace.m` (`NSpace.s` for the small music tile); Small and Big stack icon row over two lines, Wide and Strip lay out as a row (`HomeRow`, size from `\.homeTileSize`; `\.homeInList` draws it as a row of the Overview list, hairlines between, no tile). Edit mode: the tiles stay live at `NT.editDimmed` with a ⊖ badge (24 pt) on the corner; drag one onto another of the same size to stack, elsewhere to reorder (accent ring on the target); a right click on any tile (edited or not) is the size, Edit Stack…, Move Earlier/Later, Remove; Edit Stack is a list page (`BackButton`, 36 pt rows, `Hairline`s, `NotchToggle` for Smart Rotate); the Add gallery draws each kind live at every size at 0.4 scale (no presets there: they are the Layout menu's). Water and stretch tiles are the Big card's tanks with a round `+` (`NControl.small`) on `NT.fillHi`; usage rows are name, a 4 pt capsule bar (`NT.accent`, `NT.deny` from 90 %) and the percent in `caption`. The bar gives its switches and the pin to Layout, + and Done. A stack's page dots are the big card's. A tab with sub-pages (Timer, Agents) keeps its `SegmentedPill` for the names and adds `PaneRail`: the same dots, in the side margin right of the pane (`-NSpace.l`), meaning up/down or ⌥↑ ⌥↓ switch; the pane slides with `paneSlide`. New sub-pages start from these two. Utilities is built like Wellness: an Overview of cards (`wellnessCard`, `CardPress`, four to a row at `NPanel.smallCardWidth`, gap `NPanel.leadCardGap`, padding `NSpace.l`; icon and name in `bodyMedium` `text2`, the figure in `display`, a `caption` `text3` line), and each utility's page beside a sidebar of `SidebarRow`s (the one Wellness › All numbers uses, `NB.sidebarWidth`, a hairline after it); every page is a list pane (`MacPane.subpage`, the volume mixer's style; the Sound, Startup disk and Updates tiles were moved onto it, Dec 2026): its title, the total or a refresh right, then 36 pt rows on one tile with `Hairline`s; Homebrew's page adds a `BackButton` before its title.
2. **Full-width list:** top row of controls 24 high, rows with icon 20 + gap 8 (Sessions, Inbox, Clipboard, Calendar); Shelf lays its rows out as tiles instead: 92 wide, gap `NSpace.s`, the file's icon 40, name and detail in `caption`, on `NB.tile` with `NB.radiusCell`, a picked one `NB.control` with the accent ring `NB.focusRing` (fill alone did not read).
3. **Sidebar + pane:** sidebar `NB.sidebarWidth` (150, rows `NB.sidebarRow` 28, icons `NB.sidebarGlyph` 15), no hairline; pane of `SectionLabel` headers over panels (`NB.tile`, `NB.radiusPanel` 12) of title + caption + control rows (Settings).
4. **Detail with label column:** `BackButton` header, labels 62 wide in caption text3 (Calendar detail and edit).
5. **Media hero:** artwork 150 (radius `NB.radiusTile` 16), heading 17 title (Music).
6. **Decision sheet:** replaces the tab bar; content box on `NB.tile`, radius `NB.radiusCell` 10; Deny and Allow equal and 34 high, Answer in Terminal a small pill to their left, never between them; a disabled question button is `NB.control` with `NB.text3`, not dimmed (Approval, Question).
7. **Insight cards:** two golden rows, gap 12, the upper the taller. Up: the
   first topic in the big part, the second beside it. Low: a third, a
   count, and a bare list under the second. A card
   is one topic and one takeaway, and a button to its detail (template 3).
   Four topics or fewer: a chart each. What does not fit is left out whole
   ("yesterday", then the average, the tag); today's number is never cut.
   The bars are the card's background, from under the title to its edges,
   with the numbers on them.
   A page that answers "what matters today?" needs its own
   (Wellness › Overview).

## Dividing a page

A page divides in the golden ratio (about 1.62 : 1), across and down, with
12 pt between the parts. `GoldenSplit` works the parts out from the room
there is, so the same page is right at every panel size: 206 and 334 at
552 pt, 224 and 362 at 598, 129 and 79 of 220. Never give a part of a page
a fixed width.

- Home, Timer, Music: the small part left (one thing: a card or artwork),
  the big part right, bare, with a hairline where it divides.
- Wellness › Overview: the big part left.
- The parts are the point, not boxes: a card only where a block needs one.
- A list of three or more equal rows stays even, and so do two big tiles.

## Components to reuse

`BackButton` (the one way back from a page in a tab; a drill-in header is back, the title on the left, then its actions, with no switch above it), `ApprovalDot` (the approval's dot, optionally with its countdown ring), `StatusTag` (a state word in a capsule; tones neutral, strong, accent, accentOutline, warning, cheer, invite), `NotchToggle`, `IconButton`, `TextPill`, `ConfirmPill`, `SegmentedPill`, `TextSwitch` (a choice as plain words, the chosen one bold; for a choice inside a page that already has pills above it, so pills are not stacked),
`Spinner` (the one loading mark: the system's small spinner where the answer will appear, shown only after 150 ms so quick work never flickers, removed, not hidden, once the wait ends; `LoadingRow` is it alone in a list row, `TextPill(loading:)` puts it in place of the title and takes no second press), `SearchField`, `MiniStepper`, `DayHoursPicker` (office hours: a strip of `DaySky` with two handles over a time ruler; drag or ←/→, half-hour steps), `ProgressBar`, `SectionLabel`, `Card`, `Hairline`,
`ReplyView` (an agent's reply as Markdown: headings, lists, code on `NB.tile`; links are text, never live), `SessionListRow` (a row that opens a page, with a trailing `arrow.up.forward.app` button shown on hover or selection for the second action), `EmptyState` (a whole tab), `OffState` (the one page for a feature that is off, with an accent Turn on) and `EmptyRowText` (a row with nothing to show), `WarningText`, `NotchScroll` (its foot fades over `NB.scrollFade` 16, with the same space under the content, so a row is never cut through its letters), `.rowHover()`, `.controlHover()`, `Chevron`, `roundButton` (a filled round icon button: Timer, Meeting; Home's small `playPause` is private to `HomeTab.swift`).

**One accent rule** (Dec 2026 review): the accent marks what is the user's own and what is on. Every page's main round play/pause (Music, Home's music tile, Timer, Meeting, Home's `playPause`) is an accent fill with `onAccent` on it; Music's and Home's music button were `text1` on `panel` while Timer's was the accent, so a yellow or navy accent changed one and not the other. Selected tab, a toggle that is on, progress (rings, bars, the tomato's fill) and the on state of a tab-bar switch are the accent too; neutral icons stay `text1`/`text2`.

**Focus vs countdown icons**: focus (pomodoro) is always the tomato (`Tomato.swift`): `TomatoIcon` ripe in the Timer tab's counts and done rounds; a running or paused focus session (closed notch, Home, the current round's dot) is `FocusTomato`: all accent at the start, ripening red and green from the bottom by area as the session goes (`RipeningTomato`, `TomatoMath.revealY`), redrawn once per whole percent (`TomatoSchedule`, like `BodySchedule`). The tab bar's Focus switch and `SymbolIcon` keep `FillingTomato`, outlined in the foreground. A break keeps `leaf.fill`. The countdown is `hourglass`, the Timer tab `timer`. Before, the tab bar's Focus switch and the Timer tab were both `timer`. `SymbolIcon` draws a symbol name or the tomato (`ClosedActivityView.focusSymbol`) in lists that take names.

`DayBars` (a week as bars, today last): today in the topic's colour fading to
38 % at its foot, earlier days 26 %; with `labels` the weekday under each, its
value on hover and a dashed line at the usual. No data has no bar, zero a
3 pt sliver. `WanderChart` is a level through one day, like the Battery chart: a
bar per 15 min, green, orange at 20 % and under; times away shaded 16 %,
unknown time empty. A page passes a topic, never a colour. A takeaway is a
`StatusTag` of at most 18 characters: green good news, blue an invitation,
never red; in a list it is a 6 pt dot, green or amber. Green on a button
means Allow, or sending an answer in the question form, and nothing else.

`EQGraph` (`Equalizer.swift`, Dec 2026): ten points on a curve, ±12 dB, 112 pt
tall, for any band editor. A `Canvas` redrawn only when the bands change (no
animation): grid in `hairline`, the 0 dB line in `text3`, the curve and the
selected point in the accent, the others `text1`; the dB shows above a
point only while it is dragged. Drag picks the nearest point; ← → and ↑ ↓
come from `PageKeys`.

`HistoryView` (`SessionPage.swift`, Dec 2026): a session's conversation,
oldest first, opening at the bottom; a `captionStrong` `text3` name over
each turn's `body` `text1`, tool calls one dimmed `caption` `text3` line.
`ShelfDropZone` (`FileShelf.swift`): a still dashed outline in `accentText`
on `NB.radiusTile` while files are dragged over the notch; no animation.
The mixer's rows share one slider width and one trailing column
(`MixerText.sliderWidth`): an app's slider runs to 120 % with a tick at
100 %, the speaker and microphone use the first 100/120 of it.

## States

The pill, icon, round, segmented, toggle and decision buttons share
`NotchButtonStyle(shape:)` (Dec 2026, theme review: a 5 % hover was not
seen): text1 at `NPress.hover` 10 % under the pointer, `NPress.pressed`
18 % and `NPress.scale` 0.97 while held (no scale under Reduce Motion).
Other rows use `.buttonStyle(.plain)`. While the panel holds the keyboard
(never on hover) the house controls take focus with Tab (`.keyFocus(shape)`:
an accent ring `NB.focusRing` 2 pt on the control's own shape, Space or
Return presses it), and the row ↑ ↓ are on gets the `NB.control` fill
the clipboard pop-up uses for its pick (`.keySelected`; a red ring while ⌫
waits for its second press). Inside an
approval or question nothing takes focus (`\.panelKeysOff`). A state shown by colour also has a
shape: a toolbar toggle that is on gets a filled circle
(`IconButton(selected:)`), and with Differentiate Without Color a usage
limit at 80 % gets a warning triangle.

| Component | Hover | Pressed | Focus | Disabled |
|---|---|---|---|---|
| List row (`.rowHover()`) | `NT.fill` behind, 6 pt past the edges, `NMotion.fast` | none | `.keySelected`: `NB.control` fill 6 pt past the edges, as the clipboard pop-up's pick (an accent ring looked unlike it) | not used |
| `IconButton`, `BackButton` | circle overlay | yes | accent ring (`NB.focusRing`) | `NT.disabledOpacity` where a screen sets it |
| `TextPill` | overlay | yes | accent ring | `NT.disabledOpacity` (e.g. Reset) |
| `ConfirmPill` | `NB.control` fill like `TextPill` (bare text did not read as a button, Dec 2026); first click arms it (red text, red tint) | yes | accent ring | `enabled: false`: text3, no action |
| `SegmentedPill` | overlay on an option | yes | none | `NT.disabledOpacity` on the row |
| `TextSwitch` | none | none | none | not used |
| `NotchToggle` | overlay | yes | accent ring | `NT.disabledOpacity` on the row |
| `DayHoursPicker` handle | resize pointer | none | accent ring; ← / → move it | not used |
| `MiniStepper` | `NT.fill` on − / + | none | while typing: the field has the keyboard; Escape restores, a click elsewhere ends it | not used |
| Approval and question buttons | overlay | yes | none, ever (no key answers a request) | `NT.disabledOpacity`, never hidden except Allow on a truncated request |

A wellness card is a button as a whole: it grows 1.2 % on hover and gives 1 %
when pressed (`NMotion.fast`), as nothing else would show it can be clicked.

`TourCard` (the guided tour's coach card: the `KeysSheet` look, 340 pt wide at the page's bottom right, title in `emphasis`, a `body` line, 6 pt step dots, `TextPill`s small; a demo approval inside it on `NB.control`, `NB.radiusCell`, with a `StatusTag` Demo) sits over the page while the tour runs.

`KeysSheet` (the "?" sheet: `NB.tile`, `NB.radiusPopover`, the popover
shadow, keys in `captionStrong`, what they do in `body` text2) is drawn over
the page, at most eight lines so it fits 220 pt.

Another focus or pressed look is welcome where it helps: put it in the
component, so every screen gets it, and in this table.

## Why the values are what they are

- **Spacing:** 15 loose values (1 to 18) were snapped onto the scale in
  Dec 2026, rounding down on a tie (3→2, 5→4, 7→6, 10→8, 14→12, 18→16;
  1→2) so no tab grows past 220 pt. The closed notch's gaps are not on it:
  they are measured to fit the camera (`NotchGeometry`, `NotchLayout`).
  Fractional and negative insets that line one thing up with another stay
  as they are.
- **Lead card:** was 220, 226 or 236 by tab, then 226; now a share of the
  page's width (Dividing a page).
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
- **Usage at 80 %** is amber (`warning`), not the accent: with a mono or
  green accent it was no warning at all.
- **Motion:** eight durations from 0.12 to 0.3 s became fast and base;
  some of them ignored Reduce Motion, which every token now honours.
  Continuous motion (equaliser, marquee, the wave) stays Core Animation.
- **Status tags:** the agent status chip and the "Beta" tag were two
  views; both are `StatusTag`. Beta is now caption-strong in text3, like
  Idle (it was caption in text2).

- **Tab bar (B):** buttons 26 pt squircles with gap 4, inset `ear + 14`
  like the page content, so the first and last buttons line up with its
  edges, and 12 pt each side of the camera. Six pages, the grid, three
  switches, pin, Inbox and Settings beside a 185 pt notch need 645 pt, so
  the panel is 646 (600, then 630).

## Not settled yet

- Some names above still have more than one copy in the code, so a change to
  one misses the other: the card's surface (`Card`, `wellnessCard`,
  `GaugeColumn`), the text field (Calendar, Meeting, Question beside
  `SearchField`) and the week as bars (`DayBars`, `WeekChart`). Merge copies
  before restyling one, unless they are meant to differ.
- The usage gauge's window mark ("5", "W") is 6.5 pt inside a 12 pt ring.
  At the 9 pt minimum the ring must be 16 pt, which no longer fits the
  closed notch's gauge wings (`ClosedSpaceTests`); widening the wings is a
  layout decision of its own.
- Settings › Notch was reported to look wider than the other pages; in the
  snapshots its pane ends where the others' do, so the cause is not found.
