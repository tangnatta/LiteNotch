import AppKit
import SwiftUI

/// Turns a two-finger trackpad swipe into one page step.
///
/// The first few points of movement pick the axis, so a diagonal swipe
/// moves along one only; sideways needs twice as much across as down. Once the fingers have gone `fireAfter` along it,
/// one step fires; nothing more until they lift. Momentum after the lift
/// and a mouse wheel (no precise deltas, no phase) are ignored, so a wheel
/// never turns a page.
public struct SwipeTracker {
    public enum Axis: Equatable { case horizontal, vertical }

    public enum Phase: Equatable {
        /// Fingers down (`began` or `mayBegin`).
        case began
        case changed
        /// Fingers up or the gesture cancelled.
        case ended
        /// Anything else: momentum, a mouse wheel.
        case ignored
    }

    /// One page step. `forward` is the next page: right for tabs, down for
    /// the card, the way content would scroll with the user's own setting
    /// (the deltas already follow natural scrolling).
    public struct Step: Equatable {
        public var axis: Axis
        public var forward: Bool
        /// Clearly up or down, not a sideways swipe gone askew.
        public var steep = true
    }

    static let lockAfter: CGFloat = 8
    static let fireAfter: CGFloat = 40
    /// How much more across than down a swipe must start to be sideways.
    static let sidewaysRatio: CGFloat = 2

    private var sum = CGSize.zero
    private var axis: Axis?
    private var fired = false
    private var active = false
    /// Where the fingers came down, in the hosting view (top-left origin).
    public private(set) var start: CGPoint?

    public init() {}

    public mutating func feed(dx: CGFloat, dy: CGFloat, phase: Phase, at point: CGPoint) -> Step? {
        switch phase {
        case .ignored:
            return nil
        case .began:
            self = SwipeTracker()
            active = true
            start = point
            return add(dx, dy)
        case .changed:
            // A gesture whose start was missed (the panel opened mid-swipe)
            // starts here.
            if !active {
                active = true
                start = point
            }
            return add(dx, dy)
        case .ended:
            self = SwipeTracker()
            return nil
        }
    }

    private mutating func add(_ dx: CGFloat, _ dy: CGFloat) -> Step? {
        guard !fired else { return nil }
        sum.width += dx
        sum.height += dy
        if axis == nil {
            let ax = abs(sum.width), ay = abs(sum.height)
            guard max(ax, ay) >= Self.lockAfter else { return nil }
            // Sideways only when clearly sideways: a list scrolled down a
            // little askew must not change the tab. Up/down counts only
            // over Home's big card, and on Wellness when it is steep.
            axis = ax >= Self.sidewaysRatio * ay ? .horizontal : .vertical
        }
        let along = axis == .horizontal ? sum.width : sum.height
        guard abs(along) >= Self.fireAfter, let axis else { return nil }
        fired = true
        // Content moving left or up (negative) brings the next page in.
        return Step(
            axis: axis, forward: along < 0,
            steep: axis == .horizontal || abs(sum.height) >= Self.sidewaysRatio * abs(sum.width))
    }

    public static func phase(of event: NSEvent) -> Phase {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return .ignored }
        let p = event.phase
        if p.contains(.began) || p.contains(.mayBegin) { return .began }
        if p.contains(.changed) { return .changed }
        if p.contains(.ended) || p.contains(.cancelled) { return .ended }
        return .ignored
    }
}

extension PanelState {
    /// Every tab in the bar's order, left to right: the pages in the bar,
    /// then those in its "more" menu, then Inbox and Settings.
    public var swipeTabs: [Tab] {
        let fits = TabBar.fits(hasNotch: hasNotch, island: layout.island)
        return TabBar.left(view?.settings, fits: fits) + TabBar.more(view?.settings, fits: fits) + TabBar.right
    }

    /// A finished step from `SwipeTracker`: left/right anywhere in the open
    /// panel moves one tab, round from Settings to Home and back; up/down
    /// that began over Home's big card moves one card page and stops at the
    /// ends, and on Wellness changes its page. Nothing while an approval or the welcome is showing or a text
    /// field has the keyboard.
    public func swiped(_ step: SwipeTracker.Step, from start: CGPoint?) {
        guard expanded, !keyboardRequested, !welcome, view?.agents.pending.isEmpty ?? true else { return }
        switch step.axis {
        case .horizontal:
            if tab == .calendar, let start, calendarStripFrame.contains(start) { return }
            let tabs = swipeTabs
            guard let i = tabs.firstIndex(of: tab) else { return }
            let j = (i + (step.forward ? 1 : -1) + tabs.count) % tabs.count
            selectTab(tabs[j], forward: step.forward)
        case .vertical:
            if tab == .wellness {
                if step.steep { wellnessSwipe(forward: step.forward, from: start) }
                return
            }
            guard tab == .home, let vm = view, let start else { return }
            if let (first, frame) = homeStackFrames.first(where: { $0.value.contains(start) }), frame != .null {
                stepStack(first, forward: step.forward, vm)
                return
            }
            guard homeCardFrame.contains(start) else { return }
            let pages = HomeCardPick.pages(vm)
            let current = HomeCardPick.card(vm, nowMs: NotchClock().ms(), held: homeCardHeld)
            guard let i = pages.firstIndex(of: current) else { return }
            let j = i + (step.forward ? 1 : -1)
            guard pages.indices.contains(j) else { return }
            showHomeCard(pages[j], from: current)
        }
    }

    /// One page of the stack whose first kind is `first`, stopping at the ends.
    func stepStack(_ first: TileKind, forward: Bool, _ vm: ViewModel) {
        guard let tile = vm.settings.home.tiles.first(where: { $0.kind == first }) else { return }
        let pages = StackPick.pages(tile, shown: homeShown)
        let now = NotchClock().ms()
        guard let current = StackPick.pick(pages, auto: tile.auto, vm, nowMs: now, held: homeStackHeld[first]),
            let i = pages.firstIndex(of: current), pages.indices.contains(i + (forward ? 1 : -1))
        else { return }
        showStack(first, pages[i + (forward ? 1 : -1)], forward: forward)
    }

    /// Keeps a stack on `kind` until the panel closes; slides like the big card.
    public func showStack(_ first: TileKind, _ kind: TileKind, forward: Bool) {
        let slide = { withAnimation(NMotion.base) { self.homeStackHeld[first] = kind } }
        if forward == homeCardForward {
            slide()
        } else {
            homeCardForward = forward
            DispatchQueue.main.async(execute: slide)
        }
    }

    /// Down opens All numbers, up comes back to Overview; over the list of
    /// topics it only scrolls.
    private func wellnessSwipe(forward: Bool, from start: CGPoint?) {
        if wellnessNumbers, let start, wellnessSidebarFrame.contains(start) { return }
        if forward != wellnessNumbers { showWellness(numbers: forward) }
    }

    /// Overview or All numbers, on `topic` when one was clicked.
    func showWellness(numbers: Bool, topic: WellnessTopic? = nil) {
        withAnimation(NMotion.base) {
            if let topic { wellnessTopic = topic }
            wellnessNumbers = numbers
        }
    }

    /// Keeps Home's big card on `card` until the panel closes: a swipe, a
    /// dot, or a button on the card. With `from` (a swipe or a dot) the
    /// change slides: up to a later page, down to an earlier one.
    public func showHomeCard(_ card: HomeCardShown, from current: HomeCardShown? = nil) {
        guard homeCardHeld != card else { return }
        guard let current, let vm = view else {
            homeCardHeld = card
            return
        }
        let pages = HomeCardPick.pages(vm)
        let forward = (pages.firstIndex(of: card) ?? 0) > (pages.firstIndex(of: current) ?? 0)
        let slide = { withAnimation(NMotion.base) { self.homeCardHeld = card } }
        if forward == homeCardForward {
            slide()
        } else {
            // The outgoing card leaves with the transition it was last drawn
            // with, so the new direction must be drawn once before the change.
            homeCardForward = forward
            DispatchQueue.main.async(execute: slide)
        }
    }
}

/// The page dots, inside the card's right edge while there is more than
/// one page, shown only while the pointer is over the card and for a
/// moment after the page changes; otherwise they fade out.
struct AutoHidingDots<Page: Hashable>: ViewModifier {
    let pages: [Page]
    let shown: Page
    var name: (Page) -> String = { _ in "" }
    let select: (Page) -> Void
    static var lingerSecs: TimeInterval { 1.5 }

    @State private var hovering = false
    @State private var recent = false
    @State private var hide: DispatchWorkItem?

    func body(content: Content) -> some View {
        let visible = hovering || recent
        content
            .onHover { hovering = $0 }
            .overlay(alignment: .trailing) {
                if pages.count > 1 {
                    CardPageDots(pages: pages, shown: shown, name: name, select: select)
                        .padding(.trailing, 1)
                        .opacity(visible ? 1 : 0)
                        .allowsHitTesting(visible)
                        .animation(NMotion.base, value: visible)
                }
            }
            .onChange(of: shown) { _, _ in flash() }
    }

    private func flash() {
        recent = true
        hide?.cancel()
        let work = DispatchWorkItem { recent = false }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lingerSecs, execute: work)
    }
}

/// Dots down the right edge of Home's big card, one per page; the shown
/// one is bright. A click shows that page.
struct CardPageDots<Page: Hashable>: View {
    let pages: [Page]
    let shown: Page
    let name: (Page) -> String
    let select: (Page) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pages, id: \.self) { page in
                Button {
                    select(page)
                } label: {
                    Circle()
                        .fill(page == shown ? NT.text1 : NT.text3)
                        .frame(width: 4, height: 4)
                        .frame(width: 10, height: 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name(page))
                .accessibilityAddTraits(page == shown ? .isSelected : [])
            }
        }
    }

}

extension HomeCardShown {
    static func name(_ page: HomeCardShown) -> String {
        switch page {
        case .day: return "Day progress"
        case .body: return "Gauges"
        case .media: return "Now playing"
        }
    }
}
