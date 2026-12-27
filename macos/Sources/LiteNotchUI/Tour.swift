import SwiftUI

// The first-run tour: a coach card over the open panel that asks the user
// to do each thing and moves on when it sees it done. Shell only: the demo
// approval never reaches the core, nothing the tour shows is saved.

public enum TourStep: String, CaseIterable, Equatable {
    case open, tabs, subPages, keys, focus, shelf, music, agents, settings, done
}

/// What the panel saw the user do.
public enum TourEvent: Equatable {
    case opened
    case tab(Tab)
    case subPage
    case keysShown
    case focusRunning
    case fileDropped
    case lyrics
    case demoAnswered
}

public struct Tour: Equatable {
    public private(set) var step: TourStep

    public init(step: TourStep = .open) { self.step = step }

    static let steps = TourStep.allCases
    var index: Int { Self.steps.firstIndex(of: step) ?? 0 }

    /// The event that finishes `step`; nil when only Next can (the last card).
    static func wanted(_ step: TourStep) -> ((TourEvent) -> Bool)? {
        switch step {
        case .open: return { $0 == .opened }
        case .tabs: return { if case .tab = $0 { return true } else { return false } }
        case .subPages: return { $0 == .subPage }
        case .keys: return { $0 == .keysShown }
        case .focus: return { $0 == .focusRunning }
        case .shelf: return { $0 == .fileDropped }
        case .music: return { $0 == .lyrics }
        case .agents: return { $0 == .demoAnswered }
        case .settings: return { $0 == .tab(.settings) }
        case .done: return nil
        }
    }

    /// Moves on when `e` is what this step asked for. Anything else (an earlier
    /// step's event, a later one's, a repeat) changes nothing. True when it moved.
    @discardableResult
    public mutating func handle(_ e: TourEvent) -> Bool {
        guard let wanted = Self.wanted(step), wanted(e) else { return false }
        return next()
    }

    /// The next card; false on the last, which ends the tour instead.
    @discardableResult
    public mutating func next() -> Bool {
        guard index + 1 < Self.steps.count else { return false }
        step = Self.steps[index + 1]
        return true
    }

    public mutating func back() {
        if index > 0 { step = Self.steps[index - 1] }
    }

    /// Whether this step's feature is off, so the card offers Turn on or Skip.
    static func featureOff(_ step: TourStep, _ vm: ViewModel?) -> Bool {
        guard let s = vm?.settings else { return false }
        switch step {
        case .shelf: return !s.shelf.enabled
        case .music: return !s.media.enabled
        default: return false
        }
    }

    /// Next is offered only where nothing can be seen happening.
    static func offersNext(_ step: TourStep, _ vm: ViewModel?) -> Bool {
        wanted(step) == nil || (step == .music && vm?.media == nil && !featureOff(step, vm))
    }

    static func title(_ step: TourStep) -> String {
        switch step {
        case .open: return "Open and close"
        case .tabs: return "Change tab"
        case .subPages: return "Sub-pages"
        case .keys: return "Keys"
        case .focus: return "Focus timer"
        case .shelf: return "Shelf"
        case .music: return "Music"
        case .agents: return "Agents"
        case .settings: return "Settings"
        case .done: return "That is the tour"
        }
    }

    static func line(_ step: TourStep, hasNotch: Bool, vm: ViewModel?) -> String {
        let shape = hasNotch ? "the notch" : "the black shape at the top"
        let off = featureOff(step, vm)
        switch step {
        case .open: return "Move the pointer away to close this, then hover or click \(shape) to open it again."
        case .tabs: return "Swipe sideways with two fingers, or press \u{2190} \u{2192}, to change tab."
        case .subPages: return "On Timer or Agents, swipe up or down, or press \u{2325}\u{2191} \u{2325}\u{2193}, for its other page."
        case .keys: return "Press ? (or Show keys) to see what the keys do on a page."
        case .focus: return "On Timer \u{203A} Focus, press play or Space to start a focus session."
        case .shelf:
            return off
                ? "Shelf keeps files dragged onto \(shape). It is off; turn it on or skip this step."
                : "Drag a file onto \(shape): it waits on the Shelf until you need it."
        case .music:
            if off { return "Music shows what any app plays. It is off; turn it on or skip this step." }
            return vm?.media == nil
                ? "When something plays, Music has Cover and Lyrics: swipe up or down to switch."
                : "On Music, swipe up or down, or press \u{2325}\u{2193}, for the lyrics."
        case .agents: return "Claude Code, Codex and Antigravity ask here. Answer this demo; it goes nowhere."
        case .settings:
            return "Open Settings: Look, Notch and Keyboard change the rest. Start tour again is in General."
        case .done: return "Everything else is in Settings. Have a good one."
        }
    }
}

/// The coach card over the open panel: title, one line, step dots, Back,
/// Skip tour and, where nothing can be detected, Next.
struct TourCard: View {
    let tour: Tour
    let vm: ViewModel?
    @ObservedObject var model: PanelState

    static let width: CGFloat = 340

    var body: some View {
        let step = tour.step
        let off = Tour.featureOff(step, vm)
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.s) {
                Text(verbatim: Tour.title(step)).nfont(.emphasis).foregroundStyle(NT.text1)
                Spacer(minLength: 0)
                Text(verbatim: "\(tour.index + 1) of \(Tour.steps.count)").nfont(.caption).foregroundStyle(NT.text3)
            }
            VText(Tour.line(step, hasNotch: model.hasNotch, vm: vm)).nfont(.body).foregroundStyle(NT.text2)
                .fixedSize(horizontal: false, vertical: true)
                // The text wraps at the card's width; the rows set no width of
                // their own, so one too wide shows in `TourTests`.
                .frame(width: Self.width - 2 * NSpace.l, alignment: .leading)
            if step == .agents { demoApproval }
            if off {
                HStack(spacing: NSpace.s) {
                    Spacer(minLength: 0)
                    TextPill(title: "Skip step", height: NControl.small) { model.app?.tourNext() }
                    TextPill(
                        title: "Turn on", tint: NT.onAccent, background: NT.accent, height: NControl.small,
                        weight: .semibold
                    ) { turnOn(step) }
                }
            } else if step == .keys {
                HStack {
                    Spacer(minLength: 0)
                    TextPill(title: "Show keys", height: NControl.small) { model.keysHelp = true }
                }
            }
            HStack(spacing: NSpace.s) {
                dots
                Spacer(minLength: 0)
                if tour.index > 0 { TextPill(title: "Back", height: NControl.small) { model.app?.tourBack() } }
                if step != .done { TextPill(title: "Skip tour", height: NControl.small) { model.app?.tourSkip() } }
                if !off && Tour.offersNext(step, vm) {
                    TextPill(
                        title: step == .done ? "Finish" : "Next", tint: NT.onAccent, background: NT.accent,
                        height: NControl.small, weight: .semibold
                    ) { model.app?.tourNext() }
                }
            }
        }
        .padding(NSpace.l)
        // As wide as its text, so the pill rows' spacers do not stretch it.
        .fixedSize()
        .background(squircle(NB.radiusPopover).fill(NB.tile))
        .shadow(color: NB.popoverShadow, radius: NB.popoverShadowRadius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Tour, step \(tour.index + 1) of \(Tour.steps.count): \(Tour.title(step))"))
    }

    private var dots: some View {
        HStack(spacing: NSpace.xs) {
            ForEach(Tour.steps.indices, id: \.self) { i in
                Circle().fill(i == tour.index ? NT.accent : NT.fillHi).frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }

    /// A stand-in request drawn here only. Its buttons move the tour on and
    /// nothing else: no command, no session, no agent.
    private var demoApproval: some View {
        HStack(spacing: NSpace.s) {
            StatusTag(title: "Demo", tone: .accentOutline)
            Text(verbatim: "Bash: npm test").nfont(.code).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: 0)
            TextPill(title: "Deny", height: NControl.small) { model.app?.tourEvent(.demoAnswered) }
            TextPill(title: "Allow", tint: .black, background: NT.allowFill, height: NControl.small) {
                model.app?.tourEvent(.demoAnswered)
            }
        }
        .padding(NSpace.s)
        .background(squircle(NB.radiusCell).fill(NB.control))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Demo approval, not a real request"))
    }

    private func turnOn(_ step: TourStep) {
        guard var s = model.view?.settings else { return }
        switch step {
        case .shelf: s.shelf.enabled = true
        case .music: s.media.enabled = true
        default: return
        }
        model.send(.setSettings(s))
    }
}
