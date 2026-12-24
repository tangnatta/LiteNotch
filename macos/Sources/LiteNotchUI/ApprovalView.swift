import SwiftUI

/// The strip beside the notch while approvals wait: what it is on the
/// left, and with more than one, `1 of 2` and arrows to look through them.
struct ApprovalHeader: View {
    let index: Int
    let total: Int
    /// Room left for the notch between the two sides (0 when island).
    let gap: CGFloat
    let ear: CGFloat
    /// The shown request's countdown, with `agent.approval_ring`.
    var countdown: (endsAtMs: Int, totalSecs: Int)?
    var step: (Int) -> Void = { _ in }
    var isQuestion = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: NSpace.s) {
                ApprovalDot(size: 8, color: NT.accent, countdown: countdown)
                Text(verbatim: isQuestion ? "Question" : "Approval needed").nfont(.emphasis).foregroundStyle(NT.text1)
            }
            Spacer(minLength: gap)
            if total > 1 {
                HStack(spacing: 0) {
                    IconButton(
                        symbol: "chevron.left", label: "Previous request", size: NGlyph.small,
                        tint: index > 1 ? NT.text1 : NT.text3
                    ) { step(-1) }
                    .disabled(index <= 1)
                    Text(verbatim: "\(index) of \(total)")
                        .nfont(.bodyMedium).monospacedDigit().foregroundStyle(NT.text2)
                        .accessibilityLabel(Text(verbatim: "Request \(index) of \(total)"))
                    IconButton(
                        symbol: "chevron.right", label: "Next request", size: NGlyph.small,
                        tint: index < total ? NT.text1 : NT.text3
                    ) { step(1) }
                    .disabled(index >= total)
                }
            }
        }
        .padding(.horizontal, ear + 16)
    }
}

/// Permission prompt. Security rules, all enforced here and in
/// `ApprovalPresentation`:
///  - every string is rendered with `Text(verbatim:)`;
///  - a truncated command never gets an Allow button;
///  - nothing is bound to a keyboard shortcut (no way to Allow from the keys);
///  - Allow stays inert for a short moment after the prompt appears so a click
///    already in flight cannot approve something the user has not read.
struct ApprovalView: View {
    let request: PermissionRequest
    let send: (ShellCommand) -> Void
    var keyboard: (Bool) -> Void = { _ in }

    @Environment(\.isSnapshot) private var snapshot
    @State private var armed = false
    static let armDelay: TimeInterval = 0.6

    var body: some View {
        let p = ApprovalPresentation(request)
        VStack(alignment: .leading, spacing: NSpace.m) {
            HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                VText(ApprovalPresentation.headline(request))
                    .nfont(.title).foregroundStyle(NT.text1)
                    .lineLimit(1).truncationMode(.middle)
                    .help(ApprovalPresentation.headline(request))
                    .accessibilityLabel(Text(verbatim: ApprovalPresentation.headline(request)))
                Spacer(minLength: 8)
                EverySecond { now in
                    let left = Format.secondsLeft(until: request.expiresMs, nowMs: now)
                    // Not "Expires": nothing is refused, the terminal asks instead.
                    Text(verbatim: "Passes to \(place) in \(Format.countdown(seconds: left))")
                        .nfont(.bodyMedium).monospacedDigit()
                        .foregroundStyle(left <= 15 ? NT.warning : NT.text2)
                        .fixedSize()
                        .help("If you don\u{2019}t answer here, \(agent) asks in \(place == "terminal" ? "its terminal" : place) instead")
                        .accessibilityLabel(Text(verbatim: "Passes to \(place) in \(left) seconds"))
                }
            }

            if p.isQuestion {
                QuestionForm(request: request, armed: armed, send: send, keyboard: keyboard)
            } else {
                NotchScroll {
                    VText(p.detail)
                        .font(.system(size: NType.body.size, design: .monospaced))
                        .foregroundStyle(NT.text1)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(NSpace.m)
                }
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: .infinity)
                .background(NB.tile, in: squircle(NB.radiusCell))
                .clipShape(squircle(NB.radiusCell))

                if p.showTruncatedNotice {
                    HStack(spacing: NSpace.s) {
                        Image(systemName: "exclamationmark.triangle.fill").glyph(NGlyph.small, .regular)
                        Text(verbatim: ApprovalPresentation.truncatedNotice(request)).nfont(.bodyMedium)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(NT.warning)
                }

                HStack(spacing: NSpace.m) {
                    // Off to the side and smaller: between Deny and Allow it
                    // was hit by mistake.
                    passButton
                    ForEach(p.mainDecisions, id: \.self) { d in
                        decisionButton(d)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: request.id) {
            armed = false
            try? await Task.sleep(nanoseconds: UInt64(Self.armDelay * 1_000_000_000))
            armed = true
        }
    }

    private var passButton: some View {
        TextPill(title: title(.pass), tint: NT.text2) {
            send(.agentDecide(requestId: request.id, decision: .pass))
        }
        .help(help(.pass))
    }

    @ViewBuilder
    private func decisionButton(_ d: Decision) -> some View {
        let isAllow = d == .allow
        let enabled = !isAllow || armed || snapshot
        Button {
            send(.agentDecide(requestId: request.id, decision: d))
        } label: {
            Text(verbatim: title(d))
                .nfont(.emphasis)
                .foregroundStyle(foreground(d))
                .frame(maxWidth: .infinity)
                .frame(height: NControl.decision)
                .background(background(d), in: squircle(NB.radiusButton))
                .opacity(enabled ? 1 : NT.disabledOpacity)
                .contentShape(Rectangle())
                .controlHover(squircle(NB.radiusButton))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help(d))
        // Deliberately no `.keyboardShortcut` on any decision.
        .accessibilityLabel(Text(verbatim: title(d)))
    }

    private var agent: String { ApprovalPresentation.agentName(request) }
    private var place: String { ApprovalPresentation.fallbackPlace(request) }

    private func title(_ d: Decision) -> String {
        switch d {
        case .allow: return "Allow"
        case .deny: return "Deny"
        case .pass: return place == "terminal" ? "Answer in Terminal" : "Answer in \(place)"
        }
    }
    private func help(_ d: Decision) -> String {
        switch d {
        case .allow: return "Let \(agent) run this once"
        case .deny: return "Don\u{2019}t run it; \(agent) is told no"
        case .pass: return "Show \(agent)\u{2019}s own prompt in \(place == "terminal" ? "the terminal" : place) instead"
        }
    }
    private func foreground(_ d: Decision) -> Color {
        switch d {
        case .allow: return .black
        case .deny: return NT.deny
        case .pass: return NT.text1
        }
    }
    private func background(_ d: Decision) -> Color {
        switch d {
        case .allow: return NT.allow
        case .deny: return NT.deny.opacity(0.16)
        case .pass: return NB.control
        }
    }
}
