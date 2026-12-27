import Foundation

// What the two wellness pages say: pure, so every rule and every word is
// tested. The numbers are the core's (`ViewModel.wellness`).

public enum WellnessTopic: String, CaseIterable {
    case screen, wander, breaks, water, stretch, decisions, switches
    case run, alone, agentTime, output, commits

    var isAgents: Bool { [.run, .alone, .agentTime, .output, .commits].contains(self) }
    /// Counts: they fit the half-width card.
    var isSmall: Bool { [.breaks, .water, .stretch, .commits].contains(self) }
    var isBeta: Bool { isAgents && self != .run }

    var name: String {
        switch self {
        case .screen: return "Screen time"
        case .wander: return "Wander"
        case .breaks: return "Breaks"
        case .water: return "Water"
        case .stretch: return "Stretch"
        case .decisions: return "Decisions"
        case .switches: return "App switches"
        case .run: return "Longest agent run"
        case .alone: return "Handled alone"
        case .agentTime: return "Agent time"
        case .output: return "Agent output"
        case .commits: return "Commits"
        }
    }

    var symbol: String {
        switch self {
        case .screen: return "display"
        case .wander: return "lightbulb"
        case .breaks: return "figure.walk"
        case .water: return "drop"
        case .stretch: return "figure.flexibility"
        case .decisions: return "signpost.right"
        case .switches: return "rectangle.2.swap"
        case .run: return "flame"
        case .alone: return "hand.thumbsup"
        case .agentTime: return "timer"
        case .output: return "text.bubble"
        case .commits: return "shippingbox"
        }
    }

    /// For a row in a quarter of the panel.
    var shortName: String {
        switch self {
        case .run: return "Agent run"
        default: return name
        }
    }

    /// After the big number on All numbers.
    var unit: String {
        switch self {
        case .screen, .breaks, .decisions, .switches, .commits: return "today"
        case .wander: return "in the tank"
        case .water: return "cups today"
        case .stretch: return "stretches today"
        case .run: return "in one go"
        case .alone: return "of hand-offs today"
        case .agentTime: return "per touch today"
        case .output: return "tokens per touch today"
        }
    }

    /// How it is counted, one line. Agent numbers come from the transcripts
    /// on this Mac; claude.ai and other computers leave none here.
    var how: String { counted + (isAgents || self == .decisions ? " \u{b7} sessions on this Mac" : "") }

    private var counted: String {
        switch self {
        case .screen: return "Screen on and unlocked"
        case .wander: return "Drains with screen time, fills while you are away"
        case .breaks: return "Completed breaks"
        case .water: return "Taps on Drink"
        case .stretch: return "Taps on Stretch"
        case .decisions: return "Prompts, approvals, answers and plans"
        case .switches: return "Times another app came to the front"
        case .run: return "Longest work between two messages"
        case .alone: return "Hand-offs that ran 5+ min without you"
        case .agentTime: return "Working time per touch of yours"
        case .output: return "Tokens written per touch of yours"
        case .commits: return "git commits that went through"
        }
    }

    /// A value as written: `4.2 h`, `62%`, `3.1 min`, `8.1k`, `14`.
    func text(_ v: Double) -> String {
        switch self {
        case .screen, .run: return WellnessText.duration(Int(v * 60_000))
        case .wander, .alone: return "\(Int(v.rounded()))%"
        case .agentTime: return String(format: "%.1f min", v)
        case .output: return v < 1000 ? "\(Int(v.rounded()))" : String(format: "%.1fk", v / 1000)
        default: return "\(Int(v.rounded()))"
        }
    }

    /// The same without the space, for a card: `4.2h`, `3.1m`.
    func shortText(_ v: Double) -> String {
        text(v).replacingOccurrences(of: " min", with: "m").replacingOccurrences(of: " h", with: "h")
    }
}

/// One topic's numbers.
public struct WellnessFact: Equatable {
    public var topic: WellnessTopic
    /// Six days and today, oldest first; nil is a day without data.
    public var values: [Double?]
    /// The mean of the earlier days; nil without any.
    public var usual: Double?
    /// Earlier days with data in the two weeks kept.
    public var days: Int

    public var today: Double? { values.last ?? nil }
    public var yesterday: Double? { values.count > 1 ? values[values.count - 2] : nil }
}

public struct Takeaway: Equatable {
    public enum Tone { case cheer, calm, invite }
    public var badge: String
    public var line: String
    public var tone: Tone
    /// Percent from the usual, when that says something.
    public var delta: Int?
    /// How unusual today is; the most unusual topics get the cards.
    public var rank: Double
}

public enum WellnessPages {
    /// Days of history before anything is compared.
    static let minDays = 5
    static let up = 1.3
    static let down = 0.7

    /// Every topic there is data for, in the sidebar's order. `agents`: some
    /// agent is connected; without one nothing about agents shows.
    public static func facts(_ w: WellnessView, body: BodyView?, agents connected: Bool, nowMs: Int) -> [WellnessFact] {
        func of(_ topic: WellnessTopic, _ metric: String, now: Double? = nil) -> WellnessFact {
            let all = w.series.first { $0.metric == metric }?.values ?? []
            return fact(topic, now.map { Array(all.dropLast()) + [$0] } ?? all)
        }
        let facts: [WellnessFact] = WellnessTopic.allCases.compactMap { topic in
            switch topic {
            case .screen: return of(topic, "screen", now: Double(WellnessText.screenMs(w, nowMs: nowMs) / 60_000))
            case .wander:
                return body?.wander.map {
                    WellnessFact(topic: topic, values: [Double(BodyMath.percent($0, nowMs: nowMs))], usual: nil, days: 0)
                }
            case .breaks: return of(topic, "breaks")
            case .water: return body?.water != nil ? of(topic, "water") : nil
            case .stretch: return body?.stretch != nil ? of(topic, "stretch") : nil
            case .decisions: return of(topic, "decisions")
            case .switches: return of(topic, "switches")
            case .run: return of(topic, "agent_run")
            case .alone: return of(topic, "agent_alone")
            case .agentTime: return of(topic, "agent_time")
            case .output: return of(topic, "agent_output")
            case .commits: return of(topic, "agent_commits")
            }
        }
        return facts.filter { f in
            guard f.topic.isAgents || f.topic == .decisions else { return true }
            return connected && f.values.contains { ($0 ?? 0) > 0 }
        }
    }

    private static func fact(_ topic: WellnessTopic, _ all: [Double?]) -> WellnessFact {
        let week = Array(all.suffix(7))
        let before = week.dropLast().compactMap { $0 }
        return WellnessFact(
            topic: topic, values: week,
            usual: before.isEmpty ? nil : before.reduce(0, +) / Double(before.count),
            days: all.dropLast().compactMap { $0 }.count)
    }

    /// Counts only grow, and are compared with whole days: before 15:00 a
    /// low one is only early, and praise for a low one waits until 21:00.
    public enum Part { case early, day, late }
    static func part(_ nowMs: Int, dayMs: Int) -> Part {
        let hours = (nowMs - dayMs) / 3_600_000
        return hours < 12 ? .early : hours < 18 ? .day : .late
    }

    public static func say(_ f: WellnessFact, at part: Part) -> Takeaway {
        let n = f.today ?? 0
        if f.topic == .wander {
            let key: State = n >= 70 ? .up : n <= 20 ? .down : .usual
            // As far from the middle as a count is from its usual.
            return words(f, key, delta: nil, rank: abs(n / 50 - 1))
        }
        // No agents today is no news, good or bad.
        if f.topic.isAgents && f.today == nil || f.topic == .decisions && n == 0 {
            return Takeaway(badge: "All quiet", line: "Nothing from your agents yet today.", tone: .calm, rank: 0)
        }
        guard f.days >= minDays, let usual = f.usual else {
            return Takeaway(
                badge: "Nice to meet you", line: "A few more days together and the comparisons kick in.", tone: .calm, rank: 0)
        }
        let ratio = usual > 0 ? n / usual : (n > 0 ? 2.5 : 1)
        let key: State = n == 0 ? .zero : ratio >= up ? .up : ratio <= down ? .down : .usual
        if key == .down || key == .zero {
            if part == .early {
                return Takeaway(badge: "Warming up", line: "The day is young. So are these numbers.", tone: .calm, rank: 0)
            }
            if part == .day, copy(f.topic, key).2 == .cheer {
                return Takeaway(badge: "So far, so good", line: "Plenty of day left. Check back tonight.", tone: .calm, rank: 0)
            }
        }
        let quiet = n == 0 && f.topic.isAgents
        let delta = usual > 0 && !quiet ? Int(((ratio - 1) * 100).rounded()) : 0
        return words(f, key, delta: delta == 0 ? nil : delta, rank: quiet ? 0 : min(abs(ratio - 1), 1.5))
    }

    enum State { case up, usual, down, zero }

    private static func words(_ f: WellnessFact, _ s: State, delta: Int?, rank: Double) -> Takeaway {
        let (badge, line, tone) = copy(f.topic, s)
        let n = f.today ?? 0
        let gap = max(1, Int(((f.usual ?? 0) - n).rounded()))
        let fill = { (t: String) in
            t.replacingOccurrences(of: "{n}", with: f.topic.text(n)).replacingOccurrences(of: "{gap}", with: "\(gap)")
        }
        return Takeaway(badge: fill(badge), line: fill(line), tone: tone, delta: delta, rank: rank)
    }

    /// The words. A cheerful friend: never a scolding.
    static func copy(_ topic: WellnessTopic, _ s: State) -> (String, String, Takeaway.Tone) {
        // The core sends no zero for run, agent time and output.
        switch (topic, s) {
        case (.screen, .up): return ("Big screen day", "Your eyes earned a window with a view. Go find one.", .invite)
        case (.screen, .usual): return ("Right on rhythm", "Same groove as your week. Smooth.", .calm)
        case (.screen, _): return ("Hello, sunshine", "The outside world says hi back.", .cheer)
        case (.wander, .up): return ("Head in the clouds", "Plenty of air up there. Ideas have room to land.", .cheer)
        case (.wander, .usual): return ("Room to roam", "A short stroll tops this up nicely.", .calm)
        case (.wander, _): return ("Wander o\u{2019}clock", "25 minutes away fills the whole tank. Shoes on?", .invite)
        case (.breaks, .up): return ("Break champion", "Your chair misses you. It will cope.", .cheer)
        case (.breaks, .usual): return ("Nice pacing", "Work, pause, repeat. You have the recipe.", .calm)
        case (.breaks, .down): return ("+{gap} for the set", "Fetching a snack counts. So does staring at a cloud.", .invite)
        case (.breaks, .zero): return ("First one\u{2019}s on us", "Stand up, look far away, come back a legend.", .invite)
        case (.water, .up): return ("Well watered", "Houseplants everywhere are taking notes.", .cheer)
        case (.water, .usual): return ("Happy houseplant", "Sipping right on schedule.", .calm)
        case (.water, _): return ("Sip o\u{2019}clock", "One glass. Easy win.", .invite)
        case (.stretch, .up): return ("Bendy legend", "Your spine sends its thanks.", .cheer)
        case (.stretch, .usual): return ("Loose and limber", "Stretching right on schedule.", .calm)
        case (.stretch, _): return ("Reach for the sky", "One stretch. Arms up, easy win.", .invite)
        case (.decisions, .up): return ("Brain snack time", "{n} calls today! Batch the next few and treat your brain.", .invite)
        case (.decisions, .usual): return ("Steady captain", "Your usual pace at the wheel.", .calm)
        case (.decisions, _): return ("Light and breezy", "The agents steered, you enjoyed the view.", .cheer)
        case (.switches, .up): return ("Quick feet", "Pick a favourite window and give it a cosy 20 minutes.", .invite)
        case (.switches, .usual): return ("Smooth moves", "Hopping about as much as ever.", .calm)
        case (.switches, _): return ("In the zone", "One window, full attention. Lovely.", .cheer)
        case (.run, .up): return ("Nice combo!", "{n} of work from one go. Put the kettle on.", .cheer)
        case (.run, .usual): return ("Cruising", "Your agents are keeping their usual stride.", .calm)
        case (.run, _): return ("Short and sweet", "Quick hops today. A bigger brief gives them a longer run.", .invite)
        case (.alone, .up): return ("Nice team!", "They had it covered. You had a hand free.", .cheer)
        case (.alone, .usual): return ("Team in sync", "The usual teamwork, and it works.", .calm)
        case (.alone, .down), (.alone, .zero): return ("Team huddle", "They love your company. A bigger brief lets them fly.", .invite)
        case (.agentTime, .up): return ("Hands-free hero", "{n} of work per nudge. That is some leverage.", .cheer)
        case (.agentTime, .usual): return ("Good tempo", "You nudge, they build. Same as ever.", .calm)
        case (.agentTime, _): return ("Tag team", "You are trading moves. One bigger brief buys you a coffee.", .invite)
        case (.output, .up): return ("On a roll!", "So much from one nudge. Agent time tells the rest.", .cheer)
        case (.output, .usual): return ("Good chat", "About as talkative as ever.", .calm)
        case (.output, _): return ("Short and snappy", "Few words, straight to the point.", .calm)
        case (.commits, .up): return ("Ship ship hooray", "{n} commits are out in the world.", .cheer)
        case (.commits, .usual): return ("Steady shipping", "Same tide as your week.", .calm)
        case (.commits, _): return ("Simmering", "Good things take a while. Tiny commits welcome.", .calm)
        }
    }

    public struct Item: Equatable {
        public var fact: WellnessFact
        public var say: Takeaway
    }

    /// Overview's cards: three wide, one small, three rows.
    public struct Pick: Equatable {
        public var wide: [Item]
        public var small: Item?
        public var rest: [Item]
    }

    public static func pick(_ facts: [WellnessFact], at part: Part) -> Pick {
        let items = facts.map { Item(fact: $0, say: say($0, at: part)) }
        // `sorted` alone does not promise to keep equals in order.
        let ranked = items.enumerated()
            .sorted { ($0.element.say.rank, -$0.offset) > ($1.element.say.rank, -$1.offset) }.map(\.element)
        // Few topics: a chart each, rather than a small card with room to spare.
        if ranked.count <= 4 { return Pick(wide: ranked, small: nil, rest: []) }
        let small = ranked.first { $0.fact.topic.isSmall }
        let big = ranked.filter { !$0.fact.topic.isSmall }
        // Good news first, then both sides of the story: at most two cards
        // about the user or about the agents, unless there is nothing else.
        var wide = big.first { $0.say.tone == .cheer }.map { [$0] } ?? []
        for limit in [2, 3] {
            for i in big where wide.count < 3 && !wide.contains(i) {
                if wide.filter({ $0.fact.topic.isAgents == i.fact.topic.isAgents }).count < limit { wide.append(i) }
            }
        }
        return Pick(wide: wide, small: small, rest: Array(ranked.filter { $0 != small && !wide.contains($0) }.prefix(3)))
    }
}

/// Text for the wellness views.
public enum WellnessText {
    /// Screen time up to `nowMs`: the counted part plus the time since.
    /// Never more than the day so far, nor than a day: a stale day once read 1040 h.
    public static func screenMs(_ w: WellnessView, nowMs: Int) -> Int {
        min(w.screenMs + max(0, nowMs - (w.screenSinceMs ?? nowMs)), min(max(0, nowMs - w.dayMs), 86_400_000))
    }

    /// The last `days` of screen time in minutes, oldest first, today live.
    /// nil is a day without data.
    public static func screenWeek(_ w: WellnessView, nowMs: Int, days: Int = 7) -> [Double?] {
        var v = w.series.first { $0.metric == "screen" }?.values ?? []
        let today = Double(screenMs(w, nowMs: nowMs)) / 60_000
        if v.isEmpty { v = [today] } else { v[v.count - 1] = today }
        return Array(v.suffix(days))
    }

    /// `4.5 h`, `40 min`.
    public static func duration(_ ms: Int) -> String {
        let mins = (ms + 30_000) / 60_000
        if mins < 60 { return "\(mins) min" }
        let tenths = (ms + 180_000) / 360_000
        return "\(tenths / 10).\(tenths % 10) h"
    }

    /// "Mon", the weekday of the day that began at `dayMs` (03:00).
    public static func weekdayShort(_ dayMs: Int, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(dayMs) / 1000)
        return String(calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1])
    }
}

/// Wander's level through the wellness day, in quarters of an hour from
/// 03:00, like the Battery chart.
public enum WanderDay {
    public static let bins = 96
    static let binMs = 900_000

    public struct Bin: Equatable {
        /// 0...100; nil when nothing is known.
        public var level: Double?
        public var away = false
    }

    /// The bins up to now; the last one is always the live level.
    public static func bins(_ points: [WellnessPresencePoint], live: Double, dayMs: Int, nowMs: Int) -> [Bin] {
        let last = min(bins - 1, max(0, (nowMs - dayMs) / binMs))
        return (0...last).map { i in
            let start = dayMs + i * binMs
            // A short break may miss the middle of its bar: any minute away counts.
            let away = points.indices.contains { k in
                let end = k + 1 < points.count ? points[k + 1].atMs : nowMs
                return points[k].state == .away && min(end, start + binMs) - max(points[k].atMs, start) >= 60_000
            }
            if i == last { return Bin(level: live, away: away) }
            let at = start + binMs / 2
            guard let k = points.lastIndex(where: { $0.atMs <= at }), points[k].state != .unknown else { return Bin(away: away) }
            let p = points[k]
            let next = k + 1 < points.count ? points[k + 1] : nil
            let end = next?.atMs ?? nowMs
            guard let from = p.levelPct.map(Double.init), let to = next == nil ? live : next?.levelPct.map(Double.init), end > p.atMs
            else { return Bin(level: p.levelPct.map(Double.init), away: away) }
            return Bin(level: from + (to - from) * Double(at - p.atMs) / Double(end - p.atMs), away: away)
        }
    }
}
