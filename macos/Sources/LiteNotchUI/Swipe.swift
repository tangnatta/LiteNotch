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
            // over a Home stack, and on Wellness when it is steep.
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

    /// Whether the list under the fingers could still scroll back (up) or
    /// forward (down) when they came down; a pane changes only past an end.
    public struct Room: Equatable {
        public var back = false
        public var forward = false
        public init(back: Bool = false, forward: Bool = false) {
            self.back = back
            self.forward = forward
        }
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
    /// that began over a Home stack moves that stack one card and stops at
    /// the ends, and on Wellness changes its page. Nothing while an approval is showing or a text
    /// field has the keyboard.
    public func swiped(_ step: SwipeTracker.Step, from start: CGPoint?, room: SwipeTracker.Room = .init()) {
        guard expanded, !typingInField, view?.agents.pending.isEmpty ?? true else { return }
        switch step.axis {
        case .horizontal:
            if tab == .calendar, let start, calendarStripFrame.contains(start) { return }
            let tabs = swipeTabs
            guard let i = tabs.firstIndex(of: tab) else { return }
            let j = (i + (step.forward ? 1 : -1) + tabs.count) % tabs.count
            selectTab(tabs[j], forward: step.forward)
        case .vertical:
            if [.timer, .agents, .music, .mac, .wellness, .settings].contains(tab) {
                if step.steep { paneSwipe(forward: step.forward, from: start, room: room) }
                return
            }
            guard tab == .home, let vm = view, let start else { return }
            if let (first, frame) = homeStackFrames.first(where: { $0.value.contains(start) }), frame != .null {
                stepStack(first, forward: step.forward, vm)
                return
            }
        }
    }

    /// A text field or the note editor has the keys. Keys taken by the
    /// shortcut or a click alone leave swipes working (reported Dec 2026).
    var typingInField: Bool {
        keyboardRequested && fieldHasKeys()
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

    /// Up/down on Timer, Agents, Music, Utilities, Wellness and Settings: one
    /// pane per gesture, stopping at the ends. Over the dots it always turns;
    /// elsewhere only once the list there cannot scroll that way (at its end,
    /// or it fits). Over a sidebar it only scrolls the sidebar.
    private func paneSwipe(forward: Bool, from start: CGPoint?, room: SwipeTracker.Room) {
        let sidebar: CGRect =
            switch tab {
            case .mac: utilitySidebarFrame
            case .wellness: wellnessSidebarFrame
            case .settings: settingsSidebarFrame
            default: .null
            }
        if let start, sidebar.contains(start) { return }
        // Wellness and Settings have no dots; `paneFrame` is another tab's then.
        let railed = tab != .wellness && tab != .settings
        let overRail = railed && (start.map { PaneRail<TimerPane>.frame(paneFrame).contains($0) } ?? false)
        if !overRail && (forward ? room.forward : room.back) { return }
        stepSubPage(forward: forward)
    }

    /// ⌥↑ ⌥↓ from the panel's keys: the same step as a swipe, with no list to wait for.
    public func pagePressed(_ d: Int) {
        guard expanded, view?.agents.pending.isEmpty ?? true else { return }
        stepSubPage(forward: d > 0)
    }

    /// The shown tab's next or previous sub-page (Timer's and Agents' panes, Music's Cover | Lyrics,
    /// Utilities' panes, Wellness' Overview then each topic, Settings' sections), stopping at the
    /// ends; the one place a swipe, ⌥↑ ⌥↓ and ↑ ↓ on a sidebar change sub-page. False when there is none.
    @discardableResult
    public func stepSubPage(forward: Bool) -> Bool {
        switch tab {
        case .timer:
            guard let p = PaneRail<TimerPane>.step(TimerPane.allCases, timerPane, forward: forward) else { return false }
            showPane(forward: forward) { self.timerPane = p }
        case .agents:
            guard !sessionDrilledIn, let p = PaneRail<AgentsPane>.step(AgentsPane.allCases, agentsPane, forward: forward)
            else { return false }
            showPane(forward: forward) { self.agentsPane = p }
        case .music:
            // Cover, then Lyrics; only while something plays (else there is one page).
            guard view?.media != nil, forward != lyricsOpen else { return false }
            showPane(forward: forward) { self.setLyrics(forward) }
        case .mac:
            let panes = utilityPanes
            guard macPage == .main, view?.settings.mac.enabled == true,
                let p = PaneRail<UtilityPane>.step(panes, UtilityPane.current(utilityPane, in: panes), forward: forward)
            else { return false }
            showPane(forward: forward) { self.utilityPane = p }
        case .wellness:
            // Overview, then each topic as the sidebar lists it.
            let topics = wellnessTopics.isEmpty ? WellnessTopic.allCases : wellnessTopics
            if !wellnessNumbers {
                guard forward, let first = topics.first else { return false }
                showWellness(numbers: true, topic: first)
            } else if let t = PaneRail<WellnessTopic>.step(topics, wellnessTopic, forward: forward) {
                showPane(forward: forward) { self.wellnessTopic = t }
            } else {
                guard !forward else { return false }
                showWellness(numbers: false)
            }
        case .settings:
            // Every section: a search, the only thing that hides some, holds the keyboard, so no swipe or key gets here.
            guard let s = PaneRail<SettingsSection>.step(SettingsSection.allCases, settingsSection, forward: forward)
            else { return false }
            settingsFocus = nil
            showPane(forward: forward) { self.settingsSection = s }
        default:
            return false
        }
        return true
    }

    /// The Utilities panes shown now (`UtilityPane.shown`).
    var utilityPanes: [UtilityPane] {
        UtilityPane.shown(
            audio: app?.audio != nil, builds: view?.settings.mac.buildFolders == true, mixer: app?.mixer != nil,
            eq: app?.equalizer != nil)
    }

    /// One session's page is open in Agents: it has no panes to switch.
    var sessionDrilledIn: Bool {
        agentsPane == .sessions && (view?.agents.sessions.contains { $0.id == sessionPage } ?? false)
    }

    /// A mixer row's Edit: Utilities › Equalizer on that preset, with a Back to the mixer.
    @MainActor public func openEQ(preset id: String) {
        guard utilityPanes.contains(.eq) else { return }
        eqSelect(id)
        let panes = utilityPanes
        let from = UtilityPane.current(utilityPane, in: panes)
        showPane(forward: (panes.firstIndex(of: .eq) ?? 0) > (panes.firstIndex(of: from) ?? 0)) { self.utilityPane = .eq }
        eqFromMixer = true
    }

    /// Changes pane with a slide the way the swipe went, like `showStack`.
    public func showPane(forward: Bool, _ change: @escaping () -> Void) {
        let slide = { withAnimation(NMotion.fast, change) }
        if forward == paneForward {
            slide()
        } else {
            paneForward = forward
            DispatchQueue.main.async(execute: slide)
        }
    }

    /// Overview or All numbers, on `topic` when one was clicked.
    func showWellness(numbers: Bool, topic: WellnessTopic? = nil) {
        withAnimation(NMotion.base) {
            if let topic { wellnessTopic = topic }
            wellnessNumbers = numbers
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
    /// From the content's right edge; negative puts the dots in the margin beside it.
    var inset: CGFloat = NSpace.xs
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
                        .padding(.trailing, inset)
                        // Faint, not gone: a stack is seen to be one (Dec 2026 review).
                        .opacity(visible ? 1 : 0.35)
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

/// Dots down the right edge of a Home stack, one per card; the shown
/// one is bright. A click shows that page.
struct CardPageDots<Page: Hashable>: View {
    let pages: [Page]
    let shown: Page
    let name: (Page) -> String
    let select: (Page) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element) { n, page in
                Button {
                    select(page)
                } label: {
                    Circle()
                        .fill(page == shown ? NT.text1 : NT.text3)
                        .frame(width: 4, height: 4)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Page \(n + 1) of \(pages.count), \(name(page))"))
                .accessibilityAddTraits(page == shown ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { dir in
            guard let i = pages.firstIndex(of: shown) else { return }
            let j = dir == .increment ? i + 1 : i - 1
            if pages.indices.contains(j) { select(pages[j]) }
        }
    }

}

/// The pane dots of Timer and Agents, down the right edge in the panel's
/// side margin, so up/down is seen to switch panes (the pill above names
/// them). `paneFrame` is where the pane is, for `PanelState.paneSwipe`.
struct PaneRail<Pane: Hashable & CaseIterable>: ViewModifier where Pane.AllCases == [Pane] {
    let shown: Pane
    let name: (Pane) -> String
    let model: PanelState
    /// The panes there are now; Utilities leaves some out.
    var pages: [Pane] = Pane.allCases
    let select: (Pane) -> Void
    /// The dots' column, in the margin right of the pane.
    static func frame(_ pane: CGRect) -> CGRect {
        pane == .null ? .null : CGRect(x: pane.maxX, y: pane.minY, width: NSpace.l, height: pane.height)
    }

    func body(content: Content) -> some View {
        content
            .modifier(AutoHidingDots(pages: pages, shown: shown, name: name, select: select, inset: -NSpace.l))
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                model.paneFrame = $0
            }
    }
}

extension PaneRail {
    /// The pane after (or before) `current`, nil at the ends.
    static func step(_ panes: [Pane], _ current: Pane, forward: Bool) -> Pane? {
        guard let i = panes.firstIndex(of: current) else { return nil }
        let j = i + (forward ? 1 : -1)
        return panes.indices.contains(j) ? panes[j] : nil
    }
}

extension View {
    /// The pane slide: from below for a later pane, a cross-fade with Reduce Motion.
    func paneSlide(_ model: PanelState, reduceMotion: Bool) -> some View {
        transition(reduceMotion ? .opacity : .push(from: model.paneForward ? .bottom : .top))
    }
}
