import SwiftUI

/// The pomodoro's tomato, drawn from shapes (SF Symbols has none, and the
/// emoji differs between macOS versions). `tint` nil draws it ripe: red
/// with green leaves; a tint draws the whole silhouette in that colour.
struct TomatoIcon: View {
    var size: CGFloat
    var tint: Color?

    static let red = Color(red: 0.91, green: 0.33, blue: 0.24)
    static let leaf = Color(red: 0.36, green: 0.75, blue: 0.29)

    var body: some View {
        ZStack {
            TomatoBody().fill(tint ?? Self.red)
            TomatoLeaves().fill(tint ?? Self.leaf)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Shapes in a 24 x 24 frame, scaled to the rect.
private func scaled(_ rect: CGRect, _ build: (inout Path) -> Void) -> Path {
    var p = Path()
    build(&p)
    let k = min(rect.width, rect.height) / 24
    return p.applying(
        CGAffineTransform(scaleX: k, y: k)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
}

struct TomatoBody: Shape {
    func path(in rect: CGRect) -> Path {
        scaled(rect) { $0.addEllipse(in: CGRect(x: 2.5, y: 5.5, width: 19, height: 17)) }
    }
}

struct TomatoLeaves: Shape {
    func path(in rect: CGRect) -> Path {
        scaled(rect) { p in
            let c = CGPoint(x: 12, y: 7.2)
            p.move(to: c)
            p.addCurve(
                to: CGPoint(x: 5.6, y: 8.2), control1: CGPoint(x: 9.6, y: 5.2),
                control2: CGPoint(x: 6.6, y: 5.8))
            p.addCurve(to: c, control1: CGPoint(x: 8.2, y: 7.8), control2: CGPoint(x: 10.4, y: 8.0))
            p.move(to: c)
            p.addCurve(
                to: CGPoint(x: 18.4, y: 8.2), control1: CGPoint(x: 14.4, y: 5.2),
                control2: CGPoint(x: 17.4, y: 5.8))
            p.addCurve(to: c, control1: CGPoint(x: 15.8, y: 7.8), control2: CGPoint(x: 13.6, y: 8.0))
            p.addRoundedRect(
                in: CGRect(x: 11.1, y: 1.8, width: 1.8, height: 5.6),
                cornerSize: CGSize(width: 0.9, height: 0.9))
        }
    }
}

/// How far a focus session has gone, for the tomato that fills up.
enum TomatoMath {
    /// 0 at the start of the session, 1 at its end.
    static func level(endsAtMs: Int?, totalSecs: Int, remainingSecs: Int, nowMs: Int) -> Double {
        guard totalSecs > 0 else { return 0 }
        let leftMs = endsAtMs.map { max($0 - nowMs, 0) } ?? remainingSecs * 1000
        return min(max(1 - Double(leftMs) / Double(totalSecs * 1000), 0), 1)
    }

    static func percent(_ level: Double) -> Int { Int((level * 100).rounded(.down)) }

    /// When the whole percent next goes up while running; nil when done.
    static func nextPercentMs(endsAtMs: Int, totalSecs: Int, nowMs: Int) -> Int? {
        guard totalSecs > 0 else { return nil }
        let startMs = endsAtMs - totalSecs * 1000
        // In integers: the float level put some marks a hair early, so each came twice.
        let p = max(nowMs - startMs, 0) / (totalSecs * 10)
        guard p < 100 else { return nil }
        return startMs + (p + 1) * totalSecs * 10
    }

    /// The y (24-unit frame, from the top) of the line below which the
    /// tomato (body and leaves) holds `fraction` of its area: the ripe part
    /// grows up from the bottom by area, not height.
    static func revealY(_ fraction: Double) -> Double {
        let cum = areaTable, target = min(max(fraction, 0), 1) * (cum.last ?? 0)
        guard let i = cum.firstIndex(where: { $0 >= target }), i > 0 else { return 24 }
        let below = cum[i - 1], row = cum[i] - below
        let t = row > 0 ? (target - below) / row : 0
        return 24 - (Double(i - 1) + t) * areaStep
    }

    static let areaStep = 0.25
    /// Cumulative area of the tomato's mask by rows from the bottom, made once.
    static let areaTable: [Double] = {
        let shape = TomatoBody().path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        let leaves = TomatoLeaves().path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        let n = Int(24 / areaStep)
        var cum = [0.0]
        for r in 0..<n {
            let y = 24 - (Double(r) + 0.5) * areaStep
            var row = 0
            for c in 0..<n {
                let pt = CGPoint(x: (Double(c) + 0.5) * areaStep, y: y)
                if shape.contains(pt) || leaves.contains(pt) { row += 1 }
            }
            cum.append(cum[r] + Double(row) * areaStep * areaStep)
        }
        return cum
    }()

    /// Seconds in the closed notch's "12:34" (a paused session carries no end time).
    static func seconds(_ mmss: String) -> Int {
        let parts = mmss.split(separator: ":").compactMap { Int($0) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}

/// One entry each time the session's whole percent goes up.
struct TomatoSchedule: TimelineSchedule {
    let endsAtMs: Int
    let totalSecs: Int

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        let end = endsAtMs, total = totalSecs
        return AnySequence(
            sequence(first: startDate) { date in
                let now = NotchClock().ms(date)
                guard let next = TomatoMath.nextPercentMs(endsAtMs: end, totalSecs: total, nowMs: now) else { return nil }
                return date.addingTimeInterval(Double(max(next - now, 1)) / 1000)
            })
    }
}

/// The focus icon: the tomato outlined in the current foreground style,
/// filling from the bottom in the accent as the session goes on.
struct FillingTomato: View {
    let level: Double
    let size: CGFloat

    var body: some View {
        ZStack {
            TomatoBody().fill(NT.accent).mask(alignment: .bottom) {
                GeometryReader { g in
                    // The body spans 5.5–22.5 of the 24-unit frame.
                    let h = g.size.height * (1.5 + 17 * level) / 24
                    Rectangle().frame(height: h).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            TomatoBody().stroke(lineWidth: max(1, size * 0.11))
            // Stroked too: at the notch's 11.5 pt the bare leaves were hairlines
            // and the tomato read as the `timer` symbol it replaced.
            TomatoLeaves().fill()
            TomatoLeaves().stroke(style: StrokeStyle(lineWidth: max(1, size * 0.12), lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The focus session's tomato: all accent at the start, the ripe tomato
/// (red body, green leaves) taking over from the bottom so its share of
/// the area is the share of the session gone.
struct RipeningTomato: View {
    let level: Double
    let size: CGFloat

    var body: some View {
        let ripe = size * (24 - TomatoMath.revealY(level)) / 24
        ZStack {
            TomatoIcon(size: size, tint: NT.accentText)
            TomatoIcon(size: size).mask(alignment: .bottom) { Rectangle().frame(height: ripe) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The tomato for a focus session, redrawn once per whole percent while it
/// runs; a paused or ended session draws once.
struct FocusTomato: View {
    let endsAtMs: Int?
    let totalSecs: Int
    let remainingSecs: Int
    let size: CGFloat
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock

    var body: some View {
        if let end = endsAtMs, !snapshot {
            TimelineView(TomatoSchedule(endsAtMs: end, totalSecs: totalSecs)) { _ in tomato }
        } else {
            tomato
        }
    }

    private var tomato: some View {
        RipeningTomato(
            level: TomatoMath.level(endsAtMs: endsAtMs, totalSecs: totalSecs, remainingSecs: remainingSecs, nowMs: clock.ms()),
            size: size)
    }
}

/// An SF Symbol by name, or the empty tomato for `ClosedActivityView.focusSymbol`.
struct SymbolIcon: View {
    let name: String
    let size: CGFloat

    var body: some View {
        if name == ClosedActivityView.focusSymbol {
            FillingTomato(level: 0, size: size)
        } else {
            Image(systemName: name).glyph(size)
        }
    }
}
