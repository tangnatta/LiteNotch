import SwiftUI

struct AgentsTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.clock) private var clock

    private var send: (ShellCommand) -> Void { model.send }
    private var anyConnected: Bool { AgentsText.anyConnected(vm.agents) }

    var body: some View {
        VStack(spacing: NSpace.m) {
            HStack(spacing: NSpace.m) {
                SegmentedPill(
                    options: [(AgentsPane.sessions, "Sessions"), (AgentsPane.usage, "Usage")],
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
        let now = clock.ms()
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
    static let estimated = "estimated cost, not your bill"
    static let weekOnly = "Only the last 7 days are recorded yet"
    static let costFoot = "Estimated at API list prices, not your bill. Gemini has no known price, so it shows a dash."
}

/// One section at a time (the user's choice, Dec 2026): Now is every
/// limit with today's tokens and cost on top; 7 and 30 days are a history
/// by project, model, agent or day, with tokens and estimated cost.
struct UsagePane: View {
    let usage: UsageSnapshot
    /// Whether LiteNotch is Claude Code's status line; nil when unknown.
    var statusline: Bool?
    var period: UsagePeriod = .now
    /// Costs in baht at this rate; dollars when nil.
    var thbPerUsd: Int? = nil
    var send: (ShellCommand) -> Void = { _ in }
    /// How the history is grouped. Not saved.
    var group: Binding<UsageGroup> = .constant(.projects)
    /// The bar under the pointer; its day replaces the total.
    @State private var hoveredDay: Int?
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
                HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                    Text(verbatim: "Today").nfont(.captionStrong).foregroundStyle(NT.text2)
                    Text(verbatim: Format.tokens(today.tokens)).nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                    Text(verbatim: "tokens").nfont(.caption).foregroundStyle(NT.text2)
                    Text(verbatim: money(today.costMicros, tokens: today.tokens))
                        .nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1).padding(.leading, NSpace.s)
                    Text(verbatim: UsageText.estimated).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                }
                .help(UsageText.costHint)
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

    // MARK: History

    @ViewBuilder private func history(days: [UsageDay]) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.m) {
                SegmentedPill(
                    options: UsageGroup.allCases.map { ($0, $0.title) }, selection: group, label: "Group by",
                    height: NControl.small)
                Spacer(minLength: NSpace.m)
                Text(verbatim: Self.orderNote(group.wrappedValue, usage: usage, days: days, month: Self.shown(period, usage: usage).month))
                    .nfont(.caption).foregroundStyle(NT.text2)
            }
            if Self.shown(period, usage: usage).fallback {
                Text(verbatim: UsageText.weekOnly).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
            }
            if group.wrappedValue == .days {
                dayChart(days)
            } else {
                table(days)
            }
            Text(verbatim: UsageText.costFoot).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
        }
    }

    /// What the history's order is: with no price known, rows rank by tokens.
    static func orderNote(_ group: UsageGroup, usage: UsageSnapshot, days: [UsageDay], month: Bool) -> String {
        if group == .days { return "Bars show cost per day" }
        let priced = rows(group, usage: usage, days: days, month: month).contains { $0.costMicros > 0 }
        return priced ? "Most expensive first" : "Most used first"
    }

    /// The rows of the chosen grouping, most expensive first.
    static func rows(_ group: UsageGroup, usage: UsageSnapshot, days: [UsageDay], month: Bool) -> [UsageShare] {
        let shares: [UsageShare]
        switch group {
        case .projects: shares = month ? usage.monthProjects : usage.weekProjects
        case .models: shares = month ? usage.monthModels : usage.weekModels
        case .agents:
            shares = Format.agentTotals(days).map {
                UsageShare(name: Format.usageAgentName($0.agent), tokens: $0.tokens, costMicros: $0.costMicros)
            }
        case .days: shares = []
        }
        return shares.sorted { ($0.costMicros, $0.tokens) > ($1.costMicros, $1.tokens) }
    }

    private func table(_ days: [UsageDay]) -> some View {
        let rows = Self.rows(group.wrappedValue, usage: usage, days: days, month: Self.shown(period, usage: usage).month)
        let tokens = days.reduce(0) { $0 + $1.tokens }
        let cost = days.reduce(0) { $0 + $1.costMicros }
        return VStack(spacing: NSpace.xxs) {
            tableRow(group.wrappedValue.title, "Tokens", "Est. cost", style: .caption, tint: NT.text2)
            tableRow("All \(group.wrappedValue.title.lowercased())", Format.tokens(tokens), money(cost, tokens: tokens), style: .emphasis)
            Divider().overlay(NT.hairline)
            NotchScroll {
                VStack(spacing: NSpace.xxs) {
                    if rows.isEmpty {
                        Text(verbatim: "Nothing in \(days.count) days").nfont(.caption).foregroundStyle(NT.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        tableRow(r.name, Format.tokens(r.tokens), money(r.costMicros, tokens: r.tokens), style: .body)
                            .help(Format.shareDetail(r))
                    }
                }
            }
        }
    }

    private func tableRow(_ name: String, _ tokens: String, _ cost: String, style: NType, tint: Color = NT.text1)
        -> some View
    {
        HStack(spacing: NSpace.m) {
            VText(name).foregroundStyle(style == .body ? NT.text2 : tint).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: NSpace.m)
            Text(verbatim: tokens).frame(width: 90, alignment: .trailing)
            Text(verbatim: cost).frame(width: 100, alignment: .trailing)
        }
        .nfont(style).monospacedDigit().foregroundStyle(tint)
    }

    private func dayChart(_ days: [UsageDay]) -> some View {
        let shown = hoveredDay.flatMap { days.indices.contains($0) ? days[$0] : nil }
        let tokens = shown?.tokens ?? days.reduce(0) { $0 + $1.tokens }
        let cost = shown?.costMicros ?? days.reduce(0) { $0 + $1.costMicros }
        return VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                Text(verbatim: shown.map { Format.usageDay(dayStartMs: $0.dayStartMs) } ?? "Total")
                    .nfont(.emphasis).foregroundStyle(NT.text1)
                Spacer(minLength: NSpace.m)
                Text(verbatim: Format.tokens(tokens)).nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                Text(verbatim: "tokens").nfont(.caption).foregroundStyle(NT.text2)
                Text(verbatim: money(cost, tokens: tokens)).nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                    .padding(.leading, NSpace.s)
                Text(verbatim: "est. cost").nfont(.caption).foregroundStyle(NT.text2)
            }
            WeekChart(days: days, cost: true, hovered: $hoveredDay, barHeight: 84, thbPerUsd: thbPerUsd)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// How Agents › Usage › history is grouped.
enum UsageGroup: CaseIterable, Hashable {
    case projects, models, agents, days

    var title: String {
        switch self {
        case .projects: return "Projects"
        case .models: return "Models"
        case .agents: return "Agents"
        case .days: return "Days"
        }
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
                    VStack(spacing: NSpace.xxs) {
                        Spacer(minLength: 0)
                        if today {
                            Text(verbatim: cost ? Format.cost(micros: d.costMicros, thbPerUsd: thbPerUsd) : Format.tokens(d.tokens))
                                .nfont(.captionStrong).monospacedDigit()
                                .foregroundStyle(NT.text1).lineLimit(1).fixedSize()
                        }
                        bar(d, height: height)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    .frame(height: barHeight + 13)
                    Text(verbatim: Self.label(i, of: days) ?? " ")
                        .nfont(today ? .captionStrong : .caption)
                        .foregroundStyle(today ? NT.text1 : NT.text3)
                        .lineLimit(1).fixedSize()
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
