import SwiftUI

/// Where a page divides: two parts in the golden ratio (about 1.62 : 1)
/// with `NPanel.leadCardGap` between them, worked out from the width there
/// is. Pages had widths of their own (226, 150, 129 pt) made for one panel
/// size, so each divided somewhere else and broke when the panel grew.
///
/// A single view gets everything. Like an `HStack`, it reports the room its
/// parts insist on, so a part that is too wide or too tall still shows up.
struct GoldenSplit: Layout {
    enum Big { case first, last }

    var axis: Axis = .horizontal
    var big: Big = .last
    var gap: CGFloat = NPanel.leadCardGap

    static let ratio: CGFloat = 0.618

    /// Whole points, so edges stay sharp.
    static func parts(_ length: CGFloat, gap: CGFloat = NPanel.leadCardGap) -> (big: CGFloat, small: CGFloat) {
        let room = max(0, length - gap)
        let big = (room * ratio).rounded()
        return (big, room - big)
    }

    private func shares(_ length: CGFloat, count: Int) -> [CGFloat] {
        guard count > 1 else { return [length] }
        let p = Self.parts(length, gap: gap)
        return big == .first ? [p.big, p.small] : [p.small, p.big]
    }

    private func length(_ s: CGSize) -> CGFloat { axis == .horizontal ? s.width : s.height }
    private func across(_ s: CGSize) -> CGFloat { axis == .horizontal ? s.height : s.width }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let offered = axis == .horizontal ? proposal.width : proposal.height
        let cross = axis == .horizontal ? proposal.height : proposal.width
        var share: [CGFloat?] = Array(repeating: nil, count: subviews.count)
        if let offered, offered.isFinite { share = shares(offered, count: subviews.count).map { $0 } }
        var total = gap * CGFloat(subviews.count - 1)
        var most: CGFloat = 0
        for (v, s) in zip(subviews, share) {
            let size = v.sizeThatFits(axis == .horizontal ? .init(width: s, height: cross) : .init(width: cross, height: s))
            total += max(s ?? 0, length(size))
            most = max(most, across(size))
        }
        return axis == .horizontal ? CGSize(width: total, height: most) : CGSize(width: most, height: total)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var at: CGFloat = 0
        for (v, s) in zip(subviews, shares(length(b.size), count: subviews.count)) {
            if axis == .horizontal {
                v.place(at: CGPoint(x: b.minX + at, y: b.minY), proposal: .init(width: s, height: b.height))
            } else {
                v.place(at: CGPoint(x: b.minX, y: b.minY + at), proposal: .init(width: b.width, height: s))
            }
            at += s + gap
        }
    }
}
