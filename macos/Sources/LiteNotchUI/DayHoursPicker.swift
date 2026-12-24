import SwiftUI

/// The arithmetic of the office-hours strip: minutes of the day to points
/// and back. Half-hour steps, an hour at least between the two ends.
struct DayHours: Equatable {
    static let step = 30
    static let minSpan = 60
    static let dayMinutes = 24 * 60

    var start: Int
    var end: Int
    /// The track's width; 0:00 sits `inset` from the left edge, 24:00 from the right.
    var width: CGFloat
    static let inset: CGFloat = 8

    private var track: CGFloat { max(1, width - 2 * Self.inset) }

    func x(_ minute: Int) -> CGFloat { Self.inset + CGFloat(minute) / CGFloat(Self.dayMinutes) * track }

    /// `origin` moved by a drag of `dx` points, snapped to a half hour.
    func minute(from origin: Int, draggedBy dx: CGFloat) -> Int {
        let raw = Double(origin) + Double(dx / track) * Double(Self.dayMinutes)
        return Int((raw / Double(Self.step)).rounded()) * Self.step
    }

    func clampedStart(_ m: Int) -> Int {
        max(SettingsLimits.dayStart.lowerBound, min(m, end - Self.minSpan, Self.dayMinutes - Self.minSpan))
    }

    func clampedEnd(_ m: Int) -> Int {
        min(SettingsLimits.dayEnd.upperBound, max(m, start + Self.minSpan))
    }

    /// Centres of the two bold times under the ruler: at their handles, but
    /// `gap` apart at least and inside the track.
    func labelCentres(gap: CGFloat) -> (start: CGFloat, end: CGFloat) {
        var (a, b) = (x(start), x(end))
        if b - a < gap {
            let mid = (a + b) / 2
            (a, b) = (mid - gap / 2, mid + gap / 2)
        }
        let low = gap / 2
        let high = width - gap / 2
        if a < low { (a, b) = (low, max(b, low + gap)) }
        if b > high { (a, b) = (min(a, high - gap), high) }
        return (a, b)
    }
}

/// Office hours as a strip of sky: drag either handle, or focus it and press
/// the left and right arrows. Still: nothing here moves on its own.
struct DayHoursPicker: View {
    @Binding var start: Int
    @Binding var end: Int
    var requestKeyboard: (Bool) -> Void = { _ in }

    private enum Handle { case start, end }
    @FocusState private var focused: Handle?
    /// The dragged handle's time when the drag began.
    @State private var dragOrigin: Int?

    private static let skyHeight: CGFloat = 62
    private static let rulerHeight: CGFloat = 22
    private static let labelGap: CGFloat = 40

    var body: some View {
        GeometryReader { geo in
            let hours = DayHours(start: start, end: end, width: geo.size.width)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    sky(hours)
                    handle(.start, hours)
                    handle(.end, hours)
                }
                .frame(height: Self.skyHeight)
                ruler(hours)
            }
        }
        .frame(height: Self.skyHeight + Self.rulerHeight)
        .onChange(of: focused) { _, f in requestKeyboard(f != nil) }
        .onDisappear { if focused != nil { requestKeyboard(false) } }
    }

    private func sky(_ hours: DayHours) -> some View {
        let a = hours.x(start)
        let b = hours.x(end)
        return HStack(spacing: 0) {
            band(.night, "sun.horizon.fill", "Before work", width: a, stars: true)
            band(.day, "sun.max.fill", "Work hours", width: b - a, stars: false)
            band(.night, "moon.fill", "After work", width: hours.width - b, stars: true)
        }
        .clipShape(RoundedRectangle(cornerRadius: NT.radiusControl))
        .accessibilityHidden(true)
    }

    private func band(_ phase: SkyPhase, _ symbol: String, _ label: String, width: CGFloat, stars: Bool)
        -> some View
    {
        ZStack {
            DaySky(phase: phase, strength: 1)
            if stars {
                Canvas { g, size in
                    for (x, y) in [(0.14, 0.18), (0.34, 0.42), (0.52, 0.12), (0.83, 0.34), (0.93, 0.14)] {
                        let dot = CGRect(x: x * size.width, y: y * size.height, width: 1.5, height: 1.5)
                        g.fill(Path(ellipseIn: dot), with: .color(NT.skyInk))
                    }
                }
            }
            Dunes(crest: 0.48).fill(NT.skyShade)
            Dunes(crest: 0.66).fill(NT.skyShade)
            VStack(spacing: 0) {
                if width >= 24 {
                    Image(systemName: symbol).glyph(NGlyph.regular)
                }
                Spacer(minLength: 0)
                // A band too narrow for its name shows none rather than half.
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: label).nfont(.captionStrong).lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .foregroundStyle(NT.skyInk)
            .padding(.vertical, NSpace.s)
        }
        .frame(width: max(0, width))
        .clipped()
    }

    private func handle(_ which: Handle, _ hours: DayHours) -> some View {
        let minute = which == .start ? start : end
        return ZStack {
            Rectangle().fill(NT.skyInk).frame(width: 2)
            Capsule().fill(NT.skyInk).frame(width: 12, height: 28)
                .overlay {
                    HStack(spacing: NSpace.xxs) {
                        ForEach(0..<2, id: \.self) { _ in
                            Capsule().fill(NT.skyShade).frame(width: 1.5, height: 12)
                        }
                    }
                }
                .overlay { if focused == which { Capsule().stroke(NT.accentText, lineWidth: 2) } }
        }
        .frame(width: 22, height: Self.skyHeight)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused, equals: which)
        .focusEffectDisabled()
        .pointerStyleResize()
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    let origin = dragOrigin ?? minute
                    if dragOrigin == nil {
                        dragOrigin = origin
                        focused = which
                        requestKeyboard(true)
                    }
                    set(which, hours.minute(from: origin, draggedBy: drag.translation.width), hours)
                }
                .onEnded { _ in dragOrigin = nil }
        )
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            set(which, minute + (press.key == .leftArrow ? -DayHours.step : DayHours.step), hours)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: which == .start ? "Work starts" : "Work ends"))
        .accessibilityValue(Text(verbatim: Format.minutesOfDay(minute)))
        .accessibilityAdjustableAction { direction in
            set(which, minute + (direction == .increment ? DayHours.step : -DayHours.step), hours)
        }
        .position(x: hours.x(minute), y: Self.skyHeight / 2)
    }

    private func set(_ which: Handle, _ minute: Int, _ hours: DayHours) {
        switch which {
        case .start: start = hours.clampedStart(minute)
        case .end: end = hours.clampedEnd(minute)
        }
    }

    private func ruler(_ hours: DayHours) -> some View {
        let bold = hours.labelCentres(gap: Self.labelGap)
        return ZStack(alignment: .topLeading) {
            Canvas { g, _ in
                for h in 0...24 {
                    let tick = CGRect(x: hours.x(h * 60) - 0.5, y: 0, width: 1, height: h % 6 == 0 ? 6 : 3)
                    g.fill(Path(tick), with: .color(NT.text3))
                }
            }
            ForEach([0, 6, 12, 18, 24], id: \.self) { h in
                let x = hours.x(h * 60)
                if abs(x - bold.start) >= Self.labelGap && abs(x - bold.end) >= Self.labelGap {
                    Text(verbatim: "\(h)").nfont(.caption).foregroundStyle(NT.text3)
                        .position(x: x, y: 14)
                }
            }
            ForEach([(Handle.start, bold.start, start), (.end, bold.end, end)], id: \.0) { _, x, minute in
                Text(verbatim: Format.minutesOfDay(minute)).nfont(.emphasis).monospacedDigit()
                    .foregroundStyle(NT.text1)
                    .position(x: x, y: 14)
            }
        }
        .frame(height: Self.rulerHeight)
        .accessibilityHidden(true)
    }
}

/// A low rolling ridge from `crest` (of the height) down to the bottom edge.
private struct Dunes: Shape {
    let crest: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let y = r.height * crest
        let swell = r.height * 0.14
        p.move(to: CGPoint(x: 0, y: y + swell / 2))
        p.addCurve(
            to: CGPoint(x: r.width, y: y),
            control1: CGPoint(x: r.width * 0.3, y: y - swell),
            control2: CGPoint(x: r.width * 0.65, y: y + swell))
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.addLine(to: CGPoint(x: 0, y: r.height))
        p.closeSubpath()
        return p
    }
}

extension View {
    /// The left-right resize pointer, where the system can say so.
    @ViewBuilder fileprivate func pointerStyleResize() -> some View {
        #if compiler(>=6.0)
            if #available(macOS 15.0, *) { pointerStyle(.columnResize) } else { self }
        #else
            self
        #endif
    }
}
