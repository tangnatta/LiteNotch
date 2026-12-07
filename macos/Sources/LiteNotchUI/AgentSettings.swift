import SwiftUI

/// The notch's usage display in one choice: off, or which gauge.
enum UsageNotchChoice: Hashable {
    case off, ring, bar

    init(_ agent: AgentConfig) {
        self = !agent.usageGauges ? .off : agent.gaugeStyle == .bar ? .bar : .ring
    }

    func apply(to agent: inout AgentConfig) {
        agent.usageGauges = self != .off
        if self != .off { agent.gaugeStyle = self == .bar ? .bar : .ring }
    }
}

/// One row of Settings › Agents. An agent is connected once: Connect sets
/// up everything it can give (activity, approvals, limits) and Disconnect
/// takes it all away, so nothing is set up in two places.
enum AgentRowKind: String, Identifiable {
    case claudeCode, claudeApp, codex, antigravity
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .claudeCode: return "terminal"
        case .claudeApp: return "macwindow"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "sparkle"
        }
    }

    /// Its limits have not been seen in the running app yet: tagged Beta.
    /// Codex: read and tested from its logs, but never shown in the notch
    /// against a real Codex session. Take the tag off once it has been.
    var beta: Bool { self == .codex }

    /// The account kind whose limits it shows; nil when it keeps none.
    var limits: UsageAccountKind? {
        switch self {
        case .claudeCode: return .claudeCode
        case .claudeApp: return .claudeApp
        case .codex: return .codex
        case .antigravity: return nil
        }
    }
}

/// Where an account's limits come from (`AccountsText.reading`).
enum UsageAccountKind { case claudeApp, claudeCode, codex }

/// Settings › Agents › the agents: each one row with what it gives, its
/// limit bars once read, and one button.
struct AgentList: View {
    @Binding var agent: AgentConfig
    let vm: ViewModel
    let model: PanelState
    @State private var info: AgentRowKind?

    private var statusline: Bool { vm.agents.statuslineInstalled ?? false }
    private var hooks: Bool { vm.agents.hooksInstalled ?? false }
    private func connector(_ flag: String) -> ConnectorView? { vm.agents.connectors?.first { $0.agent == flag } }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            claudeCodeRow
            claudeAppRow
            ForEach(vm.agents.connectors ?? []) { c in connectorRow(c) }
        }
    }

    // MARK: Rows

    private var claudeCodeRow: some View {
        let limitsOn = agent.oauthUsage || statusline
        return row(
            .claudeCode, name: "Claude Code",
            caption: !hooks
                ? "Sessions, approvals and limits"
                : limitsOn ? "Connected \u{00B7} sessions, approvals, limits" : "Connected \u{00B7} sessions, approvals",
            showLimits: hooks && limitsOn
        ) {
            if !hooks {
                connectButton {
                    model.send(.hooksInstall)
                    startClaudeCodeLimits()
                }
            } else if !limitsOn {
                TextPill(title: "Show limits", tint: NT.text1, height: NControl.small) { startClaudeCodeLimits() }
            } else {
                disconnectButton {
                    model.send(.hooksUninstall)
                    agent.oauthUsage = false
                    if statusline { model.send(.statuslineUninstall) }
                }
            }
        }
    }

    private var claudeAppRow: some View {
        let on = agent.webAccounts.contains { $0.id == ClaudeAppSignIn.accountId }
        return row(
            .claudeApp, name: "Claude Desktop",
            caption: on ? "Connected \u{00B7} limits of its account" : "Limits of the account it\u{2019}s signed in to",
            showLimits: on
        ) {
            if on {
                disconnectButton { agent.webAccounts.removeAll { $0.id == ClaudeAppSignIn.accountId } }
            } else {
                connectButton {
                    agent.webAccounts.insert(WebAccount(id: ClaudeAppSignIn.accountId, label: "Claude Desktop"), at: 0)
                    agent.webActive = ClaudeAppSignIn.accountId
                    // The settings reach the core first; the reading follows them.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        model.refreshClaudeWeb([ClaudeAppSignIn.accountId], force: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func connectorRow(_ c: ConnectorView) -> some View {
        let installed = c.installed ?? false
        let kind: AgentRowKind = c.agent == "codex" ? .codex : .antigravity
        if kind == .codex {
            row(
                kind, name: c.name,
                caption: !installed
                    ? (c.present ? "Sessions, approvals and limits" : "Not found on this Mac")
                    : agent.codexUsage ? "Connected \u{00B7} sessions, approvals, limits" : "Connected \u{00B7} sessions, approvals",
                dim: !c.present, showLimits: installed && agent.codexUsage
            ) {
                if !installed {
                    connectButton {
                        model.send(.connectorInstall(agent: c.agent))
                        agent.codexUsage = true
                    }
                } else if !agent.codexUsage {
                    TextPill(title: "Show limits", tint: NT.text1, height: NControl.small) { agent.codexUsage = true }
                } else {
                    disconnectButton {
                        model.send(.connectorUninstall(agent: c.agent))
                        agent.codexUsage = false
                    }
                }
            }
        } else {
            let limits = installed && agent.antigravityUsage
            VStack(alignment: .leading, spacing: NSpace.xs) {
                row(
                    kind, name: c.name,
                    caption: !installed
                        ? (c.present ? "Sessions, approvals and limits" : "Not found on this Mac")
                        : limits ? "Connected \u{00B7} sessions, approvals, limits" : "Connected \u{00B7} sessions, approvals",
                    dim: !c.present, showLimits: false
                ) {
                    if !installed {
                        connectButton {
                            model.send(.connectorInstall(agent: c.agent))
                            startAntigravityLimits()
                        }
                    } else if !agent.antigravityUsage {
                        TextPill(title: "Show limits", tint: NT.text1, height: NControl.small) { startAntigravityLimits() }
                    } else {
                        disconnectButton {
                            model.send(.connectorUninstall(agent: c.agent))
                            agent.antigravityUsage = false
                        }
                    }
                }
                if limits { antigravityGroups }
            }
        }
    }

    private func startAntigravityLimits() {
        agent.antigravityUsage = true
        // The setting reaches the core first; then read.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.app?.antigravity.refresh(force: true) }
    }

    /// One line per model group (they have separate limits): its name,
    /// then its 5-hour and weekly bars, in the row's right-hand column.
    @ViewBuilder private var antigravityGroups: some View {
        let groups = vm.usage.antigravity?.groups.filter { !$0.windows.isEmpty } ?? []
        if groups.isEmpty {
            Text(verbatim: AccountsText.antigravityWaiting).nfont(.caption).foregroundStyle(NT.text3)
                .padding(.leading, 26)
        } else {
            VStack(alignment: .leading, spacing: NSpace.xs) {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                    HStack(spacing: NSpace.m) {
                        Text(verbatim: g.name).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                        Spacer(minLength: NSpace.xs)
                        ForEach(Array(g.windows.enumerated()), id: \.offset) { _, w in
                            limitBar(
                                LimitGauge(
                                    label: Format.windowName(minutes: w.windowMins), usedPct: w.usedPct,
                                    resetsAtMs: w.resetsAtMs, windowMins: w.windowMins, mark: String(g.name.prefix(1))))
                        }
                    }
                }
            }
            .padding(.leading, 26)
        }
    }

    private func startClaudeCodeLimits() {
        agent.oauthUsage = true
        if !statusline { model.send(.statuslineInstall) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.refreshClaudeCodeLogin() }
    }

    // MARK: Parts

    private func row<B: View>(
        _ kind: AgentRowKind, name: String, caption: String, dim: Bool = false, showLimits: Bool,
        @ViewBuilder button: () -> B
    ) -> some View {
        let reading = showLimits ? kind.limits.map { AccountsText.reading($0, vm.usage) } : nil
        return VStack(alignment: .leading, spacing: NSpace.xs) {
            HStack(spacing: NSpace.m) {
                Image(systemName: kind.symbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(dim ? NT.text3 : NT.text2).frame(width: 18)
                VStack(alignment: .leading, spacing: NSpace.xxs) {
                    HStack(spacing: NSpace.xs) {
                        Text(verbatim: name).nfont(.body).foregroundStyle(dim ? NT.text2 : NT.text1).lineLimit(1)
                        if AccountsText.permission(kind) != nil { infoButton(kind) }
                        if kind.beta { StatusTag(title: "Beta", tone: .neutral) }
                    }
                    Text(verbatim: reading?.error ?? caption).nfont(.caption)
                        .foregroundStyle(reading?.error != nil ? NT.deny : NT.text3).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let reading, !reading.gauges.isEmpty {
                    // The panel's own bars, as in Agents › Usage.
                    VStack(alignment: .trailing, spacing: NSpace.xs) {
                        ForEach(Array(reading.gauges.enumerated()), id: \.offset) { _, g in limitBar(g) }
                    }
                }
                button()
            }
            if info == kind, let text = AccountsText.permission(kind) {
                Text(verbatim: text).nfont(.caption).foregroundStyle(NT.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(NSpace.m)
                    .background(NT.fill, in: RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
                    .padding(.leading, 26)
            }
        }
    }

    /// One limit as the panel draws it everywhere: window, bar, percent.
    private func limitBar(_ g: LimitGauge) -> some View {
        HStack(spacing: NSpace.xs) {
            Text(verbatim: g.windowMins >= 1440 ? "wk" : g.windowMins == 300 ? "5h" : g.label)
                .nfont(.caption).foregroundStyle(NT.text3)
            let elapsed = UsageGauge.elapsed(g, nowMs: Int(Date().timeIntervalSince1970 * 1000))
            ProgressBar(
                value: g.usedPct / 100, tint: UsageText.limitTint(g.usedPct), marker: elapsed
            ).frame(width: 40)
            Text(verbatim: Format.percent(g.usedPct)).nfont(.caption).monospacedDigit()
                .foregroundStyle(NT.text2).frame(width: 30, alignment: .trailing)
        }
    }

    private func infoButton(_ kind: AgentRowKind) -> some View {
        Button {
            info = info == kind ? nil : kind
        } label: {
            Image(systemName: info == kind ? "info.circle.fill" : "info.circle")
                .font(.system(size: 11)).foregroundStyle(NT.text3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("What macOS will ask, and why")
        .accessibilityLabel(Text(verbatim: "What macOS will ask, and why"))
    }

    private func connectButton(_ action: @escaping () -> Void) -> some View {
        TextPill(title: "Connect", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold, action: action)
    }

    private func disconnectButton(_ action: @escaping () -> Void) -> some View {
        TextPill(title: "Disconnect", tint: NT.text2, height: NControl.small, action: action)
    }
}

enum AccountsText {
    static let antigravityWaiting = "Limits show while Antigravity is open."

    /// What macOS will ask when the agent is connected, and what that
    /// allows; nil when it asks nothing.
    static func permission(_ kind: AgentRowKind) -> String? {
        switch kind {
        case .claudeApp:
            return
                "macOS will ask whether \u{201C}security\u{201D} may use \u{201C}Claude Safe Storage\u{201D}. That is the key Claude Desktop locks its saved sign-in with. LiteNotch uses it only to read the claude.ai sign-in and ask claude.ai for your limits; nothing is saved or sent anywhere else. Choose Always Allow so it doesn\u{2019}t ask each time. Other apps that use the \u{201C}security\u{201D} tool could then read it too; you can take it back in Keychain Access."
        case .claudeCode:
            return
                "macOS may ask whether \u{201C}security\u{201D} may use \u{201C}Claude Code-credentials\u{201D}, Claude Code\u{2019}s own login. LiteNotch only reads it to ask Anthropic for your limits; it never changes or renews it, and nothing is saved. Choose Always Allow so it doesn\u{2019}t ask each time. Other apps that use the \u{201C}security\u{201D} tool could then read it too; you can take it back in Keychain Access."
        case .antigravity:
            return
                "LiteNotch reads the local key Antigravity leaves in ~/.gemini/antigravity to ask Antigravity\u{2019}s own process, on this Mac, for your limits. Nothing leaves your Mac and nothing is saved. Antigravity does not document this, so an update may stop it working."
        case .codex:
            return nil
        }
    }

    /// An account's two windows as gauges, or why there are none.
    static func reading(_ kind: UsageAccountKind, _ u: UsageSnapshot) -> (gauges: [LimitGauge], error: String?) {
        func gauges(_ five: RateWindow?, _ seven: RateWindow?) -> [LimitGauge] {
            [
                five.map { LimitGauge(label: "5h", usedPct: $0.usedPct, resetsAtMs: $0.resetsAtMs, windowMins: 300) },
                seven.map { LimitGauge(label: "7d", usedPct: $0.usedPct, resetsAtMs: $0.resetsAtMs, windowMins: 10_080) },
            ]
            .compactMap { $0 }
        }
        switch kind {
        case .claudeApp:
            guard let w = u.web.first(where: { $0.id == ClaudeAppSignIn.accountId }) else { return ([], nil) }
            let g = gauges(w.fiveHour, w.sevenDay)
            return (g, g.isEmpty ? (w.error ?? "Not read yet") : nil)
        case .claudeCode:
            let g = gauges(u.fiveHour, u.sevenDay)
            return (g, g.isEmpty ? (u.oauth?.error ?? "Shows after your next Claude Code message") : nil)
        case .codex:
            let g = [u.codex?.primary, u.codex?.secondary].compactMap { $0 }.sorted { $0.windowMins < $1.windowMins }
                .map {
                    LimitGauge(
                        label: Format.windowName(minutes: $0.windowMins), usedPct: $0.usedPct, resetsAtMs: $0.resetsAtMs,
                        windowMins: $0.windowMins)
                }
            return (g, g.isEmpty ? "Shows after Codex\u{2019}s next reply" : nil)
        }
    }
}
