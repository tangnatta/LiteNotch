import SwiftUI

struct AgentsTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.clock) private var clock
    @AppStorage(SessionActivityText.terminalHintKey) private var hintSeen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var send: (ShellCommand) -> Void { model.send }
    private var anyConnected: Bool { AgentsText.anyConnected(vm.agents) }

    /// One session's page is open: it has its own header, so no switch above it.
    private var drilledIn: Bool {
        model.agentsPane == .sessions && vm.agents.sessions.contains { $0.id == model.sessionPage }
    }

    var body: some View {
        VStack(spacing: NSpace.m) {
            if !drilledIn { switcher }
            if drilledIn {
                panes
            } else {
                panes
                    .id(model.agentsPane)
                    .paneSlide(model, reduceMotion: reduceMotion)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .modifier(
                        PaneRail(shown: model.agentsPane, name: AgentsPane.title, model: model) { to in
                            model.showPane(forward: to == .usage) { model.agentsPane = to }
                        })
            }
        }
    }

    @ViewBuilder private var panes: some View {
        ZStack {
            switch model.agentsPane {
            case .sessions:
                if vm.agents.sessions.isEmpty {
                    empty
                } else {
                    sessions
                }
            case .usage:
                UsagePane(
                    usage: vm.usage, statusline: vm.agents.statuslineInstalled, period: model.usagePeriod,
                    thbPerUsd: vm.settings.agent.currency == .thb ? vm.settings.agent.thbPerUsd : nil,
                    send: send, group: $model.usageGroup
                )
                // Looking at the limits is a reason to read them (at most
                // every 3 minutes, and only with the reading turned on).
                .onAppear {
                    if vm.settings.agent.oauthUsage { model.refreshClaudeCodeLogin(force: false) }
                    model.app?.antigravity.refresh()
                }
            }
        }
    }

    private var switcher: some View {
        HStack(spacing: NSpace.m) {
            SegmentedPill(
                options: AgentsPane.allCases.map { ($0, AgentsPane.title($0)) },
                selection: $model.agentsPane, label: "Agents view")
            Spacer(minLength: 4)
            if model.agentsPane == .usage && UsagePane.hasAnything(vm.usage) {
                SegmentedPill(
                    options: [(UsagePeriod.now, "Now"), (.week, "7 days"), (.month, "30 days")],
                    selection: $model.usagePeriod, label: "Period")
            }
            // Disconnecting lives in Settings › Agents; here only the way in.
            if model.agentsPane == .sessions && !anyConnected && !vm.agents.sessions.isEmpty {
                connectButton
            }
        }
        .frame(height: NControl.regular)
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

    @ViewBuilder private var sessions: some View {
        if let id = model.sessionPage, let s = vm.agents.sessions.first(where: { $0.id == id }) {
            SessionPage(session: s, activity: vm.agents.activity?[id], model: model)
                .onDisappear { send(.agentActivityClose) }
                .onKeyPress(.escape) { back() }
                .onKeyPress(.leftArrow) { back() }
                .onKeyPress(.return) { terminal(s) }
        } else {
            sessionList
        }
    }

    private func back() -> KeyPress.Result {
        model.closeSessionPage()
        return .handled
    }

    private func terminal(_ s: AgentSession) -> KeyPress.Result {
        guard s.app != nil else { return .ignored }
        model.openSession(s)
        return .handled
    }

    private var sessionList: some View {
        let now = clock.ms()
        let list = vm.agents.sessions
        return VStack(alignment: .leading, spacing: NSpace.xs) {
            if showHint && list.contains(where: { $0.app != nil }) {
                Text(verbatim: SessionActivityText.terminalHint).nfont(.caption).foregroundStyle(NT.text3)
                    .padding(.horizontal, NSpace.xs)
                    .onDisappear { hintSeen = true }
            }
            NotchScroll {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                    SessionListRow(
                        session: s, activity: vm.agents.activity?[s.id], now: now,
                        selected: model.sessionSelection == s.id,
                        open: { model.openSessionPage(s.id) },
                        terminal: { model.openSession(s) })
                    if i < list.count - 1 { Hairline().padding(.horizontal, NSpace.s) }
                }
                .padding(.horizontal, NSpace.s)
            }
            .padding(.horizontal, -6)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, list) }
        .onKeyPress(.upArrow) { move(-1, list) }
        .onKeyPress(keys: [.space, .rightArrow]) { _ in
            guard let id = model.sessionSelection else { return .ignored }
            model.openSessionPage(id)
            return .handled
        }
        .onKeyPress(.return) {
            guard let s = list.first(where: { $0.id == model.sessionSelection }) else { return .ignored }
            return terminal(s)
        }
        // The list's second lines: read once as it opens, never on a timer.
        .onAppear { send(.agentActivity(sessionId: nil)) }
    }

    private func move(_ by: Int, _ list: [AgentSession]) -> KeyPress.Result {
        guard !list.isEmpty else { return .ignored }
        let i = list.firstIndex { $0.id == model.sessionSelection }.map { $0 + by } ?? (by > 0 ? 0 : list.count - 1)
        model.sessionSelection = list[min(max(i, 0), list.count - 1)].id
        return .handled
    }

    /// The one-time hint above the list; never in a benchmark run.
    private var showHint: Bool {
        #if LITENOTCH_BENCH
            return false
        #else
            return !hintSeen
        #endif
    }
}

/// A row opens the session's page; the arrow at its end (shown on hover and
/// on the selected row) or a double click opens its terminal.
struct SessionListRow: View {
    let session: AgentSession
    let activity: SessionActivity?
    let now: Int
    var selected = false
    let open: () -> Void
    let terminal: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                SessionRow(session: session, now: now, line: SessionActivityText.rowLine(session, activity))
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { if session.app != nil { terminal() } })
            .help("Show this session")
            if session.app != nil {
                IconButton(
                    symbol: "arrow.up.forward.app", label: "Open terminal for \(session.project)",
                    size: NGlyph.small, action: terminal
                )
                .opacity(hover || selected ? 1 : 0)
            }
        }
        .rowHover()
        .keySelected(selected)
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(verbatim: "Open terminal")) { if session.app != nil { terminal() } }
    }
}

/// Project, state and age; under them which agent it is and its last words.
struct SessionRow: View {
    let session: AgentSession
    let now: Int
    /// The latest step, or the agent's last words.
    var line: String?

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.m) {
                VText(session.project).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                StatusChip(status: session.status)
                Spacer(minLength: 0)
                Text(verbatim: Format.relative(from: session.lastEventMs, nowMs: now))
                    .nfont(.caption).foregroundStyle(NT.text3)
            }
            HStack(spacing: NSpace.s) {
                Text(verbatim: Format.agentName(sessionId: session.id))
                    .nfont(.captionStrong).foregroundStyle(NT.text3).fixedSize()
                if let m = line ?? session.lastMessage, !m.isEmpty {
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
        // A shape as well as the word and the tint.
        let symbol: String? =
            switch status {
            case .waitingApproval: "exclamationmark"
            case .waitingInput: "ellipsis"
            case .working: "circle.fill"
            default: nil
            }
        StatusTag(title: Format.statusLabel(status), tone: tone, symbol: symbol)
    }
}

// MARK: - Usage

enum UsageText {
    /// A limit bar's colour in the panel: the text colour, amber from
    /// 80 %, red from 95 % (the notch's own gauges are styled apart).
    static func limitTint(_ pct: Double) -> Color {
        pct >= 95 ? NT.deny : (pct >= 80 ? NT.warning : NT.text1)
    }

    static let offer = "Show your Claude Code usage limits here."
    static let waiting = "Usage limits appear after your next Claude Code message."
    static let tokensHint = "Use by Claude Code, Codex or Antigravity appears on its own."
    static let costHint = "Estimated at API list price, not your bill. A model with no known price shows a dash."
    static let codexWaiting = "Limits reset. They update after Codex\u{2019}s next reply."
    static let weekOnly = "Only the last 7 days are recorded yet"
}

/// One section at a time (the user's choice, Dec 2026): Now is every
/// limit with today's tokens and cost on top; 7 and 30 days are a history
/// with a bar a day (stacked by agent) over one list, by project or model.
struct UsagePane: View {
    let usage: UsageSnapshot
    /// Whether LiteNotch is Claude Code's status line; nil when unknown.
    var statusline: Bool?
    var period: UsagePeriod = .now
    /// Costs in baht at this rate; dollars when nil.
    var thbPerUsd: Int? = nil
    var send: (ShellCommand) -> Void = { _ in }
    /// What the history's list shows. Not saved.
    var group: Binding<UsageGroup> = .constant(.projects)
    /// The bar under the pointer; its day replaces the total.
    @State private var hoveredDay: Int?
    /// The legend's agent under the pointer, and the one clicked; the other
    /// agents' parts of the bars are dimmed.
    @State private var hoveredAgent: UsageAgent?
    @State private var pinnedAgent: UsageAgent?
    @Environment(\.clock) private var clock

    private var hasClaudeLimits: Bool {
        usage.fiveHour != nil || usage.sevenDay != nil || usage.web.contains { $0.id == ClaudeAppSignIn.accountId }
    }
    private var hasCodexLimits: Bool { usage.codex?.primary != nil || usage.codex?.secondary != nil }
    private var antigravityGroups: [QuotaGroup] { usage.antigravity?.groups.filter { !$0.windows.isEmpty } ?? [] }

    /// Any limit or any use to show; otherwise the pane is one empty state.
    static func hasAnything(_ u: UsageSnapshot) -> Bool {
        u.fiveHour != nil || u.sevenDay != nil || u.web.contains { $0.id == ClaudeAppSignIn.accountId }
            || u.codex?.primary != nil || u.codex?.secondary != nil
            || (u.antigravity?.groups.contains { !$0.windows.isEmpty } ?? false) || Format.hasTokenData(u)
    }

    private func money(_ micros: Int, tokens: Int = 1) -> String {
        Format.spend(tokens: tokens, costMicros: micros, cost: true, thbPerUsd: thbPerUsd)
    }

    var body: some View {
        if !Self.hasAnything(usage) {
            if statusline == true {
                EmptyState(
                    symbol: "chart.bar", title: "No usage yet",
                    hint: "\(UsageText.waiting)\n\(UsageText.tokensHint)"
                )
                .padding(.horizontal, 40)
            } else {
                EmptyState(
                    symbol: "chart.bar", title: "No usage yet", hint: "\(UsageText.tokensHint)\n\(UsageText.offer)"
                ) {
                    showLimitsButton
                }
                .padding(.horizontal, 40)
            }
        } else if period == .now {
            current
        } else {
            history(days: Self.shown(period, usage: usage).days)
        }
    }

    /// The days and names a history period draws. `fallback`: 30 days was
    /// asked for and only a week of them is there.
    static func shown(_ period: UsagePeriod, usage: UsageSnapshot) -> (days: [UsageDay], month: Bool, fallback: Bool) {
        if period == .month && !usage.month.isEmpty { return (usage.month, true, false) }
        return (usage.week, false, period == .month && usage.week.contains { $0.tokens > 0 })
    }

    /// Today's tokens and cost. The last day listed is yesterday until the
    /// core has heard of the new one, and then today has no use yet.
    static func today(_ week: [UsageDay], nowMs: Int) -> (tokens: Int, costMicros: Int) {
        // A day is 24 h from its start, as the core counts it.
        guard let d = week.last, nowMs < d.dayStartMs + 86_400_000 else { return (0, 0) }
        return (d.tokens, d.costMicros)
    }

    // MARK: Now

    private var current: some View {
        let now = clock.ms()
        return VStack(alignment: .leading, spacing: NSpace.m) {
            if Format.hasTokenData(usage), !usage.week.isEmpty {
                let today = Self.today(usage.week, nowMs: now)
                summary("Today", tokens: today.tokens, costMicros: today.costMicros)
            } else {
                Text(verbatim: UsageText.tokensHint).nfont(.caption).foregroundStyle(NT.text3)
            }
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.s) {
                    HStack(spacing: NSpace.xl) {
                        Color.clear.frame(width: Self.nameWidth, height: 1)
                        Text(verbatim: "5-hour limit").frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: "7-day limit").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .nfont(.caption).foregroundStyle(NT.text2)
                    Hairline()
                    limitRow(
                        "Claude Code", nil, usage.fiveHour.map { ($0.usedPct, $0.resetsAtMs, 300) },
                        usage.sevenDay.map { ($0.usedPct, $0.resetsAtMs, 10_080) }, now,
                        note: hasClaudeLimits ? nil : (statusline == true ? UsageText.waiting : UsageText.offer),
                        offer: !hasClaudeLimits && statusline != true)
                    if let app = usage.web.first(where: { $0.id == ClaudeAppSignIn.accountId }) {
                        limitRow(
                            "Claude Desktop", nil, app.fiveHour.map { ($0.usedPct, $0.resetsAtMs, 300) },
                            app.sevenDay.map { ($0.usedPct, $0.resetsAtMs, 10_080) }, now,
                            note: app.fiveHour == nil && app.sevenDay == nil
                                ? (app.error ?? "Read when you come to Claude Desktop.") : nil,
                            error: app.error != nil)
                    }
                    if let codex = usage.codex, hasCodexLimits {
                        let windows = [codex.primary, codex.secondary].compactMap { $0 }
                        // Readings come only with Codex's replies: after a
                        // quiet spell every window has reset since.
                        let stale = windows.allSatisfy { ($0.resetsAtMs ?? Int.max) <= now }
                        limitRow(
                            "Codex", nil, Self.cell(codex.primary), Self.cell(codex.secondary), now,
                            note: stale ? UsageText.codexWaiting : nil)
                    }
                    ForEach(Array(antigravityGroups.enumerated()), id: \.offset) { _, g in
                        limitRow("Antigravity", g.name, Self.cell(g.primary), Self.cell(g.secondary), now)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    static let nameWidth: CGFloat = 168
    private typealias Cell = (pct: Double, resetsAt: Int?, windowMins: Int)

    private static func cell(_ w: LimitWindow?) -> Cell? { w.map { ($0.usedPct, $0.resetsAtMs, $0.windowMins) } }

    /// The agent's name, then its two windows; or a line saying why there
    /// are none yet.
    private func limitRow(
        _ name: String, _ group: String?, _ five: Cell?, _ week: Cell?, _ now: Int,
        note: String? = nil, error: Bool = false, offer: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: NSpace.xl) {
            HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                Text(verbatim: name).nfont(.emphasis).foregroundStyle(NT.text1)
                if let group { Text(verbatim: group).nfont(.caption).foregroundStyle(NT.text3) }
            }
            .lineLimit(1)
            .frame(width: Self.nameWidth, alignment: .leading)
            if let note {
                VStack(alignment: .leading, spacing: NSpace.xs) {
                    Text(verbatim: note).nfont(.caption).foregroundStyle(error ? NT.deny : NT.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    if offer { showLimitsButton }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                limitCell(five, now)
                limitCell(week, now)
            }
        }
    }

    /// `42% used   resets in 2h 1m` over a thin bar. A window whose reset
    /// time has passed shows as reset: its share is from before.
    @ViewBuilder private func limitCell(_ c: Cell?, _ now: Int) -> some View {
        if let c {
            let reset = c.resetsAt.map { $0 <= now } ?? false
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                    // Near the limit is otherwise only the colour.
                    if !reset && c.pct >= 80 && NT.differentiateWithoutColor() {
                        Image(systemName: "exclamationmark.triangle.fill").glyph(NGlyph.small)
                            .foregroundStyle(UsageText.limitTint(c.pct)).accessibilityHidden(true)
                    }
                    Text(verbatim: reset ? "\u{2013}" : "\(Format.percent(c.pct)) used")
                        .nfont(.emphasis).monospacedDigit().foregroundStyle(reset ? NT.text2 : UsageText.limitTint(c.pct))
                    Spacer(minLength: NSpace.xs)
                    if let r = c.resetsAt {
                        Text(verbatim: reset ? "reset" : Format.resetsIn(resetsAtMs: r, nowMs: now))
                            .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                    }
                }
                ProgressBar(
                    value: reset ? 0 : c.pct / 100, tint: UsageText.limitTint(c.pct),
                    marker: UsageGauge.elapsed(resetsAtMs: c.resetsAt, windowMins: c.windowMins, nowMs: now))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .help(
                c.resetsAt.map {
                    "\(Format.percent(c.pct)) used, resets \(Date(timeIntervalSince1970: Double($0) / 1000).formatted(date: .abbreviated, time: .shortened))"
                } ?? "\(Format.percent(c.pct)) used")
        } else {
            Text(verbatim: "\u{2013}").nfont(.caption).foregroundStyle(NT.text3).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var showLimitsButton: some View {
        TextPill(title: "Show usage limits", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
            send(.statuslineInstall)
        }
        .help("Makes LiteNotch Claude Code\u{2019}s status line, keeping the one you have")
    }

    /// `Today 1.2M tokens  ≈ $30.81`: the one place a cost is marked as an
    /// estimate.
    private func summary(_ label: String?, tokens: Int, costMicros: Int) -> some View {
        let cost = money(costMicros, tokens: tokens)
        return HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
            if let label { Text(verbatim: label).nfont(.captionStrong).foregroundStyle(NT.text2) }
            Text(verbatim: Format.tokens(tokens)).nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
            Text(verbatim: "tokens").nfont(.caption).foregroundStyle(NT.text2)
            Text(verbatim: costMicros > 0 ? "\u{2248} \(cost)" : cost)
                .nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                .padding(.leading, NSpace.s)
                .help(UsageText.costHint)
                .accessibilityLabel(Text(verbatim: "Estimated cost \(cost)"))
                .accessibilityHint(Text(verbatim: UsageText.costHint))
            if costMicros > 0 {
                Text(verbatim: "API-price estimate").nfont(.caption).foregroundStyle(NT.text3)
                    .help(UsageText.costHint)
            }
        }
        .lineLimit(1).fixedSize()
    }

    // MARK: History

    /// Tokens and cost over `days`, of one agent or of all of them.
    static func totals(_ days: [UsageDay], agent: UsageAgent?) -> (tokens: Int, costMicros: Int) {
        if let agent {
            let a = Format.agentTotals(days).first { $0.agent == agent }
            return (a?.tokens ?? 0, a?.costMicros ?? 0)
        }
        return (days.reduce(0) { $0 + $1.tokens }, days.reduce(0) { $0 + $1.costMicros })
    }

    private func history(days: [UsageDay]) -> some View {
        let agents = Format.agentTotals(days).map(\.agent)
        let focus = (hoveredAgent ?? pinnedAgent).flatMap { agents.contains($0) ? $0 : nil }
        let day = hoveredDay.flatMap { days.indices.contains($0) ? days[$0] : nil }
        let scope = day.map { [$0] } ?? days
        let total = Self.totals(scope, agent: focus)
        let shown = Self.shown(period, usage: usage)
        let rows = Self.rows(group.wrappedValue, usage: usage, month: shown.month)
        return VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NSpace.l) {
                summary(
                    day.map { Format.usageDay(dayStartMs: $0.dayStartMs) }, tokens: total.tokens,
                    costMicros: total.costMicros)
                Spacer(minLength: 0)
                ForEach(agents, id: \.self) { legend($0, in: scope, focus: focus) }
            }
            // By cost; by tokens when no price is known, or the bars would be flat.
            WeekChart(
                days: days, cost: days.contains { $0.costMicros > 0 }, hovered: $hoveredDay, focus: focus,
                barHeight: 44, thbPerUsd: thbPerUsd)
            Hairline()
            HStack(spacing: NSpace.m) {
                TextSwitch(options: UsageGroup.allCases.map { ($0, $0.title) }, selection: group, label: "List by")
                Spacer(minLength: NSpace.m)
                if shown.fallback {
                    Text(verbatim: UsageText.weekOnly).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                }
            }
            NotchScroll {
                VStack(spacing: NSpace.xxs) {
                    if rows.isEmpty {
                        Text(verbatim: "Nothing in \(days.count) days").nfont(.caption).foregroundStyle(NT.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        tableRow(r)
                    }
                }
            }
        }
    }

    /// One agent in the chart's key, which is also the split by agent: its
    /// colour, name and cost. Hover or click to pick its share out of the bars.
    private func legend(_ a: UsageAgent, in days: [UsageDay], focus: UsageAgent?) -> some View {
        let t = Self.totals(days, agent: a)
        let cost = money(t.costMicros, tokens: t.tokens)
        let detail = "\(Format.tokens(t.tokens)) tokens, \(cost)"
        return Button {
            pinnedAgent = pinnedAgent == a ? nil : a
        } label: {
            HStack(spacing: NSpace.xs) {
                Circle().fill(NT.agent(a)).frame(width: 6, height: 6)
                Text(verbatim: Format.usageAgentName(a)).nfont(.caption).foregroundStyle(NT.text2)
                Text(verbatim: cost).nfont(.captionStrong).monospacedDigit().foregroundStyle(NT.text1)
            }
            .lineLimit(1).fixedSize()
            .contentShape(Rectangle())
            .opacity(focus == nil || focus == a ? 1 : NT.chartDim)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredAgent = a
            } else if hoveredAgent == a {
                hoveredAgent = nil
            }
        }
        .help("\(detail). Click to keep it picked out.")
        .accessibilityLabel(Text(verbatim: "\(Format.usageAgentName(a)), \(detail)"))
        .accessibilityHint(Text(verbatim: "Picks its share out of the bars"))
        .accessibilityAddTraits(pinnedAgent == a ? .isSelected : [])
    }

    /// The rows of the chosen list, most expensive first.
    static func rows(_ group: UsageGroup, usage: UsageSnapshot, month: Bool) -> [UsageShare] {
        let shares: [UsageShare]
        switch group {
        case .projects: shares = month ? usage.monthProjects : usage.weekProjects
        case .models: shares = month ? usage.monthModels : usage.weekModels
        }
        return shares.sorted { ($0.costMicros, $0.tokens) > ($1.costMicros, $1.tokens) }
    }

    private func tableRow(_ r: UsageShare) -> some View {
        let tokens = Format.tokens(r.tokens)
        let cost = money(r.costMicros, tokens: r.tokens)
        return HStack(spacing: NSpace.m) {
            VText(r.name).foregroundStyle(NT.text2).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: NSpace.m)
            Text(verbatim: tokens).foregroundStyle(NT.text2).frame(width: 90, alignment: .trailing)
            Text(verbatim: cost).foregroundStyle(NT.text1).frame(width: 100, alignment: .trailing)
        }
        .nfont(.body).monospacedDigit()
        .help(Format.shareDetail(r))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(r.name), \(tokens) tokens, \(cost)"))
    }
}

/// What Agents › Usage › history lists under the chart.
enum UsageGroup: CaseIterable, Hashable {
    case projects, models

    var title: String {
        switch self {
        case .projects: return "Projects"
        case .models: return "Models"
        }
    }
}

/// A bar a day, oldest first, each stacked by agent in its colour
/// (`NT.agent`); today is the last one. No numbers on the bars: the line
/// above them shows the hovered day's.
struct WeekChart: View {
    let days: [UsageDay]
    /// Bars by estimated cost instead of tokens.
    var cost = false
    var hovered: Binding<Int?> = .constant(nil)
    /// Only this agent's parts stay bright.
    var focus: UsageAgent? = nil
    var barHeight: CGFloat = 34
    /// Costs in baht at this rate; dollars when nil.
    var thbPerUsd: Int? = nil

    /// Under a bar: the weekday's initial for a week; for longer, the date
    /// of every seventh day counted back from today, and nothing between.
    static func label(_ i: Int, of days: [UsageDay]) -> String? {
        let d = days[i]
        if days.count <= 7 { return Format.weekdayInitial(dayStartMs: d.dayStartMs) }
        guard (days.count - 1 - i) % 7 == 0 else { return nil }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("d MMM")
        return f.string(from: Date(timeIntervalSince1970: Double(d.dayStartMs) / 1000 + 12 * 3600))
    }

    private func amount(_ d: UsageDay) -> Int { cost ? d.costMicros : d.tokens }
    private func amount(_ a: AgentDay) -> Int { cost ? a.costMicros : a.tokens }

    var body: some View {
        let peak = max(1, days.map(amount).max() ?? 1)
        HStack(alignment: .bottom, spacing: days.count > 7 ? NSpace.xxs : NSpace.m) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let today = i == days.count - 1
                let height = max(2, barHeight * CGFloat(amount(d)) / CGFloat(peak))
                VStack(spacing: NSpace.xxs) {
                    bar(d, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: NT.radiusBar, style: .continuous))
                        .frame(height: barHeight, alignment: .bottom)
                    Text(verbatim: Self.label(i, of: days) ?? " ")
                        .nfont(today ? .captionStrong : .caption)
                        .foregroundStyle(today ? NT.text1 : NT.text3)
                        .lineLimit(1).fixedSize()
                }
                .frame(maxWidth: .infinity)
                .opacity(hovered.wrappedValue == nil || hovered.wrappedValue == i ? 1 : NT.chartDim)
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside {
                        hovered.wrappedValue = i
                    } else if hovered.wrappedValue == i {
                        hovered.wrappedValue = nil
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: today ? "Today" : Format.usageDay(dayStartMs: d.dayStartMs)))
                .accessibilityValue(Text(verbatim: Self.spoken(d, thbPerUsd: thbPerUsd)))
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
                        .opacity(focus == nil || focus == a.agent ? 1 : NT.chartDim)
                        .frame(height: height * CGFloat(amount(a)) / CGFloat(amount(d)))
                }
            }
            .frame(height: height)
        }
    }

    static func spoken(_ d: UsageDay, thbPerUsd: Int? = nil) -> String {
        var parts = ["\(Format.tokens(d.tokens)) tokens, \(d.messages) messages"]
        if d.costMicros > 0 { parts.append("about \(Format.cost(micros: d.costMicros, thbPerUsd: thbPerUsd))") }
        parts += d.agents.map { "\(Format.usageAgentName($0.agent)) \(Format.tokens($0.tokens))" }
        return parts.joined(separator: ", ")
    }
}
