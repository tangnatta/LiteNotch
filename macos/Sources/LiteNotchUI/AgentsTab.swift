import SwiftUI

struct AgentsTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.clockOffsetMs) private var offset

    private var send: (ShellCommand) -> Void { model.send }
    private var anyConnected: Bool { AgentsText.anyConnected(vm.agents) }

    var body: some View {
        VStack(spacing: NSpace.m) {
            HStack(spacing: NSpace.m) {
                SegmentedPill(
                    options: [(AgentsPane.sessions, "Sessions"), (AgentsPane.usage, "Usage")],
                    selection: $model.agentsPane, label: "Agents view")
                Spacer(minLength: 4)
                // Disconnecting lives in Settings › Agents; here only the way in.
                if model.agentsPane == .sessions && !anyConnected && !vm.agents.sessions.isEmpty {
                    connectButton
                }
            }
            .frame(height: NControl.regular)
            switch model.agentsPane {
            case .sessions:
                if vm.agents.sessions.isEmpty {
                    empty
                } else {
                    sessions
                }
            case .usage:
                UsagePane(usage: vm.usage, statusline: vm.agents.statuslineInstalled, send: send)
                    // Looking at the limits is a reason to read them (at most
                    // every 3 minutes, and only with the reading turned on).
                    .onAppear {
                        if vm.settings.agent.oauthUsage { model.refreshClaudeCodeLogin(force: false) }
                        model.app?.antigravity.refresh()
                    }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if anyConnected {
            EmptyState(
                symbol: "terminal", title: "No sessions yet",
                hint: "Start a connected agent in a terminal and it shows up here.")
        } else {
            EmptyState(
                symbol: "terminal", title: "No coding agent connected",
                hint: "Connect Claude Code, Codex or Antigravity to see their sessions here."
            ) {
                connectButton
            }
        }
    }

    private var connectButton: some View {
        TextPill(title: "Connect an agent", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
            model.openSettings(.agents)
        }
        .help("Opens Settings \u{203A} Agents, with every agent LiteNotch can connect to")
    }

    private var sessions: some View {
        let now = nowMs(Date(), offset: offset)
        return NotchScroll {
            ForEach(Array(vm.agents.sessions.enumerated()), id: \.element.id) { i, s in
                Button {
                    model.openSession(s)
                } label: {
                    SessionRow(session: s, now: now)
                }
                .buttonStyle(.plain)
                .rowHover()
                .help(s.app == nil ? "Its terminal is not known yet" : "Show this session\u{2019}s window")
                if i < vm.agents.sessions.count - 1 { Hairline().padding(.horizontal, NSpace.s) }
            }
            .padding(.horizontal, NSpace.s)
        }
        .padding(.horizontal, -6)
    }
}

/// Project, state and age; under them which agent it is and its last words.
struct SessionRow: View {
    let session: AgentSession
    let now: Int

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.m) {
                VText(session.project).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                StatusChip(status: session.status)
                Spacer(minLength: 0)
                Text(verbatim: Format.relative(from: session.lastEventMs, nowMs: now))
                    .nfont(.caption).foregroundStyle(NT.text3)
                if session.app != nil {
                    Image(systemName: "arrow.up.forward").glyph(NGlyph.tiny)
                        .foregroundStyle(NT.text3)
                }
            }
            HStack(spacing: NSpace.s) {
                Text(verbatim: Format.agentName(sessionId: session.id))
                    .nfont(.captionStrong).foregroundStyle(NT.text3).fixedSize()
                if let m = session.lastMessage, !m.isEmpty {
                    VText(m).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
                }
            }
        }
        .padding(.vertical, NSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(Format.sessionDetail(session))
    }
}

struct StatusChip: View {
    let status: AgentStatus

    var body: some View {
        let tone: StatusTag.Tone =
            switch status {
            case .waitingApproval: .accent
            case .waitingInput: .accentOutline
            case .working: .strong
            default: .neutral
            }
        StatusTag(title: Format.statusLabel(status), tone: tone)
    }
}

// MARK: - Usage

enum UsageText {
    /// A limit bar's colour in the panel: the text colour, the accent from
    /// 80 %, red from 95 % (the notch's own gauges are styled apart).
    static func limitTint(_ pct: Double) -> Color {
        pct >= 95 ? NT.deny : (pct >= 80 ? NT.accent : NT.text1)
    }

    static let offer = "Show your Claude Code usage limits here."
    static let waiting = "Usage limits appear after your next Claude Code message."
    static let tokensHint = "Usage appears after your first message to Claude Code, Codex or Antigravity."
    static let costHint =
        "What this use would cost at API list prices, from the agents\u{2019} own logs. A plan bills differently; Gemini has no price here."
    static let codexWaiting = "Limits reset. They update after Codex\u{2019}s next reply."
}

/// Limits on the left, one group per agent that reports them; Claude
/// Code's tokens this week on the right.
struct UsagePane: View {
    let usage: UsageSnapshot
    /// Whether LiteNotch is Claude Code's status line; nil when unknown.
    var statusline: Bool?
    var send: (ShellCommand) -> Void = { _ in }
    /// The chart's unit: tokens or estimated cost. Not saved.
    @State private var chartCost = false
    /// The bar under the pointer; its day replaces the legend.
    @State private var hoveredDay: Int?
    /// Models and projects over the seven days instead of today.
    @State private var sharesWeek = false
    @Environment(\.clockOffsetMs) private var offset

    private var hasClaudeLimits: Bool {
        usage.fiveHour != nil || usage.sevenDay != nil || usage.web.contains { $0.id == ClaudeAppSignIn.accountId }
    }
    private var hasCodexLimits: Bool { usage.codex?.primary != nil || usage.codex?.secondary != nil }
    private var antigravityGroups: [QuotaGroup] { usage.antigravity?.groups.filter { !$0.windows.isEmpty } ?? [] }

    var body: some View {
        if !hasClaudeLimits && !hasCodexLimits && antigravityGroups.isEmpty && !Format.hasTokenData(usage) {
            if statusline == true {
                EmptyState(
                    symbol: "chart.bar", title: "No usage yet",
                    hint: "\(UsageText.waiting)\n\(UsageText.tokensHint)"
                )
                .padding(.horizontal, 40)
            } else {
                EmptyState(symbol: "chart.bar", title: "No usage yet", hint: UsageText.offer) {
                    showLimitsButton
                }
                .padding(.horizontal, 40)
            }
        } else {
            HStack(alignment: .top, spacing: NPanel.leadCardGap) {
                limits.frame(width: NPanel.leadCardWidth)
                breakdown.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: Limits

    private var limits: some View {
        Card(padding: 12, expand: true) {
            let now = nowMs(Date(), offset: offset)
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.l) {
                    VStack(alignment: .leading, spacing: NSpace.s) {
                        SectionLabel(text: "Claude Code")
                        if let w = usage.fiveHour {
                            windowRow("5-hour", w.usedPct, w.resetsAtMs, 300, now)
                        }
                        if let w = usage.sevenDay {
                            windowRow("7-day", w.usedPct, w.resetsAtMs, 10_080, now)
                        }
                        if !hasClaudeLimits {
                            Text(verbatim: statusline == true ? UsageText.waiting : UsageText.offer)
                                .nfont(.caption).foregroundStyle(NT.text3).fixedSize(horizontal: false, vertical: true)
                            if statusline != true { showLimitsButton }
                        }
                    }
                    if let app = usage.web.first(where: { $0.id == ClaudeAppSignIn.accountId }) {
                        VStack(alignment: .leading, spacing: NSpace.s) {
                            SectionLabel(text: "Claude Desktop")
                            if let w = app.fiveHour { windowRow("5-hour", w.usedPct, w.resetsAtMs, 300, now) }
                            if let w = app.sevenDay { windowRow("7-day", w.usedPct, w.resetsAtMs, 10_080, now) }
                            if app.fiveHour == nil && app.sevenDay == nil {
                                Text(verbatim: app.error ?? "Read when you come to Claude Desktop.")
                                    .nfont(.caption).foregroundStyle(app.error != nil ? NT.deny : NT.text3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if let codex = usage.codex, hasCodexLimits {
                        let windows = [codex.primary, codex.secondary].compactMap { $0 }
                        VStack(alignment: .leading, spacing: NSpace.s) {
                            SectionLabel(text: "Codex")
                            // Readings come only with Codex's replies: after
                            // a quiet spell every window has reset since.
                            if windows.allSatisfy({ ($0.resetsAtMs ?? Int.max) <= now }) {
                                Text(verbatim: UsageText.codexWaiting)
                                    .nfont(.caption).foregroundStyle(NT.text3)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                ForEach(Array(windows.enumerated()), id: \.offset) { _, w in
                                    windowRow(Format.windowName(minutes: w.windowMins), w.usedPct, w.resetsAtMs, w.windowMins, now)
                                }
                            }
                        }
                    }
                    if !antigravityGroups.isEmpty {
                        // Models in a group share its two limits, so each
                        // group is its own small block under one heading.
                        VStack(alignment: .leading, spacing: NSpace.m) {
                            SectionLabel(text: "Antigravity")
                            ForEach(Array(antigravityGroups.enumerated()), id: \.offset) { _, g in
                                VStack(alignment: .leading, spacing: NSpace.xs) {
                                    Text(verbatim: g.name).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                                    ForEach(Array(g.windows.enumerated()), id: \.offset) { _, w in
                                        windowRow(
                                            Format.windowName(minutes: w.windowMins), w.usedPct, w.resetsAtMs, w.windowMins, now)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var showLimitsButton: some View {
        TextPill(title: "Show usage limits", tint: NT.onAccent, background: NT.accent, height: NControl.regular, weight: .semibold) {
            send(.statuslineInstall)
        }
        .help("Makes LiteNotch Claude Code\u{2019}s status line, keeping the one you have")
    }

    private func tint(_ pct: Double) -> Color { UsageText.limitTint(pct) }

    /// One line (name, reset, share) over a thin bar. A window whose reset
    /// time has passed shows as reset: its share is from before.
    private func windowRow(_ title: String, _ pct: Double, _ resetsAt: Int?, _ windowMins: Int, _ now: Int) -> some View {
        let reset = resetsAt.map { $0 <= now } ?? false
        let elapsed = UsageGauge.elapsed(resetsAtMs: resetsAt, windowMins: windowMins, nowMs: now)
        return VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.s) {
                Text(verbatim: title).nfont(.bodyMedium).foregroundStyle(NT.text2)
                if let r = resetsAt {
                    Text(verbatim: reset ? "reset" : Format.resetsIn(resetsAtMs: r, nowMs: now))
                        .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(verbatim: reset ? "\u{2013}" : Format.percent(pct))
                    .nfont(.emphasis).monospacedDigit()
                    .foregroundStyle(NT.text1)
            }
            // The line: how far the window is toward its reset.
            ProgressBar(value: reset ? 0 : pct / 100, tint: tint(pct), marker: elapsed)
        }
        .accessibilityElement(children: .combine)
        .help(
            resetsAt.map {
                "\(Format.percent(pct)) used, resets \(Date(timeIntervalSince1970: Double($0) / 1000).formatted(date: .abbreviated, time: .shortened))"
            } ?? "\(Format.percent(pct)) used")
    }

    // MARK: Breakdown

    /// Spend first (today and the week, estimated at list prices), then
    /// the week stacked by agent, then today's models and projects.
    @ViewBuilder private var breakdown: some View {
        if Format.hasTokenData(usage) {
            let today = usage.week.last
            let weekTokens = usage.week.reduce(0) { $0 + $1.tokens }
            let weekCost = usage.week.reduce(0) { $0 + $1.costMicros }
            let unit = { (tokens: Int, micros: Int) in
                chartCost ? Format.cost(micros: micros) : Format.tokens(tokens)
            }
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.m) {
                    HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                        Text(verbatim: unit(today?.tokens ?? 0, today?.costMicros ?? 0))
                            .nfont(.title).monospacedDigit().foregroundStyle(NT.text1).fixedSize()
                        Text(verbatim: "today").nfont(.caption).foregroundStyle(NT.text3).fixedSize()
                        Text(verbatim: unit(weekTokens, weekCost))
                            .nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                            .fixedSize().padding(.leading, NSpace.s)
                        Text(verbatim: "7 days").nfont(.caption).foregroundStyle(NT.text3).fixedSize()
                        Spacer(minLength: NSpace.m)
                        SegmentedPill(
                            options: [(false, "Tokens"), (true, "Cost")], selection: $chartCost,
                            label: "Chart unit", height: NControl.small
                        )
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    }
                    .help(UsageText.costHint)
                    if !usage.week.isEmpty {
                        WeekChart(days: usage.week, cost: chartCost, hovered: $hoveredDay)
                    }
                    if let i = hoveredDay, usage.week.indices.contains(i) {
                        DayDetail(day: usage.week[i], cost: chartCost)
                    } else {
                        AgentLegend(totals: Format.agentTotals(usage.week), cost: chartCost)
                    }
                    HStack(spacing: NSpace.m) {
                        SectionLabel(text: "Where it went")
                        Spacer(minLength: NSpace.m)
                        SegmentedPill(
                            options: [(false, "Today"), (true, "7 days")], selection: $sharesWeek,
                            label: "Range", height: NControl.small
                        )
                    }
                    shares("By model", sharesWeek ? usage.weekModels : usage.models)
                    shares("By project", sharesWeek ? usage.weekProjects : usage.projects)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            Text(verbatim: UsageText.tokensHint)
                .nfont(.body).foregroundStyle(NT.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, NSpace.xxl)
        }
    }

    private func shares(_ title: String, _ items: [UsageShare]) -> some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            SectionLabel(text: title)
            if items.isEmpty {
                Text(verbatim: sharesWeek ? "Nothing in 7 days" : "Nothing yet today").nfont(.caption).foregroundStyle(NT.text3)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, s in
                HStack(spacing: NSpace.s) {
                    VText(s.name).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(verbatim: Format.spend(tokens: s.tokens, costMicros: s.costMicros, cost: chartCost)).nfont(.caption)
                        .monospacedDigit()
                        .foregroundStyle(NT.text1).lineLimit(1).fixedSize()
                }
                .help(Format.shareDetail(s))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Seven bars, oldest first, each stacked by agent in its colour
/// (`NT.agent`); today is the last one and the only one with a number on
/// it, in the chosen unit.
struct WeekChart: View {
    let days: [UsageDay]
    /// Bars by estimated cost instead of tokens.
    var cost = false
    var hovered: Binding<Int?> = .constant(nil)
    var barHeight: CGFloat = 34

    private func amount(_ d: UsageDay) -> Int { cost ? d.costMicros : d.tokens }
    private func amount(_ a: AgentDay) -> Int { cost ? a.costMicros : a.tokens }

    var body: some View {
        let peak = max(1, days.map(amount).max() ?? 1)
        HStack(alignment: .bottom, spacing: NSpace.m) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let today = i == days.count - 1
                let height = max(2, barHeight * CGFloat(amount(d)) / CGFloat(peak))
                VStack(spacing: NSpace.xxs) {
                    VStack(spacing: NSpace.xxs) {
                        Spacer(minLength: 0)
                        if today {
                            Text(verbatim: cost ? Format.cost(micros: d.costMicros) : Format.tokens(d.tokens))
                                .nfont(.captionStrong).monospacedDigit()
                                .foregroundStyle(NT.text1).lineLimit(1).fixedSize()
                        }
                        bar(d, height: height)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    .frame(height: barHeight + 13)
                    Text(verbatim: Format.weekdayInitial(dayStartMs: d.dayStartMs))
                        .nfont(today ? .captionStrong : .caption)
                        .foregroundStyle(today ? NT.text1 : NT.text3)
                }
                .frame(maxWidth: .infinity)
                .opacity(hovered.wrappedValue == nil || hovered.wrappedValue == i ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside {
                        hovered.wrappedValue = i
                    } else if hovered.wrappedValue == i {
                        hovered.wrappedValue = nil
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: today ? "Today" : Format.weekdayInitial(dayStartMs: d.dayStartMs)))
                .accessibilityValue(Text(verbatim: Self.spoken(d)))
            }
        }
    }

    /// The agents' parts, Claude at the bottom; a day with tokens but no
    /// split (an older core) is one grey bar.
    @ViewBuilder private func bar(_ d: UsageDay, height: CGFloat) -> some View {
        if d.agents.isEmpty || amount(d) == 0 {
            Rectangle().fill(NT.text1.opacity(amount(d) > 0 ? 0.30 : 0.12)).frame(height: height)
        } else {
            VStack(spacing: 0) {
                ForEach(d.agents.reversed(), id: \.agent) { a in
                    Rectangle().fill(NT.agent(a.agent))
                        .frame(height: height * CGFloat(amount(a)) / CGFloat(amount(d)))
                }
            }
            .frame(height: height)
        }
    }

    static func spoken(_ d: UsageDay) -> String {
        var parts = ["\(Format.tokens(d.tokens)) tokens, \(d.messages) messages"]
        if d.costMicros > 0 { parts.append("about \(Format.cost(micros: d.costMicros))") }
        parts += d.agents.map { "\(Format.usageAgentName($0.agent)) \(Format.tokens($0.tokens))" }
        return parts.joined(separator: ", ")
    }
}

/// One dot per agent in its chart colour, with its week in the chosen unit.
struct AgentLegend: View {
    let totals: [AgentDay]
    var cost = false

    var body: some View {
        HStack(spacing: NSpace.l) {
            ForEach(totals, id: \.agent) { t in
                HStack(spacing: NSpace.xs) {
                    Circle().fill(NT.agent(t.agent)).frame(width: 6, height: 6)
                    Text(verbatim: Format.usageAgentName(t.agent)).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                    Text(verbatim: Format.spend(tokens: t.tokens, costMicros: t.costMicros, cost: cost))
                        .nfont(.caption).monospacedDigit().foregroundStyle(NT.text1).lineLimit(1).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The hovered bar's day in place of the legend: the date, then each
/// agent's part in the chosen unit.
struct DayDetail: View {
    let day: UsageDay
    var cost = false

    var body: some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: Format.usageDay(dayStartMs: day.dayStartMs)).nfont(.captionStrong).foregroundStyle(NT.text1)
                .fixedSize()
            if day.agents.isEmpty {
                Text(verbatim: Format.spend(tokens: day.tokens, costMicros: day.costMicros, cost: cost))
                    .nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
            }
            AgentLegend(totals: day.agents, cost: cost)
        }
        .lineLimit(1)
    }
}
