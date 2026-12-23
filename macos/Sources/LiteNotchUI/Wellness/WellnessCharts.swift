import SwiftUI

/// Seven days as bars, today's in full colour, rising once when shown.
/// With `labels` each column has its weekday, its value under the pointer
/// and a dashed line at the usual.
struct DayBars: View {
    let fact: WellnessFact
    var labels: [String]?
    @Environment(\.isSnapshot) private var snapshot
    @State private var grown = false
    @State private var hovered: Int?

    /// Room for the value above a bar and the weekday under it.
    private static let valueRoom: CGFloat = 14
    private static let labelRoom: CGFloat = 14

    var body: some View {
        let top = max(fact.values.compactMap { $0 }.max() ?? 0, labels == nil ? 0 : fact.usual ?? 0, 0.001)
        let color = NT.topic(fact.topic)
        let values = fact.values
        GeometryReader { g in
            let room = g.size.height - (labels == nil ? 0 : Self.valueRoom + Self.labelRoom)
            HStack(alignment: .bottom, spacing: labels == nil ? NSpace.xxs : NSpace.s) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    let today = i == values.count - 1
                    VStack(spacing: 0) {
                        if labels != nil, !today, let v {
                            Text(verbatim: fact.topic.text(v)).nfont(.captionStrong).foregroundStyle(NT.text1)
                                .fixedSize().frame(width: 0, height: Self.valueRoom)
                                .opacity(hovered == i ? 1 : 0)
                        }
                        UnevenRoundedRectangle(
                            topLeadingRadius: NT.radiusControl, bottomLeadingRadius: labels == nil ? 0 : NT.radiusControl,
                            bottomTrailingRadius: labels == nil ? 0 : NT.radiusControl, topTrailingRadius: NT.radiusControl,
                            style: .continuous
                        )
                        .fill(LinearGradient(colors: [color, color.opacity(today ? 0.38 : 1)], startPoint: .top, endPoint: .bottom))
                        .opacity(today ? 1 : hovered == i ? 0.5 : 0.26)
                        // A day at zero keeps a sliver; one without data has none.
                        .frame(height: v.map { max(3, room * $0 / top) } ?? 0)
                        .scaleEffect(y: grown || snapshot ? 1 : 0, anchor: .bottom)
                        .animation(NMotion.grow(i), value: grown)
                        if let labels {
                            Text(verbatim: labels.indices.contains(i) ? labels[i] : "").nfont(.caption)
                                .foregroundStyle(NT.text3).fixedSize().frame(width: 0, height: Self.labelRoom)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard labels != nil else { return }
                        withAnimation(NMotion.fast) { hovered = inside ? i : (hovered == i ? nil : hovered) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if labels != nil, let usual = fact.usual {
                    DashedLine().stroke(NT.text3, style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(height: 1)
                        .offset(y: -(Self.labelRoom + room * usual / top))
                }
            }
        }
        .onAppear { grown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    private var spoken: String {
        let days = fact.values.map { $0.map(fact.topic.text) ?? "no data" }
        return "\(fact.topic.name), last \(days.count) days, today last: " + days.joined(separator: ", ")
    }
}

private struct DashedLine: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.midY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        }
    }
}
