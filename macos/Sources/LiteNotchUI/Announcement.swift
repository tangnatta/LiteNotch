/// What VoiceOver is told when something new takes the notch
/// (`general.announce`). Never a tool's input or a banner's body: either can
/// hold anything, and it would be read out loud.
enum Announcement {
    /// `spoken` is the last banner said, so one that an approval covered for a
    /// while is not said again.
    static func text(before: ViewModel?, after: ViewModel, spoken: inout Int?) -> String? {
        // An approval covers a banner, so only what shows is said.
        if let r = after.agents.pending.first {
            guard before?.agents.pending.first?.id != r.id else { return nil }
            return "\(ApprovalPresentation.agentName(r)) needs approval: \(r.toolName)"
        }
        guard let b = after.inbox.banner, spoken != b.id else { return nil }
        spoken = b.id
        return b.title
    }
}
