import AppKit
import SwiftUI

extension NotchPresentation {
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.80)

    /// Open and close: the spring, or no animation at all when Reduce
    /// Motion is on (the shape would still move under a short fade).
    static func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : spring
    }
}

/// The SwiftUI root hosted by one panel. The window never resizes; the
/// shape grows inside it. Closed and as a toast, the shape is black with dark
/// content by default so it blends with the hardware notch, or follows the
/// theme when "Closed notch: Match theme" is set; open it follows the chosen
/// theme (solid or Liquid Glass, see `GlassSupport`), and the fill fades
/// with the spring. Without a notch and with "Match theme", a Glass choice
/// covers the closed notch and the toast too.
public struct NotchRootView: View {
    @ObservedObject var model: PanelState
    /// The window's scheme, which follows the system setting live.
    @Environment(\.colorScheme) private var systemScheme
    /// With Reduce Motion on, the shape changes size without the spring.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: PanelState) {
        self.model = model
    }

    public var body: some View {
        let mode = model.mode
        let size = model.targetSize
        let shift = model.targetShift
        let appearance = model.view?.settings.appearance ?? .default
        let scheme = appearance.theme.scheme(system: systemScheme)
        let layout = model.layout
        let top = layout.top(for: mode)
        let closedScheme = appearance.closedScheme(system: systemScheme, hardwareNotch: model.hasNotch)
        let ringMedia = model.view?.settings.media.progressRing == true ? model.view?.media : nil
        let ear = mode == .expanded ? NotchGeometry.expandedEar : NotchGeometry.closedEar
        let bottom: CGFloat = {
            switch mode {
            case .closed: return layout.island ? layout.capsuleHeight / 2 : NotchGeometry.closedBottomRadius
            case .toast: return NotchGeometry.toastBottomRadius
            case .expanded: return NotchGeometry.expandedBottomRadius
            }
        }()
        // Attached: the notch silhouette with concave ears. Island: all
        // four corners rounded, `top` below the top of the screen.
        // Shrunk: a thin strip flush with the top edge, in either style.
        let shape =
            layout.minimized && !layout.hasNotch
            ? NotchShape(topRadius: NotchGeometry.minimizedEar, bottomRadius: NotchGeometry.minimizedBottomRadius)
            : layout.island
                ? NotchShape(topRadius: 0, bottomRadius: bottom, topCorner: bottom, topInset: top)
                : NotchShape(topRadius: ear, bottomRadius: bottom)

        ZStack(alignment: .top) {
            // Closed and as a toast the shape is black by default, so it reads
            // as part of the hardware notch; the open panel follows the theme.
            // `NT.panel` is black in the dark scheme, so "Match theme" with a
            // dark theme draws exactly what the default does.
            // With Liquid Glass chosen (and drawable) the open panel is glass and
            // the closed fill fades out under it. While an approval waits the
            // glass gets a scrim (`NT.approvalScrim`: 90 % dark, 92 % light),
            // so its text reads over any wallpaper (tested on white and black).
            // Without a camera housing the closed notch and the toast are glass
            // as well (`closedDrawsGlass`), in the closed scheme (dark glass
            // with "Always dark"), and the glass stays through opening and
            // closing instead of fading out.
            let approvalPending = !(model.view?.agents.pending.isEmpty ?? true)
            let glassClosed = appearance.closedDrawsGlass(
                hardwareNotch: model.hasNotch,
                minimized: layout.minimized)
            if appearance.usesGlass {
                shape.fill(appearance.closedFollowsTheme(hardwareNotch: model.hasNotch) ? NT.panel : Color.black)
                    .opacity(mode == .expanded || glassClosed ? 0 : 1)
                if mode == .expanded || glassClosed {
                    PanelFill(shape: shape, glass: true)
                        .environment(\.colorScheme, mode == .expanded ? scheme : closedScheme)
                        .transition(.opacity)
                    if approvalPending && mode == .expanded {
                        shape.fill(NT.panel.opacity(NT.approvalScrim(dark: scheme == .dark)))
                            .environment(\.colorScheme, scheme)
                    }
                }
            } else {
                shape.fill(mode == .expanded || appearance.closedFollowsTheme(hardwareNotch: model.hasNotch) ? NT.panel : Color.black)
            }
            switch mode {
            case .closed:
                let content = ClosedContent(view: model.view)
                if !content.isEmpty && !layout.minimized {
                    Group {
                        if layout.island {
                            ClosedActivityView(
                                content: content, notchWidth: layout.centerWidth, ear: 0,
                                wing: layout.wings(for: content).left, rightWing: layout.wings(for: content).right,
                                edgePadding: NotchGeometry.islandWingPadding,
                                artworkSize: layout.artworkSize,
                                artworkInset: layout.artworkInset,
                                artworkPath: model.view?.media?.artworkPath,
                                ring: ringMedia,
                                oneRow: layout.oneRow
                            )
                            .frame(height: layout.capsuleHeight)
                            .padding(.top, top)
                        } else {
                            ClosedActivityView(
                                content: content, notchWidth: model.notch.width, ear: ear,
                                wing: layout.wings(for: content).left, rightWing: layout.wings(for: content).right,
                                artworkPath: model.view?.media?.artworkPath,
                                ring: ringMedia,
                                oneRow: layout.oneRow,
                                mediaEdge: layout.mediaEdge)
                        }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.clickOpen() }
                    .environment(\.colorScheme, closedScheme)
                    .environment(\.approvalRing, model.view?.settings.agent.approvalRing ?? false)
                    .environment(\.dayIcons, model.view?.settings.day.icons ?? .sun)
                    .environment(\.dayMotion, model.view?.settings.day.motion ?? false)
                    .environment(\.gaugeStyle, model.view?.settings.agent.gaugeStyle ?? .ring)
                    .environment(\.gaugeColors, model.view?.settings.agent.gaugeColors ?? .accent)
                    .transition(.opacity)
                } else if content.waiting && layout.minimized && !layout.hasNotch {
                    // The strip has no room for content, but an agent waiting
                    // must not go unseen.
                    Circle().fill(NT.accentText)
                        .frame(width: NotchGeometry.waitingDot, height: NotchGeometry.waitingDot)
                        .frame(height: NotchGeometry.minimizedSize.height)
                        .environment(\.colorScheme, closedScheme)
                        .accessibilityLabel(
                            Text(verbatim: ClosedActivityView.spoken(ClosedContent(primary: nil, waiting: true)))
                        )
                        .transition(.opacity)
                }
            case .toast:
                if let b = model.view?.inbox.banner {
                    ToastView(
                        banner: b, top: layout.toastRowTop,
                        rowHeight: NotchGeometry.toastExtraHeight - (layout.island ? 0 : 6), ear: ear,
                        open: { model.openNotification(b, isBanner: true) },
                        dismiss: { model.send(.notifyDismissBanner) },
                        act: { model.banner(b, perform: $0) }
                    )
                    .environment(\.colorScheme, closedScheme)
                    .transition(.opacity)
                }
            case .expanded:
                ExpandedView(model: model, ear: ear)
                    .environment(\.requestKeyboard, { [weak model] on in model?.requestKeyboard(on) })
                    .padding(.top, top)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .environment(\.colorScheme, scheme)
        // A new accent restyles everything: views whose inputs did not
        // change would otherwise keep the colour they last drew with.
        .id(NT.accentHex)
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .contentShape(PointerShape(shape: shape, top: top, column: layout.centerWidth, shift: shift))
        .onHover { model.hoverChanged($0) }
        // Clicking the closed notch (or a toast) opens it at once, with or
        // without "hover to expand". Buttons inside take their own clicks,
        // and the open panel's top strip has its own gesture that closes it.
        .onTapGesture { if !model.expanded { model.clickOpen() } }
        .offset(x: shift)
        .animation(NotchPresentation.animation(reduceMotion: reduceMotion), value: size)
        .animation(NotchPresentation.animation(reduceMotion: reduceMotion), value: shift)
        .animation(NotchPresentation.animation(reduceMotion: reduceMotion), value: mode)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Closed with an activity

private struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(verbatim: "\(count)")
            .font(NType.badge.font)
            .foregroundStyle(NT.onAccent)
            .frame(minWidth: NotchGeometry.countBadgeMin, minHeight: NotchGeometry.countBadgeMin)
            .background(NT.accent, in: Capsule())
            .fixedSize()
    }
}

/// Reads the setting in its own body, so it also reaches `left` and `row`
/// when a test measures them on their own.
private struct ClosedApprovalDot: View {
    let compact: CompactView
    @Environment(\.approvalRing) private var ring

    var body: some View {
        ApprovalDot(
            size: 9, color: NT.accentText,
            countdown: ring ? compact.endsAtMs.map { ($0, compact.totalSecs ?? 0) } : nil)
    }
}

struct ClosedActivityView: View {
    let content: ClosedContent
    let notchWidth: CGFloat
    let ear: CGFloat
    let wing: CGFloat
    /// The right wing, when it differs from the left (a peek beside a notch).
    var rightWing: CGFloat?
    /// Space between the content and the outer end of each wing.
    var edgePadding: CGFloat = 12
    var artworkSize: CGFloat = 20
    /// Island only: the artwork is round and sits this far from the
    /// capsule's top, bottom and end, so it nests inside the round end.
    var artworkInset: CGFloat?
    var artworkPath: String?
    /// The track, when the progress ring is on: the artwork then sits inside a
    /// ring that fills as the song plays. Nil draws the artwork alone.
    var ring: MediaView?
    /// No notch: one row with no gap in the middle (`NotchLayout.oneRow`).
    var oneRow = false
    /// Attached beside a notch: padding at the outer ends while music plays
    /// (`NotchLayout.mediaEdge`).
    var mediaEdge: CGFloat?

    private var paired: Bool { content.secondary != nil }
    /// A peek whose sides were fitted to their content: its text starts
    /// right after the camera housing instead of ending at the outer edge.
    private var fitted: Bool { (rightWing.map { $0 != wing } ?? false) && content.primary?.peek != nil }
    /// Day progress alone: its short value sits right after the icon, as
    /// when sharing the notch, rather than across on the other side.
    private var besideIcon: Bool { !paired && [.day, .body].contains(content.primary?.kind) }

    var body: some View {
        Group {
            if oneRow, content.primary != nil {
                row
            } else {
                HStack(spacing: 0) {
                    left.frame(width: wing, alignment: .leading)
                    Color.clear.frame(width: notchWidth)
                    if fitted {
                        right.padding(.leading, NotchGeometry.peekNotchGap)
                            .frame(width: rightWing ?? wing, alignment: .leading)
                    } else {
                        right.frame(width: rightWing ?? wing, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, ear)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spoken(content)))
    }

    /// The pomodoro's icon: a timer while focusing, a leaf during a break,
    /// so the two can be told apart at a glance. `title` is the core's
    /// phase label (`Focus`, `Break`, `Long break`).
    /// Not an SF Symbol: drawn as `FocusTomato`.
    static let focusSymbol = "tomato"

    static func pomodoroSymbol(title: String) -> String {
        title.localizedCaseInsensitiveContains("break") ? "leaf.fill" : focusSymbol
    }

    /// What VoiceOver says for the closed notch.
    static func spoken(_ content: ClosedContent) -> String {
        var parts = [content.primary, content.secondary].compactMap { $0 }
            .map { "\($0.title) \($0.value)".trimmingCharacters(in: .whitespaces) }
        if content.waiting {
            parts.append(
                content.waitingCount > 1
                    ? "\(content.waitingCount) agents are waiting for you" : "An agent is waiting for you")
        }
        return parts.joined(separator: ". ")
    }

    /// One row: one activity as its icon, then its value filling the rest;
    /// two side by side, the second dimmed. Then the dot.
    @ViewBuilder var row: some View {
        if let c = content.primary {
            HStack(spacing: 0) {
                if let s = content.secondary {
                    HStack(spacing: NotchGeometry.pairGap) {
                        icon(c)
                        value(c)
                    }
                    Spacer(minLength: NotchGeometry.rowPairSpace)
                    second(s)
                } else {
                    HStack(spacing: NotchGeometry.rowGap) {
                        icon(c).frame(minWidth: NotchGeometry.rowIcon, alignment: .leading)
                        value(c).frame(maxWidth: .infinity, alignment: besideIcon ? .leading : .trailing)
                    }
                }
                if content.waiting {
                    waitingMark.padding(.leading, NotchGeometry.waitingDotSpace - NotchGeometry.waitingDot)
                }
            }
            .padding(.leading, c.kind == .media ? artworkInset ?? edgePadding : edgePadding)
            .padding(.trailing, edgePadding)
        }
    }

    /// The dot; where there is no camera to clear, how many wait instead.
    @ViewBuilder private var waitingMark: some View {
        if oneRow && content.waitingCount > 1 {
            CountBadge(count: content.waitingCount)
        } else {
            Circle().fill(NT.accentText)
                .frame(width: NotchGeometry.waitingDot, height: NotchGeometry.waitingDot)
        }
    }

    /// The second activity sharing the notch, dimmed. Paused digits are
    /// already dimmer than that, so they are not dimmed twice.
    private func second(_ s: CompactView) -> some View {
        HStack(spacing: NotchGeometry.pairGap) {
            icon(s).opacity(NT.secondaryDim)
            value(s).opacity(Self.isPaused(s) ? 1 : NT.secondaryDim)
        }
    }

    /// A paused timer or pomodoro: a length but no end time. (The Settings
    /// preview's stand-ins have neither and are drawn running.)
    static func isPaused(_ c: CompactView) -> Bool {
        (c.kind == .timer || c.kind == .pomodoro) && c.endsAtMs == nil && c.totalSecs != nil
    }

    /// One activity: its icon. Two: the first one's icon and value.
    @ViewBuilder var left: some View {
        if let c = content.primary {
            HStack(spacing: NotchGeometry.pairGap) {
                icon(c)
                if paired || besideIcon { value(c) }
            }
            .padding(.leading, c.kind == .media ? artworkInset ?? (paired ? nil : mediaEdge) ?? edgePadding : edgePadding)
        }
    }

    /// One activity: its value. Two: the second one, dimmed. Then the dot.
    @ViewBuilder var right: some View {
        HStack(spacing: NotchGeometry.pairGap) {
            if let s = content.secondary {
                second(s)
            } else if let c = content.primary, !besideIcon {
                value(c)
            }
            // The lone mark without a notch is drawn here too.
            if content.waiting { waitingMark }
        }
        .padding(.trailing, !paired && content.primary?.kind == .media ? mediaEdge ?? edgePadding : edgePadding)
    }

    private static var micGlyph: some View {
        Image(systemName: "mic.fill").glyph(NGlyph.wing, .semibold).foregroundStyle(NT.warning)
    }

    private static var cameraGlyph: some View {
        Image(systemName: "video.fill").glyph(NGlyph.wing, .semibold).foregroundStyle(NT.allow)
    }

    @ViewBuilder private func icon(_ compact: CompactView) -> some View {
        switch compact.kind {
        case .pomodoro:
            if Self.pomodoroSymbol(title: compact.title) == Self.focusSymbol {
                FocusTomato(
                    endsAtMs: compact.endsAtMs, totalSecs: compact.totalSecs ?? 0,
                    remainingSecs: TomatoMath.seconds(compact.value), size: NGlyph.wing)
            } else {
                Image(systemName: Self.pomodoroSymbol(title: compact.title))
                    .glyph(NGlyph.wing).foregroundStyle(NT.accentText)
            }
        case .media:
            ClosedArtwork(path: artworkPath, size: artworkSize, round: artworkInset != nil, media: ring)
        case .mic:
            if compact.cameraToo {
                HStack(spacing: NSpace.xxs) {
                    Self.micGlyph
                    Self.cameraGlyph
                }
                .frame(width: NotchGeometry.micCameraWidth, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: compact.title))
            } else {
                Self.micGlyph.accessibilityLabel(Text(verbatim: "Microphone in use"))
            }
        case .camera:
            Self.cameraGlyph.accessibilityLabel(Text(verbatim: "Camera in use"))
        case .caffeine:
            Image(systemName: "cup.and.heat.waves.fill").glyph(NGlyph.wing).foregroundStyle(NT.text1)
        case .agent:
            Image(systemName: "terminal.fill").glyph(NGlyph.wing).foregroundStyle(NT.accentText)
        case .timer:
            Image(systemName: "hourglass").glyph(NGlyph.wing).foregroundStyle(NT.accentText)
        case .meeting:
            Image(systemName: "person.2.fill").glyph(NGlyph.wing).foregroundStyle(NT.accentText)
        case .calendar:
            Image(systemName: "calendar").glyph(NGlyph.wing).foregroundStyle(NT.accentText)
        case .day:
            DayIcon(compact: compact)
        case .body:
            BodyIcon(compact: compact)
        case .usage:
            if let g = UsageGauge.sides(compact.gauges).left { UsageGauge(gauge: g) }
        case .approval:
            ClosedApprovalDot(compact: compact)
        case .banner:
            Image(systemName: "bell.fill").glyph(NGlyph.wing).foregroundStyle(NT.accentText)
        case .nudge:
            if compact.peek == .eyeBreak {
                BlinkingFace()
            } else if compact.peek == .level {
                Image(systemName: LevelText.symbol(title: compact.title, value: compact.value))
                    .glyph(NGlyph.wing, .semibold)
                    .foregroundStyle(NT.accentText)
                    .frame(width: NotchGeometry.levelIcon, alignment: .leading)
            } else {
                Image(systemName: Self.nudgeSymbol(compact))
                    .glyph(NGlyph.wing)
                    .foregroundStyle(compact.peek == .thermal ? NT.warning : NT.accentText)
            }
        case .idle, .unknown:
            EmptyView()
        }
    }

    /// A peek's own text, otherwise the activity's.
    @ViewBuilder private func value(_ compact: CompactView) -> some View {
        switch compact.peek {
        case .trackChanged where compact.kind == .media:
            MarqueeText(text: compact.value.isEmpty ? compact.title : "\(compact.title) — \(compact.value)")
        case .move, .quote, .stillWorking, .battery, .sound, .thermal:
            MarqueeText(text: compact.value)
        case .eyeBreak:
            MarqueeText(text: compact.value, tint: NT.accentText)
        case .level:
            LevelValue(compact: compact)
        case .timeWarning where compact.endsAtMs != nil:
            EverySecond { now in
                let left = Format.countdown(seconds: Format.secondsLeft(until: compact.endsAtMs ?? 0, nowMs: now))
                VText(left + " left").wingText(mono: true, tint: NT.accentText)
            }
        default:
            activityValue(compact)
        }
    }

    /// The bolt while charging, a low battery otherwise.
    static func batterySymbol(_ line: String) -> String {
        switch line {
        case "Charging": return "battery.100percent.bolt"
        case "On battery": return "battery.75percent"
        default: return "battery.25percent"
        }
    }

    /// The Move reminder's kind is its title; a quote gets sparkles, a
    /// break the user is working through a cup.
    static func nudgeSymbol(_ compact: CompactView) -> String {
        if compact.peek == .stillWorking { return "leaf.fill" }
        if compact.peek == .battery { return batterySymbol(compact.value) }
        if compact.peek == .thermal { return "thermometer.medium" }
        if compact.peek == .sound { return AudioText.symbol(compact.value) }
        guard compact.peek == .move else { return "sparkles" }
        switch compact.title {
        case "Stretch": return "figure.flexibility"
        case "Water": return "drop.fill"
        case "Wander": return "lightbulb"
        default: return "figure.walk"
        }
    }

    /// The text (or bars) for an activity. Sharing the notch, anything
    /// that is not a time is left to the icon.
    @ViewBuilder private func activityValue(_ compact: CompactView) -> some View {
        switch compact.kind {
        case .pomodoro, .timer, .calendar:
            countdown(compact, mono: true)
        case .media:
            MediaBars(active: true)
        case .mic, .camera:
            EmptyView()
        case .caffeine:
            if compact.endsAtMs != nil {
                countdown(compact, mono: true)
            } else if !paired {
                VText(compact.value).wingText(mono: false)
            }
        case .agent:
            if !paired {
                VText(compact.title).wingText(mono: false)
            } else if compact.count > 1 {
                Text(verbatim: "\(compact.count)").wingText(mono: true)
            }
        case .meeting:
            if let end = compact.endsAtMs {
                EverySecond { now in
                    let left = Format.signedSecondsLeft(until: end, nowMs: now)
                    VText(Format.signedCountdown(left)).wingText(mono: true, tint: left < 0 ? NT.deny : NT.text1)
                }
            } else if paired {
                Image(systemName: "pause.fill").glyph(NGlyph.tiny, .bold).foregroundStyle(NT.text1)
            } else {
                VText(compact.value).wingText(mono: false)
            }
        case .approval:
            HStack(spacing: 5) {
                // A row is as wide as its name, up to the cap; a wing cuts it by itself.
                VText(compact.value).wingText(mono: false)
                    .frame(
                        width: oneRow && NotchGeometry.measuredWidth(compact.value, .emphasis) > NotchGeometry.approvalNameMax
                            ? NotchGeometry.approvalNameMax : nil)
                if compact.count > 1 {
                    CountBadge(count: compact.count)
                }
            }
        case .banner:
            VText(compact.title).wingText(mono: false)
        case .nudge:
            VText(compact.value).wingText(mono: false)
        case .day:
            DayPercent(compact: compact)
        case .body:
            BodyPercent(compact: compact)
        case .usage:
            if let g = UsageGauge.sides(compact.gauges).right { UsageGauge(gauge: g) }
        case .idle, .unknown:
            EmptyView()
        }
    }

    /// The time left, counted down here once a second; the stored value
    /// (a paused timer's) when there is no end time.
    @ViewBuilder private func countdown(_ compact: CompactView, mono: Bool) -> some View {
        if let end = compact.endsAtMs {
            EverySecond { now in
                VText(Format.countdown(seconds: Format.secondsLeft(until: end, nowMs: now)))
                    .wingText(mono: mono)
            }
        } else {
            VText(compact.value).wingText(mono: mono, tint: Self.isPaused(compact) ? NT.text3 : NT.text1)
        }
    }
}

/// One line of text that scrolls when it does not fit. Like the equaliser
/// bars it is a Core Animation layer animation, run by the window server, so
/// SwiftUI does not redraw the notch on every frame. It is only on screen
/// for the few seconds of a peek.
struct MarqueeText: View {
    @ObservedObject private var motion = ReduceMotion.shared
    let text: String
    var tint: Color = NT.text1
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.marqueeShift) private var shift
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if snapshot && shift > 0 {
            // A preview frame partway through the scroll: the same layout,
            // starting a few words in.
            VText(text.split(separator: " ").dropFirst(shift).joined(separator: " ")).wingText(mono: false, tint: tint)
                .font(Font(MarqueeNSView.font))
        } else if snapshot || motion.on {
            // The scrolling layer's font, which the peek's width is measured in.
            VText(text).wingText(mono: false, tint: tint).font(Font(MarqueeNSView.font))
        } else {
            MarqueeLayer(text: text, color: NSColor(tint).resolved(dark: scheme == .dark))
                .frame(height: 16)
        }
    }
}

private struct MarqueeLayer: NSViewRepresentable {
    let text: String
    let color: CGColor

    func makeNSView(context: Context) -> MarqueeNSView {
        let view = MarqueeNSView(frame: .zero)
        view.configure(text: text, color: color)
        return view
    }

    func updateNSView(_ nsView: MarqueeNSView, context: Context) {
        nsView.configure(text: text, color: color)
    }
}

final class MarqueeNSView: NSView {
    private var text = ""
    private var color: CGColor = .white
    private var textWidth: CGFloat = 0
    /// What the layers were last built for. While the wing springs open the
    /// size changes on nearly every frame; only a change in whether the text
    /// scrolls (or in height) rebuilds, so the scroll does not restart.
    private var builtFor: (scrolls: Bool, height: CGFloat)?
    private let strip = CALayer()
    static let font = NSFont.systemFont(ofSize: NType.wing.size, weight: .semibold)
    /// Points per second, and the pause before it starts moving.
    static let speed: CGFloat = 40
    static let delay: CFTimeInterval = 0.5
    static let gap: CGFloat = 28

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(strip)
    }

    required init?(coder: NSCoder) { nil }

    /// Clicks go through to the notch, which opens on a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(text: String, color: CGColor) {
        guard text != self.text || color != self.color else { return }
        self.text = text
        self.color = color
        textWidth = ceil(NSAttributedString(string: text, attributes: [.font: Self.font]).size().width)
        builtFor = nil
        needsLayout = true
    }

    /// Moved to a display with another scale: redraw the text sharp.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        builtFor = nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let scrolls = textWidth > bounds.width
        if let built = builtFor, built.scrolls == scrolls, built.height == bounds.height {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.mask?.frame = bounds
            CATransaction.commit()
            return
        }
        builtFor = (scrolls, bounds.height)
        rebuild()
    }

    private func rebuild() {
        let str = NSAttributedString(
            string: text,
            attributes: [
                .font: Self.font,
                .foregroundColor: NSColor(cgColor: color) ?? .white,
            ])
        let size = str.size()
        let w = ceil(size.width)
        let h = ceil(size.height)
        let y = ((bounds.height - h) / 2).rounded()
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.removeAllAnimations()
        strip.sublayers?.forEach { $0.removeFromSuperlayer() }
        let scrolls = textWidth > bounds.width
        let copies: [CGFloat] = scrolls ? [0, w + Self.gap] : [0]
        for x in copies {
            let t = CATextLayer()
            t.string = str
            t.contentsScale = scale
            t.frame = CGRect(x: x, y: y, width: w, height: h)
            strip.addSublayer(t)
        }
        strip.frame = CGRect(x: 0, y: 0, width: (copies.last ?? 0) + w, height: bounds.height)
        if scrolls {
            let travel = w + Self.gap
            let move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = 0
            move.toValue = -travel
            move.duration = CFTimeInterval(travel / Self.speed)
            move.beginTime = CACurrentMediaTime() + Self.delay
            move.repeatCount = .infinity
            strip.add(move, forKey: "marquee")
            let fade = CAGradientLayer()
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            fade.colors = [CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
            fade.locations = [0, 0.06, 0.92, 1]
            fade.frame = bounds
            layer?.mask = fade
        } else {
            layer?.mask = nil
        }
        CATransaction.commit()
    }
}

extension Text {
    fileprivate func wingText(mono: Bool, tint: Color = NT.text1) -> some View {
        self.font(NType.emphasis.font)
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Four equaliser bars. The motion is a repeating Core Animation, which the
/// window server runs: a SwiftUI animation here re-rendered the notch on
/// every frame and cost about 9 % CPU for as long as music played.
struct MediaBars: View {
    @ObservedObject private var motion = ReduceMotion.shared
    var active: Bool
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.colorScheme) private var scheme
    static let base: [CGFloat] = [6, 11, 8, 12]

    var body: some View {
        // `accentText`: the accent, darkened on a light surface until it
        // reads (a pale accent on white would all but vanish).
        if active && !snapshot && !motion.on {
            AnimatedBars(color: NSColor(NT.accentText).resolved(dark: scheme == .dark))
                .frame(width: 16, height: 14)
        } else {
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(NT.accentText).frame(width: 2.5, height: Self.base[i])
                }
            }
            .frame(height: 14)
        }
    }
}

private struct AnimatedBars: NSViewRepresentable {
    /// Already resolved for the scheme: a layer's `CGColor` does not follow
    /// SwiftUI's environment.
    let color: CGColor

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 16, height: 14))
        view.wantsLayer = true
        let durations: [CFTimeInterval] = [0.42, 0.34, 0.50, 0.38]
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = color
            bar.cornerRadius = 1.25
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: MediaBars.base[i])
            bar.position = CGPoint(x: 1.25 + CGFloat(i) * 4.5, y: 7)
            view.layer?.addSublayer(bar)
            let pulse = CABasicAnimation(keyPath: "bounds.size.height")
            pulse.fromValue = 4
            pulse.toValue = 13
            pulse.duration = durations[i]
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.isRemovedOnCompletion = false
            bar.add(pulse, forKey: "pulse")
        }
        return view
    }

    /// Only the colour changes (a theme switch); the running animations
    /// are left alone.
    func updateNSView(_ nsView: NSView, context: Context) {
        for bar in nsView.layer?.sublayers ?? [] where bar.backgroundColor != color {
            bar.backgroundColor = color
        }
    }
}

/// `O-O` for an eye break, blinking now and then: the glyph swaps to
/// `>-<` for a moment. Like the equaliser bars the swap is a Core
/// Animation keyframe animation the window server runs, never a SwiftUI
/// animation, and it is on screen only for the seconds of the peek.
struct BlinkingFace: View {
    @ObservedObject private var motion = ReduceMotion.shared
    static let face = "O-O"
    static let shut = ">-<"
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if snapshot || motion.on {
            VText(Self.face).wingText(mono: false, tint: NT.accentText)
        } else {
            BlinkingFaceLayer(color: NSColor(NT.accentText).resolved(dark: scheme == .dark))
                .frame(width: BlinkingFaceNSView.size.width, height: BlinkingFaceNSView.size.height)
        }
    }
}

private struct BlinkingFaceLayer: NSViewRepresentable {
    let color: CGColor

    func makeNSView(context: Context) -> BlinkingFaceNSView {
        let view = BlinkingFaceNSView(frame: NSRect(origin: .zero, size: BlinkingFaceNSView.size))
        view.configure(color: color)
        return view
    }

    func updateNSView(_ nsView: BlinkingFaceNSView, context: Context) {
        nsView.configure(color: color)
    }
}

final class BlinkingFaceNSView: NSView {
    static let size = CGSize(width: 26, height: 16)
    static let font = NSFont.monospacedSystemFont(ofSize: NGlyph.wing, weight: .bold)
    /// One blink every `period` seconds.
    static let period: CFTimeInterval = 1.6
    /// The open face, then the shut one on top of it.
    private let faces = [CATextLayer(), CATextLayer()]
    private var color: CGColor?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for f in faces { layer?.addSublayer(f) }
    }

    required init?(coder: NSCoder) { nil }

    /// Clicks go through to the notch, which opens on a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A discrete keyframe animation of one face's opacity: `open` is the
    /// open face (shown most of the period), otherwise the shut face (shown
    /// only during the blink). Discrete keyframes take one more key time
    /// than values.
    static func blink(open: Bool) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = (open ? [1.0, 0.0, 1.0] : [0.0, 1.0, 0.0]) as [Double]
        a.keyTimes = [0, 0.82, 0.92, 1]
        a.calculationMode = .discrete
        a.duration = period
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        return a
    }

    func configure(color: CGColor) {
        guard color != self.color else { return }
        self.color = color
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, layer) in faces.enumerated() {
            let str = NSAttributedString(
                string: i == 0 ? BlinkingFace.face : BlinkingFace.shut,
                attributes: [
                    .font: Self.font,
                    .foregroundColor: NSColor(cgColor: color ?? .white) ?? .white,
                ])
            let size = str.size()
            layer.string = str
            layer.alignmentMode = .center
            layer.contentsScale = window?.backingScaleFactor ?? 2
            layer.bounds = CGRect(x: 0, y: 0, width: ceil(size.width), height: ceil(size.height))
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer.opacity = i == 0 ? 1 : 0
            if layer.animation(forKey: "blink") == nil {
                layer.add(Self.blink(open: i == 0), forKey: "blink")
            }
        }
        CATransaction.commit()
    }
}

extension NSColor {
    /// This (dynamic) colour as it draws in the dark or the light appearance.
    func resolved(dark: Bool) -> CGColor {
        var out = cgColor
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        appearance.performAsCurrentDrawingAppearance { out = self.cgColor }
        return out
    }
}

// MARK: - Toast

struct ToastView: View {
    let banner: NotificationItem
    /// Empty space above the row: the notch, or the gap above an island toast.
    let top: CGFloat
    let rowHeight: CGFloat
    let ear: CGFloat
    let open: () -> Void
    let dismiss: () -> Void
    /// Runs the banner's own button.
    var act: (BannerAction) -> Void = { _ in }

    /// The pomodoro's banners are about breaks (one starts, one is being
    /// worked through, one is over): the leaf the closed notch shows during
    /// a break. Not a cup: the cup is keep awake in the tab bar.
    static func symbol(_ banner: NotificationItem) -> String {
        banner.source == "pomodoro" ? "leaf.fill" : "bell.fill"
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: top)
            HStack(spacing: NSpace.m) {
                Image(systemName: Self.symbol(banner))
                    .glyph(NGlyph.regular)
                    .foregroundStyle(NT.accentText)
                    .frame(width: 18)
                Button(action: open) {
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        VText(banner.title).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                        VText(banner.body).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open")
                if banner.action == .pauseFocus {
                    TextPill(title: "Pause focus", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        act(.pauseFocus)
                    }
                    .help("Pause the focus session while you are in the meeting")
                } else if banner.action == .skipBreak {
                    TextPill(title: "Skip break", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        act(.skipBreak)
                    }
                    .help("End the break and go back to work")
                } else if banner.action == .timerAgain {
                    TextPill(title: "Again", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        act(.timerAgain)
                    }
                    .help("Start the same countdown again")
                } else if banner.action == .readReply {
                    TextPill(title: "Read reply", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        act(.readReply)
                    }
                    .help("Open this session\u{2019}s last reply")
                } else if banner.action == .restoreSleep {
                    TextPill(title: "Restore", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        act(.restoreSleep)
                    }
                    .help("Let the Mac sleep with the lid closed again (asks for your password)")
                } else if let tag = Format.sourceTag(banner.source) {
                    VText(tag).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                }
                IconButton(symbol: "xmark", label: "Dismiss", size: NGlyph.small, action: dismiss)
            }
            .padding(.horizontal, ear + 14)
            .frame(height: rowHeight)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var model: PanelState
    let ear: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Attached, the header row shares the notch's height and steps around
    /// it; the island panel sits below the notch and needs neither.
    private var headerHeight: CGFloat {
        model.layout.island ? NotchGeometry.islandHeaderHeight : model.notch.height
    }
    private var headerGap: CGFloat { model.layout.island ? 0 : model.notch.width + 24 }

    var body: some View {
        let vm = model.view
        let pending = vm?.agents.pending ?? []
        VStack(spacing: 0) {
            if !pending.isEmpty {
                let i = model.approvalIndex(pending)
                let request = pending[i]
                let ring = vm?.settings.agent.approvalRing ?? false
                ApprovalHeader(
                    index: i + 1, total: pending.count, gap: headerGap, ear: ear,
                    countdown: ring ? (request.expiresMs, vm?.settings.agent.approvalTimeoutSecs ?? 0) : nil,
                    step: { model.stepApproval($0) }, isQuestion: !request.questions.isEmpty
                )
                // Each request's ring starts from its own level.
                .id(request.id)
                .frame(height: headerHeight)
                .environment(\.panelKeysOff, true)
                // A new id re-arms Allow (see ApprovalView.armDelay).
                ApprovalView(request: request, send: model.send, keyboard: model.requestKeyboard)
                    // No control here takes keyboard focus: no key answers a request.
                    .environment(\.panelKeysOff, true)
                    .id(request.id)
                    .padding(.horizontal, ear + 14)
                    .padding(.top, NSpace.m)
                    .padding(.bottom, NPanel.bottomInset)
            } else {
                TabBar(model: model, ear: ear)
                    .padding(.top, model.layout.island ? NotchGeometry.islandHeaderTop : 0)
                    .frame(height: headerHeight)
                    .zIndex(1)
                if let vm {
                    // Pages slide inside the content area, clipped there, not
                    // through the panel's side margin.
                    ZStack {
                        Group {
                            switch model.tab {
                            case .home: HomeTab(vm: vm, model: model)
                            case .music: MusicTab(vm: vm, model: model)
                            case .timer: TimerTab(vm: vm, model: model)
                            case .clipboard: ClipboardTab(vm: vm, model: model)
                            case .agents: AgentsTab(vm: vm, model: model)
                            case .inbox: InboxTab(vm: vm, model: model)
                            case .settings: SettingsTab(vm: vm, model: model)
                            case .calendar: CalendarTab(vm: vm, model: model)
                            case .notes: NotesTab(model: model)
                            case .mac: MacTab(model: model)
                            case .wellness: WellnessTab(vm: vm, model: model)
                            case .shelf: ShelfTab(model: model)
                            }
                        }
                        // Every page fills the area, so the leaving and arriving
                        // pages slide by the same width and never overlap.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .id(model.tab)
                        .transition(TabPush.transition(model))
                    }
                    // Room for what grows under the pointer: a row's fill
                    // (`rowHover`, 6 pt) and a wellness card were cut off.
                    .clipShape(Rectangle().inset(by: -NSpace.s))
                    .padding(.horizontal, ear + 14)
                    .padding(.top, NSpace.m)
                    .padding(.bottom, NPanel.bottomInset)
                    .overlay(alignment: .bottomTrailing) {
                        if let tour = model.app?.tour {
                            TourCard(tour: tour, vm: vm, model: model)
                                .padding(.trailing, ear + 14)
                                .padding(.bottom, NSpace.m)
                        }
                    }
                    .overlay {
                        if model.keysHelp { KeysSheet(lines: PageKeys.help(model.pageContext)) }
                    }
                } else {
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .animation(NMotion.fast, value: model.tab)
    }
}

/// The tab change: the new page pushes in from the side of the bar it is
/// on and the old one leaves the other way. The direction is read from
/// `PanelState.tabForward` while the transition runs, not when the old page
/// was last drawn, so it is right on the first change after a reversal.
struct TabPush: ViewModifier {
    /// -1 leaving, 0 shown, +1 arriving.
    let side: CGFloat
    let model: PanelState

    func body(content: Content) -> some View {
        let sign: CGFloat = model.tabForward ? 1 : -1
        content
            .visualEffect { c, proxy in c.offset(x: side * sign * proxy.size.width) }
            .opacity(side == 0 ? 1 : 0.6)
    }

    static func transition(_ model: PanelState) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(active: TabPush(side: 1, model: model), identity: TabPush(side: 0, model: model)),
            removal: .modifier(active: TabPush(side: -1, model: model), identity: TabPush(side: 0, model: model)))
    }
}

extension Tab {
    var symbol: String {
        switch self {
        case .home: return "house"
        case .music: return "music.note"
        case .timer: return "timer"
        case .clipboard: return "list.clipboard"
        case .agents: return "apple.terminal"
        case .inbox: return "bell"
        case .settings: return "gearshape"
        case .calendar: return "calendar"
        case .notes: return "note.text"
        case .mac: return "wrench.and.screwdriver"
        case .wellness: return "figure.mind.and.body"
        case .shelf: return "tray"
        }
    }

    /// Tooltip: the name and what the tab holds.
    var help: String {
        switch self {
        case .home: return "Home"
        case .music: return "Music: what\u{2019}s playing"
        case .timer: return "Timer: focus sessions, meetings and a countdown"
        case .clipboard: return "Clipboard history"
        case .agents: return "Agents: Claude Code sessions and usage"
        case .inbox: return "Inbox: notifications"
        case .settings: return "Settings"
        case .calendar: return "Calendar: your next events"
        case .notes: return "Notes: your Apple Notes"
        case .mac: return "Utilities: sound devices, disk space, caches and updates"
        case .wellness: return "Wellness: your day; swipe down for all numbers"
        case .shelf: return "Shelf: files kept at hand"
        }
    }

    var title: String {
        switch self {
        case .home: return "Home"
        case .music: return "Music"
        case .timer: return "Timer"
        case .clipboard: return "Clipboard"
        case .agents: return "Agents"
        case .inbox: return "Inbox"
        case .settings: return "Settings"
        case .calendar: return "Calendar"
        case .notes: return "Notes"
        case .mac: return "Utilities"
        case .wellness: return "Wellness"
        case .shelf: return "Shelf"
        }
    }
}

/// Icon-only tabs on both sides of the physical notch (direction B). Left:
/// the user's pages (`settings.tab_bar`) as many as fit, then the "more"
/// grid holding the rest. Right: up to three quick switches, then pin,
/// Inbox and Settings, which never move.
struct TabBar: View {
    @ObservedObject var model: PanelState
    let ear: CGFloat
    /// The selected tab's pill slides from tab to tab.
    @Namespace private var pill

    /// Beside a camera housing 6 pages fit with three switches (checked by
    /// `OverflowTests`); without one, or in Island, all of them.
    static func fits(hasNotch: Bool, island: Bool) -> Int {
        hasNotch && !island ? 6 : TabBarConfig.allPages.count
    }

    /// Pages whose feature is on, in the user's order, hidden ones included.
    static func pages(_ s: Settings?) -> [Tab] {
        (s?.tabBar ?? .default).pages.filter { t in
            switch t {
            case .calendar: return s?.calendar.enabled == true
            case .notes: return s?.notes.enabled == true
            case .mac: return s?.mac.enabled == true
            case .wellness: return s?.wellness.enabled == true
            case .shelf: return s?.shelf.enabled == true
            case .inbox, .settings: return false
            default: return true
            }
        }
    }

    /// Pages whose feature is off: listed dimmed in "more", opening their off page.
    static func off(_ s: Settings?) -> [Tab] {
        let on = pages(s)
        return (s?.tabBar ?? .default).pages.filter { !on.contains($0) && !right.contains($0) }
    }

    /// The pages in the bar itself.
    static func left(_ s: Settings?, fits: Int) -> [Tab] {
        let hidden = (s?.tabBar ?? .default).hidden
        return Array(pages(s).filter { !hidden.contains($0) }.prefix(fits))
    }

    /// The pages in the "more" menu: hidden ones and those that did not fit.
    static func more(_ s: Settings?, fits: Int) -> [Tab] {
        let bar = left(s, fits: fits)
        return pages(s).filter { !bar.contains($0) }
    }

    static let right: [Tab] = [.inbox, .settings]

    static func inset(_ ear: CGFloat) -> CGFloat { ear + NSpace.l + NSpace.xxs }

    private var settings: Settings? { model.view?.settings }
    private var fits: Int { Self.fits(hasNotch: model.hasNotch, island: model.layout.island) }

    var body: some View {
        let more = Self.more(settings, fits: fits)
        // xxs apart: each button's hit area reaches 1 pt past its pill (`barHitArea`).
        HStack(spacing: NSpace.xxs) {
            ForEach(Self.left(settings, fits: fits), id: \.self) { tabButton($0) }
            moreButton(more)
            // 12 pt each side of the camera.
            Spacer(minLength: model.layout.island || !model.hasNotch ? 0 : model.notch.width + NSpace.xxl)
            if model.homeEditing {
                // While Home is edited the switches and the pin give way to Layout, Add and Done
                // (beside a notch there is no room for all).
                Menu {
                    let now = HomeLayout.of(settings?.home.tiles ?? [])
                    ForEach(HomeLayout.allCases, id: \.self) { l in
                        Toggle(l.title, isOn: Binding(get: { now == l }, set: { _ in model.applyHomeLayout(l) }))
                            .disabled(l == .custom)
                    }
                    if model.homeUndo != nil {
                        Divider()
                        Button("Undo Layout") { model.undoHomeLayout() }
                    }
                } label: {
                    barIcon("rectangle.3.group", on: false)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Layout")
                .accessibilityLabel(Text(verbatim: "Layout"))
                barIcon("plus", on: model.homeCatalogue)
                    .wrapButton { model.homeCatalogue.toggle() }
                    .help("Add a tile")
                    .accessibilityLabel(Text(verbatim: "Add a tile"))
                TextPill(title: "Done", tint: NT.onAccent, background: NT.accent, weight: .semibold) { model.endHomeEdit() }
            } else {
                ForEach((settings?.tabBar ?? .default).toggles, id: \.self) { toggle($0) }
            }
            if !model.homeEditing { pinButton }
            ForEach(Self.right, id: \.self) { tabButton($0) }
        }
        // The first and last buttons start and end at the page content's
        // `ear + 14` edge (the owner's choice, Dec 2026).
        .padding(.horizontal, Self.inset(ear))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The strip itself (not its buttons) closes the panel on a click,
        // the counterpart of clicking the closed notch to open it.
        .contentShape(Rectangle())
        .onTapGesture { model.stripClicked() }
        .accessibilityAction(named: Text(verbatim: "Close panel")) { model.stripClicked() }
        .overlay(alignment: .topLeading) {
            if model.moreOpen {
                MoreMenu(model: model, pages: more)
                    .padding(.leading, Self.inset(ear))
                    .offset(y: NB.barButton + NSpace.s)
            }
        }
    }

    @ViewBuilder private func toggle(_ t: BarToggle) -> some View {
        switch t {
        case .keepAwake: keepAwakeButton
        case .focus: focusButton
        }
    }

    /// Accent while open, and while the page shown is one of its own.
    private func moreButton(_ more: [Tab]) -> some View {
        let here = more.contains(model.tab) || Self.off(settings).contains(model.tab)
        let lit = model.moreOpen || here
        return Button {
            withAnimation(NMotion.fast) { model.moreOpen.toggle() }
        } label: {
            Image(systemName: "square.grid.2x2")
                .glyph(NB.barGlyph).activeSymbol(lit)
                .foregroundStyle(lit ? NB.text1 : NB.text3)
                .frame(width: NB.barMoreWidth, height: NB.barButton)
                // The same pill as a selected tab: the accent alone said "open".
                .background(lit ? NB.control : Color.clear, in: squircle(NB.radiusButton))
                .controlHover(squircle(NB.radiusButton))
                .barHitArea(width: NB.barMoreWidth)
        }
        .buttonStyle(.plain)
        .help("More pages")
        .accessibilityLabel(Text(verbatim: "More pages"))
        .accessibilityValue(Text(verbatim: model.moreOpen ? "Open" : "Closed"))
    }

    /// Keeps the panel open when the pointer leaves; Esc or a click undoes it.
    private var pinButton: some View {
        let on = model.pinned
        return barIcon(on ? "pin.fill" : "pin", on: on)
            .wrapButton { model.togglePin() }
            .help(on ? "Unpin: close when the pointer leaves" : "Pin: keep the panel open")
            .accessibilityLabel(Text(verbatim: on ? "Unpin panel" : "Pin panel open"))
            .accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
    }

    /// Starts or pauses the focus session.
    private var focusButton: some View {
        let on = model.view?.pomodoro.runState == .running && model.view?.pomodoro.phase == .focus
        return FillingTomato(level: on ? 1 : 0, size: NB.barGlyph)
            .foregroundStyle(on ? NT.accentText : NB.text3)
            .frame(width: NB.barButton, height: NB.barButton)
            .background(on ? NB.control : Color.clear, in: squircle(NB.radiusButton))
            .controlHover(squircle(NB.radiusButton))
            .barHitArea(width: NB.barButton)
            .wrapButton { model.send(.pomodoroToggle) }
            .help(on ? "Pause the focus session" : "Start a focus session")
            .accessibilityLabel(Text(verbatim: "Focus"))
            .accessibilityValue(Text(verbatim: on ? "On" : "Off"))
            .accessibilityAddTraits(.isToggle)
    }

    /// A switch's icon: the accent on the control grey while on.
    private func barIcon(_ symbol: String, on: Bool) -> some View {
        Image(systemName: symbol)
            .glyph(NB.barGlyph)
            .foregroundStyle(on ? NT.accentText : NB.text3)
            .frame(width: NB.barButton, height: NB.barButton)
            .background(on ? NB.control : Color.clear, in: squircle(NB.radiusButton))
            .controlHover(squircle(NB.radiusButton))
            .barHitArea(width: NB.barButton)
    }

    private func badge(for tab: Tab) -> Int {
        switch tab {
        case .inbox: return model.view?.inbox.unread ?? 0
        case .agents: return model.view?.agents.pending.count ?? 0
        default: return 0
        }
    }

    /// Filled and in the accent while on; the tooltip says for how long.
    @ViewBuilder private var keepAwakeButton: some View {
        let c = model.view?.caffeine
        let on = c.map { $0.mode != .off && $0.mode != .unknown } ?? false
        let lid = c?.lid == .on
        if on, let until = c?.untilMs {
            // Minutes are enough for a tooltip, so this redraws twice a minute.
            EverySecond(interval: 30) { now in
                keepAwakeButton(on: true, help: KeepAwakeText.help(on: true, untilMs: until, nowMs: now, lid: lid))
            }
        } else {
            keepAwakeButton(on: on, help: KeepAwakeText.help(on: on, untilMs: nil, nowMs: 0, lid: lid))
        }
    }

    private func keepAwakeButton(on: Bool, help: String) -> some View {
        barIcon(on ? "cup.and.heat.waves.fill" : "cup.and.heat.waves", on: on)
            .wrapButton { model.send(.caffeineToggle) }
            .help(help)
            .accessibilityLabel(Text(verbatim: "Keep the Mac awake"))
            .accessibilityValue(Text(verbatim: on ? "On" : "Off"))
            .accessibilityAddTraits(.isToggle)
    }

    private func tabButton(_ t: Tab) -> some View {
        let selected = model.tab == t
        let count = badge(for: t)
        return Button {
            model.selectTab(t)
        } label: {
            Image(systemName: t.symbol).glyph(NB.barGlyph).activeSymbol(selected)
                .foregroundStyle(selected ? NB.text1 : NB.text3)
                .frame(width: NB.barButton, height: NB.barButton)
                .background {
                    if selected {
                        squircle(NB.radiusButton).fill(NB.control).matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(verbatim: count > 9 ? "9+" : "\(count)")
                            .font(NType.badge.font)
                            .foregroundStyle(NT.onAccent)
                            .padding(.horizontal, 3.5)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(NT.accent, in: Capsule())
                            .offset(x: 3, y: -2)
                    }
                }
                .controlHover(squircle(NB.radiusButton))
                .barHitArea(width: NB.barButton)
        }
        .buttonStyle(.plain)
        .help(t.help)
        .accessibilityLabel(Text(verbatim: count > 0 ? "\(t.title), \(count)" : t.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    /// A bar button takes clicks 28 pt square, 1 pt past its 26 pt pill,
    /// with the bar's spacing 2 pt less, so nothing moves.
    fileprivate func barHitArea(width: CGFloat) -> some View {
        frame(width: width + NSpace.xxs, height: NB.barButton + NSpace.xxs).contentShape(Rectangle())
    }

    /// The view as a plain button's label.
    fileprivate func wrapButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { self }.buttonStyle(.plain)
    }
}

/// The tab bar's "more" popover: the pages not in the bar, two to a row,
/// then Edit tab bar. Opening one does not give it a place in the bar.
struct MoreMenu: View {
    @ObservedObject var model: PanelState
    let pages: [Tab]

    var body: some View {
        let off = TabBar.off(model.view?.settings)
        let all = pages + off
        let cols = Self.columns(all.count)
        VStack(alignment: .leading, spacing: NSpace.xs) {
            Text(verbatim: "More pages").nfont(.captionStrong).foregroundStyle(NB.text3)
                .padding(.horizontal, NSpace.m).padding(.top, NSpace.xs)
                .accessibilityAddTraits(.isHeader)
            if !all.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: 0), count: cols), spacing: 0) {
                    ForEach(all, id: \.self) { t in
                        row(t.symbol, t.title, selected: model.tab == t, off: off.contains(t)) {
                            model.moreOpen = false
                            model.selectTab(t)
                        }
                    }
                }
                Hairline()
            }
            HStack(spacing: 0) {
                row("square.grid.3x2", "Edit Home", selected: model.homeEditing, secondary: true) { model.editHome() }
                row("slider.horizontal.3", "Edit tab bar", selected: false, secondary: true) {
                    model.moreOpen = false
                    model.openSettings(.look)
                }
            }
            .frame(width: Self.cell * 2, alignment: .leading)
        }
        // Its own width: the hairline would otherwise stretch it across the panel.
        .frame(width: Self.cell * CGFloat(max(cols, 2)), alignment: .leading)
        .padding(NSpace.s)
        .tileBackground(squircle(NB.radiusPopover))
        .overlay(squircle(NB.radiusPopover).strokeBorder(NB.border))
        .shadow(color: NB.popoverShadow, radius: NB.popoverShadowRadius, y: NSpace.xs)
    }

    static let cell: CGFloat = 132

    /// Two to a row, three when that leaves no page alone on its row (3, 9).
    static func columns(_ n: Int) -> Int { n % 2 == 1 && n % 3 == 0 ? 3 : 2 }

    private func row(
        _ symbol: String, _ title: String, selected: Bool, off: Bool = false, secondary: Bool = false,
        _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: NSpace.m) {
                Image(systemName: symbol).glyph(NB.barGlyph).foregroundStyle(NB.text3).frame(width: NB.barGlyph + NSpace.xs)
                Text(verbatim: title).nfont(.bodyMedium).foregroundStyle(secondary ? NB.text2 : NB.text1).lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").glyph(NGlyph.small).foregroundStyle(NB.text2).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, NSpace.m)
            .frame(height: NB.menuRow)
            .background(selected ? NB.control : Color.clear, in: squircle(NB.radiusButton))
            .contentShape(squircle(NB.radiusButton))
            .controlHover(squircle(NB.radiusButton))
        }
        .buttonStyle(.plain)
        // A page whose feature is off opens its Turn on page; drawn like the rest
        // (grey read as disabled), the tooltip and VoiceOver say so.
        .help(off ? "\(title) is off: open to turn it on" : title)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: off ? "Off" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The share of the working day gone, redrawn only when the whole percent
/// changes (about every 5 minutes for an 8-hour day). The core sends the
/// end as `ends_at_ms` and the length as `total_secs`.
struct DayPercent: View {
    let compact: CompactView
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.dayIcons) private var icons

    var body: some View {
        if let end = compact.endsAtMs, let total = compact.totalSecs {
            let start = end - total * 1000
            if snapshot {
                label(start: start, end: end, now: clock.ms())
            } else {
                TimelineView(DaySchedule(startMs: start, endMs: end)) { _ in
                    // The clock, not the entry's date: a boundary converted
                    // to a Date and back can land a millisecond early.
                    label(start: start, end: end, now: clock.ms())
                }
            }
        } else {
            VText(compact.value).font(NType.body.font).monospacedDigit().foregroundStyle(color).lineLimit(1)
        }
    }

    /// Green with the plant, the same all day: it grows, it never warns.
    private var color: Color { icons == .tree ? NT.grow : NT.text1 }

    private func label(start: Int, end: Int, now: Int) -> some View {
        let p = Format.dayPercent(startMs: start, endMs: end, nowMs: now)
        // Regular weight, and no colour that changes: a reading, not a deadline.
        return VText(Format.dayProgress(p)).font(NType.body.font).monospacedDigit().foregroundStyle(color).lineLimit(1)
    }
}

/// One entry each time the whole day percent changes.
struct DaySchedule: TimelineSchedule {
    let startMs: Int
    let endMs: Int

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let (s, e) = (startMs, endMs)
        return AnySequence(
            sequence(first: startDate) { date in
                let now = NotchClock().ms(date)
                let next = Format.nextDayPercentMs(startMs: s, endMs: e, nowMs: now)
                return date.addingTimeInterval(Double(next - now) / 1000)
            })
    }
}

/// Now, then each of `timesMs` still to come. Not `.explicit` with every
/// time: once the day had ended all of them were past, and SwiftUI redrew
/// the closed notch over and over (about 3 % CPU every evening).
struct ChangeSchedule: TimelineSchedule {
    let timesMs: [Int]

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> [Date] {
        let later = timesMs.map { Date(timeIntervalSince1970: Double($0 + 1) / 1000) }
            .filter { $0 > startDate }
            .sorted()
        return [startDate] + later
    }
}

/// The sun or moon for the time of day, or the growing plant, redrawn
/// only at the times it changes.
struct DayIcon: View {
    let compact: CompactView
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.dayIcons) private var icons
    @Environment(\.dayMotion) private var motion

    var body: some View {
        if let end = compact.endsAtMs, let total = compact.totalSecs {
            let start = end - total * 1000
            if snapshot {
                glyph(start, end)
            } else {
                let changes =
                    icons == .tree
                    ? Format.growthStageChanges(startMs: start, endMs: end)
                    : Format.daySymbolChanges(startMs: start, endMs: end)
                TimelineView(ChangeSchedule(timesMs: changes)) { _ in
                    glyph(start, end)
                }
            }
        } else {
            DayGlyph(icons: icons, startMs: 1, endMs: 2, nowMs: 1, symbolFont: font, plantSize: plant, color: color)
        }
    }

    private func glyph(_ start: Int, _ end: Int) -> some View {
        DayGlyph(
            icons: icons, startMs: start, endMs: end, nowMs: clock.ms(),
            symbolFont: font, plantSize: plant, color: color, motion: motion && !snapshot)
    }

    private var font: Font { .system(size: NGlyph.wing, weight: .semibold) }
    private var plant: CGFloat { 15 }
    private var color: Color { icons == .tree ? NT.grow : NT.text1 }
}
