/// What VoiceOver is told when something new takes the notch
/// (`general.announce`). Never a tool's input or a banner's body: either can
/// hold anything, and it would be read out loud.
enum Announcement {
    static func text(before: ViewModel?, after: ViewModel) -> String? {
        // An approval covers a banner, so only what shows is said.
        if let r = after.agents.pending.first {
            guard before?.agents.pending.first?.id != r.id else { return nil }
            return "\(ApprovalPresentation.agentName(r)) needs approval: \(r.toolName)"
        }
        guard let b = after.inbox.banner,
            before?.agents.pending.isEmpty == false || before?.inbox.banner?.id != b.id
        else { return nil }
        return b.title
    }
}
