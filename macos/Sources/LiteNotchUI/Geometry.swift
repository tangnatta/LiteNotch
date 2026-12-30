import AppKit
import CoreGraphics
import Foundation

/// How much of the notch is showing.
public enum NotchMode: Equatable {
    case closed
    /// A single-row banner below the notch.
    case toast
    case expanded
}

public enum NotchPresentation {
    public static let hoverDelay: TimeInterval = 0.15
    public static let collapseDelay: TimeInterval = 0.4

    /// Pending approvals force the full panel open. A banner alone only grows
    /// the shape into a toast, unless the user already opened the panel.
    public static func mode(expanded: Bool, view: ViewModel?) -> NotchMode {
        if expanded { return .expanded }
        guard let view else { return .closed }
        if !view.agents.pending.isEmpty { return .expanded }
        if view.inbox.banner != nil { return .toast }
        return .closed
    }
}

/// Pure layout math in AppKit screen coordinates (origin bottom-left).
public enum NotchGeometry {
    public static let fallbackSize = CGSize(width: 190, height: 32)
    /// Concave "ear" radius at the top corners, closed and open.
    public static let closedEar: CGFloat = 6
    public static let expandedEar: CGFloat = 10
    public static let closedBottomRadius: CGFloat = 10
    public static let toastBottomRadius: CGFloat = 22
    public static let expandedBottomRadius: CGFloat = 28
    /// 646 wide (600, then 630): six pages beside a camera notch with the bar
    /// lined up with the page content (`ear + 14`) and 12 pt each side of
    /// the camera (645 needed, even so it centres on whole points; Dec 2026).
    public static let expandedSize = CGSize(width: 646, height: 280)
    /// Island where there is no camera to make room for: 552 pt of page.
    public static let islandWidth: CGFloat = 600
    public static let toastWidth: CGFloat = 400
    public static let toastExtraHeight: CGFloat = 44
    /// Slack around the largest state so spring overshoot is never clipped.
    public static let panelMargin: CGFloat = 24
    /// The shrunk closed notch on a screen without a notch
    /// (`appearance.shrink`): a thin strip flush with the top edge, only
    /// there to show where the notch is.
    public static let minimizedSize = CGSize(width: 120, height: 8)
    public static let minimizedEar: CGFloat = 4
    public static let minimizedBottomRadius: CGFloat = 4

    /// The notch rectangle, or a centred pill when the screen has no notch.
    public static func notchRect(
        screenFrame: CGRect, safeAreaTop: CGFloat,
        leftAux: CGRect?, rightAux: CGRect?
    ) -> CGRect {
        // Only the widths of the side areas are used, so the result does not
        // depend on which coordinate space AppKit reports them in.
        if safeAreaTop > 0, let l = leftAux, let r = rightAux {
            let width = screenFrame.width - l.width - r.width
            if width > 0 {
                return CGRect(
                    x: screenFrame.midX - width / 2, y: screenFrame.maxY - safeAreaTop,
                    width: width, height: safeAreaTop)
            }
        }
        let s = fallbackSize
        return CGRect(
            x: screenFrame.midX - s.width / 2, y: screenFrame.maxY - s.height,
            width: s.width, height: s.height)
    }

    /// Width of one wing beside the notch for an activity. Wings are
    /// symmetric so the notch stays centred in the shape.
    public static func wingWidth(for compact: CompactView) -> CGFloat {
        let icon: CGFloat = 40
        let value: CGFloat
        switch compact.peek {
        // Room for the scrolling title.
        case .trackChanged: return 130
        // `4:59 left`.
        case .timeWarning: return 82
        // A symbol on one side, the scrolling line on the other. The eye
        // break's short line takes the `.nudge` width below.
        case .move, .quote, .stillWorking, .eyeBreak, .battery, .sound, .thermal: return 130
        case .level: return 12 + levelWidth + peekNotchGap
        case .unknown, nil: break
        }
        switch compact.kind {
        case .idle, .unknown: return 0
        case .nudge: value = textWidth(compact.value) + 18
        case .pomodoro: value = 62
        case .caffeine: value = 62
        case .mic, .camera: value = compact.cameraToo ? micCameraWidth + 18 : 0
        // `+12:34` over time, or `Paused`.
        case .meeting: value = 66
        case .timer: value = 62
        case .calendar: value = 62
        // Icon and `−125%` side by side on the left.
        case .day, .body: value = 78
        // A ring and `100%` on each side.
        case .usage: value = 64
        case .approval:
            let extra: CGFloat = compact.count > 1 ? 22 : 0
            value = textWidth(compact.value) + extra + 18
        // Artwork on one side, equaliser on the other; no text, like the
        // iPhone island.
        case .media: value = icon
        case .banner:
            value = textWidth(compact.title) + 18
        case .agent:
            value = textWidth(compact.title) + 18
        }
        return min(max(icon, value), 130)
    }

    private static func textWidth(_ s: String, chars: Int = 18) -> CGFloat {
        CGFloat(min(s.count, chars)) * 6.4
    }

    public static func closedSize(notch: CGSize, wing: CGFloat) -> CGSize {
        CGSize(width: notch.width + 2 * closedEar + 2 * wing, height: notch.height)
    }

    public static func toastSize(notch: CGSize) -> CGSize {
        CGSize(width: max(toastWidth, notch.width + 2 * closedEar), height: notch.height + toastExtraHeight)
    }

    public static func size(for mode: NotchMode, compact: CompactView?, notch: CGSize) -> CGSize {
        switch mode {
        case .closed:
            return closedSize(notch: notch, wing: compact.map(wingWidth(for:)) ?? 0)
        case .toast: return toastSize(notch: notch)
        case .expanded: return expandedSize
        }
    }

    /// The window frame: large enough for the biggest state, centred on the
    /// notch and flush with the top of the screen. The extra `notch.height`
    /// leaves room for the island panel, which starts below the menu bar.
    public static func panelFrame(screenFrame: CGRect, notch: CGRect) -> CGRect {
        let w = expandedSize.width + 2 * panelMargin
        let h = notch.height + expandedSize.height + panelMargin
        return CGRect(x: notch.midX - w / 2, y: screenFrame.maxY - h, width: w, height: h)
    }

    /// Where the shape sits inside a view of `bounds`: centred, top-aligned.
    public static func shapeRect(in bounds: CGSize, shape: CGSize, flipped: Bool) -> CGRect {
        CGRect(
            x: (bounds.width - shape.width) / 2,
            y: flipped ? 0 : bounds.height - shape.height,
            width: shape.width, height: shape.height)
    }
}

// MARK: - Island style

extension NotchGeometry {
    /// Space between the top of the screen and the island capsule. At the
    /// bottom the capsule ends this far inside the menu bar, or this far
    /// past a camera housing (`NotchLayout.capsuleBottom`).
    public static let islandMargin: CGFloat = 3
    /// Width between the wings on a screen without a notch: nothing to step
    /// around, so only a little room between the two sides.
    public static let islandCenterWidth: CGFloat = 50
    /// Gap between the bottom of the menu bar and the island panel, so
    /// the panel reads as island rather than hanging from the bar.
    public static let islandPanelDrop: CGFloat = 6
    /// Space between an island wing's content and the capsule's round end.
    public static let islandWingPadding: CGFloat = 7
    /// Height of the island panel's tab bar (it no longer shares a row
    /// with the notch), with `islandHeaderTop` of it above the icons.
    public static let islandHeaderHeight: CGFloat = 32 + islandHeaderTop
    /// Room above the island panel's tab bar: flush with the top edge the
    /// icons looked cramped against the rounded corner (Dec 2026).
    public static let islandHeaderTop: CGFloat = 8

    /// Width of one island wing: narrower than the attached ones.
    public static func islandWingWidth(for compact: CompactView) -> CGFloat {
        let icon: CGFloat = 30
        let value: CGFloat
        switch compact.peek {
        case .trackChanged: return 80
        // `10:00 left` with the capsule's padding.
        case .timeWarning: return 72
        case .move, .quote, .stillWorking, .eyeBreak, .battery, .sound, .thermal: return 80
        case .level: return islandWingPadding + levelWidth + peekNotchGap
        case .unknown, nil: break
        }
        switch compact.kind {
        case .idle, .unknown: return 0
        case .nudge: value = textWidth(compact.value) + 12
        // `24:59` in 12 pt semibold digits is about 36 pt.
        case .pomodoro, .caffeine, .timer, .calendar: value = 46
        case .mic, .camera: value = compact.cameraToo ? micCameraWidth + 12 : 0
        // Icon and `−125%` side by side on the left.
        case .day, .body: value = 72
        case .usage: value = 59
        // `+12:34` over time, or `Paused`.
        case .meeting: value = 52
        case .approval:
            let extra: CGFloat = compact.count > 1 ? 20 : 0
            value = textWidth(compact.value) + extra + 12
        case .media: value = icon
        case .banner, .agent:
            value = textWidth(compact.title) + 12
        }
        return min(max(icon, value), 80)
    }
}

/// What the closed notch shows: up to two running activities and the dot
/// that says an agent is waiting.
public struct ClosedContent: Equatable {
    public var primary: CompactView?
    public var secondary: CompactView?
    public var waiting: Bool
    /// Drawn as a badge in place of the dot, only without a camera notch; 0 or 1 draws none.
    public var waitingCount: Int

    public init(primary: CompactView?, secondary: CompactView? = nil, waiting: Bool = false, waitingCount: Int = 0) {
        let shown = primary.flatMap { $0.kind == .idle || $0.kind == .unknown ? nil : $0 }
        self.primary = shown
        // A second activity needs a first one beside it.
        self.secondary = shown == nil ? nil : secondary
        self.waiting = waiting
        self.waitingCount = waiting && waitingCount > 1 ? waitingCount : 0
    }

    public init(view: ViewModel?) {
        self.init(
            primary: view?.compact, secondary: view?.compactSecondary, waiting: view?.waiting ?? false,
            waitingCount: view?.waitingCount ?? 0)
    }

    /// Nothing to draw: the bare notch.
    public var isEmpty: Bool { primary == nil && !waiting }
}

extension NotchGeometry {
    /// The waiting dot and the space before it.
    public static let waitingDot: CGFloat = 6
    public static let waitingDotSpace: CGFloat = 11
    /// Width of each wing when the dot is all there is to show beside a
    /// notch. The camera housing is a little wider than the notch macOS
    /// reports and its corners are round, so the dot needs clear space
    /// between it and the housing as well as its padding at the outer end.
    public static let loneDotWing: CGFloat = 34
    /// How much wider the count badge is than the dot it replaces.
    public static func waitingCountWidth(_ count: Int) -> CGFloat {
        count > 1 ? badgeWidth(count) - waitingDot : 0
    }
    /// Space between an icon and its value when two activities share the notch.
    public static let pairGap: CGFloat = 5
    /// The microphone and camera glyphs side by side, one activity's icon.
    public static let micCameraWidth: CGFloat = 32

    /// Room for one activity's icon when two share the notch.
    static func pairIconWidth(_ c: CompactView, island: Bool) -> CGFloat {
        // A point spare: the drawn row rounds up to whole points.
        if c.cameraToo { return micCameraWidth + 1 }
        // `video.fill` is wider than the island's 16 pt symbol slot.
        if island { return c.kind == .camera || c.kind == .mic ? 19 : 16 }
        return 18
    }

    /// Width of the value drawn after the icon when two activities share
    /// the notch; 0 when only the icon is drawn.
    public static func pairValueWidth(_ c: CompactView) -> CGFloat {
        switch c.kind {
        // `24:59` in 12 pt semibold digits is about 36 pt.
        case .pomodoro, .timer, .calendar: return 38
        case .day, .body: return 44
        // Never shares the notch.
        case .usage: return 0
        // `+12:34` over time; a pause mark when paused.
        case .meeting: return c.endsAtMs != nil ? 46 : 12
        case .caffeine: return c.endsAtMs != nil ? 38 : 0
        case .mic, .camera: return 0
        case .media: return 18
        case .agent: return c.count > 1 ? 12 : 0
        // A peek (a nudge too) always has the notch to itself.
        case .idle, .approval, .banner, .nudge, .unknown: return 0
        }
    }

    /// Width of one wing for what the closed notch shows. With one activity
    /// this is the width it always had; the dot adds a little.
    public static func wingWidth(for content: ClosedContent, island: Bool) -> CGFloat {
        let dot = content.waiting ? waitingDotSpace : 0
        guard let first = content.primary else { return content.waiting ? (island ? 16 : loneDotWing) : 0 }
        guard let second = content.secondary else {
            return (island ? islandWingWidth(for: first) : wingWidth(for: first)) + dot
        }
        let pad: CGFloat = island ? islandWingPadding : 12
        func slot(_ c: CompactView) -> CGFloat {
            let value = pairValueWidth(c)
            return pad + pairIconWidth(c, island: island) + (value > 0 ? pairGap + value : 0) + 4
        }
        return min(max(slot(first), slot(second) + dot), island ? 90 : 104)
    }

    // MARK: A peek beside a notch: each side as wide as its own content

    /// Widest the text side of a peek may grow beside a notch; past it the
    /// line scrolls. The icon side stays narrow, so even at this width the
    /// shape is no wider than the symmetric 130 + 130 it replaced.
    public static let peekTextMax: CGFloat = 170
    public static let islandPeekTextMax: CGFloat = 110
    /// Space between a peek's content and the camera housing.
    public static let peekNotchGap: CGFloat = 8

    /// `10:00 left` in the time-left peek's monospaced-digit font.
    static let timeLeftWidth: CGFloat = ceil(
        NSAttributedString(
            string: "00:00 left",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NType.wing.size, weight: .semibold)]
        ).size().width)

    /// The level peek's bar (volume, brightness), and the room for `100%`
    /// after it, so the shape keeps its size as the level changes.
    public static let levelBar: CGFloat = 48
    public static let levelBarHeight: CGFloat = 4
    /// Room for the widest level symbol (`speaker.wave.3.fill`), so the icon
    /// side does not change with the level.
    public static let levelIcon: CGFloat = 20
    static let levelPercentWidth: CGFloat = ceil(
        NSAttributedString(
            string: "100%",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NType.emphasis.size, weight: .semibold)]
        ).size().width)

    /// The bar, the gap and `100%`.
    public static let levelWidth: CGFloat = levelBar + pairGap + levelPercentWidth

    /// Width of a line in the font the scrolling peek text is drawn in.
    static func peekTextWidth(_ s: String) -> CGFloat {
        ceil(NSAttributedString(string: s, attributes: [.font: MarqueeNSView.font]).size().width)
    }

    /// The text a peek shows on its right side (as `ClosedActivityView` draws it).
    static func peekText(_ c: CompactView) -> String {
        if c.peek == .trackChanged, c.kind == .media {
            return c.value.isEmpty ? c.title : "\(c.title) — \(c.value)"
        }
        return c.value
    }

    /// Left (icon) and right (text) wing of a peek beside a hardware notch,
    /// each fitted to its own content: a short line ("Relax") makes a small
    /// shape, and the song's artwork no longer sits in a wing as wide as its
    /// title. The waiting dot, when on, follows the text on the right. Nil for
    /// anything that is not a peek.
    public static func peekWings(for c: CompactView, island: Bool, waiting: Bool = false) -> (
        left: CGFloat, right: CGFloat
    )? {
        guard let peek = c.peek, peek != .unknown else { return nil }
        let pad = island ? islandWingPadding : 12
        let icon: CGFloat
        switch peek {
        case .eyeBreak: icon = BlinkingFaceNSView.size.width
        case .trackChanged where c.kind == .media: icon = 20
        // Glyphs wider than the symbol slot: beside the island's 7 pt
        // padding they came that much closer to the camera.
        case .battery where island: icon = 20
        case .stillWorking where island: icon = 18
        case .level: icon = levelIcon
        default: icon = 16
        }
        let left = pad + icon + peekNotchGap
        let dot = waiting ? waitingDotSpace : 0
        if peek == .level {
            return (left, max(left, peekNotchGap + levelWidth + pad + dot))
        }
        if peek == .timeWarning {
            // `10:00 left` changes every second: sized for the widest it
            // gets, so the shape does not twitch as the digits change.
            return (left, peekNotchGap + timeLeftWidth + pad + dot)
        }
        let cap = island ? islandPeekTextMax : peekTextMax
        let right = min(peekNotchGap + peekTextWidth(peekText(c)) + 2 + pad, cap) + dot
        return (left, max(left, right))
    }

    // MARK: One row, on a screen without a notch

    /// Room for the icon (or artwork) at the start of a row, and the gap after it.
    public static let rowIcon: CGFloat = 20
    public static let rowGap: CGFloat = 8
    /// Space between two activities sharing a row.
    public static let rowPairSpace: CGFloat = 14
    public static let maxRowWidth: CGFloat = 340
    /// Widest a peek's line may be in a row; past it the line scrolls.
    public static let rowPeekTextMax: CGFloat = 200

    /// Width of one activity's value when it has the row to itself; text
    /// gets the room both wings and the gap had.
    static func rowValueWidth(_ c: CompactView) -> CGFloat {
        switch c.peek {
        // `10:00 left`.
        case .timeWarning: return 66
        case .level: return levelWidth
        // A line that scrolls past 200, as wide as it is below that, so
        // "Blink" does not sit in a row made for a song title.
        case .trackChanged, .move, .quote, .stillWorking, .eyeBreak, .battery, .sound, .thermal:
            return min(peekTextWidth(peekText(c)) + 2, rowPeekTextMax)
        case .unknown, nil: break
        }
        switch c.kind {
        case .idle, .unknown: return 0
        // `1:24:59` in semibold digits.
        case .pomodoro, .caffeine, .timer, .calendar: return 48
        case .mic, .camera: return 0
        case .day, .body: return 50
        case .usage: return 84
        case .meeting: return 54
        case .media: return 24
        // Measured: an estimate per letter left the Island row ~4 pt short.
        case .approval:
            let name = min(measuredWidth(c.value, .emphasis), approvalNameMax)
            return name + (c.count > 1 ? 5 + badgeWidth(c.count) : 0)
        case .banner, .agent: return textWidth(c.title, chars: 32)
        case .nudge: return textWidth(c.value, chars: 32)
        }
    }

    /// Width of `s` in the semibold, monospaced-digit cut of a type role.
    static func measuredWidth(_ s: String, _ type: NType, weight: NSFont.Weight = .semibold) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: type.size, weight: weight)
        return ceil(NSAttributedString(string: s, attributes: [.font: font]).size().width)
    }

    /// Widest a tool's name is in a row (32 estimated characters); past it
    /// the name is cut with an ellipsis. MCP names have no length limit.
    static let approvalNameMax: CGFloat = 32 * 6.4

    /// The smallest a count badge (`CountBadge`) is across.
    static let countBadgeMin: CGFloat = 15

    static func badgeWidth(_ count: Int) -> CGFloat {
        max(countBadgeMin, measuredWidth("\(count)", .badge, weight: .bold))
    }

    /// Without a notch there is no camera to keep clear: what the closed
    /// notch shows as one row (padding at both ends included). One activity
    /// is its icon, then its value through the middle; two sit side by side,
    /// each as icon and time, as they would around a notch. 0 when empty.
    public static func rowWidth(for content: ClosedContent, island: Bool) -> CGFloat {
        guard let first = content.primary else { return 0 }
        let edge: CGFloat = island ? islandWingPadding : 12
        let dot = content.waiting ? waitingDotSpace + waitingCountWidth(content.waitingCount) : 0
        let inner: CGFloat
        if let second = content.secondary {
            func slot(_ c: CompactView) -> CGFloat {
                let value = pairValueWidth(c)
                return pairIconWidth(c, island: island) + (value > 0 ? pairGap + value : 0)
            }
            inner = slot(first) + rowPairSpace + slot(second)
        } else {
            // The eye break's face and the mic-and-camera pair are wider than a symbol.
            var icon = first.cameraToo ? micCameraWidth : rowIcon
            if first.peek == .eyeBreak { icon = max(rowIcon, BlinkingFaceNSView.size.width) }
            inner = icon + rowGap + rowValueWidth(first)
        }
        return min(2 * edge + inner + dot, maxRowWidth)
    }
}

/// Where each state sits for one panel, in either style. Pure: everything
/// it needs about the screen comes in as values.
public struct NotchLayout: Equatable {
    public var style: NotchStyle
    /// The hardware notch, or the `fallbackSize` stand-in.
    public var notch: CGSize
    public var hasNotch: Bool
    /// Height of the menu bar; 0 when it is hidden or unknown.
    public var menuBarHeight: CGFloat
    /// Closed and shrunk to the thin strip, in either style. Never set with
    /// a hardware notch, which the shape has to cover.
    public var minimized: Bool

    public init(
        style: NotchStyle, notch: CGSize, hasNotch: Bool = true, menuBarHeight: CGFloat = 0,
        minimized: Bool = false
    ) {
        self.style = style
        self.notch = notch
        self.hasNotch = hasNotch
        self.menuBarHeight = menuBarHeight
        self.minimized = minimized
    }

    /// No camera housing to keep clear: the closed notch is one row, with no
    /// gap in the middle.
    public var oneRow: Bool { !hasNotch }

    /// Whether the closed notch is shrunk for `shrink`. When empty: nothing
    /// to show and no waiting dot. Always: everything but a peek, which is
    /// the point of a peek.
    ///
    /// Around a hardware notch only Always means anything: with nothing to
    /// show the shape already is the bare notch, and a strip thinner than
    /// the camera housing could not be found with the pointer. There, the
    /// shrunk shape is the bare notch with nothing beside it.
    public static func shrinks(_ shrink: ShrinkChoice, content: ClosedContent, peek: Bool, hasNotch: Bool) -> Bool {
        switch shrink {
        case .whenEmpty: return !hasNotch && content.isEmpty
        // The usage gauges (shown only with "Limits in the notch" on) are
        // asked for like a peek: the user turned them on to see them.
        case .always: return !peek && content.primary?.kind != .usage
        case .off, .unknown: return false
        }
    }

    public var island: Bool { style == .island }

    /// The band the island capsule sits in: the notch, which on those
    /// Macs is as tall as the menu bar, or the menu bar itself.
    public var bar: CGFloat {
        if hasNotch { return notch.height }
        return menuBarHeight > 0 ? menuBarHeight : NotchGeometry.fallbackSize.height
    }

    /// Height of the closed attached shape: the notch, or without one the
    /// measured menu bar, so it ends where the menu bar does (a fixed 32 pt
    /// hung 8 pt below a 24 pt menu bar).
    public var closedHeight: CGFloat { hasNotch ? notch.height : bar }

    /// Room between the wings.
    public var centerWidth: CGFloat {
        island && !hasNotch ? NotchGeometry.islandCenterWidth : notch.width
    }

    /// Where the closed island capsule ends. Beside a camera housing it
    /// reaches `islandMargin` past it, or the housing showed below the
    /// capsule; elsewhere it stays that far inside the menu bar.
    public var capsuleBottom: CGFloat { hasNotch ? bar + NotchGeometry.islandMargin : bar - NotchGeometry.islandMargin }

    /// Height of the closed island capsule.
    public var capsuleHeight: CGFloat { max(0, capsuleBottom - NotchGeometry.islandMargin) }

    /// The island's artwork, nested in the capsule's round end: the same
    /// space beside it as above and below.
    public var artworkSize: CGFloat { min(20, capsuleHeight - 4) }
    public var artworkInset: CGFloat { (capsuleHeight - artworkSize) / 2 }

    public func wingWidth(for compact: CompactView) -> CGFloat {
        island ? NotchGeometry.islandWingWidth(for: compact) : NotchGeometry.wingWidth(for: compact)
    }

    public func wingWidth(for content: ClosedContent) -> CGFloat {
        NotchGeometry.wingWidth(for: content, island: island)
    }

    /// Left and right wing beside the notch. Equal, except for a peek on its
    /// own beside a hardware notch, where each side fits its content
    /// (`NotchGeometry.peekWings`) and the shape is shifted (`shift`) so the
    /// camera housing stays between them.
    public func wings(for content: ClosedContent) -> (left: CGFloat, right: CGFloat) {
        // Beside a camera the island's artwork stands further in than other
        // icons do (the capsule is taller than the notch), so music needs
        // that much more room on its side.
        let artworkGrowth = island && hasNotch ? max(0, artworkInset - NotchGeometry.islandWingPadding) : 0
        if hasNotch, !minimized, content.secondary == nil, let p = content.primary,
            var w = NotchGeometry.peekWings(for: p, island: island, waiting: content.waiting)
        {
            if p.peek == .trackChanged, p.kind == .media { w.left += artworkGrowth }
            return w
        }
        if let e = mediaEdge, content.secondary == nil, let p = content.primary, p.kind == .media, p.peek == nil {
            // Artwork and equaliser as far from the outer ends as the
            // artwork is from the bottom, and 8 pt from the camera.
            let w = e + 20 + 8 + (content.waiting ? NotchGeometry.waitingDotSpace : 0)
            return (w, w)
        }
        if hasNotch, !minimized, let p = content.primary {
            let pad: CGFloat = island ? NotchGeometry.islandWingPadding : 12
            if let s = content.secondary {
                let dot = content.waiting ? NotchGeometry.waitingDotSpace : 0
                // Two side by side: each side as wide as its own activity, so
                // an icon alone (an agent) is not given the room of `−125%`.
                let cap: CGFloat = island ? 90 : 104
                func slot(_ c: CompactView) -> CGFloat {
                    let value = NotchGeometry.pairValueWidth(c)
                    return pad + NotchGeometry.pairIconWidth(c, island: island) + (value > 0 ? NotchGeometry.pairGap + value : 0) + 4
                }
                var left = slot(p)
                // Its artwork in place of the padding and the symbol slot.
                if island, p.kind == .media {
                    left += artworkInset - pad + artworkSize - NotchGeometry.pairIconWidth(p, island: true)
                }
                return (min(left, cap), min(slot(s) + dot, cap))
            }
            if [.day, .body].contains(p.kind), p.peek == nil {
                // Icon and percent both on the left: the right side only
                // closes the shape (and holds the dot).
                let left = island ? NotchGeometry.islandWingWidth(for: p) : NotchGeometry.wingWidth(for: p)
                return (left, pad + (content.waiting ? NotchGeometry.waitingDot : 0))
            }
        }
        var w = wingWidth(for: content)
        if island, hasNotch, !minimized, content.primary?.kind == .media, content.secondary == nil {
            let dot = content.waiting ? NotchGeometry.waitingDotSpace : 0
            w = max(w, artworkInset + artworkSize + NotchGeometry.islandWingPadding + dot)
        }
        // The dot alone on a screen without a notch: both sides grow, so the
        // shape stays centred.
        if oneRow, content.primary == nil { w += NotchGeometry.waitingCountWidth(content.waitingCount) }
        return (w, w)
    }

    /// Attached beside a hardware notch: the space between the artwork and
    /// the shape's outer ends, the same as below the artwork (12 pt there
    /// read as wider than the 6 pt beneath). Nil elsewhere: the island nests
    /// the artwork in its round end, and one row keeps its padding.
    public var mediaEdge: CGFloat? {
        guard hasNotch, !island, !minimized else { return nil }
        return max(4, ((notch.height - 20) / 2).rounded())
    }

    /// How far right of the notch's centre the shape's centre sits (0 unless
    /// the wings differ, which only a closed peek's do).
    public func shift(for mode: NotchMode, content: ClosedContent) -> CGFloat {
        guard mode == .closed else { return 0 }
        let w = wings(for: content)
        return (w.right - w.left) / 2
    }

    /// Size of the area the shape takes for what the closed notch shows
    /// (the other modes do not depend on it).
    public func size(for mode: NotchMode, content: ClosedContent) -> CGSize {
        guard mode == .closed else { return size(for: mode, compact: content.primary) }
        if minimized {
            // A strip where there is no notch; the bare notch where there is.
            guard hasNotch else { return NotchGeometry.minimizedSize }
            return island
                ? CGSize(width: centerWidth, height: top(for: .closed) + capsuleHeight)
                : NotchGeometry.closedSize(notch: notch, wing: 0)
        }
        if oneRow && content.primary != nil {
            // Never narrower than the idle shape, so something showing never
            // makes it smaller.
            let row = NotchGeometry.rowWidth(for: content, island: island)
            if island {
                return CGSize(width: max(centerWidth, row), height: top(for: .closed) + capsuleHeight)
            }
            return CGSize(width: max(notch.width, row) + 2 * NotchGeometry.closedEar, height: closedHeight)
        }
        let w = wings(for: content)
        if island {
            return CGSize(width: centerWidth + w.left + w.right, height: top(for: .closed) + capsuleHeight)
        }
        return CGSize(width: notch.width + 2 * NotchGeometry.closedEar + w.left + w.right, height: closedHeight)
    }

    /// Empty space between the top of the screen and the shape; always 0
    /// when attached.
    public func top(for mode: NotchMode) -> CGFloat {
        guard island else { return 0 }
        switch mode {
        // The strip is flush with the top edge; beside a camera housing the
        // shrunk shape is the ordinary capsule with nothing in it.
        case .closed: return minimized && !hasNotch ? 0 : NotchGeometry.islandMargin
        // The toast starts where the panel does, below the band: over a
        // notch an overlap covered the camera, and over a menu bar it hid
        // the menu bar's middle.
        case .toast, .expanded:
            // Below the band, or below the capsule where that reaches further.
            return max(bar, capsuleBottom) + NotchGeometry.islandPanelDrop
        }
    }

    /// Empty space above the toast's row. Attached beside a notch it is the
    /// notch itself; without one there is nothing to cover, so the row is
    /// flush with the top edge (it used to keep a notch-high gap).
    public var toastRowTop: CGFloat {
        if island { return top(for: .toast) }
        return hasNotch ? notch.height : 0
    }

    /// Size of the area the shape takes, including the space above it.
    public func size(for mode: NotchMode, compact: CompactView?) -> CGSize {
        if !island, !hasNotch, mode == .toast {
            let size = NotchGeometry.toastSize(notch: notch)
            return CGSize(width: size.width, height: NotchGeometry.toastExtraHeight)
        }
        guard island else {
            let size = NotchGeometry.size(for: mode, compact: compact, notch: notch)
            return mode == .closed ? CGSize(width: size.width, height: closedHeight) : size
        }
        switch mode {
        case .closed:
            let wing = compact.map(wingWidth(for:)) ?? 0
            return CGSize(width: centerWidth + 2 * wing, height: top(for: .closed) + capsuleHeight)
        case .toast:
            return CGSize(width: NotchGeometry.toastWidth, height: top(for: .toast) + NotchGeometry.toastExtraHeight)
        case .expanded:
            return CGSize(
                width: hasNotch ? NotchGeometry.expandedSize.width : NotchGeometry.islandWidth,
                height: top(for: .expanded) + NotchGeometry.expandedSize.height + NotchGeometry.islandHeaderTop)
        }
    }

    /// Whether a point (from the top-left of the shape's area) takes hover
    /// and clicks. Above an island shape only the column over the notch
    /// does, so the pointer can travel from the notch down to the shape
    /// while the rest of the menu bar stays usable.
    public func contains(_ p: CGPoint, mode: NotchMode, in size: CGSize, shift: CGFloat = 0) -> Bool {
        if p.y >= top(for: mode) { return true }
        return abs(p.x - (size.width / 2 - shift)) <= centerWidth / 2
    }
}

/// Which display holds the front app: the one under the centre of its
/// frontmost normal window. Window bounds need no permission (titles would).
public enum FrontDisplay {
    /// `windows`: `CGWindowListCopyWindowInfo`'s list, front to back.
    public static func frontWindow(_ windows: [[String: Any]], pid: pid_t) -> CGRect? {
        for w in windows {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
                (w[kCGWindowLayer as String] as? Int) == 0,
                let b = w[kCGWindowBounds as String] as? [String: Any],
                let rect = CGRect(dictionaryRepresentation: b as CFDictionary),
                rect.width > 1, rect.height > 1
            else { continue }
            return rect
        }
        return nil
    }

    /// The display under the front app's frontmost window, or nil (no
    /// window: then only the primary display shows the gauges).
    public static func current() -> CGDirectDisplayID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
            let rect = frontWindow(list, pid: pid)
        else { return nil }
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(CGPoint(x: rect.midX, y: rect.midY), 1, &id, &count) == .success, count > 0
        else { return nil }
        return id
    }
}
