import Foundation

/// Text formatting shared by the views; pure so it can be unit tested.
public enum Format {
    /// Same shape as the core's `mmss`: `0:00`, `1:05`, `60:00`.
    /// A typed timer length in seconds, or nil if it makes no sense.
    /// `25` is minutes; `1:30` is minutes and seconds; `1:05:00` adds hours;
    /// units also work: `90s`, `45m`, `1h`, `1h 30m`, `2m30s`.
    /// The result is between 1 second and 24 hours.
    public static func parseDuration(_ text: String) -> Int? {
        let s = text.lowercased().replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        var total = 0
        if s.allSatisfy({ $0.isNumber || $0 == ":" }) {
            let parts = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard !parts.contains(where: { $0 == nil }) else { return nil }
            let n = parts.compactMap { $0 }
            switch n.count {
            case 1: total = n[0] * 60
            case 2:
                guard n[1] < 60 else { return nil }
                total = n[0] * 60 + n[1]
            case 3:
                guard n[1] < 60, n[2] < 60 else { return nil }
                total = n[0] * 3600 + n[1] * 60 + n[2]
            default: return nil
            }
        } else {
            var number = ""
            var seen = Set<Character>()
            for c in s {
                if c.isNumber {
                    number.append(c)
                    continue
                }
                guard let value = Int(number), "hms".contains(c), !seen.contains(c) else { return nil }
                seen.insert(c)
                total += value * (c == "h" ? 3600 : c == "m" ? 60 : 1)
                number = ""
            }
            // A trailing bare number after hours means minutes: `1h30`.
            if !number.isEmpty {
                guard let value = Int(number), seen.contains("h"), !seen.contains("m") else { return nil }
                total += value * 60
            }
        }
        return (1...86_400).contains(total) ? total : nil
    }

    /// `1 min`, `30 min`, `1 h`, `1 h 30 min`.
    public static func timerPreset(_ secs: Int) -> String {
        let h = secs / 3600
        let m = secs / 60 % 60
        if h == 0 { return secs >= 60 ? "\(m) min" : "\(secs) s" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// Tooltip for something clickable that goes to `target`.
    public static func openHelp(_ target: OpenTarget?) -> String {
        switch target {
        case .app?, .appNamed?: return "Open the app"
        case .tab(let t, _)?: return "Open \(t.rawValue.capitalized)"
        case nil: return ""
        }
    }

    public static func countdown(seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Whole seconds left until `endMs`, rounded up like the core does.
    public static func secondsLeft(until endMs: Int, nowMs: Int) -> Int {
        max(0, (endMs - nowMs + 999) / 1000)
    }

    /// A countdown's seconds left: from its end while it runs, else the
    /// remainder it stopped at.
    public static func secondsLeft(running: Bool, endsAtMs: Int?, remaining: Int, nowMs: Int) -> Int {
        guard running, let end = endsAtMs else { return remaining }
        return secondsLeft(until: end, nowMs: nowMs)
    }

    /// `just now`, `5m ago`, `3h ago`, `2d ago`.
    public static func relative(from ms: Int, nowMs: Int) -> String {
        let s = max(0, (nowMs - ms) / 1000)
        switch s {
        case ..<45: return "just now"
        case ..<3600: return "\(max(1, (s + 30) / 60))m ago"
        case ..<86_400: return "\(s / 3600)h ago"
        default: return "\(s / 86_400)d ago"
        }
    }

    /// When an event is, relative to now: `now` while it runs, else
    /// `in 5m`, `in 2h 14m`, `in 1d 3h` (minutes rounded up).
    public static func startsIn(startMs: Int, nowMs: Int) -> String {
        let s = (startMs - nowMs) / 1000
        if s <= 0 { return "now" }
        let minutes = (s + 59) / 60
        if minutes < 60 { return "in \(minutes)m" }
        let hours = minutes / 60
        if hours < 24 {
            let m = minutes % 60
            return m == 0 ? "in \(hours)h" : "in \(hours)h \(m)m"
        }
        let d = hours / 24
        let h = hours % 24
        return h == 0 ? "in \(d)d" : "in \(d)d \(h)h"
    }

    /// `Ends at 14:32`, in the user's short time format.
    public static func timerEnd(endsAtMs: Int, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone)
        return "Ends at \(Date(timeIntervalSince1970: Double(endsAtMs) / 1000).formatted(time))"
    }

    /// An event's clock times in the user's format, `14:00 - 14:30` with an
    /// en dash, with `Tomorrow` or the weekday in front when it is not today.
    public static func eventTime(
        startMs: Int, endMs: Int, nowMs: Int,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let start = Date(timeIntervalSince1970: Double(startMs) / 1000)
        let end = Date(timeIntervalSince1970: Double(endMs) / 1000)
        let now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
        let time = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale,
            calendar: calendar, timeZone: calendar.timeZone)
        let range = "\(start.formatted(time)) \u{2013} \(end.formatted(time))"
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: now),
                to: calendar.startOfDay(for: start)
            ).day ?? 0
        switch days {
        case ...0: return range
        case 1: return "Tomorrow \(range)"
        default:
            let weekday = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .weekday(.abbreviated)
            return "\(start.formatted(weekday)) \(range)"
        }
    }

    /// `resets in 2h 14m`, `resets in 5m`, `resets in 3d 4h`.
    public static func resetsIn(resetsAtMs: Int, nowMs: Int) -> String {
        let s = (resetsAtMs - nowMs) / 1000
        if s <= 0 { return "resetting now" }
        let minutes = (s + 59) / 60
        if minutes < 60 { return "resets in \(minutes)m" }
        let hours = minutes / 60
        if hours < 24 {
            let m = minutes % 60
            return m == 0 ? "resets in \(hours)h" : "resets in \(hours)h \(m)m"
        }
        let d = hours / 24
        let h = hours % 24
        return h == 0 ? "resets in \(d)d" : "resets in \(d)d \(h)h"
    }

    /// Compact token count: 950, 12.3k, 4.2M.
    public static func tokens(_ n: Int) -> String {
        switch n {
        case ..<1000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k")
        default: return String(format: "%.1fM", Double(n) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
        }
    }

    /// Hundredths of the working day gone, rounded down: negative before
    /// it starts, over 100 after it ends.
    public static func dayPercent(startMs: Int, endMs: Int, nowMs: Int) -> Int {
        let span = Double(max(1, endMs - startMs))
        return Int((Double(nowMs - startMs) * 100 / span).rounded(.down))
    }

    /// `37%` during the day, `−12%` before it, `+19%` past its end.
    public static func dayProgress(_ p: Int) -> String {
        if p < 0 { return "\u{2212}\(-p)%" }
        if p > 100 { return "+\(p - 100)%" }
        return "\(p)%"
    }

    /// The afternoon: this long before the end the sun sinks to the horizon.
    public static let dayAfternoonMs = 3 * 3_600_000

    /// When the afternoon starts (15:00 for 10:00–18:00), never before the start.
    public static func dayAfternoonMs(startMs: Int, endMs: Int) -> Int {
        max(startMs, endMs - dayAfternoonMs)
    }

    /// The day's icon: the sun on the horizon before office hours, the full
    /// sun until the afternoon, the horizon again until the end, then the moon.
    public static func daySymbol(startMs: Int, endMs: Int, nowMs: Int) -> String {
        if nowMs < startMs { return "sun.horizon.fill" }
        if nowMs < dayAfternoonMs(startMs: startMs, endMs: endMs) { return "sun.max.fill" }
        if nowMs < endMs { return "sun.horizon.fill" }
        return "moon.fill"
    }

    /// The times `daySymbol` changes.
    public static func daySymbolChanges(startMs: Int, endMs: Int) -> [Int] {
        [startMs, dayAfternoonMs(startMs: startMs, endMs: endMs), endMs]
    }

    /// The plant for the day: a seed before the start, two leaves to 33 %,
    /// a sapling to 66 %, a young tree to the end, then the full tree.
    static func growthStage(startMs: Int, endMs: Int, nowMs: Int) -> GrowthStage {
        if nowMs < startMs { return .seed }
        if nowMs >= endMs { return .tree }
        let p = dayPercent(startMs: startMs, endMs: endMs, nowMs: nowMs)
        return p < 33 ? .leaves : p < 66 ? .sapling : .youngTree
    }

    /// The times `growthStage` changes: the first moment of each stage.
    static func growthStageChanges(startMs: Int, endMs: Int) -> [Int] {
        let span = Double(max(1, endMs - startMs))
        let at = { (pct: Double) in startMs + Int((pct * span / 100).rounded(.up)) }
        return [startMs, at(33), at(66), endMs]
    }

    /// When `dayPercent` next changes after `nowMs`.
    public static func nextDayPercentMs(startMs: Int, endMs: Int, nowMs: Int) -> Int {
        let span = max(1, endMs - startMs)
        let p = dayPercent(startMs: startMs, endMs: endMs, nowMs: nowMs)
        // Ceiling of the boundary, so the next reading is the next whole percent.
        let next = startMs + Int((Double(p + 1) * Double(span) / 100).rounded(.up))
        return max(next, nowMs + 1)
    }

    /// `10:00` for minutes after midnight.
    public static func minutesOfDay(_ m: Int) -> String {
        String(format: "%d:%02d", m / 60, m % 60)
    }

    public static func percent(_ v: Double) -> String {
        "\(Int(max(0, v).rounded()))%"
    }

    public static func phaseLabel(_ p: Phase) -> String {
        switch p {
        case .idle, .unknown: return "Focus"
        case .focus: return "Focus"
        case .shortBreak: return "Break"
        case .longBreak: return "Long break"
        }
    }

    /// The line under the pomodoro clock: what is running, paused or waiting.
    public static func pomodoroCaption(_ phase: Phase, _ run: RunState) -> String {
        let name = phase == .shortBreak ? "Short break" : phaseLabel(phase)
        // Short, so it fits inside the Timer ring unscaled.
        if run == .paused { return phase == .shortBreak || phase == .longBreak ? "Paused · Break" : "Paused · Focus" }
        if phase == .idle { return "Ready to focus" }
        if run == .stopped { return phase == .focus ? "Ready to focus" : "Ready for break" }
        return name
    }

    /// What the play button does, for VoiceOver.
    public static func pomodoroPlayLabel(_ phase: Phase, _ run: RunState) -> String {
        let what = phase == .shortBreak || phase == .longBreak ? "break" : "focus timer"
        switch run {
        case .running: return "Pause \(what)"
        case .paused: return "Resume \(what)"
        case .stopped, .unknown: return "Start \(what)"
        }
    }

    public static func pomodoroSkipLabel(_ phase: Phase) -> String {
        phase == .shortBreak || phase == .longBreak ? "End the break" : "End focus early (not counted)"
    }

    /// A counter's name in plain words; unknown ones fall back to
    /// `agent_request` → `Agent request`.
    public static func featureName(_ raw: String) -> String {
        let plain: [String: String] = [
            "panel_open": "Panel opened", "tab_now": "Home opened", "tab_home": "Home opened",
            "tab_music": "Music opened", "tab_timer": "Timer opened", "tab_clipboard": "Clipboard opened",
            "tab_agents": "Agents opened", "tab_inbox": "Inbox opened", "tab_settings": "Settings opened",
            "pomodoro_start": "Focus sessions started", "pomodoro_complete": "Focus sessions finished",
            "pomodoro_skip": "Focus phases skipped", "clipboard_copy": "Copied from history",
            "clipboard_pin": "Clips pinned", "clipboard_search": "Clipboard searches",
            "media_control": "Music controls used", "agent_request": "Approval requests",
            "agent_allow": "Requests allowed", "agent_deny": "Requests denied",
            "agent_pass": "Requests answered in Terminal", "caffeine_on": "Keep awake turned on",
            "lid_mode_on": "Lid-closed mode turned on", "notification_shown": "Notifications shown",
            "external_notify": "Notifications from scripts", "settings_change": "Settings changed",
            "meeting_start": "Meetings started", "meeting_finish": "Meetings finished",
            "color_pick": "Colours picked", "timer_start": "Timers started",
            "calendar_alert": "Calendar reminders",
        ]
        if let p = plain[raw] { return p }
        let spaced = raw.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    /// The hover detail of a session row: everything the row cuts short.
    public static func sessionDetail(_ s: AgentSession) -> String {
        var lines = ["\(agentName(sessionId: s.id)) \u{00B7} \(statusLabel(s.status))", s.cwd]
        if let t = s.tty { lines.append(t) }
        if let m = s.lastMessage, !m.isEmpty { lines.append(m) }
        return lines.joined(separator: "\n")
    }

    /// The hover detail of a model or project line: tokens and cost both.
    public static func shareDetail(_ s: UsageShare) -> String {
        "\(s.name)\n\(tokens(s.tokens)) tokens \u{00B7} \(cost(micros: s.costMicros))"
    }

    public static func statusLabel(_ s: AgentStatus) -> String {
        switch s {
        case .working: return "Working"
        case .waitingApproval: return "Waiting for approval"
        case .waitingInput: return "Needs you"
        case .idle: return "Idle"
        case .ended: return "Done"
        case .unknown: return "Unknown"
        }
    }

    /// Where in the track a click at `x` on a bar `width` wide points, in seconds.
    static func seekSecs(x: CGFloat, width: CGFloat, durationMs: Int) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1)) * Double(durationMs) / 1000
    }

    /// Fraction of a media track played, extrapolated while playing.
    public static func mediaPosition(_ m: MediaView, nowMs: Int) -> Int? {
        guard let p = m.positionMs else { return nil }
        let elapsed = m.playing ? max(0, nowMs - m.positionAtMs) : 0
        let pos = p + elapsed
        if let d = m.durationMs, d > 0 { return min(pos, d) }
        return pos
    }

    public static func clock(ms: Int) -> String { countdown(seconds: ms / 1000) }

    /// `25 min focus · 5 min break · long break 15 min every 4`.
    public static func schedule(_ p: PomodoroConfig) -> String {
        "\(p.focusSecs / 60) min focus \u{00B7} \(p.shortBreakSecs / 60) min break \u{00B7} "
            + "long break \(p.longBreakSecs / 60) min every \(p.roundsBeforeLong)"
    }

    /// What follows the phase now, for Home's big timer: "Then a 5 min break".
    public static func pomodoroNext(_ p: PomodoroView, _ c: PomodoroConfig) -> String {
        switch p.phase {
        case .focus:
            return p.round >= p.roundsBeforeLong
                ? "Then a \(c.longBreakSecs / 60) min long break" : "Then a \(c.shortBreakSecs / 60) min break"
        case .shortBreak, .longBreak: return "Then \(c.focusSecs / 60) min of focus"
        case .idle, .unknown: return Format.schedule(c)
        }
    }

    /// "3 sessions, 1h 15m today"; "None yet today".
    public static func pomodoroToday(_ p: PomodoroView) -> String {
        guard p.completedToday > 0 else { return "None yet today" }
        let n = p.completedToday == 1 ? "1 session" : "\(p.completedToday) sessions"
        return "\(n), \(duration(secs: p.focusSecsToday)) today"
    }

    /// Home's usage tile: each platform's shortest window that is known, in
    /// Agents › Usage's order (Claude Code, Claude Desktop, Codex, then each
    /// Antigravity group by its name). A window past its reset reads 0 %.
    public static func homeLimits(_ u: UsageSnapshot, nowMs: Int) -> [(name: String, pct: Double)] {
        func pct(_ used: Double?, _ resets: Int?) -> Double? {
            guard let used else { return nil }
            return (resets ?? Int.max) <= nowMs ? 0 : used
        }
        let app = u.web.first { $0.id == ClaudeAppSignIn.accountId }
        let rows: [(String, Double?)] =
            [
                ("Claude Code", pct(u.fiveHour?.usedPct, u.fiveHour?.resetsAtMs)),
                ("Claude Desktop", pct(app?.fiveHour?.usedPct, app?.fiveHour?.resetsAtMs)),
                ("Codex", pct(u.codex?.primary?.usedPct, u.codex?.primary?.resetsAtMs)),
            ] + (u.antigravity?.groups ?? []).map { g in (g.name, pct(g.primary?.usedPct, g.primary?.resetsAtMs)) }
        return rows.compactMap { name, p in p.map { (name, $0) } }
    }

    /// Keep awake's lid line: what closed-lid mode is doing, or will do.
    public static func awakeLid(_ lid: LidState, saved: Bool) -> String {
        switch lid {
        case .on: return "Lid closed: on"
        case .pending: return "Lid closed: asking"
        case .off, .unknown: return saved ? "Lid closed: with keep awake" : "Lid closed: off"
        }
    }

    /// `0m`, `45m`, `1h 20m`, `2h`.
    public static func duration(secs: Int) -> String {
        let m = max(0, secs) / 60
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    /// First letter of the weekday a usage day falls on. The middle of the
    /// day is used so a small clock-offset mismatch cannot shift the day.
    public static func weekdayInitial(dayStartMs: Int, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: Double(dayStartMs) / 1000 + 12 * 3600)
        let index = calendar.component(.weekday, from: date) - 1
        let names = ["S", "M", "T", "W", "T", "F", "S"]
        return names.indices.contains(index) ? names[index] : ""
    }

    /// Sessions that are still going (anything but ended).
    public static func activeSessions(_ sessions: [AgentSession]) -> Int {
        sessions.filter { $0.status != .ended && $0.status != .unknown }.count
    }

    /// The sessions a big Agents tile lists: still going, the ones that need
    /// the user first, then working, then idle, most recent first within each.
    public static func tileSessions(_ sessions: [AgentSession], max: Int = 4) -> [AgentSession] {
        func rank(_ s: AgentStatus) -> Int {
            switch s {
            case .waitingApproval: return 0
            case .waitingInput: return 1
            case .working: return 2
            default: return 3
            }
        }
        let live = sessions.filter { $0.status != .ended && $0.status != .unknown }
        return Array(live.sorted { (rank($0.status), -$0.lastEventMs) < (rank($1.status), -$1.lastEventMs) }.prefix(max))
    }

    /// One line for the Home tab: who is waiting, else how many are active.
    /// Counts lead: `1 waiting · 2 working`; idle ones only as a total.
    public static func agentsHeadline(_ sessions: [AgentSession]) -> String {
        let waiting = sessions.filter { $0.status == .waitingApproval || $0.status == .waitingInput }.count
        let working = sessions.filter { $0.status == .working }.count
        let parts = [waiting > 0 ? "\(waiting) waiting" : nil, working > 0 ? "\(working) working" : nil].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " \u{00B7} ") }
        let n = activeSessions(sessions)
        switch n {
        case 0: return "No active sessions"
        case 1: return "1 active session"
        default: return "\(n) active sessions"
        }
    }

    /// The Home row's second line (`184.6k tokens today`) and, when the
    /// status line reports it, the 5-hour limit (`42% of 5-hour limit`)
    /// shown apart from it on the right.
    /// `tokens` is nil while none were used today ("0 tokens today" said nothing).
    public static func agentsDetail(_ u: UsageSnapshot, nowMs: Int) -> (tokens: String?, limit: String?) {
        let today = UsagePane.today(u.week, nowMs: nowMs).tokens
        return (today > 0 ? "\(tokens(today)) tokens today" : nil, u.fiveHour.map { "\(percent($0.usedPct)) of 5-hour limit" })
    }

    /// The pomodoro schedule in two lines that break at their own seams:
    /// `25 min focus · 5 min break` and `15 min long break every 4 rounds`.
    public static func scheduleLines(_ p: PomodoroConfig) -> [String] {
        let rounds = p.roundsBeforeLong == 1 ? "every round" : "every \(p.roundsBeforeLong) rounds"
        return [
            "\(p.focusSecs / 60) min focus \u{00B7} \(p.shortBreakSecs / 60) min break",
            "\(p.longBreakSecs / 60) min long break \(rounds)",
        ]
    }

    /// `1:05 over` once a time box has run out, else the time left.
    public static func overrun(_ secsLeft: Int) -> String {
        secsLeft < 0 ? "\(countdown(seconds: -secsLeft)) over" : countdown(seconds: secsLeft)
    }

    /// A notification's source as a tag, or nil when it says nothing new:
    /// short acronyms are upper-cased (`ci` → `CI`), lower-case words get a
    /// capital (`agent` → `Agent`), names stay as they are.
    public static func sourceTag(_ source: String) -> String? {
        let s = source.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.lowercased() != "litenotch" else { return nil }
        if s.count <= 3, s.allSatisfy(\.isLetter) { return s.uppercased() }
        if s == s.lowercased() { return s.prefix(1).uppercased() + s.dropFirst() }
        return s
    }

    /// False when the token breakdown has nothing to draw.
    /// The agent a session belongs to. The CLI's connectors scope the other
    /// agents' ids (`codex:<id>`); Claude Code's are left as they are.
    public static func agentName(sessionId: String) -> String {
        let prefixes = [("codex:", "Codex"), ("antigravity:", "Antigravity")]
        return prefixes.first { sessionId.hasPrefix($0.0) }?.1 ?? "Claude Code"
    }

    /// A limit window named by its length: `5-hour`, `7-day`, `90-min`.
    public static func windowName(minutes m: Int) -> String {
        if m >= 1440 && m % 1440 == 0 { return "\(m / 1440)-day" }
        if m >= 60 && m % 60 == 0 { return "\(m / 60)-hour" }
        return "\(m)-min"
    }

    /// An estimated cost in millionths of a dollar: `$12.40`, `$0.03`,
    /// `<$0.01`, `$1.2k`; with a baht rate `฿409`, `<฿1`, `฿12,345`, `฿123k`.
    public static func cost(micros: Int, thbPerUsd: Int? = nil) -> String {
        let usd = Double(max(0, micros)) / 1_000_000
        if let rate = thbPerUsd {
            let thb = usd * Double(rate)
            switch thb {
            case 0: return "\u{0E3F}0"
            case ..<1: return "<\u{0E3F}1"
            case ..<100_000: return "\u{0E3F}" + thb.rounded().formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
            default: return String(format: "\u{0E3F}%.0fk", thb / 1000)
            }
        }
        switch usd {
        case 0: return "$0"
        case ..<0.01: return "<$0.01"
        case ..<1000: return String(format: "$%.2f", usd)
        default: return String(format: "$%.1fk", usd / 1000)
        }
    }

    /// A share in the unit chosen in Agents › Usage. In cost, use with no
    /// known price (Gemini) shows a dash, not $0.
    public static func spend(tokens: Int, costMicros: Int, cost showCost: Bool, thbPerUsd: Int? = nil) -> String {
        guard showCost else { return Format.tokens(tokens) }
        return costMicros == 0 && tokens > 0 ? "\u{2013}" : cost(micros: costMicros, thbPerUsd: thbPerUsd)
    }

    /// `Wed 3 Dec` for a usage day (its middle, like `weekdayInitial`).
    public static func usageDay(dayStartMs: Int) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f.string(from: Date(timeIntervalSince1970: Double(dayStartMs) / 1000 + 12 * 3600))
    }

    public static func usageAgentName(_ a: UsageAgent) -> String {
        switch a {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    /// Each agent's tokens and cost over `days`, in chart order, idle ones left out.
    public static func agentTotals(_ days: [UsageDay]) -> [AgentDay] {
        UsageAgent.allCases.compactMap { a in
            let mine = days.flatMap(\.agents).filter { $0.agent == a }
            let tokens = mine.reduce(0) { $0 + $1.tokens }
            return tokens > 0 ? AgentDay(agent: a, tokens: tokens, costMicros: mine.reduce(0) { $0 + $1.costMicros }) : nil
        }
    }

    public static func hasTokenData(_ u: UsageSnapshot) -> Bool {
        u.week.contains { $0.tokens > 0 } || !u.models.isEmpty || !u.projects.isEmpty
            || u.today.input + u.today.output > 0
    }
}

/// The keep-awake button's tooltip; pure so it can be unit tested.
public enum KeepAwakeText {
    /// `Keep the Mac awake`, or while on `Keeping the Mac awake, 42 min
    /// left. Click to stop.` (rounded up to whole minutes), with `lid closed
    /// too` while lid mode is on.
    public static func help(on: Bool, untilMs: Int?, nowMs: Int, lid: Bool = false) -> String {
        guard on else { return "Keep the Mac awake" }
        let what = lid ? "Keeping the Mac awake, lid closed too" : "Keeping the Mac awake"
        guard let until = untilMs else {
            return "\(what)\(lid ? "," : "") until you turn it off. Click to stop."
        }
        let mins = max(1, (Format.secondsLeft(until: until, nowMs: nowMs) + 59) / 60)
        let left = mins < 60 ? "\(mins) min" : Format.duration(secs: mins * 60)
        return "\(what), \(left) left. Click to stop."
    }
}

extension String {
    /// `resets in 5m` becomes `Resets in 5m`.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Decisions about approval prompts. Kept out of the views so the safety rules
/// are unit tested.
public struct ApprovalPresentation: Equatable {
    public let showAllow: Bool
    public let showTruncatedNotice: Bool
    public let detail: String
    public let summary: String
    /// Claude is asking, not asking permission: show choices.
    public let isQuestion: Bool

    public init(_ r: PermissionRequest) {
        isQuestion = !r.questions.isEmpty
        showAllow = !r.truncated
        showTruncatedNotice = r.truncated && r.questions.isEmpty
        detail = ApprovalPresentation.visible(r.detail)
        summary = ApprovalPresentation.visible(r.summary)
    }

    /// What is being asked, in words: `Claude Code wants to run a command
    /// in LiteNotch`, `… wants to edit main.rs in LiteNotch`, `… wants to
    /// use WebSearch in LiteNotch`. The detail below shows the whole input.
    public static func headline(_ r: PermissionRequest) -> String {
        let agent = agentName(r)
        let project = visible(r.project)
        let place = project.isEmpty ? "" : " in \(project)"
        let tool = visible(r.toolName)
        let file = (visible(r.summary) as NSString).lastPathComponent
        switch tool {
        case _ where !r.questions.isEmpty:
            return "\(agent) has a question\(place)"
        case "Bash", "run_command":
            return "\(agent) wants to run a command\(place)"
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            return file.isEmpty ? "\(agent) wants to edit a file\(place)" : "\(agent) wants to edit \(file)\(place)"
        case "Read":
            return file.isEmpty ? "\(agent) wants to read a file\(place)" : "\(agent) wants to read \(file)\(place)"
        default:
            return "\(agent) wants to use \(tool.isEmpty ? "a tool" : tool)\(place)"
        }
    }

    /// The agent asking, from the session id's prefix (`antigravity:…`).
    public static func agentName(_ r: PermissionRequest) -> String { Format.agentName(sessionId: r.sessionId) }

    /// Where the agent asks if the notch is not answered: its terminal, or
    /// Antigravity's own window (it is an app, not a terminal program).
    public static func fallbackPlace(_ r: PermissionRequest) -> String {
        agentName(r) == "Antigravity" ? "Antigravity" : "terminal"
    }

    /// The limits are the core's `MAX_DETAIL_CHARS` and `MAX_DETAIL_LINES`.
    public static func truncatedNotice(_ r: PermissionRequest) -> String {
        let place = fallbackPlace(r)
        // The action comes first so a cut line never loses it.
        return "Answer in \(place == "terminal" ? "Terminal" : place): too long to review here "
            + "(over 4000 characters, 60 lines, or padded with blank lines)."
    }

    /// Decisions the UI may offer. Allow is never offered for a truncated
    /// command; Deny and Pass always are.
    public var offeredDecisions: [Decision] {
        if isQuestion { return [.pass] }
        return showAllow ? [.deny, .pass, .allow] : [.deny, .pass]
    }

    /// The equal-weight buttons; Pass is drawn apart and smaller.
    public var mainDecisions: [Decision] { offeredDecisions.filter { $0 != .pass } }

    /// Replaces bidirectional-override and other invisible formatting scalars
    /// so a command cannot be visually reordered to disguise what it does.
    public static func visible(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x202A...0x202E, 0x2066...0x2069, 0x200B...0x200F, 0x2060, 0xFEFF:
                out.append("\u{FFFD}")
            default:
                out.append(u)
            }
        }
        return String(out)
    }
}
