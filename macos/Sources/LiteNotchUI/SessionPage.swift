import SwiftUI

/// Agents › Sessions activity: the rules behind the list's second line and
/// the session page, kept apart from the views so they can be tested.
enum SessionActivityText {
    /// Activity can be read only from Claude Code's transcripts.
    static func readable(_ s: AgentSession) -> Bool { !s.id.contains(":") }

    /// `Bash · cargo test`.
    static func step(_ s: ActivityStep) -> String { "\(s.tool) \u{00B7} \(s.text)" }

    /// The row's second line: the latest step, else the agent's last words.
    static func rowLine(_ s: AgentSession, _ a: SessionActivity?) -> String? {
        if s.status != .idle && s.status != .ended, let first = a?.steps.first { return step(first) }
        if let m = s.lastMessage, !m.isEmpty { return m }
        return a?.steps.first.map(step)
    }

    /// "No activity for 10m": a working session whose newest transcript
    /// entry was that old when it was last read. Never counted up from an
    /// old read, so it needs no timer.
    static func quiet(_ s: AgentSession, _ a: SessionActivity?) -> String? {
        guard s.status == .working, let a, let last = a.lastMs else { return nil }
        let mins = (a.readMs - last) / 60_000
        return mins >= 10 ? "No activity for \(mins)m" : nil
    }

    static func agent(_ s: AgentSession) -> UsageAgent {
        s.id.hasPrefix("codex:") ? .codex : (s.id.hasPrefix("antigravity:") ? .antigravity : .claude)
    }

    static let terminalHintKey = "sessionTerminalHintSeen"
    static let terminalHint = "\u{2197} opens the terminal"
    static func unavailable(_ s: AgentSession) -> String {
        "History not available for \(Format.agentName(sessionId: s.id))"
    }

    /// The conversation as Markdown, to carry into a new session: a heading
    /// per message, the text as it was (code fences kept), tool calls left out.
    static func markdown(_ history: [HistoryTurn], agent: String) -> String {
        history.compactMap { t in
            switch t.role {
            case .user: return "## You\n\n\(t.text)"
            case .agent: return "## \(agent)\n\n\(t.text)"
            case .tool, .unknown: return nil
            }
        }
        .joined(separator: "\n\n") + "\n"
    }

    /// "Claude", "Codex": the heading of the agent's messages.
    static func speaker(_ s: AgentSession) -> String {
        let name = Format.agentName(sessionId: s.id)
        return name == "Claude Code" ? "Claude" : name
    }
    static let unavailableHint = "Its log format is not one LiteNotch can read yet."
}

/// A reply in Markdown, cut into blocks LiteNotch draws itself: headings,
/// list items, code blocks and paragraphs. Inline styles (bold, italic,
/// code) come from `AttributedString`; links keep their text and lose their
/// target, so nothing in a reply can be opened.
enum ReplyMarkdown {
    enum Block: Equatable {
        case heading(String)
        case item(marker: String, text: String)
        case code(String)
        case paragraph(String)
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var code: [String]?
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))) }
            para = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code {
                    out.append(.code(c.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(raw)
                continue
            }
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                out.append(.heading(String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if let item = listItem(line) {
                flush()
                out.append(item)
            } else {
                para.append(line)
            }
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }

    private static func listItem(_ line: String) -> Block? {
        for m in ["- ", "* ", "+ "] where line.hasPrefix(m) {
            return .item(marker: "\u{2022}", text: String(line.dropFirst(2)))
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, line.dropFirst(digits.count).hasPrefix(". ") {
            return .item(marker: "\(digits).", text: String(line.dropFirst(digits.count + 2)))
        }
        return nil
    }

    /// Bold, italic and inline code; links shown as their text, never live.
    static func inline(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        guard var a = try? AttributedString(markdown: s, options: options) else { return AttributedString(s) }
        for run in a.runs {
            if run.link != nil { a[run.range].link = nil }
            if run.imageURL != nil { a[run.range].imageURL = nil }
            if run.inlinePresentationIntent?.contains(.code) == true {
                a[run.range].font = NType.code.font
            }
        }
        return a
    }
}

struct ReplyView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            ForEach(Array(ReplyMarkdown.blocks(text).enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let t):
                    Text(ReplyMarkdown.inline(t)).nfont(.emphasis).foregroundStyle(NT.text1)
                case .item(let marker, let t):
                    HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
                        Text(verbatim: marker).nfont(.body).foregroundStyle(NT.text3)
                        Text(ReplyMarkdown.inline(t)).nfont(.body).foregroundStyle(NT.text2)
                    }
                case .code(let c):
                    Text(verbatim: c).nfont(.code).foregroundStyle(NT.text1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(NSpace.s)
                        .tileBackground(squircle(NB.radiusCell))
                case .paragraph(let t):
                    Text(ReplyMarkdown.inline(t)).nfont(.body).foregroundStyle(NT.text2)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}

/// One session: header, its last reply, then the steps before (folded).
struct SessionPage: View {
    let session: AgentSession
    let activity: SessionActivity?
    @ObservedObject var model: PanelState
    @Environment(\.clock) private var clock
    @State private var stepsOpen = false

    var body: some View {
        let now = clock.ms()
        VStack(alignment: .leading, spacing: NSpace.m) {
            header(now)
            if !SessionActivityText.readable(session) {
                EmptyState(
                    symbol: "text.page.slash", title: SessionActivityText.unavailable(session),
                    hint: SessionActivityText.unavailableHint)
            } else {
                NotchScroll {
                    VStack(alignment: .leading, spacing: NSpace.m) {
                        if let h = activity?.history, !h.isEmpty {
                            HistoryView(history: h, cut: activity?.historyCut == true, speaker: speaker) {
                                model.app?.copyText(SessionActivityText.markdown(h, agent: speaker))
                            }
                        } else {
                            reply(now)
                            steps(now)
                        }
                    }
                    .padding(.bottom, NSpace.s)
                }
                // Newest at the bottom, so the page opens there.
                .defaultScrollAnchor(.bottom)
            }
        }
    }

    private var speaker: String { SessionActivityText.speaker(session) }

    private func header(_ now: Int) -> some View {
        HStack(spacing: NSpace.s) {
            BackButton(label: "Back to the sessions", action: model.closeSessionPage)
            Circle().fill(NT.agent(SessionActivityText.agent(session))).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            VText(session.project).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            StatusChip(status: session.status)
            Text(verbatim: Format.relative(from: session.lastEventMs, nowMs: now))
                .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
            Spacer(minLength: 0)
            if SessionActivityText.readable(session) {
                IconButton(symbol: "arrow.clockwise", label: "Read again", size: NGlyph.small) {
                    model.send(.agentActivity(sessionId: session.id))
                }
            }
            if session.app != nil {
                IconButton(
                    symbol: "arrow.up.forward.app", label: "Open terminal for \(session.project)",
                    size: NGlyph.regular
                ) { model.openSession(session) }
            }
        }
        .frame(height: NControl.regular)
    }

    @ViewBuilder private func reply(_ now: Int) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.s) {
                Text(verbatim: "Last reply").nfont(.captionStrong).foregroundStyle(NT.text3)
                if activity?.replyPrevious == true {
                    Text(verbatim: "previous turn").nfont(.caption).foregroundStyle(NT.text3)
                }
                if let q = SessionActivityText.quiet(session, activity) {
                    Text(verbatim: q).nfont(.caption).foregroundStyle(NT.text2)
                }
                Spacer(minLength: 0)
                if let r = activity?.reply {
                    IconButton(symbol: "doc.on.doc", label: "Copy reply", size: NGlyph.small) {
                        model.app?.copyText(r)
                    }
                }
            }
            if let r = activity?.reply {
                ReplyView(text: r)
                if activity?.replyCut == true {
                    Text(verbatim: "Cut short here. The rest is in the terminal.")
                        .nfont(.caption).foregroundStyle(NT.text3)
                }
            } else {
                Text(verbatim: activity == nil ? "Reading\u{2026}" : "No reply yet")
                    .nfont(.body).foregroundStyle(NT.text3)
            }
        }
    }

    @ViewBuilder private func steps(_ now: Int) -> some View {
        if let steps = activity?.steps, !steps.isEmpty {
            VStack(alignment: .leading, spacing: NSpace.xs) {
                Button {
                    stepsOpen.toggle()
                } label: {
                    HStack(spacing: NSpace.s) {
                        Image(systemName: stepsOpen ? "chevron.down" : "chevron.right")
                            .glyph(NGlyph.tiny).foregroundStyle(NT.text3)
                        Text(verbatim: "Steps").nfont(.captionStrong).foregroundStyle(NT.text3)
                        if !stepsOpen {
                            VText(SessionActivityText.step(steps[0])).nfont(.caption)
                                .foregroundStyle(NT.text3).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: stepsOpen ? "Hide steps" : "Show steps"))
                if stepsOpen {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        HStack(spacing: NSpace.s) {
                            VText(SessionActivityText.step(s)).nfont(.body).foregroundStyle(NT.text2)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(verbatim: Format.relative(from: s.atMs, nowMs: now))
                                .nfont(.caption).foregroundStyle(NT.text3).fixedSize()
                        }
                    }
                }
            }
        }
    }
}

/// The conversation, oldest first: who spoke, then the text; tool calls as
/// one dimmed line each.
struct HistoryView: View {
    let history: [HistoryTurn]
    let cut: Bool
    let speaker: String
    let copy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.s) {
                Text(verbatim: "Conversation").nfont(.captionStrong).foregroundStyle(NT.text3)
                if cut {
                    Text(verbatim: "latest part").nfont(.caption).foregroundStyle(NT.text3)
                }
                Spacer(minLength: 0)
                IconButton(symbol: "doc.on.doc", label: "Copy as Markdown", size: NGlyph.small, action: copy)
            }
            ForEach(Array(history.enumerated()), id: \.offset) { _, t in
                switch t.role {
                case .user:
                    VStack(alignment: .leading, spacing: NSpace.xs) {
                        Text(verbatim: "You").nfont(.captionStrong).foregroundStyle(NT.text3)
                        Text(verbatim: t.text).nfont(.body).foregroundStyle(NT.text1)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                case .agent:
                    VStack(alignment: .leading, spacing: NSpace.xs) {
                        Text(verbatim: speaker).nfont(.captionStrong).foregroundStyle(NT.text3)
                        ReplyView(text: t.text)
                    }
                case .tool, .unknown:
                    VText(t.text).nfont(.caption).foregroundStyle(NT.text3)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }
}
