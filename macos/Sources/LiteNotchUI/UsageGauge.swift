import SwiftUI

/// One usage-limit window in the closed notch, drawn as a ring with the
/// percentage or as a bar (`settings.agent.gauge_style`). Either carries a
/// line where the window's time has got to: at the start just after a
/// reset, at the end when it is about to reset. The share used changes
/// only with a new reading; the line moves once a minute.
struct UsageGauge: View {
    let gauge: LimitGauge
    @Environment(\.gaugeStyle) private var style
    @Environment(\.gaugeColors) private var colors

    static let barWidth: CGFloat = 44

    var body: some View {
        EverySecond(interval: 60) { now in
            let elapsed = Self.elapsed(gauge, nowMs: now)
            if style == .bar { bar(elapsed) } else { ring(elapsed) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(gauge.label) \(Int(gauge.usedPct.rounded())) percent used"))
    }

    /// How far through its window the gauge is, 0 to 1; nil when the reset
    /// time is unknown or already passed.
    static func elapsed(_ g: LimitGauge, nowMs: Int) -> Double? {
        elapsed(resetsAtMs: g.resetsAtMs, windowMins: g.windowMins, nowMs: nowMs)
    }

    static func elapsed(resetsAtMs: Int?, windowMins: Int, nowMs: Int) -> Double? {
        guard let reset = resetsAtMs, windowMins > 0, reset > nowMs else { return nil }
        let window = Double(windowMins) * 60_000
        return min(max(1 - Double(reset - nowMs) / window, 0), 1)
    }

    private var fraction: Double { min(max(gauge.usedPct / 100, 0), 1) }

    /// Which window this is, in one character: "5" for the five-hour one,
    /// "W" for the weekly one, otherwise its hours or days. Two equal
    /// rings did not say which was which.
    /// Which gauge each side of the notch shows. One account's windows:
    /// the short one left, the long one right, and a window not reported is
    /// left out, never drawn in the other's place. Marked gauges (one per
    /// Antigravity model group): left and right in their order.
    static func sides(_ gauges: [LimitGauge]) -> (left: LimitGauge?, right: LimitGauge?) {
        if gauges.contains(where: { $0.mark != nil }) { return (gauges.first, gauges.dropFirst().first) }
        return (gauges.first { $0.windowMins < 1440 }, gauges.first { $0.windowMins >= 1440 })
    }

    static func mark(windowMins: Int) -> String {
        if windowMins == 7 * 1440 { return "W" }
        if windowMins < 1440 { return "\(max(1, windowMins / 60))" }
        return "\(windowMins / 1440)"
    }

    private var markText: some View {
        Text(verbatim: gauge.mark ?? Self.mark(windowMins: gauge.windowMins))
            .font(.system(size: 6.5, weight: .heavy, design: .rounded))
            .foregroundStyle(NT.text2)
            .fixedSize()
    }

    /// Accent: the accent, red from 90 %, when work is about to stop.
    /// By usage: `usageTint`.
    private func tint(_ elapsed: Double?) -> Color {
        if colors == .usage { return Self.usageTint(usedPct: gauge.usedPct, elapsed: elapsed) }
        return gauge.usedPct >= 90 ? NT.deny : NT.accentText
    }

    /// Green while less of the window is used than has passed (the fill
    /// behind the reset line), orange once past it, red when full. With
    /// the reset time unknown, green until full.
    static func usageTint(usedPct: Double, elapsed: Double?) -> Color {
        if usedPct >= 100 { return NT.deny }
        if let elapsed, usedPct / 100 > elapsed { return NT.warningFill }
        return NT.allow
    }

    /// Over the line the colour marks (`tint`): said by shape too, a line
    /// under the ring's percentage or around the bar.
    static func flagged(usedPct: Double, elapsed: Double?, colors: GaugeColors) -> Bool {
        if colors == .usage { return usedPct >= 100 || elapsed.map { usedPct / 100 > $0 } == true }
        return usedPct >= 90
    }

    private func flagged(_ elapsed: Double?) -> Bool {
        Self.flagged(usedPct: gauge.usedPct, elapsed: elapsed, colors: colors)
    }

    private func ring(_ elapsed: Double?) -> some View {
        HStack(spacing: 4) {
            ZStack {
                Circle().stroke(NT.text3.opacity(0.45), lineWidth: 2.2)
                Circle().trim(from: 0, to: fraction)
                    .stroke(tint(elapsed), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // The reset line sits on the ring only, leaving the middle
                // to the window's mark.
                if let at = elapsed {
                    Capsule().fill(NT.text1)
                        .frame(width: 1.5, height: 3.5)
                        .offset(y: -6)
                        .rotationEffect(.degrees(at * 360))
                }
                markText
            }
            .frame(width: 12, height: 12)
            // A reading, styled like the water and stretch level: body
            // text in the secondary colour, quieter than a countdown.
            Text(verbatim: "\(Int(gauge.usedPct.rounded()))%")
                .font(NType.body.font).monospacedDigit()
                .foregroundStyle(NT.text2)
                .lineLimit(1)
                .fixedSize()
                .overlay(alignment: .bottom) {
                    // An overlay: the closed notch's measured width does not move.
                    if flagged(elapsed) { Capsule().fill(NT.text1).frame(height: 1).offset(y: 1) }
                }
        }
    }

    private func bar(_ elapsed: Double?) -> some View {
        let w = Self.barWidth
        return HStack(spacing: 3) {
            markText
            barTrack(elapsed, w)
        }
    }

    private func barTrack(_ elapsed: Double?, _ w: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(NT.text3.opacity(0.35))
            Capsule().fill(tint(elapsed)).frame(width: max(fraction > 0 ? 7 : 0, w * fraction))
            if let at = elapsed {
                Capsule().fill(NT.text1)
                    .frame(width: 2, height: 11)
                    .offset(x: min(max(w * at - 1, 0), w - 2))
            }
        }
        .frame(width: w, height: 7)
        .overlay {
            if flagged(elapsed) { Capsule().stroke(NT.text1, lineWidth: 1).padding(-1.5) }
        }
        .frame(height: 11)
    }
}

private struct ApprovalRingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// `settings.agent.approval_ring`, for the closed notch's approval dot.
    var approvalRing: Bool {
        get { self[ApprovalRingKey.self] }
        set { self[ApprovalRingKey.self] = newValue }
    }
}

private struct GaugeStyleKey: EnvironmentKey {
    static let defaultValue = GaugeStyle.ring
}

extension EnvironmentValues {
    /// How the closed notch draws usage gauges (`settings.agent.gauge_style`).
    var gaugeStyle: GaugeStyle {
        get { self[GaugeStyleKey.self] }
        set { self[GaugeStyleKey.self] = newValue }
    }
}

private struct GaugeColorsKey: EnvironmentKey {
    static let defaultValue = GaugeColors.accent
}

extension EnvironmentValues {
    /// How the closed notch colours usage gauges (`settings.agent.gauge_colors`).
    var gaugeColors: GaugeColors {
        get { self[GaugeColorsKey.self] }
        set { self[GaugeColorsKey.self] = newValue }
    }
}
