import AppKit
import SwiftUI

/// Design tokens. One accent (warm orange by default, user-chosen) carries
/// focus and attention; green is reserved for Allow, red for Deny.
///
/// The neutral tokens are dynamic: they resolve against the SwiftUI
/// `colorScheme` of wherever they are drawn, so the closed notch can stay
/// dark while the open panel is light.
enum NT {
    /// The accent and the colour of text drawn on it. Main thread only;
    /// `AppModel.apply` updates them and the root view rebuilds on change.
    /// `#RRGGBB`, or `mono` for the black/white accent.
    private(set) static var accentHex = AppearanceConfig.defaultAccent
    /// The operating system's accent as `#RRGGBB`. Tests replace it.
    static var systemAccent: () -> String? = { ColorMath.hex(of: NSColor.controlAccentColor) }
    private(set) static var accent = color(AppearanceConfig.defaultAccent)
    private(set) static var onAccent = Color.black
    /// The accent for text and icons: on the light panel a pale accent
    /// (the default orange is one) is darkened until it reads.
    private(set) static var accentText = accentForeground(AppearanceConfig.defaultAccent)
    /// A 1 pt edge on accent fills, on the light panel, when the accent is
    /// too pale there (under 3:1) for the shape to be seen; clear otherwise.
    private(set) static var accentEdge = accentOutline(AppearanceConfig.defaultAccent)
    /// Behind a Settings row that a search result opened, so the eye lands on it.
    static var foundWash: Color { accent.opacity(0.18) }
    /// System Settings › Accessibility. Tests replace them.
    static var increaseContrast: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var differentiateWithoutColor: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }

    /// Sets the accent from a settings string: a colour, `system` (the
    /// operating system's accent, as it is now) or `mono`; an invalid one
    /// means the default. Returns whether anything changed.
    @discardableResult
    static func setAccent(_ raw: String) -> Bool {
        let hex: String
        switch AccentChoice(raw) {
        case .mono:
            guard accentHex != "mono" else { return false }
            accentHex = "mono"
            // The primary text colour of each scheme, and its opposite on it.
            accent = text1
            accentText = text1
            accentEdge = .clear
            onAccent = dynamic(dark: .black, light: .white)
            return true
        case .system: hex = systemAccent().flatMap(ColorMath.normalize) ?? AppearanceConfig.defaultAccent
        case .color(let h): hex = h
        }
        guard hex != accentHex else { return false }
        accentHex = hex
        accent = color(hex)
        let dark = ColorMath.parse(hex).map { ColorMath.prefersDarkText(on: $0) } ?? true
        onAccent = dark ? .black : .white
        accentText = accentForeground(hex)
        accentEdge = accentOutline(hex)
        return true
    }

    /// The accent mixed toward white (dark) or black (light) until it reads
    /// at 4.5:1 on the hardest surface of that scheme: a control on the panel.
    private static func accentForeground(_ hex: String) -> Color {
        let c = ColorMath.parse(hex) ?? ColorMath.RGB(r: 1, g: 0.62, b: 0.04)
        func ns(_ c: ColorMath.RGB) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
        return dynamic(
            dark: ns(ColorMath.readable(c, on: NB.darkControlRGB)),
            light: ns(ColorMath.readable(c, on: NB.lightScrimmedControlRGB)))
    }

    private static func accentOutline(_ hex: String) -> Color {
        let c = ColorMath.parse(hex) ?? ColorMath.RGB(r: 1, g: 0.62, b: 0.04)
        let pale = ColorMath.contrast(c, NB.lightPanelRGB) < 3
        return dynamic(dark: .clear, light: pale ? NSColor(white: 0, alpha: 0.25) : .clear)
    }

    static func color(_ hex: String) -> Color {
        let c = ColorMath.parse(hex) ?? ColorMath.RGB(r: 1, g: 0.62, b: 0.04)
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    /// The Allow button's fill, under black text, in both schemes.
    static let allowFill = Color(red: 0.20, green: 0.80, blue: 0.40)
    /// Green for marks, gauges and glyphs; darker on the light panel.
    static let allow = dynamic(dark: rgb(0x33CC66), light: rgb(0x1B7F3F))
    /// Amber for gauge rings: the light `warning` is made for text and
    /// reads brown on a ring.
    static let warningFill = dynamic(dark: rgb(0xFFB840), light: rgb(0xB45F00))
    static let deny = dynamic(
        dark: NSColor(srgbRed: denyRGB.dark.r, green: denyRGB.dark.g, blue: denyRGB.dark.b, alpha: 1),
        light: NSColor(srgbRed: denyRGB.light.r, green: denyRGB.light.g, blue: denyRGB.light.b, alpha: 1))
    /// Warnings that need the user (a missing permission, a password
    /// prompt): the system's amber, darkened on the light panel to stay
    /// readable, also on an approval's scrimmed glass over a black desktop
    /// (0.55, 0.31, 0 was 3.9:1 there). Kept apart from the accent, which means "act here".
    static let warningRGB = (
        dark: ColorMath.RGB(r: 1.0, g: 0.72, b: 0.25),
        light: ColorMath.RGB(r: 0.48, g: 0.27, b: 0.0)
    )
    static let warning = dynamic(
        dark: NSColor(srgbRed: warningRGB.dark.r, green: warningRGB.dark.g, blue: warningRGB.dark.b, alpha: 1),
        light: NSColor(srgbRed: warningRGB.light.r, green: warningRGB.light.g, blue: warningRGB.light.b, alpha: 1))
    /// Over-time and destructive text; `denyRGB` is what the test checks.
    /// Light darkened from 0.66, 0.10, 0.08 for the scrimmed glass (4.47:1).
    static let denyRGB = (
        dark: ColorMath.RGB(r: 1.0, g: 0.40, b: 0.36),
        light: ColorMath.RGB(r: 0.62, g: 0.09, b: 0.07)
    )

    /// Primary text: titles, values.
    static let text1 = dynamic(.text1)
    /// Day progress's plant in the closed notch; the only place it is green.
    static let grow = Color(nsColor: .systemGreen)
    /// Each agent's series in the usage chart and its legend: one hue per
    /// agent, so stacked bars read without labels. System colours, so they
    /// keep contrast in both schemes.
    static func agent(_ a: UsageAgent) -> Color {
        switch a {
        case .claude: return Color(nsColor: .systemOrange)
        case .codex: return Color(nsColor: .systemTeal)
        case .antigravity: return Color(nsColor: .systemBlue)
        }
    }
    /// The parts of a chart that are not the one pointed at or picked: far
    /// enough back to read the chosen series, still there as context.
    static let chartDim: Double = 0.25
    /// A takeaway's tone on a `StatusTag`: green for good news, blue for an
    /// invitation; darker on the light panel to read there (4.5:1).
    static let cheer = dynamic(dark: rgb(0x30D158), light: rgb(0x0B6B2B))
    static let invite = dynamic(dark: rgb(0x64B5FF), light: rgb(0x0055B8))
    /// Wander's level: green, orange once it is low, as the Battery chart.
    static let levelFull = Color(nsColor: rgb(0x30D158))
    static let levelLow = Color(nsColor: rgb(0xFF9F0A))
    /// One hue per wellness topic, for its bars.
    static func topic(_ t: WellnessTopic) -> Color {
        let hex: Int
        switch t {
        case .screen: hex = 0x0A84FF
        case .wander: return levelFull
        case .breaks: hex = 0x66D4CF
        case .water: hex = 0x40C8E0
        case .stretch: hex = 0xFFB340
        case .decisions: hex = 0xBF5AF2
        case .switches: hex = 0x7D7AFF
        case .run: hex = 0xFF9F0A
        case .alone: hex = 0xFF6482
        case .agentTime: hex = 0x64D2FF
        case .output: hex = 0xFF7A50
        case .commits: hex = 0xFFD426
        }
        return Color(nsColor: rgb(hex))
    }
    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// Secondary text: subtitles, body copy.
    static let text2 = dynamic(.text2)
    /// Captions, timestamps, inactive icons. Still 4.5:1 on every surface
    /// (a test checks it), so it is quiet but never faint.
    static let text3 = dynamic(.text3)
    /// The one card per screen, and controls at rest.
    static let fill = dynamic(.fill)
    /// Selected and hovered controls.
    static let fillHi = dynamic(.fillHi)
    static let hairline = dynamic(.hairline)
    /// Background of the open panel, and of the closed notch and the toast
    /// when they follow the theme (`ClosedNotchChoice.theme`); otherwise
    /// those are `Color.black`.
    static let panel = dynamic(.panel)
    /// Tint of Liquid Glass in the dark scheme only (`PanelFill`): untinted
    /// dark glass let a bright window behind wash out the panel's text.
    static let glassDarkTint = Color(white: 0.08).opacity(0.4)
    /// Its light twin: untinted light glass over a dark desktop read grey
    /// and let dark text behind show through the tab bar (Dec 2026).
    static let glassLightTint = Color.white.opacity(0.15)
    /// The panel colour laid over the glass while an approval waits, so its
    /// text reads over any wallpaper (`ApprovalGlassContrastTests`). Dark:
    /// 90 % keeps a white wallpaper below a control's grey, which every text
    /// colour is held to. Light: 92 %, the lowest where `text3` on a control
    /// over a black wallpaper still reads (4.53:1; 4.46 at 90 %). Accent text,
    /// warning and deny were darkened for it (`NB.lightScrimmedControlRGB`);
    /// it was opaque before, as the old light accent fell to 3.7:1 at 90 %.
    static func approvalScrim(dark: Bool) -> Double { dark ? 0.9 : 0.92 }
    /// Stars, words and handles drawn on a sky picture (`DayHoursPicker`),
    /// which is opaque and so the same in both schemes.
    static let skyInk = Color.white
    /// A dune on that sky; two overlap under the words so they read on day blue.
    static let skyShade = Color.black.opacity(0.25)
    /// Knob of a switched-on toggle: white on any accent, as macOS draws it
    /// (it was `onAccent`, black on orange); `onAccent` only for mono, whose
    /// accent is white in the dark scheme.
    static var knobOn: Color { accentHex == "mono" ? onAccent : .white }
    /// Knob of a switched-off toggle.
    static let knob = dynamic(dark: NSColor(white: 1, alpha: 0.85), light: .white)

    /// Two radii by role: a container (the card, the settings pane, the
    /// approval detail) and a control or row (fields, hover fills, tiles).
    static let radiusContainer: CGFloat = 14
    static let radiusControl: CGFloat = 8
    /// The corners of a chart bar: a control's 8 would round a thin one away.
    static let radiusBar: CGFloat = 3
    /// The second activity sharing the closed notch.
    static let secondaryDim: Double = 0.7
    /// The unfilled part of a progress ring.
    static let ringTrack: Double = 0.2
    /// Opacity of a control or row that cannot be used right now (was
    /// 0.35, 0.4 or 0.5 by screen).
    static let disabledOpacity: Double = 0.4
    /// Home's tiles while edited: live but dimmed, as macOS widgets are.
    static let editDimmed: Double = 0.6

    /// The neutral tokens as grey levels with alpha, per scheme. The colours
    /// are built from this table and the contrast test reads it.
    enum Tone: CaseIterable {
        case text1, text2, text3, fill, fillHi, hairline, panel

        /// `(white, alpha)` in sRGB.
        func value(dark: Bool) -> (white: Double, alpha: Double) {
            switch (self, dark) {
            case (.text1, true): return (1, 1)
            case (.text1, false): return (0.07, 1)
            case (.text2, true): return (1, 0.72)
            case (.text2, false): return (0, 0.72)
            case (.text3, true): return (1, 0.52)
            case (.text3, false): return (0, 0.58)
            case (.fill, true): return (1, 0.08)
            case (.fill, false): return (0, 0.05)
            case (.fillHi, true): return (1, 0.14)
            case (.fillHi, false): return (0, 0.10)
            case (.hairline, true): return (1, 0.12)
            case (.hairline, false): return (0, 0.10)
            case (.panel, true): return (0, 1)
            case (.panel, false): return (0.949, 1)
            }
        }

        /// With Increase Contrast: quiet text reads as secondary, and the
        /// fills and lines that separate things are twice as strong.
        func increased(dark: Bool) -> (white: Double, alpha: Double) {
            switch self {
            case .text3: return Tone.text2.value(dark: dark)
            case .text2: return (dark ? 1 : 0, 0.86)
            case .fill, .fillHi, .hairline:
                let v = value(dark: dark)
                return (v.white, v.alpha * 2)
            default: return value(dark: dark)
            }
        }

        /// The opaque colour this tone shows over `background`.
        func resolved(dark: Bool, over background: ColorMath.RGB) -> ColorMath.RGB {
            let v = value(dark: dark)
            return ColorMath.over(ColorMath.RGB(r: v.white, g: v.white, b: v.white), alpha: v.alpha, background)
        }
    }

    private static func dynamic(_ t: Tone) -> Color {
        Color(
            nsColor: NSColor(name: nil) { a in
                let dark = a.bestMatch(from: [.darkAqua, .aqua]) != .aqua
                let v = increaseContrast() ? t.increased(dark: dark) : t.value(dark: dark)
                return NSColor(srgbRed: v.white, green: v.white, blue: v.white, alpha: v.alpha)
            })
    }

    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? light : dark
            })
    }
}

extension ThemeChoice {
    /// The scheme to draw the open panel in; `system` is what the window
    /// reports, which follows the system setting live.
    func scheme(system: ColorScheme) -> ColorScheme {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system, .unknown: return system
        }
    }
}

extension AppearanceConfig {
    /// Whether the closed notch and the toast follow the theme. Never on a
    /// display with a hardware notch: the camera housing stays black, so a
    /// light shape around it would read as two white wings.
    func closedFollowsTheme(hardwareNotch: Bool) -> Bool {
        closedNotch == .theme && !hardwareNotch
    }

    /// The scheme of the closed notch and the toast: dark unless the user
    /// asked for them to follow the theme and the display has no notch.
    func closedScheme(system: ColorScheme, hardwareNotch: Bool = false) -> ColorScheme {
        closedFollowsTheme(hardwareNotch: hardwareNotch) ? theme.scheme(system: system) : .dark
    }

    /// Whether the closed notch and the toast are glass too, not only the
    /// open panel. Not with a camera housing: glass there would show a black
    /// cut-out in a translucent band. "Always dark" only picks the scheme
    /// (dark glass), not the material. The Shrink strip stays solid: on an
    /// 8 pt strip the glass would be little more than its edge highlight.
    func closedDrawsGlass(hardwareNotch: Bool, minimized: Bool) -> Bool {
        !minimized && !hardwareNotch && usesGlass
    }
}

// MARK: - Environment

private struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
private struct ClockKey: EnvironmentKey { static let defaultValue = NotchClock() }
private struct DayIconsKey: EnvironmentKey { static let defaultValue = DayIcons.sun }
private struct MarqueeShiftKey: EnvironmentKey { static let defaultValue = 0 }
private struct KeyboardRequestKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}

private struct DayMotionKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True when rendering with `ImageRenderer`, which cannot draw AppKit-backed
    /// controls or scroll views.
    var isSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }
    /// What views read as "now"; snapshots pin it to the fixtures' time.
    var clock: NotchClock {
        get { self[ClockKey.self] }
        set { self[ClockKey.self] = newValue }
    }
    /// How many leading words a scrolling title has moved past, for
    /// snapshots only: the README's previews step it per frame so a long
    /// line is read, not cut off.
    var marqueeShift: Int {
        get { self[MarqueeShiftKey.self] }
        set { self[MarqueeShiftKey.self] = newValue }
    }
    /// How the closed notch draws day progress (`settings.day.icons`).
    var dayIcons: DayIcons {
        get { self[DayIconsKey.self] }
        set { self[DayIconsKey.self] = newValue }
    }
    /// Whether the day icon moves (`settings.day.motion`).
    var dayMotion: Bool {
        get { self[DayMotionKey.self] }
        set { self[DayMotionKey.self] = newValue }
    }
    /// Asks the panel to take (or give back) the keyboard, for controls that
    /// have a text field but no `PanelState` of their own.
    var requestKeyboard: (Bool) -> Void {
        get { self[KeyboardRequestKey.self] }
        set { self[KeyboardRequestKey.self] = newValue }
    }
}

/// The wall clock, or one instant held still: an offset alone let the time a
/// render took show up as "1m ago" in one run and "2m ago" in the next.
struct NotchClock {
    var frozenMs: Int?

    func ms(_ date: Date = Date()) -> Int {
        frozenMs ?? Int(date.timeIntervalSince1970 * 1000)
    }
}

/// A view that re-renders once a second, and only while it is on screen.
/// Idle notch = no instance exists = zero wakeups.
struct EverySecond<Content: View>: View {
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    var interval: TimeInterval = 1
    @ViewBuilder var content: (_ nowMs: Int) -> Content

    var body: some View {
        if snapshot {
            content(clock.ms())
        } else {
            TimelineView(.periodic(from: .now, by: interval)) { ctx in
                content(clock.ms(ctx.date))
            }
        }
    }
}

/// Scroll view that degrades to clipped static content for snapshots.
struct NotchScroll<Content: View>: View {
    @Environment(\.isSnapshot) private var snapshot
    @ViewBuilder var content: Content

    var body: some View {
        if snapshot {
            // At its own height, cut off at the bottom like the top of a
            // scroll view: proposed the panel's height, a long page squeezed
            // its rows on top of each other.
            VStack(spacing: 0) { content }
                .padding(.bottom, NB.scrollFade)
                .fixedSize(horizontal: false, vertical: true)
                // `minHeight: 0`: without it a tall page was centred and cut at both ends.
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .mask(fade)
        } else {
            // The content shapes make the gaps between rows, and the space
            // below a short list, part of the scroll view for the pointer:
            // without them the wheel did nothing there.
            ScrollView(.vertical, showsIndicators: false) {
                content.frame(maxWidth: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            // A margin, not padding, so `scrollTo` stops above the fade.
            .contentMargins(.bottom, NB.scrollFade, for: .scrollContent)
            .contentShape(Rectangle())
            .mask(fade)
        }
    }

    /// The last row fades out instead of being cut through its letters.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: NB.scrollFade)
        }
    }
}

// MARK: - Shape

/// The notch silhouette: flush top edge with small concave ears
/// (`topRadius`), convex rounded bottom corners. With `topCorner` > 0 and no
/// ears the top corners are convex too, which makes the closed activity
/// shape a capsule. Both are animatable so the shape morphs between them.
/// `rect.width` includes the ears.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var topCorner: CGFloat = 0
    /// Space left empty above the shape (the island capsule sits below
    /// the hardware notch).
    var topInset: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(topRadius, bottomRadius), AnimatablePair(topCorner, topInset)) }
        set {
            topRadius = newValue.first.first
            bottomRadius = newValue.first.second
            topCorner = newValue.second.first
            topInset = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var r = rect
        let inset = max(0, min(topInset, r.height))
        r.origin.y += inset
        r.size.height -= inset
        let t = max(0, min(topRadius, r.height / 2))
        let body = max(0, r.width - 2 * t)
        let c = max(0, min(topCorner, body / 2, r.height / 2))
        let b = max(0, min(bottomRadius, r.height - t - c, body / 2))
        // Top corner: a concave ear (start at the edge, end inside), a convex
        // corner (start inside on the top edge, end on the side), or a blend
        // of the two while animating.
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addQuadCurve(
            to: CGPoint(x: r.minX + t, y: r.minY + t + c),
            control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(
            to: CGPoint(x: r.minX + t + b, y: r.maxY),
            control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(
            to: CGPoint(x: r.maxX - t, y: r.maxY - b),
            control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t + c))
        p.addQuadCurve(
            to: CGPoint(x: r.maxX - c, y: r.minY),
            control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// The area that takes the pointer: the shape, plus, above an island
/// shape, the column under the notch so the pointer can travel between them.
struct PointerShape: Shape {
    var shape: NotchShape
    var top: CGFloat
    var column: CGFloat
    /// The shape's centre right of the notch's (`NotchLayout.shift`).
    var shift: CGFloat = 0

    func path(in r: CGRect) -> Path {
        var p = shape.path(in: r)
        if top > 0 {
            p.addRect(CGRect(x: r.midX - shift - column / 2, y: r.minY, width: column, height: min(top, r.height)))
        }
        return p
    }
}

// MARK: - Text

/// Text that can never be interpreted as markdown or a localisation key.
/// Every string that comes from the view model goes through this.
func VText(_ s: String) -> Text { Text(verbatim: s) }

/// The type scale. SF Pro (the system font) throughout; hierarchy comes
/// from size, weight and the three text colours, never from capitals or
/// letter spacing.
enum NType: CaseIterable {
    /// Timestamps, units, secondary lines in dense rows.
    case caption
    /// A caption that labels something (a section, a status).
    case captionStrong
    /// Running text and row titles.
    case body
    /// Body on a control (pills, segmented options).
    case bodyMedium
    /// The one line in a row that matters most.
    case emphasis
    /// A block's title.
    case title
    /// The largest title on a screen, and countdowns in rows.
    case heading
    /// The big number on a screen (a clock, a total).
    case display
    /// Counters on badges.
    case badge
    /// Text in the closed notch and peeks (scrolling titles, the time-left
    /// countdown); digits keep their width.
    case wing
    /// The one big reading on a lead card (day progress, a gauge), light.
    case hero
    /// The unit after a hero number (`%`), half its size.
    case heroUnit
    /// A hero number in a card half as wide (two gauges side by side).
    case heroSmall
    case heroSmallUnit
    /// Code in an agent's reply (blocks and inline), monospaced at caption size.
    case code
    /// The line being sung in the lyrics view: heading's step, one above
    /// `title`, so it stands out from the other lines (asked for, Dec 2026; was 15).
    case lyric
    /// The other lines of the lyrics view.
    case lyricDim

    /// A sung word's extra weight: a stroke in percent of the font size,
    /// negative so it fills too. A heavier font would change the advances.
    static let lyricSungStroke: CGFloat = -3

    var size: CGFloat {
        switch self {
        case .caption, .captionStrong, .code: return 10.5
        case .body, .bodyMedium, .emphasis: return 12
        case .title: return 13.5
        case .heading: return 17
        case .display: return 30
        case .badge: return 9
        case .wing: return 12
        case .hero: return 52
        case .heroUnit: return 26
        case .heroSmall: return 36
        case .heroSmallUnit: return 18
        case .lyric: return 17
        case .lyricDim: return 13
        }
    }

    var weight: Font.Weight {
        switch self {
        case .caption, .body, .code, .lyricDim: return .regular
        case .bodyMedium: return .medium
        case .captionStrong, .emphasis, .title, .heading, .display, .wing, .lyric: return .semibold
        case .badge: return .bold
        case .hero, .heroUnit, .heroSmall, .heroSmallUnit: return .light
        }
    }

    var font: Font {
        let f = Font.system(size: size, weight: weight)
        switch self {
        case .display, .badge, .wing, .hero, .heroSmall: return f.monospacedDigit()
        case .code: return .system(size: size, weight: weight, design: .monospaced)
        default: return f
        }
    }
}

/// Direction B, "Cards on black" (chosen Dec 2026): opaque greys on a black
/// panel instead of white at low alpha, so tiles and controls read the same
/// over any wallpaper and under glass. Dark values are the design's exact
/// colours; the light scheme keeps the old neutral look until every page
/// moves to B. Being adopted page by page: the tab bar first.
enum NB {
    /// Height of the fade at the foot of every `NotchScroll`, and the space
    /// under its content so the last row can be scrolled clear of it.
    static let scrollFade: CGFloat = NSpace.xl
    private static func grey(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// `hiDark` / `hiLight` replace the colour with Increase Contrast on.
    private static func dynamic(_ dark: Int, light: NSColor, hiDark: Int? = nil, hiLight: NSColor? = nil) -> Color {
        Color(
            nsColor: NSColor(name: nil) { a in
                let hi = NT.increaseContrast()
                return a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? grey(hi ? hiDark ?? dark : dark) : (hi ? hiLight ?? light : light)
            })
    }
    /// The hardest surfaces accent text sits on, and the light panel, as
    /// numbers: a control on the panel in each scheme.
    static let darkControlRGB = ColorMath.parse("#2C2C2E")!
    static let lightPanelRGB = ColorMath.parse("#F2F2F4")!
    static let lightControlRGB = ColorMath.over(ColorMath.RGB(r: 0, g: 0, b: 0), alpha: 0.10, lightPanelRGB)
    /// The darkest light surface text sits on: a control on an approval's
    /// scrimmed glass over a black desktop. Light accent text is made to
    /// read here, so it reads on every lighter one too.
    static let lightScrimmedControlRGB = ColorMath.over(
        ColorMath.RGB(r: 0, g: 0, b: 0), alpha: 0.10,
        ColorMath.over(lightPanelRGB, alpha: NT.approvalScrim(dark: false), ColorMath.RGB(r: 0, g: 0, b: 0)))
    /// The open panel.
    static let panel = dynamic(0x000000, light: grey(0xF2F2F4))
    /// A tile or popover on the panel. Under light glass a translucent
    /// white (`setGlass`): an opaque white slab on the glass read as pasted
    /// on (Dec 2026). Dark keeps its grey either way.
    private(set) static var tile = solidTile
    private static let solidTile = dynamic(0x1C1C1E, light: .white)
    private static let glassTile = dynamic(0x1C1C1E, light: NSColor(white: 1, alpha: 0.3))
    /// Set with the accent from each view model: whether the panel is glass.
    static func setGlass(_ on: Bool) { tile = on ? glassTile : solidTile }
    /// The hairline round a light tile (`tileBackground`); none on black.
    static let edge = Color(
        nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .clear : NSColor(white: 0, alpha: NT.increaseContrast() ? 0.3 : 0.08)
        })
    /// A control on a tile, a selected tab, a hovered row; also the hairline.
    static let control = dynamic(
        0x2C2C2E, light: NSColor(white: 0, alpha: 0.10), hiDark: 0x48484A, hiLight: NSColor(white: 0, alpha: 0.18))
    /// The selected segment, a strong outline.
    static let border = dynamic(
        0x48484A, light: NSColor(white: 0, alpha: 0.18), hiDark: 0x6E6E73, hiLight: NSColor(white: 0, alpha: 0.35))
    static let text1 = dynamic(0xFFFFFF, light: NSColor(white: 0.07, alpha: 1))
    static let text2 = dynamic(
        0xB8B8BD, light: NSColor(white: 0, alpha: 0.72), hiDark: 0xDCDCE0, hiLight: NSColor(white: 0, alpha: 0.86))
    static let text3 = dynamic(
        0x94949A, light: NSColor(white: 0, alpha: 0.58), hiDark: 0xB8B8BD, hiLight: NSColor(white: 0, alpha: 0.72))

    /// Radii, all drawn with `.continuous` corners (the Mac's squircle).
    static let radiusTile: CGFloat = 16
    static let radiusPopover: CGFloat = 12
    /// A popover's shadow, so it reads as above the page it covers (the
    /// "more" menu over Home's big card had no edge, Dec 2026 review).
    static let popoverShadow = Color.black.opacity(0.35)
    static let popoverShadowRadius: CGFloat = 12
    static let radiusCell: CGFloat = 10
    static let radiusButton: CGFloat = 8
    /// The keyboard's ring (accent) round the focused control and the row
    /// the arrow keys are on: 2 pt, so it reads on the accent-filled pills too.
    static let focusRing: CGFloat = 2
    /// A Settings panel: a group of rows on the tile colour.
    static let radiusPanel: CGFloat = 12

    /// Settings' sidebar: 150 pt wide, 28 pt rows, 15 pt icons (the
    /// mockup's; the old 132 pt column with 11 pt icons read cramped).
    static let sidebarWidth: CGFloat = 150
    static let sidebarRow: CGFloat = 28
    static let sidebarGlyph: CGFloat = 15

    /// A tab-bar button: 26 pt square, the "more" grid 24 wide.
    static let barButton: CGFloat = 26
    static let barMoreWidth: CGFloat = 24
    /// A row in the "more" popover.
    static let menuRow: CGFloat = 32
    /// Each icon in the bar and the popover.
    static let barGlyph: CGFloat = 13
}

/// A rounded box with the Mac's continuous corners.
func squircle(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

/// The spacing scale for stacks and padding in the panel, the toast and
/// Settings: 2, 4, 6, 8, 12, 16, 24. Fifteen loose values (1 to 18) were
/// snapped onto it in Dec 2026, rounding down on a tie so nothing grows
/// past the 220 pt a tab has. The closed notch is not on it: its gaps are
/// measured to fit the camera (`NotchGeometry`, `NotchLayout`), and so
/// are fractional and negative insets that line one thing up with another.
enum NSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 6
    static let m: CGFloat = 8
    static let l: CGFloat = 12
    static let xl: CGFloat = 16
    static let xxl: CGFloat = 24
}

/// Heights of pills and buttons: small for pills in rows and Settings,
/// regular for segmented controls and toolbars, decision for the equal
/// buttons that answer an approval or a question.
enum NControl {
    static let small: CGFloat = 22
    static let regular: CGFloat = 24
    static let decision: CGFloat = 34
    /// A right-aligned value (`100%`) after a slider, so the sliders line up (the volume mixer's rows).
    static let valueColumn: CGFloat = 32
}

/// Three motions for the whole shell, each off when the user asks macOS to
/// reduce motion (`nil` means no animation): fast for hover, toggles and
/// tab changes; base for things that slide or scroll into place; spring
/// for the notch opening and closing. Was eight durations from 0.12 to
/// 0.3 s. The float of a Drink or Stretch label and the water's rise are
/// effects of their own, with their own times.
enum NMotion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var fast: Animation? { reduced ? nil : .easeOut(duration: 0.15) }
    static var base: Animation? { reduced ? nil : .snappy(duration: 0.25) }
    static var spring: Animation? { reduced ? nil : NotchPresentation.spring }
    /// The lyrics moving to the next line: one eased glide, no bounce, run by
    /// Core Animation (`LyricsStackNSView`). Under Reduce Motion the list
    /// jumps and only the colours cross-fade (`fadeSecs`).
    static let lyricSecs: CFTimeInterval = 0.4
    static let lyricCurve = CAMediaTimingFunction(name: .default)
    static let fadeSecs: CFTimeInterval = 0.2
    /// The "+200 ml" label rising from a gauge's button.
    static let floatSecs = 1.1
    static var float: Animation? { reduced ? nil : .easeOut(duration: floatSecs) }
    /// The water rising after a tap (Core Animation).
    static let riseSecs: CFTimeInterval = 0.6
    /// A chart's bars rising from the baseline, once, left to right.
    static func grow(_ index: Int) -> Animation? {
        reduced ? nil : .timingCurve(0.2, 0.9, 0.2, 1, duration: 0.45).delay(0.025 * Double(index))
    }
}

/// `NMotion.reduced`, published: the Core Animation views stop or start as
/// soon as the user changes Reduce Motion, from the system's notification.
final class ReduceMotion: ObservableObject {
    /// Replaced only by tests.
    static var shared = ReduceMotion()
    @Published private(set) var on: Bool
    private var observer: NSObjectProtocol?
    private let center: NotificationCenter

    init(
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        read: @escaping () -> Bool = { NMotion.reduced }
    ) {
        self.center = center
        on = read()
        observer = center.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            let now = read()
            if now != self?.on { self?.on = now }
        }
    }

    deinit {
        if let observer { center.removeObserver(observer) }
    }
}

/// Panel measures shared by several tabs.
enum NPanel {
    /// Width of a tab's lead card (Home, Timer, Meeting, Usage limits);
    /// Home's was 236 and Usage's 220 before.
    static let leadCardWidth: CGFloat = 226
    /// Gap between the lead card and what is beside it (Timer used 16).
    static let leadCardGap: CGFloat = NSpace.l
    /// Space under a tab's content, the approval's included (it used 18).
    static let bottomInset: CGFloat = 20
    /// Inside a wide wellness card.
    static let insightInset = EdgeInsets(top: 11, leading: 14, bottom: 8, trailing: 12)
    /// A quarter of the 552 pt content less the three gaps.
    static let smallCardWidth: CGFloat = 129
}

/// Glyph sizes for SF Symbols that sit beside text.
enum NGlyph {
    /// Marks inside small things: badges, checkmarks, gauge labels.
    static let tiny: CGFloat = 9
    /// Chevrons, row affordances, small status marks, icon buttons in rows.
    static let small: CGFloat = 11
    /// Icons in rows and on buttons.
    static let regular: CGFloat = 12
    /// Empty-state and toolbar icons.
    static let large: CGFloat = 20
    /// Activity icons in the closed notch and peeks (semibold). Was 11,
    /// 11.5 or 12 by icon.
    static let wing: CGFloat = 11.5
}

extension View {
    func nfont(_ t: NType) -> some View { font(t.font) }

    /// Disabled, and dimmed to say so.
    func dimmedWhenDisabled(_ off: Bool) -> some View {
        disabled(off).opacity(off ? NT.disabledOpacity : 1)
    }

    /// Filled while selected or on (tab bar, sidebars, more), outlined
    /// otherwise; symbols with no filled form stay as they are.
    func activeSymbol(_ on: Bool) -> some View { symbolVariant(on ? .fill : .none) }

    /// Hierarchical shading for the larger icons on cards and tiles; the
    /// closed notch's small icons stay monochrome for legibility.
    func cardSymbol() -> some View { symbolRenderingMode(.hierarchical) }

    /// A symbol's size and weight.
    func glyph(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View {
        font(.system(size: size, weight: weight))
    }

    /// A subtle fill under the pointer for a clickable row. The fill reaches
    /// `inset` past the row's edges so text stays aligned with its header.
    func rowHover(inset: CGFloat = 6) -> some View { modifier(RowHover(inset: inset)) }
}

extension View {
    /// The row ↑ ↓ are on (`PanelState.listSelection`, or the clipboard
    /// pop-up's pick): the `NB.control` fill, the same in the panel and the
    /// pop-up (an accent ring in the panel looked unlike the pop-up's fill);
    /// a red ring while ⌫ waits for its second press.
    func keySelected(_ on: Bool, armed: Bool = false, inset: CGFloat = 6) -> some View {
        background(
            squircle(NB.radiusButton).fill(on ? NB.control : Color.clear)
                .padding(.horizontal, -inset)
                .allowsHitTesting(false)
        )
        .overlay(
            squircle(NB.radiusButton)
                .strokeBorder(NT.deny, lineWidth: NB.focusRing)
                .padding(.horizontal, -inset)
                .opacity(on && armed ? 1 : 0)
                .allowsHitTesting(false))
    }

    /// Puts a control in Tab's loop with the accent ring, and Space/Return
    /// press it. Off under `\.panelKeysOff` (an approval: no key decides one).
    func keyFocus<S: InsettableShape>(_ shape: S, action: @escaping () -> Void) -> some View {
        modifier(KeyFocus(shape: shape, action: action))
    }
}

extension EnvironmentValues {
    /// True inside an approval or question: its controls take no keyboard focus.
    @Entry var panelKeysOff = false
}

/// Whether a control that just took focus draws the ring: only when a key
/// moved focus there. A click focuses the control too, and its ring then
/// stood around Next until the view was rebuilt (reported, Dec 2026).
enum FocusRing {
    static func shows(focused: Bool, by event: NSEvent.EventType?) -> Bool {
        focused && event == .keyDown
    }
}

private struct KeyFocus<S: InsettableShape>: ViewModifier {
    let shape: S
    let action: () -> Void
    @FocusState private var focused: Bool
    @State private var ring = false
    @Environment(\.panelKeysOff) private var off
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        if off {
            content
        } else {
            content
                .focusable(enabled)
                .focused($focused)
                .focusEffectDisabled()
                .onChange(of: focused) { _, f in ring = FocusRing.shows(focused: f, by: NSApp.currentEvent?.type) }
                .overlay(
                    shape.strokeBorder(NT.accent, lineWidth: NB.focusRing).opacity(ring ? 1 : 0)
                        .allowsHitTesting(false)
                )
                .onKeyPress(keys: [.space, .return]) { _ in
                    action()
                    return .handled
                }
        }
    }
}

private struct RowHover: ViewModifier {
    let inset: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous)
                    .fill(hover ? NT.fill : Color.clear)
                    .padding(.horizontal, -inset)
            )
            .onHover { h in withAnimation(NMotion.fast) { hover = h } }
    }
}

/// What shows over a control under the pointer, and while it is held: the
/// text colour at a tenth, so it is seen on accent fills and in both schemes.
enum NPress {
    static let hover: Double = 0.10
    static let pressed: Double = 0.18
    static let scale: CGFloat = 0.97
}

private struct ControlHover<S: Shape>: ViewModifier {
    let shape: S
    var pressed = false
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .overlay(
                shape.fill(NT.text1.opacity(!enabled ? 0 : pressed ? NPress.pressed : hover ? NPress.hover : 0))
                    .allowsHitTesting(false)
            )
            .scaleEffect(pressed && !NMotion.reduced ? NPress.scale : 1)
            .onHover { h in withAnimation(NMotion.fast) { hover = h } }
    }
}

/// The one button look: hover and pressed over the control's own shape.
/// Unlike `.plain` it does not dim a disabled label; the control does.
struct NotchButtonStyle<S: Shape>: ButtonStyle {
    let shape: S
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ControlHover(shape: shape, pressed: configuration.isPressed))
    }
}

extension View {
    /// Hover only, for what is not a `Button`'s label.
    func controlHover<S: Shape>(_ shape: S) -> some View { modifier(ControlHover(shape: shape)) }

    /// The edge of an accent fill that would otherwise be lost on the light
    /// panel (`NT.accentEdge`).
    func accentEdged<S: InsettableShape>(_ shape: S, _ on: Bool = true) -> some View {
        overlay(shape.strokeBorder(on ? NT.accentEdge : Color.clear, lineWidth: 1).allowsHitTesting(false))
    }

    /// A tile's background, with its hairline on the light panel.
    func tileBackground<S: InsettableShape>(_ shape: S, _ fill: Color = NB.tile) -> some View {
        background(shape.fill(fill).overlay(shape.strokeBorder(fill == .clear ? .clear : NB.edge, lineWidth: 1)))
    }
}

// MARK: - Controls

struct NotchToggle: View {
    @Binding var isOn: Bool
    var label: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? NT.accent : NT.fillHi).accentEdged(Capsule(), isOn)
                Circle().fill(isOn ? NT.knobOn : NT.knob)
                    .padding(NSpace.xxs)
            }
            .frame(width: 30, height: 18)
            .animation(NMotion.fast, value: isOn)
        }
        .buttonStyle(NotchButtonStyle(shape: Capsule()))
        .keyFocus(Capsule()) { isOn.toggle() }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: isOn ? "On" : "Off"))
        .accessibilityAddTraits(.isToggle)
    }
}

/// A `− 12 +` pill. The number is a button: click it to type a value,
/// Return (or clicking elsewhere) applies it, Esc keeps the old one.
struct MiniStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int = 1
    var label: String = ""

    @Environment(\.requestKeyboard) private var requestKeyboard
    /// The text being typed; nil when showing the value.
    @State private var typed: String?
    /// The value when typing began, for Escape.
    @State private var original = 0
    /// The field's frame in the window, top-left origin.
    @State private var fieldFrame = CGRect.zero
    /// Watches for a click elsewhere while typing.
    @State private var clickMonitor: Any?
    @FocusState private var focused: Bool
    /// The field has had the keyboard since typing began.
    @State private var hadFocus = false

    /// What typed text sets the value to: a whole number, clamped to the
    /// range. Nil when it is not a number, so the old value stays.
    static func typedValue(_ text: String, range: ClosedRange<Int>) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 6, t.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(t) else {
            return nil
        }
        return min(max(n, range.lowerBound), range.upperBound)
    }

    /// Whether a click ends the typing: any click that is not on the field.
    /// `windowPoint` is AppKit's (origin bottom-left), `field` is SwiftUI's
    /// global frame (origin top-left).
    static func clickEndsTyping(windowPoint: CGPoint, contentHeight: CGFloat, field: CGRect) -> Bool {
        !field.contains(CGPoint(x: windowPoint.x, y: contentHeight - windowPoint.y))
    }

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", delta: -step, name: "Decrease")
            number
            stepButton("plus", delta: step, name: "Increase")
        }
        .background(NT.fill, in: RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
        .onDisappear(perform: finish)
    }

    @ViewBuilder private var number: some View {
        if typed != nil {
            TextField(
                "",
                text: Binding(
                    get: { typed ?? "" },
                    set: { typed = Self.edited($0, typing: typed) })
            )
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(NType.bodyMedium.font)
            .monospacedDigit()
            .foregroundStyle(NT.text1)
            .frame(width: 34, height: 22)
            .background(
                GeometryReader { g in
                    Color.clear
                        .onAppear { fieldFrame = g.frame(in: .global) }
                        .onChange(of: g.frame(in: .global)) { _, f in fieldFrame = f }
                }
            )
            .focused($focused)
            .onSubmit(finish)
            .onExitCommand(perform: revert)
            .onChange(of: typed) { _, text in apply(text) }
            .onChange(of: focused) { _, f in
                if f { hadFocus = true }
                if Self.endsTyping(focused: f, hadFocus: hadFocus) { finish() }
            }
            .accessibilityLabel(Text(verbatim: label))
        } else {
            Button(action: begin) {
                Text(verbatim: "\(value)")
                    .nfont(.bodyMedium).monospacedDigit()
                    .foregroundStyle(NT.text1)
                    .frame(minWidth: 26, minHeight: 22)
                    .contentShape(Rectangle())
                    .controlHover(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Click to type \(label.isEmpty ? "a value" : label.lowercased())")
            .accessibilityLabel(Text(verbatim: "\(label): \(value). Click to type."))
        }
    }

    /// Typing starts from the current value, selected, so it shows in the
    /// normal text colour and the first digit replaces it.
    private func begin() {
        original = value
        typed = Self.startingText(value)
        requestKeyboard(true)
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            let height = event.window?.contentView?.bounds.height ?? 0
            if Self.clickEndsTyping(windowPoint: event.locationInWindow, contentHeight: height, field: fieldFrame) {
                finish()
            }
            return event
        }
        hadFocus = false
        focus(tries: 5)
    }

    /// Gives the field the keyboard. The panel only becomes able to take
    /// keys a moment after `requestKeyboard`, and a focus asked for before
    /// that is dropped, so this asks again until it holds.
    private func focus(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 5 ? 0 : 0.06)) {
            guard typed != nil, !hadFocus else { return }
            focused = true
            DispatchQueue.main.async {
                if focused {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                } else if tries > 1 {
                    focus(tries: tries - 1)
                }
            }
        }
    }

    /// Whether a change of focus ends the typing: only losing a focus the
    /// field really had. Before it ever had the keyboard, "not focused" is
    /// just the starting state, and ending there made the number impossible
    /// to edit.
    static func endsTyping(focused: Bool, hadFocus: Bool) -> Bool { !focused && hadFocus }

    /// The value follows the text as it is typed, so nothing is lost when
    /// the typing ends without Return (a click elsewhere, the panel closing).
    private func apply(_ text: String?) {
        if let v = Self.liveValue(text, current: value, range: range) { value = v }
    }

    /// The value to set while `text` is being typed, or nil to leave it:
    /// every keystroke that makes a number counts, with no Return needed.
    static func liveValue(_ text: String?, current: Int, range: ClosedRange<Int>) -> Int? {
        guard let text, let v = typedValue(text, range: range), v != current else { return nil }
        return v
    }

    /// The typing state after the field reports `text`. Once typing has
    /// ended (nil) it stays ended: as the field is torn down it reports an
    /// empty string, and taking that as new typing left an empty field
    /// where the number should be.
    static func edited(_ text: String, typing: String?) -> String? {
        guard typing != nil else { return nil }
        return String(text.filter { $0.isASCII && $0.isNumber }.prefix(4))
    }

    /// What the field holds when typing starts: the current value, so it is
    /// drawn as ordinary text, not as a dimmed placeholder.
    static func startingText(_ value: Int) -> String { "\(value)" }

    /// Ends the typing and keeps what was typed.
    private func finish() {
        guard let text = typed else { return }
        apply(text)
        typed = nil
        focused = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        requestKeyboard(false)
    }

    /// Escape: back to the value from before the typing.
    private func revert() {
        guard typed != nil else { return }
        typed = "\(original)"
        if value != original { value = original }
        finish()
    }

    private func stepButton(_ symbol: String, delta: Int, name: String) -> some View {
        Button {
            // A number being typed is applied first, then stepped.
            finish()
            value = min(max(value + delta, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: symbol).glyph(NGlyph.tiny, .bold)
                .foregroundStyle(NT.text2)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .controlHover(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(name) \(label.lowercased())")
        .accessibilityLabel(Text(verbatim: "\(name) \(label)"))
    }
}

/// An icon-only button. The glyph can be small, but the hit area is at
/// least 28 × 28 pt, and the label doubles as the tooltip unless `help`
/// says more.
/// A short state word in a capsule: an agent's status, "Beta" beside
/// something not yet tried in the running app. Tones: neutral (idle, beta),
/// strong (working), accent (waits for the user's decision), accentOutline
/// (waits for the user's words), warning.
struct StatusTag: View {
    enum Tone { case neutral, strong, accent, accentOutline, warning, cheer, invite }

    let title: String
    var tone: Tone = .neutral
    var symbol: String?

    var body: some View {
        HStack(spacing: NSpace.xxs) {
            if let symbol { Image(systemName: symbol).glyph(NGlyph.tiny).scaleEffect(symbol == "circle.fill" ? 0.6 : 1) }
            Text(verbatim: title).nfont(.captionStrong)
        }
        .foregroundStyle(foreground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .padding(.horizontal, NSpace.s).frame(height: 17)
        .background(background, in: Capsule())
        .overlay { if tone == .accentOutline { Capsule().stroke(NT.accentText, lineWidth: 1) } }
    }

    private var foreground: Color {
        switch tone {
        case .neutral: return NT.text3
        case .strong: return NT.text1
        case .accent: return NT.onAccent
        case .accentOutline: return NT.accentText
        case .warning: return NT.warning
        case .cheer: return NT.cheer
        case .invite: return NT.invite
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: return NB.control
        case .strong: return NB.border
        case .accent: return NT.accent
        case .accentOutline: return .clear
        case .warning: return NT.warning.opacity(0.16)
        case .cheer: return NT.cheer.opacity(0.16)
        case .invite: return NT.invite.opacity(0.16)
        }
    }
}

/// The one way back from a page inside a tab (an event, its form, a clip's
/// preview): a chevron at the start of the header, before the page's title.
struct BackButton: View {
    var label = "Back to the list"
    let action: () -> Void

    var body: some View {
        IconButton(symbol: "chevron.left", label: label, size: NGlyph.small, action: action)
            // Its 28 pt circle reaches past the edge, so the chevron starts near the text below.
            .padding(.leading, -NSpace.s)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = NGlyph.regular
    var tint: Color = NT.text2
    var frame: CGFloat = 28
    var help: String?
    /// A toggle that is on: a filled circle, so colour is not the only sign.
    var selected = false
    let action: () -> Void

    var body: some View {
        let side = max(frame, 28)
        Button(action: action) {
            Image(systemName: symbol)
                .glyph(size)
                .foregroundStyle(tint)
                .frame(width: side, height: side)
                .background(selected ? NB.control : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(shape: Circle()))
        .keyFocus(Circle(), action: action)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(help ?? label)
        .accessibilityLabel(Text(verbatim: label))
    }
}

struct TextPill: View {
    let title: String
    var tint: Color = NT.text1
    var background: Color = NB.control
    var height: CGFloat = NControl.regular
    var weight: Font.Weight = .medium
    /// Its own work is running: a `Spinner` in place of the title (same
    /// width, so nothing moves) and no second press until it ends.
    var loading = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        // A main button that cannot be used yet goes grey, as the question form's: dimmed, its words were lost.
        let off = !enabled && background == NT.accent
        let act = { if !loading { action() } }
        Button(action: act) {
            Text(verbatim: title)
                .font(.system(size: NType.body.size, weight: weight))
                .foregroundStyle(off ? NB.text3 : tint)
                .lineLimit(1).fixedSize()
                .opacity(loading ? 0 : 1)
                .overlay { if loading { Spinner(size: .mini) } }
                .padding(.horizontal, NSpace.m)
                .frame(height: height)
                .background(off ? NB.control : background, in: squircle(NB.radiusButton))
                .accentEdged(squircle(NB.radiusButton), background == NT.accent && !off)
                .contentShape(squircle(NB.radiusButton))
        }
        .buttonStyle(NotchButtonStyle(shape: squircle(NB.radiusButton)))
        .keyFocus(squircle(NB.radiusButton), action: act)
        .disabled(loading)
    }
}

/// The one loading mark: the system's small spinner, where the content will
/// appear. It shows only once the wait passes `delay`, so work that ends
/// sooner never flickers, and it is gone (not hidden) before then and once
/// the view leaves, so nothing spins while the panel is closed.
struct Spinner: View {
    static let delay: Duration = .milliseconds(150)
    var size: ControlSize = .small
    var delay: Duration = Spinner.delay
    @State private var shown = false

    var body: some View {
        // The native indicator's own sides, so the space is kept before it shows.
        let side: CGFloat = size == .mini ? 10 : size == .small ? 16 : 32
        ZStack { if shown { ProgressView().controlSize(size) } }
            .frame(width: side, height: side)
            .task {
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { shown = true }
            }
            .accessibilityLabel(Text(verbatim: "Loading"))
    }
}

/// A row with only a `Spinner`: at an end of a list while more is on its way.
struct LoadingRow: View {
    var label = "Loading"
    var body: some View {
        Spinner().frame(maxWidth: .infinity, minHeight: 30)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
    }
}

/// Two-step confirmation for a destructive button: the first click arms
/// it, a second click within `window` acts, and anything else (the time
/// running out, the pointer leaving, the view going away) disarms it.
public struct ConfirmGate: Equatable {
    public static let window: TimeInterval = 3
    public private(set) var armedAt: Date?

    public init() {}

    public func isArmed(at now: Date) -> Bool {
        guard let t = armedAt else { return false }
        let age = now.timeIntervalSince(t)
        return age >= 0 && age < Self.window
    }

    /// A click. True when the action should run now.
    public mutating func tap(at now: Date) -> Bool {
        if isArmed(at: now) {
            armedAt = nil
            return true
        }
        armedAt = now
        return false
    }

    public mutating func disarm() { armedAt = nil }

    /// `Clear 12 items?`, `Clear 1 item?`, or `Clear all?` when the count
    /// is not known.
    public static func question(count: Int?) -> String {
        guard let n = count, n > 0 else { return "Clear all?" }
        return n == 1 ? "Clear 1 item?" : "Clear \(n) items?"
    }
}

/// A pill that asks before it acts: the first click turns it red and asks,
/// the second click acts.
struct ConfirmPill: View {
    let title: String
    let question: String
    var help: String = ""
    var enabled = true
    var height: CGFloat = NControl.regular
    let action: () -> Void

    @State private var gate = ConfirmGate()
    @State private var armed = false

    var body: some View {
        Button(action: tap) {
            Text(verbatim: armed ? question : title)
                .nfont(armed ? .emphasis : .bodyMedium)
                .foregroundStyle(armed ? NT.deny : (enabled ? NT.text2 : NT.text3))
                .lineLimit(1).fixedSize()
                .padding(.horizontal, NSpace.m)
                .frame(height: height)
                // A fill like every other pill: bare text did not read as a button.
                .background(armed ? NT.deny.opacity(0.16) : NB.control, in: squircle(NB.radiusButton))
                .contentShape(squircle(NB.radiusButton))
        }
        .buttonStyle(NotchButtonStyle(shape: squircle(NB.radiusButton)))
        .keyFocus(squircle(NB.radiusButton), action: tap)
        .disabled(!enabled)
        .help(armed ? "Click again to confirm" : help)
        .accessibilityLabel(Text(verbatim: armed ? "\(question) Activate again to confirm." : title))
        .onHover { inside in if !inside { disarm() } }
        .onDisappear(perform: disarm)
    }

    private func tap() {
        let now = Date()
        if gate.tap(at: now) {
            armed = false
            action()
            return
        }
        armed = true
        let stamp = gate.armedAt
        DispatchQueue.main.asyncAfter(deadline: .now() + ConfirmGate.window) {
            if gate.armedAt == stamp { disarm() }
        }
    }

    private func disarm() {
        gate.disarm()
        armed = false
    }
}

struct ProgressBar: View {
    var value: Double
    var tint: Color = NT.text1
    var height: CGFloat = 4
    /// A thin upright line at this share of the width (0 to 1), such as how
    /// far a usage window is toward its reset; none when nil.
    var marker: Double? = nil

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(NB.control)
                Capsule().fill(tint)
                    .frame(width: max(height, g.size.width * min(max(value, 0), 1)))
                    .opacity(value > 0 ? 1 : 0)
                if let marker {
                    // Inside the filled part the fill has the line's colour,
                    // so there it takes the panel's colour and reads as a cut.
                    Capsule().fill(marker <= value ? NT.panel : NT.text1)
                        .frame(width: 2, height: height)
                        .offset(x: min(max(g.size.width * marker - 1, 0), g.size.width - 2))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Text(verbatim: "\(Int((value * 100).rounded())) percent"))
    }
}

/// A sentence-case label over a group, set apart by weight and colour.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(verbatim: text)
            .nfont(.captionStrong)
            .foregroundStyle(NT.text2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The primary block of a screen. Only one per screen: everything else
/// sits on the panel as rows.
struct Card<Content: View>: View {
    var padding: CGFloat = 12
    var expand = false
    /// Off when the caller draws its own background (Home's day sky).
    var tile = true
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: expand ? .infinity : nil)
            .padding(padding)
            .tileBackground(squircle(NB.radiusTile), tile ? NB.tile : .clear)
    }
}

/// A hairline between rows.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(NB.control).frame(height: 1).accessibilityHidden(true)
    }
}

/// Two or more options in one capsule; the selected one is highlighted.
struct SegmentedPill<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var label: String = ""
    var height: CGFloat = NControl.regular
    /// Drawn before each option's title, if given.
    var optionIcon: ((Value) -> AnyView)? = nil
    /// An SF Symbol before each title, in the same order; none if empty.
    /// `optionIcon` wins when both are given.
    var symbols: [String] = []
    /// A hover explanation for each option, in the same order; none if empty.
    var helps: [String] = []

    var body: some View {
        HStack(spacing: NSpace.xxs) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                let on = o.value == selection
                Button {
                    selection = o.value
                } label: {
                    HStack(spacing: optionIcon == nil ? 4 : 5) {
                        if let optionIcon {
                            optionIcon(o.value)
                        } else if i < symbols.count {
                            Image(systemName: symbols[i]).glyph(NGlyph.small, on ? .semibold : .medium)
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: o.title)
                    }
                    .nfont(on ? .emphasis : .bodyMedium)
                    .foregroundStyle(on ? NT.text1 : NT.text2)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, NSpace.m)
                    .frame(height: height - 4)
                    .background(on ? NB.border : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(shape: Capsule()))
                .keyFocus(Capsule()) { selection = o.value }
                .help(i < helps.count ? helps[i] : "")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(NSpace.xxs)
        .background(NB.control, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

extension SegmentedPill {
    init<Icon: View>(
        options: [(value: Value, title: String)], selection: Binding<Value>, label: String = "",
        height: CGFloat = NControl.regular, @ViewBuilder icon: @escaping (Value) -> Icon
    ) {
        // `optionIcon:`, not `icon:`: with `icon:` this init called itself
        // forever and hung the app the moment Settings › Day opened.
        self.init(
            options: options, selection: selection, label: label, height: height,
            optionIcon: { AnyView(icon($0)) })
    }
}

/// A choice written as plain words, the chosen one in bold: for a choice
/// inside a page that already has pills above it.
struct TextSwitch<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var label: String = ""

    var body: some View {
        HStack(spacing: NSpace.l) {
            ForEach(options, id: \.value) { o in
                let on = o.value == selection
                Button {
                    selection = o.value
                } label: {
                    Text(verbatim: o.title)
                        .nfont(on ? .emphasis : .bodyMedium)
                        .foregroundStyle(on ? NT.text1 : NT.text3)
                        .lineLimit(1).fixedSize()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// The one search box (Clipboard, Settings). The caller focuses it and asks
/// the panel for the keyboard.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var height: CGFloat = NControl.regular
    let onTap: () -> Void
    var onSubmit: () -> Void = {}

    @Environment(\.isSnapshot) private var snapshot

    var body: some View {
        HStack(spacing: NSpace.s) {
            Image(systemName: "magnifyingglass").glyph(NGlyph.small)
                .foregroundStyle(NT.text3)
            if snapshot {
                Text(verbatim: text.isEmpty ? prompt : text)
                    .nfont(.body).foregroundStyle(NT.text3).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundColor(NT.text3))
                    .textFieldStyle(.plain)
                    .font(NType.body.font)
                    .foregroundStyle(NT.text1)
                    .focused(focused)
                    .onSubmit(onSubmit)
                    .simultaneousGesture(TapGesture().onEnded { onTap() })
                    .accessibilityLabel(Text(verbatim: prompt))
            }
            if !text.isEmpty && !snapshot {
                IconButton(symbol: "xmark.circle.fill", label: "Clear search", size: NGlyph.small, frame: height - 6) { text = "" }
            }
        }
        .padding(.horizontal, NSpace.m)
        .frame(height: height)
        .tileBackground(squircle(NB.radiusButton))
    }
}

/// Centred icon + what the feature does and how to start it.
/// `EmptyState`'s words for a row that has nothing to show (Home's
/// calendar and inbox rows): the same title and hint styles, one line each,
/// no icon (the row has its own).
struct EmptyRowText: View {
    let title: String
    var hint: String = ""

    var body: some View {
        Text(verbatim: title).nfont(.emphasis).foregroundStyle(NT.text2).lineLimit(1)
        if !hint.isEmpty {
            Text(verbatim: hint).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
        }
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String
    let title: String
    var hint: String = ""
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: NSpace.s) {
            Image(systemName: symbol).glyph(NGlyph.large, .regular).foregroundStyle(NT.text3)
                .padding(.bottom, NSpace.xxs)
            Text(verbatim: title).nfont(.emphasis).foregroundStyle(NT.text2)
            if !hint.isEmpty {
                Text(verbatim: hint).nfont(.caption).foregroundStyle(NT.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 340)
            }
            action.padding(.top, NSpace.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Action == EmptyView {
    init(symbol: String, title: String, hint: String = "") {
        self.init(symbol: symbol, title: title, hint: hint) { EmptyView() }
    }
}

/// A page whose feature is off: the one way to say so, with the one way on.
struct OffState: View {
    let symbol: String
    let title: String
    let hint: String
    let turnOn: () -> Void

    var body: some View {
        EmptyState(symbol: symbol, title: title, hint: hint) {
            TextPill(title: "Turn on", tint: NT.onAccent, background: NT.accent, weight: .semibold, action: turnOn)
        }
    }
}

/// A warning line: amber icon and text, never the accent.
struct WarningText: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
            Image(systemName: "exclamationmark.triangle.fill").glyph(NGlyph.small)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(NT.warning)
    }
}

/// The "opens a page" arrow at the end of a row.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").glyph(NGlyph.small)
            .foregroundStyle(NT.text3)
            .accessibilityHidden(true)
    }
}

/// A filled round icon button (Timer, Meeting): glyph at 38 % of the size.
func roundButton(
    _ symbol: String, label: String, size: CGFloat, fill: Color, tint: Color,
    action: @escaping () -> Void
) -> some View {
    Button(action: action) {
        Image(systemName: symbol)
            .glyph(size * 0.38, .bold)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .accentEdged(Circle(), fill == NT.accent)
            .contentShape(Circle())
    }
    .buttonStyle(NotchButtonStyle(shape: Circle()))
    .help(label)
    .accessibilityLabel(Text(verbatim: label))
}
