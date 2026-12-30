import SwiftUI

/// Wellness in two pages: Overview, the topics with the most to say today,
/// and All numbers, one topic at a time beside a list. A swipe down or a
/// click on a card opens All numbers, a swipe up returns.
struct WellnessTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState

    var body: some View {
        if let w = vm.wellness {
            EverySecond(interval: 60) { now in
                let facts = WellnessPages.facts(w, body: vm.body, agents: connected, nowMs: now)
                let part = WellnessPages.part(now, dayMs: w.dayMs)
                ZStack {
                    if model.wellnessNumbers {
                        AllNumbers(w: w, facts: facts, part: part, wander: wander(w, facts, now), connected: connected, model: model)
                            .transition(.offset(y: Self.slide).combined(with: .opacity))
                    } else {
                        overview(WellnessPages.pick(facts, at: part), wander(w, facts, now))
                            .transition(.offset(y: -Self.slide).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Here, not in All numbers: a swipe from Overview steps to the first topic listed.
                .onAppear { model.wellnessTopics = AllNumbers.listed(facts) }
                .onChange(of: AllNumbers.listed(facts)) { _, t in model.wellnessTopics = t }
            }
        } else {
            OffState(symbol: "figure.mind.and.body", title: "Wellness is off", hint: "Your day at a glance, kept on this Mac.") {
                var s = vm.settings
                s.wellness.enabled = true
                model.send(.setSettings(s))
            }
        }
    }

    private var connected: Bool { AgentsText.anyConnected(vm.agents) }

    /// How far a page travels as it fades in or out.
    private static let slide: CGFloat = 40

    private func wander(_ w: WellnessView, _ facts: [WellnessFact], _ now: Int) -> [WanderDay.Bin] {
        guard let live = facts.first(where: { $0.topic == .wander })?.today else { return [] }
        return WanderDay.bins(w.presence, live: live, dayMs: w.dayMs, nowMs: now)
    }

    // MARK: Overview

    private func overview(_ p: WellnessPages.Pick, _ bins: [WanderDay.Bin]) -> some View {
        GoldenSplit(axis: .vertical, big: .first) {
            GoldenSplit(big: .first) {
                ForEach(p.wide.prefix(2), id: \.fact.topic) { wide($0, bins) }
            }
            if p.wide.count > 2 || p.small != nil || !p.rest.isEmpty {
                GoldenSplit(big: .first) {
                    if p.wide.count > 2 || p.small != nil {
                        GoldenSplit(big: .first) {
                            if p.wide.count > 2 { low(p.wide[2], bins) }
                            if let s = p.small { small(s) }
                        }
                    }
                    if p.wide.count > 3 {
                        low(p.wide[3], bins)
                    } else if !p.rest.isEmpty {
                        rest(p.rest)
                    } else if p.wide.count == 3, p.small == nil {
                        invite
                    }
                }
            }
        }
    }

    /// The fourth place while only three topics have numbers: what would fill it.
    private var invite: some View {
        let title = connected ? "Water and stretch" : "Agents"
        let line = connected ? "Two little gauges that remember for you." : "See how far your agents run without you."
        return Button {
            model.openSettings(connected ? .wellness : .agents)
        } label: {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                Text(verbatim: title).nfont(.bodyMedium).foregroundStyle(NT.text2)
                Text(verbatim: line).nfont(.caption).foregroundStyle(NT.text3).lineLimit(2)
                Spacer(minLength: 0)
                HStack(spacing: NSpace.xs) {
                    Image(systemName: "plus").glyph(NGlyph.small)
                    Text(verbatim: connected ? "Turn on" : "Connect\u{2026}").nfont(.bodyMedium)
                }
                .foregroundStyle(NT.text1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NPanel.insightInset)
            .wellnessCard()
        }
        .buttonStyle(CardPress())
        .keyFocus(squircle(NB.radiusTile)) {
            model.openSettings(connected ? .wellness : .agents)
        }
    }

    private func open(_ t: WellnessTopic) { model.showWellness(numbers: true, topic: t) }

    /// Title, bars, numbers: each in a row of its own, so no text is on a bar.
    private func wide(_ i: WellnessPages.Item, _ bins: [WanderDay.Bin]) -> some View {
        let f = i.fact
        return Button {
            open(f.topic)
        } label: {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                heading(i)
                chart(f, bins)
                HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
                    // What does not fit is left out whole: today's number is never cut.
                    ViewThatFits(in: .horizontal) {
                        context(f, yesterday: true)
                        context(f, yesterday: false)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    today(f)
                }
                .nfont(.caption).foregroundStyle(NT.text2)
            }
            .padding(NPanel.insightInset)
            .wellnessCard()
        }
        .buttonStyle(CardPress())
        .keyFocus(squircle(NB.radiusTile)) { open(f.topic) }
        .help(i.say.line)
    }

    /// A wide card in the low row: the bars beside the number, not above it.
    private func low(_ i: WellnessPages.Item, _ bins: [WanderDay.Bin]) -> some View {
        let f = i.fact
        return Button {
            open(f.topic)
        } label: {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                heading(i)
                HStack(alignment: .bottom, spacing: NSpace.m) {
                    chart(f, bins)
                    HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) { today(f) }
                        .nfont(.caption).foregroundStyle(NT.text2)
                }
            }
            .padding(NPanel.insightInset)
            .wellnessCard()
        }
        .buttonStyle(CardPress())
        .keyFocus(RoundedRectangle(cornerRadius: NT.radiusContainer, style: .continuous)) { open(f.topic) }
        .help(i.say.line)
    }

    /// The title and what to make of it; in a narrow card "Beta" goes first, then the tag.
    private func heading(_ i: WellnessPages.Item) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: NSpace.xs) {
                TopicTitle(topic: i.fact.topic).fixedSize()
                Spacer(minLength: NSpace.xs)
                TakeawayTag(say: i.say)
            }
            HStack(alignment: .top, spacing: NSpace.xs) {
                TopicTitle(topic: i.fact.topic, beta: false).fixedSize()
                Spacer(minLength: NSpace.xs)
                TakeawayTag(say: i.say)
            }
            TopicTitle(topic: i.fact.topic)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ f: WellnessFact, _ bins: [WanderDay.Bin]) -> some View {
        Group {
            if f.topic == .wander { WanderChart(bins: bins) } else { DayBars(fact: f) }
        }
        .frame(maxHeight: .infinity)
    }

    private func context(_ f: WellnessFact, yesterday: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
            if f.topic == .wander { Text(verbatim: "fills while you are away") }
            if let u = f.usual { Text(verbatim: "avg \(f.topic.shortText(u))") }
            if yesterday, let y = f.yesterday { Text(verbatim: "yesterday \(f.topic.shortText(y))") }
        }
        .lineLimit(1).fixedSize()
    }

    @ViewBuilder private func today(_ f: WellnessFact) -> some View {
        Text(verbatim: f.topic == .wander ? "now" : "today").fixedSize()
        Text(verbatim: f.today.map(f.topic.shortText) ?? "\u{2013}").nfont(.display).foregroundStyle(NT.text1).fixedSize()
    }

    /// A count and its usual; what to make of it is in the tooltip and one click down.
    private func small(_ i: WellnessPages.Item) -> some View {
        let f = i.fact
        return Button {
            open(f.topic)
        } label: {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                TopicTitle(topic: f.topic)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: f.today.map(f.topic.text) ?? "\u{2013}").nfont(.display).foregroundStyle(NT.text1)
                    Spacer(minLength: 0)
                    if let u = f.usual {
                        Text(verbatim: "avg \(f.topic.text(u))").nfont(.caption).foregroundStyle(NT.text3)
                    }
                }
            }
            .padding(NSpace.l)
            .wellnessCard()
        }
        .buttonStyle(CardPress())
        .keyFocus(squircle(NB.radiusTile)) { open(f.topic) }
        .help(i.say.line)
    }

    /// The next three, as rows on the panel itself.
    private func rest(_ items: [WellnessPages.Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.fact.topic) { n, i in
                if n > 0 { Hairline() }
                Button {
                    open(i.fact.topic)
                } label: {
                    HStack(spacing: NSpace.xs) {
                        Text(verbatim: i.fact.topic.shortName).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1).minimumScaleFactor(
                            0.85)
                        Spacer(minLength: 0)
                        Text(verbatim: i.fact.today.map(i.fact.topic.shortText) ?? "\u{2013}")
                            .nfont(.captionStrong).foregroundStyle(NT.text1).fixedSize()
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .rowHover()
                }
                .buttonStyle(.plain)
                .keyFocus(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous)) { open(i.fact.topic) }
                .help(i.say.line)
            }
        }
        .padding(.horizontal, NSpace.l)
        .padding(.vertical, NSpace.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - All numbers

/// The list of topics and one topic's week (or wander's day).
private struct AllNumbers: View {
    let w: WellnessView
    let facts: [WellnessFact]
    let part: WellnessPages.Part
    let wander: [WanderDay.Bin]
    let connected: Bool
    @ObservedObject var model: PanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = facts.first { $0.topic == model.wellnessTopic } ?? facts.first
        return HStack(spacing: 0) {
            sidebar(shown?.topic).frame(width: NB.sidebarWidth)
            Rectangle().fill(NT.hairline).frame(width: 1).accessibilityHidden(true)
            if let shown {
                detail(shown).id(shown.topic)
                    .paneSlide(model, reduceMotion: reduceMotion)
                    .padding(.vertical, NSpace.xs)
                    .padding(.leading, NSpace.l)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The topics as the sidebar lists them: yours, then the agents'.
    static func listed(_ facts: [WellnessFact]) -> [WellnessTopic] {
        facts.filter { !$0.topic.isAgents }.map(\.topic) + facts.filter { $0.topic.isAgents }.map(\.topic)
    }

    private func sidebar(_ on: WellnessTopic?) -> some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            row("Overview", on: false, icon: Image(systemName: "arrow.up").glyph(NGlyph.regular)) {
                model.showWellness(numbers: false)
            }
            ScrollViewReader { proxy in
                NotchScroll {
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        ForEach([false, true].filter { a in !a || !connected || facts.contains { $0.topic.isAgents } }, id: \.self) {
                            agents in
                            SectionLabel(text: agents ? "Agents" : "You")
                                .padding(.leading, NSpace.m).padding(.top, NSpace.xs)
                            ForEach(facts.filter { $0.topic.isAgents == agents }, id: \.topic) { f in
                                let t = f.topic
                                row(
                                    t.shortName, on: t == on,
                                    icon: Image(systemName: t.symbol).glyph(NB.sidebarGlyph),
                                    tone: WellnessPages.say(f, at: part).tone
                                ) { model.wellnessTopic = t }
                                .id(t)
                            }
                            if agents, !connected {
                                row("Connect\u{2026}", on: false, icon: Image(systemName: "plus").glyph(NGlyph.regular)) {
                                    model.openSettings(.agents)
                                }
                                .help("Connect Claude Code or another agent in Settings \u{203A} Agents to see its numbers here")
                            }
                        }
                    }
                }
                .onAppear { if let on { proxy.scrollTo(on) } }
                .onChange(of: on) { _, t in if let t { proxy.scrollTo(t) } }
            }
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
            .background {
                GeometryReader { g in
                    let frame = g.frame(in: .global)
                    Color.clear
                        .onAppear { model.wellnessSidebarFrame = frame }
                        .onChange(of: frame) { _, f in model.wellnessSidebarFrame = f }
                }
            }
        }
        .padding(.trailing, NSpace.s)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ title: String, on: Bool, icon: some View, tone: Takeaway.Tone? = nil, _ go: @escaping () -> Void) -> some View {
        SidebarRow(title: title, on: on, icon: icon, tone: tone, go: go)
    }

    private func detail(_ f: WellnessFact) -> some View {
        let say = WellnessPages.say(f, at: part)
        let t = f.topic
        return VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.s) {
                TopicTitle(topic: t, type: .title)
                Spacer(minLength: 0)
                if let d = say.delta {
                    Text(verbatim: (d > 0 ? "+" : "\u{2212}") + "\(abs(d))%").nfont(.captionStrong)
                        .foregroundStyle(say.tone == .cheer ? NT.cheer : NT.text2)
                }
                TakeawayTag(say: say)
            }
            Text(verbatim: say.line).nfont(.body).foregroundStyle(NT.text2).lineLimit(1).minimumScaleFactor(0.9)
            HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
                Text(verbatim: f.today.map(t.text) ?? "\u{2013}").nfont(.heroSmall).foregroundStyle(NT.text1)
                Text(verbatim: t.unit).nfont(.body).foregroundStyle(NT.text2)
            }
            .lineLimit(1)
            if t == .wander {
                WanderChart(bins: wander, axis: true).padding(.top, NSpace.xs)
            } else {
                Text(verbatim: compared(f)).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                DayBars(fact: f, labels: days(f)).frame(maxHeight: .infinity)
            }
            HStack {
                Text(verbatim: t.how)
                Spacer(minLength: NSpace.xs)
                Text(verbatim: t == .wander ? "shaded = away" : peak(f))
            }
            .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
        }
    }

    private func compared(_ f: WellnessFact) -> String {
        [f.yesterday.map { "\(f.topic.text($0)) yesterday" }, f.usual.map { "\(f.topic.text($0)) week avg" }]
            .compactMap { $0 }.joined(separator: " \u{b7} ")
    }

    /// "Thu" … "Today" for the values there are.
    private func days(_ f: WellnessFact) -> [String] {
        (1..<max(1, f.values.count)).reversed().map { WellnessText.weekdayShort(w.dayMs - $0 * 86_400_000) } + ["Today"]
    }

    private func peak(_ f: WellnessFact) -> String {
        guard f.values.count > 1, let top = f.values.compactMap({ $0 }).max(), top > 0,
            let i = f.values.lastIndex(of: top)
        else { return "" }
        let d = days(f)
        return "peak " + (i == f.values.count - 1 ? "today" : d.indices.contains(i) ? d[i] : "")
    }
}

// MARK: - Pieces

private struct TopicTitle: View {
    let topic: WellnessTopic
    var type: NType = .bodyMedium
    var beta = true

    var body: some View {
        HStack(spacing: NSpace.xs) {
            Text(verbatim: topic.name).nfont(type).foregroundStyle(type == .title ? NT.text1 : NT.text2)
                .lineLimit(1).minimumScaleFactor(0.9)
            if beta, topic.isBeta { StatusTag(title: "Beta") }
        }
    }
}

private struct TakeawayTag: View {
    let say: Takeaway

    var body: some View {
        StatusTag(title: say.badge, tone: say.tone == .cheer ? .cheer : say.tone == .invite ? .invite : .strong)
            .lineLimit(1).fixedSize()
    }
}

/// A row of a page's sidebar (Settings, Wellness › All numbers, Utilities).
/// `tone` puts a dot at the end: green going well, amber worth a look.
struct SidebarRow<Icon: View>: View {
    let title: String
    let on: Bool
    let icon: Icon
    var tone: Takeaway.Tone? = nil
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            HStack(spacing: NSpace.s) {
                icon.activeSymbol(on).frame(width: 20).foregroundStyle(on ? NB.text1 : NB.text3).accessibilityHidden(true)
                // Two lines for the long names; cut off, "Timer & brea\u{2026}" said nothing.
                Text(verbatim: title).nfont(on ? .emphasis : .body).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let tone, tone != .calm {
                    // Filled or a ring, so the two differ without colour.
                    Circle().strokeBorder(tone == .cheer ? NT.cheer : NT.warning, lineWidth: tone == .cheer ? 3 : 1.5)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel(Text(verbatim: tone == .cheer ? "Going well" : "Worth a look"))
                }
            }
            .foregroundStyle(on ? NB.text1 : NB.text2)
            .padding(.horizontal, NSpace.s)
            .frame(minHeight: NB.sidebarRow)
            .background(on ? NB.control : Color.clear, in: squircle(NB.radiusButton))
            .contentShape(Rectangle())
            .rowHover(inset: 0)
        }
        .buttonStyle(.plain)
        .keyFocus(squircle(NB.radiusButton), action: go)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension View {
    /// A full-size card, cut by its corners (Wellness and Utilities overviews).
    func wellnessCard() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(squircle(NB.radiusTile))
            .tileBackground(squircle(NB.radiusTile))
            .contentShape(Rectangle())
    }
}

/// A whole card as a button: it leans towards the pointer, and gives a
/// little when pressed.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Press(label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Press<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hover = false

        var body: some View {
            label
                .scaleEffect(NMotion.reduced ? 1 : pressed ? 0.99 : hover ? 1.012 : 1)
                .animation(NMotion.fast, value: hover)
                .animation(NMotion.fast, value: pressed)
                .onHover { hover = $0 }
        }
    }
}
