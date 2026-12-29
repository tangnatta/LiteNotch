import SwiftUI

// Settings › Notch: which running activity the closed notch shows first,
// which it shows beside it, and which it leaves to Home. The preview at
// the top draws the real closed-notch view for a chosen situation, so what the
// user sets is what they will see.

/// The rule the core applies (`Core::compact`), repeated here only so the
/// settings preview can show its result without a round trip.
public enum NotchPriority {
    /// The activities running in a made-up situation, for the preview.
    public struct Situation: Equatable, Identifiable {
        public var id: String
        public var title: String
        public var running: [ActivityKind]
        public var waiting: Bool
    }

    public static let situations: [Situation] = [
        Situation(id: "meeting", title: "Meeting soon", running: [.pomodoro, .calendar], waiting: false),
        Situation(id: "music", title: "Focus + music", running: [.pomodoro, .media], waiting: false),
        Situation(id: "agent", title: "Agent waiting", running: [.pomodoro], waiting: true),
        Situation(id: "busy", title: "Everything", running: NotchConfig.liveOrder, waiting: true),
    ]

    /// What the closed notch shows of `running` under `config`: the first
    /// in the order, and the second if two places are on.
    public static func resolve(_ running: [ActivityKind], config: NotchConfig) -> (first: ActivityKind?, second: ActivityKind?) {
        let order = normalizedOrder(config.order)
        var shown = order.filter { running.contains($0) && !config.hidden.contains($0) }
        // Both on share the microphone's place.
        if shown.contains(.mic) { shown.removeAll { $0 == .camera } }
        return (shown.first, config.twoPlaces && shown.count > 1 ? shown[1] : nil)
    }

    /// Whether the camera shares the microphone's place.
    static func sharesMicPlace(_ running: [ActivityKind], config: NotchConfig) -> Bool {
        [ActivityKind.mic, .camera].allSatisfy { running.contains($0) && !config.hidden.contains($0) }
    }

    /// Every live activity once: the given order first, anything it lacks
    /// after it, except a missing microphone or camera, which goes first.
    /// Mirrors `NotchConfig::normalized`.
    public static func normalizedOrder(_ order: [ActivityKind]) -> [ActivityKind] {
        var out: [ActivityKind] = []
        let privacy = [ActivityKind.mic, .camera].filter { !order.contains($0) }
        for kind in privacy + order + NotchConfig.liveOrder where NotchConfig.liveOrder.contains(kind) && !out.contains(kind) {
            out.append(kind)
        }
        return out
    }

    /// `order` with `kind` moved one place up (`by: -1`) or down (`by: 1`).
    public static func move(_ kind: ActivityKind, by step: Int, in order: [ActivityKind]) -> [ActivityKind] {
        var out = normalizedOrder(order)
        guard let i = out.firstIndex(of: kind) else { return out }
        let j = i + step
        guard out.indices.contains(j) else { return out }
        out.swapAt(i, j)
        return out
    }

    /// Whether the closed notch shows `kind` when it runs. The microphone
    /// and camera have one switch each: watching for them and showing them.
    public static func isShown(_ kind: ActivityKind, config: NotchConfig) -> Bool {
        let watched = kind == .mic ? config.micInUse : kind == .camera ? config.cameraInUse : true
        return watched && !config.hidden.contains(kind)
    }

    /// The row's switch.
    public static func setShown(_ kind: ActivityKind, _ on: Bool, config: inout NotchConfig) {
        config.hidden.removeAll { $0 == kind }
        switch kind {
        case .mic: config.micInUse = on
        case .camera: config.cameraInUse = on
        default: if !on { config.hidden.append(kind) }
        }
    }

    /// What "Reset" goes back to. Watching the microphone and camera is kept:
    /// resetting an order must neither start nor silently stop it.
    public static func reset(_ config: NotchConfig) -> NotchConfig {
        var out = NotchConfig.default
        out.micInUse = config.micInUse
        out.cameraInUse = config.cameraInUse
        return out
    }

    /// A situation's activities that can show at all under `config`.
    private static func running(_ situation: Situation, config: NotchConfig) -> [ActivityKind] {
        situation.running.filter { isShown($0, config: config) || config.hidden.contains($0) }
    }

    public static func name(_ kind: ActivityKind) -> String {
        switch kind {
        case .meeting: return "Meeting agenda"
        case .calendar: return "Event about to start"
        case .timer: return "Countdown timer"
        case .pomodoro: return "Focus session"
        case .media: return "Music"
        case .caffeine: return "Keep awake"
        case .mic: return "Microphone in use"
        case .camera: return "Camera in use"
        case .agent: return "Agent working"
        case .day: return "Day progress"
        case .body: return "Water, stretch and wander"
        default: return kind.rawValue
        }
    }

    public static func symbol(_ kind: ActivityKind) -> String {
        switch kind {
        case .meeting: return "person.2.fill"
        case .calendar: return "calendar"
        case .timer: return "hourglass"
        case .pomodoro: return ClosedActivityView.focusSymbol
        case .media: return "music.note"
        case .caffeine: return "cup.and.heat.waves.fill"
        case .mic: return "mic.fill"
        case .camera: return "video.fill"
        case .agent: return "terminal.fill"
        case .day: return "sun.max.fill"
        case .body: return "drop.fill"
        default: return "circle"
        }
    }

    /// A still stand-in for a running activity, for the preview.
    static func sample(_ kind: ActivityKind) -> CompactView {
        func view(_ title: String, _ value: String) -> CompactView {
            CompactView(kind: kind, title: title, value: value, endsAtMs: nil, totalSecs: nil, count: 1)
        }
        switch kind {
        case .meeting: return view("Stand-up", "3:12")
        case .calendar: return view("Design review", "4:59")
        case .timer: return view("Timer", "12:40")
        case .pomodoro: return view("Focus", "9:59")
        case .media: return view("Weightless", "Marconi Union")
        case .caffeine: return view("Awake", "")
        case .mic: return view("Microphone", "")
        case .camera: return view("Camera", "")
        case .agent: return view("api", "working")
        case .day: return view("Day", "37%")
        case .body: return view("Water", "48%")
        default: return view("", "")
        }
    }

    /// What the preview draws for a situation.
    public static func content(for situation: Situation, config: NotchConfig) -> ClosedContent {
        let running = running(situation, config: config)
        let (first, second) = resolve(running, config: config)
        let both = sharesMicPlace(running, config: config)
        func shown(_ kind: ActivityKind) -> CompactView {
            var view = sample(kind)
            view.cameraToo = kind == .mic && both
            return view
        }
        return ClosedContent(
            primary: first.map(shown), secondary: second.map(shown),
            waiting: situation.waiting && config.waitingDot,
            // Drawn only by the preview without a notch.
            waitingCount: config.waitingCount ? 2 : 0)
    }

    /// One line saying what the preview shows and what it leaves out.
    public static func explanation(for situation: Situation, config: NotchConfig) -> String {
        let running = running(situation, config: config)
        let (first, second) = resolve(running, config: config)
        let both = sharesMicPlace(running, config: config)
        let merged = both && (first == .mic || second == .mic)
        let rest = running.filter { $0 != first && $0 != second && !(merged && $0 == .camera) }.map(Self.name)
        func name(_ kind: ActivityKind) -> String {
            kind == .mic && both ? "Microphone and camera" : Self.name(kind)
        }
        var parts: [String] = []
        switch (first, second) {
        case (nil, _): parts.append("Nothing in the notch.")
        case (let a?, nil): parts.append("\(name(a)) only.")
        case (let a?, let b?): parts.append("\(name(a)) first, \(name(b).lowercased()) beside it.")
        }
        if !rest.isEmpty { parts.append("On Home only: \(rest.map { $0.lowercased() }.joined(separator: ", ")).") }
        if situation.waiting { parts.append(config.waitingDot ? "The dot: an agent is waiting." : "No sign of the waiting agent.") }
        return parts.joined(separator: " ")
    }
}

/// The settings pane.
struct NotchPriorityPane: View {
    @Binding var config: NotchConfig
    /// The countdown ring round an approval's dot (`agent.approval_ring`).
    @Binding var ring: Bool
    let island: Bool
    /// Whether this display has a camera housing.
    var hasNotch = true
    /// The closed notch's colours and material, as the real one draws them.
    var appearance = AppearanceConfig.default
    @State private var situation = NotchPriority.situations[0]

    private var order: [ActivityKind] { NotchPriority.normalizedOrder(config.order) }

    /// Which of the four layouts the preview is drawn in.
    static func layoutName(island: Bool, hasNotch: Bool) -> String {
        "\(island ? "Island" : "Attached"), \(hasNotch ? "beside the camera notch" : "no camera notch")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            preview
            header("Order")
            HStack(alignment: .center, spacing: NSpace.m) {
                Text(
                    verbatim:
                        "Highest running wins. The eye keeps one out of the notch; for the microphone and camera it also stops watching."
                )
                .nfont(.caption).foregroundStyle(NT.text3)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                TextPill(title: "Reset", tint: NT.text2, height: NControl.small) { config = NotchPriority.reset(config) }
                    .help("Back to the order LiteNotch comes with")
                    .disabled(config == NotchPriority.reset(config))
                    .opacity(config == NotchPriority.reset(config) ? NT.disabledOpacity : 1)
            }
            VStack(spacing: NSpace.xxs) {
                ForEach(Array(order.enumerated()), id: \.element) { index, kind in
                    row(kind, index: index)
                }
            }
            header("Beside it")
            option("Show two at once", "The second activity sits beside the first.", $config.twoPlaces)
            option(
                "Dot when an agent is waiting", "Until you open the session or go to its terminal.",
                $config.waitingDot)
            option("Count the waiting agents", "Only on displays without a notch.", $config.waitingCount)
            option("Countdown ring", "A ring round the approval dot drains as time runs out.", $ring)
        }
    }

    /// The closed notch as this display and style draw it, for a chosen situation.
    private var preview: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            // Labelled: alone, three of five persona reviewers took the
            // examples for a setting (Dec 2026).
            HStack(spacing: NSpace.s) {
                Text(verbatim: "Preview").nfont(.captionStrong).foregroundStyle(NT.text2)
                Spacer(minLength: 4)
                Text(verbatim: Self.layoutName(island: island, hasNotch: hasNotch))
                    .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
            }
            NotchPreview(
                content: NotchPriority.content(for: situation, config: config), island: island,
                hasNotch: hasNotch, appearance: appearance)
            SegmentedPill(
                options: NotchPriority.situations.map { (value: $0.id, title: $0.title) },
                selection: Binding(
                    get: { situation.id },
                    set: { id in situation = NotchPriority.situations.first { $0.id == id } ?? situation }),
                label: "Situation to preview", height: NControl.small
            )
            .frame(maxWidth: .infinity)
            Text(verbatim: NotchPriority.explanation(for: situation, config: config))
                .nfont(.caption).foregroundStyle(NT.text2)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .topLeading)
        }
    }

    @ViewBuilder private func header(_ title: String) -> some View {
        Hairline().padding(.vertical, NSpace.xxs)
        SectionLabel(text: title)
    }

    private func option(_ title: String, _ caption: String, _ value: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                Text(verbatim: title).nfont(.body).foregroundStyle(NT.text1)
                Text(verbatim: caption).nfont(.caption).foregroundStyle(NT.text3)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            NotchToggle(isOn: value, label: title)
        }
        .frame(minHeight: 22)
    }

    private func row(_ kind: ActivityKind, index: Int) -> some View {
        let shown = NotchPriority.isShown(kind, config: config)
        let name = NotchPriority.name(kind)
        return HStack(spacing: NSpace.s) {
            Text(verbatim: "\(index + 1)").nfont(.caption).monospacedDigit().foregroundStyle(NT.text3)
                .frame(width: 12, alignment: .trailing)
            SymbolIcon(name: NotchPriority.symbol(kind), size: NGlyph.small)
                .foregroundStyle(shown ? NT.text1 : NT.text3).frame(width: 18)
            Text(verbatim: name).nfont(.body).foregroundStyle(shown ? NT.text1 : NT.text3).lineLimit(1)
            Spacer(minLength: 4)
            arrow("chevron.up", "Move \(name) up", enabled: index > 0) {
                config.order = NotchPriority.move(kind, by: -1, in: config.order)
            }
            arrow("chevron.down", "Move \(name) down", enabled: index < order.count - 1) {
                config.order = NotchPriority.move(kind, by: 1, in: config.order)
            }
            IconButton(
                symbol: shown ? "eye" : "eye.slash", label: shown ? "Hide \(name) from the notch" : "Show \(name) in the notch",
                size: NGlyph.small, frame: NControl.small, help: shown ? "Shown in the notch" : "Kept out of the notch"
            ) { NotchPriority.setShown(kind, !shown, config: &config) }
        }
        .padding(.leading, NSpace.xxs)
        .frame(height: 26)
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).glyph(NGlyph.tiny, .bold)
                .foregroundStyle(NT.text2)
                .frame(width: NControl.regular, height: NControl.regular)
                .background(NT.fill, in: RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
                .contentShape(Rectangle())
                .controlHover(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
        }
        .buttonStyle(.plain)
        .dimmedWhenDisabled(!enabled)
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// A strip of menu bar with the closed notch in it, drawn by the same view
/// and sized by the same layout the real notch uses, for this kind of
/// display (with or without a camera housing) and the chosen style.
struct NotchPreview: View {
    let content: ClosedContent
    let island: Bool
    var hasNotch = true
    /// Drawn as the real closed notch is: black, or the theme's colour or
    /// glass when Closed notch follows the theme (never beside a camera).
    var appearance = AppearanceConfig.default
    @Environment(\.colorScheme) private var scheme

    /// The stand-in screen: a 32 pt menu bar; a notch a little narrower
    /// than a MacBook's so two activities fit in the pane.
    static let bar: CGFloat = 32
    static let notchWidth: CGFloat = 150

    /// The layout the preview is drawn with.
    static func layout(island: Bool, hasNotch: Bool) -> NotchLayout {
        NotchLayout(
            style: island ? .island : .attached,
            notch: CGSize(width: hasNotch ? notchWidth : NotchGeometry.fallbackSize.width, height: bar),
            hasNotch: hasNotch, menuBarHeight: bar)
    }

    /// Width of the black shape: exactly what the layout gives the content.
    static func shapeWidth(_ layout: NotchLayout, content: ClosedContent) -> CGFloat {
        let width = layout.size(for: .closed, content: content).width
        return layout.island ? width : width - 2 * NotchGeometry.closedEar
    }

    /// The panel's scheme is the theme's, so the closed scheme follows from it.
    var closedScheme: ColorScheme { appearance.closedScheme(system: scheme, hardwareNotch: hasNotch) }

    @ViewBuilder private func fill<S: Shape>(_ shape: S) -> some View {
        if appearance.closedDrawsGlass(hardwareNotch: hasNotch, minimized: false) {
            PanelFill(shape: shape, glass: true)
        } else {
            shape.fill(appearance.closedFollowsTheme(hardwareNotch: hasNotch) ? NT.panel : Color.black)
        }
    }

    var body: some View {
        let layout = Self.layout(island: island, hasNotch: hasNotch)
        let width = Self.shapeWidth(layout, content: content)
        let wings = layout.wings(for: content)
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous).fill(NT.fillHi)
            Group {
                if island {
                    ClosedActivityView(
                        content: content, notchWidth: layout.centerWidth, ear: 0,
                        wing: wings.left, rightWing: wings.right,
                        edgePadding: NotchGeometry.islandWingPadding,
                        artworkSize: layout.artworkSize,
                        artworkInset: layout.artworkInset,
                        oneRow: layout.oneRow
                    )
                    .frame(width: width, height: layout.capsuleHeight)
                    .background { fill(Capsule()) }
                    .padding(.top, NotchGeometry.islandMargin)
                } else {
                    ClosedActivityView(
                        content: content, notchWidth: layout.notch.width, ear: 0,
                        wing: wings.left, rightWing: wings.right, oneRow: layout.oneRow,
                        mediaEdge: layout.mediaEdge
                    )
                    .frame(width: width, height: Self.bar)
                    .background {
                        fill(
                            UnevenRoundedRectangle(
                                bottomLeadingRadius: NotchGeometry.closedBottomRadius,
                                bottomTrailingRadius: NotchGeometry.closedBottomRadius, style: .continuous))
                    }
                }
            }
            .environment(\.colorScheme, closedScheme)
            // Uneven sides: the notch stays in the middle, as in the app.
            .offset(x: layout.oneRow ? 0 : (wings.right - wings.left) / 2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.bar + 10)
        .clipShape(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Preview: \(ClosedActivityView.spoken(content))"))
    }
}
