import CoreAudio
import AppKit
import SwiftUI

/// Renders fixtures to PNG with `ImageRenderer`; no window involved.
public enum SnapshotRenderer {
    /// "Now" for snapshots: 90 s after the fixtures' base timestamp.
    public static let snapshotNowMs = 1_794_400_090_000

    @MainActor
    public static func renderAll(fixturesDir: URL, outDir: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // Draw every control of Settings, folded ones too.
        let files = try FileManager.default.contentsOfDirectory(at: fixturesDir, includingPropertiesForKeys: nil)
            // schema.json is the core's limits for ParityTests, not a view model.
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "schema.json" }.sorted {
                $0.lastPathComponent < $1.lastPathComponent
            }
        var written: [URL] = []
        let canvas = CGSize(width: 680, height: 320)
        func add(
            _ name: String, _ vm: ViewModel, expanded: Bool = true, tab: Tab = .home,
            section: SettingsSection = .general, pane: AgentsPane = .sessions,
            period: UsagePeriod = .now, group: UsageGroup = .projects,
            timerPane: TimerPane = .focus, clipPreview: Int? = nil,
            calendarPage: CalendarPage = .list, topic: WellnessTopic? = nil,
            accessibilityNeeded: Bool = false, notchless: Bool = false, homeEditing: Bool = false,
            sessionPage: String? = nil, macPage: MacPage = .main, utilityPane: UtilityPane = .overview,
            shelf: FileShelfStore? = nil
        ) throws {
            // A pending approval opens the panel whatever `expanded` says;
            // a short canvas would show it cut off.
            let open = NotchPresentation.mode(expanded: expanded, view: vm) == .expanded
            let size = open ? canvas : CGSize(width: canvas.width, height: 110)
            if let u = try write(
                vm, expanded: expanded, tab: tab, section: section, pane: pane, period: period, group: group,
                timerPane: timerPane, clipPreview: clipPreview, calendarPage: calendarPage, topic: topic,
                accessibilityNeeded: accessibilityNeeded, notchless: notchless, homeEditing: homeEditing, sessionPage: sessionPage,
                macPage: macPage, utilityPane: utilityPane, shelf: shelf, size: size,
                to: outDir.appendingPathComponent("\(name).png"))
            {
                written.append(u)
            }
        }
        for f in files {
            let name = f.deletingPathExtension().lastPathComponent
            let vm = try ViewModel.decode(Data(contentsOf: f))
            try add("\(name)-closed", vm, expanded: false)
            if ["idle", "pomodoro", "media", "banner", "pair", "peek-track", "peek-warning", "calendar"].contains(name) {
                // Without a notch: one row, no gap in the middle.
                try add("notchless-\(name)-closed", vm, expanded: false, notchless: true)
            }
            if ["idle", "pomodoro", "media", "banner", "pair"].contains(name) {
                // The island style, with a notch and on a 24 pt menu bar without one.
                var island = vm
                island.settings.appearance.notchStyle = .island
                try add("island-\(name)-closed", island, expanded: false)
                try add("island-notchless-\(name)-closed", island, expanded: false, notchless: true)
                if name == "idle" {
                    // Shrink when empty, without a notch: the strip, in both styles.
                    var shrunk = vm
                    shrunk.settings.appearance.shrink = .whenEmpty
                    try add("notchless-idle-shrunk-closed", shrunk, expanded: false, notchless: true)
                    shrunk.settings.appearance.notchStyle = .island
                    try add("island-notchless-idle-shrunk-closed", shrunk, expanded: false, notchless: true)
                }
                if name == "pomodoro" {
                    // Shrink always: the strip even with a timer running.
                    var shrunk = vm
                    shrunk.settings.appearance.shrink = .always
                    try add("notchless-pomodoro-shrunk-closed", shrunk, expanded: false, notchless: true)
                }
                if name == "pomodoro" {
                    try add("island-pomodoro-expanded-home", island)
                    try add("island-notchless-pomodoro-expanded-home", island, notchless: true)
                }
            }
            if name == "pair" {
                try add("pair-expanded-settings-notch", vm, tab: .settings, section: .notch)
                // The meeting starts: the banner offers to pause the focus session.
                var starting = vm
                starting.inbox.banner = NotificationItem(
                    id: 99, source: "calendar", title: "Design review",
                    body: "Starting now \u{b7} Room 3", priority: .high, group: nil,
                    ttlSecs: nil, createdMs: snapshotNowMs, read: false,
                    open: .tab(.home, pane: nil), action: .pauseFocus)
                try add("pair-starting-toast", starting, expanded: false)
                // Only the dot: nothing running, an agent waiting.
                var dot = vm
                dot.compact = CompactView(kind: .idle, title: "", value: "", endsAtMs: nil, totalSecs: nil, count: 0)
                dot.compactSecondary = nil
                try add("waiting-dot-closed", dot, expanded: false)
                var island = vm
                island.settings.appearance.notchStyle = .island
                try add("island-pair-closed", island, expanded: false)
                try add("island-notchless-pair-closed", island, expanded: false, notchless: true)
                try add("island-pair-expanded-settings-notch", island, tab: .settings, section: .notch)
                // The same pane on a display without a camera housing: one row.
                try add("island-notchless-pair-expanded-settings-notch", island, tab: .settings, section: .notch, notchless: true)
                try add("notchless-pair-expanded-settings-notch", vm, tab: .settings, section: .notch, notchless: true)
            }
            if name == "lyrics" {
                var island = vm
                island.settings.appearance.notchStyle = .island
                for (prefix, v, notchless) in [
                    ("", vm, false), ("notchless-", vm, true), ("island-", island, false), ("island-notchless-", island, true),
                ] {
                    try add("\(prefix)lyrics-expanded-music", v, tab: .music, notchless: notchless)
                }
                // Theme and material: the edge fade over each (glass draws its Solid fallback here).
                for theme in [ThemeChoice.dark, .light] {
                    for material in [MaterialChoice.solid, .glass] {
                        var t = vm
                        t.settings.appearance.theme = theme
                        t.settings.appearance.material = material
                        try add("lyrics-\(theme.rawValue)-\(material.rawValue)-expanded-music", t, tab: .music)
                    }
                }
            }
            if name == "calendar" {
                try add("calendar-expanded-settings-calendar", vm, tab: .settings, section: .calendar)
                try add("calendar-expanded-calendar", vm, tab: .calendar)
                var islandCal = vm
                islandCal.settings.appearance.notchStyle = .island
                try add("island-calendar-expanded-home", islandCal)
                // Seven pages: five icons, moved along with the page.
                var seven = vm
                seven.settings.notes.enabled = true
                for t: Tab in [.home, .agents, .calendar] { try add("seven-pages-expanded-\(t.rawValue)", seven, tab: t) }
                try add("calendar-expanded-calendar-new", vm, tab: .calendar, calendarPage: .new)
                var light = vm
                light.settings.appearance.theme = .light
                try add("light-calendar-expanded-calendar", light, tab: .calendar)
            }
            if name == "wellness" {
                try add("wellness-expanded-wellness", vm, tab: .wellness)
                try add("wellness-expanded-wellness-numbers", vm, tab: .wellness, topic: .alone)
                try add("wellness-expanded-settings-wellness", vm, tab: .settings, section: .wellness)
                var other = vm
                other.agents.hooksInstalled = false
                try add("wellness-no-agents-expanded-wellness", other, tab: .wellness)
                other = vm
                other.settings.appearance.theme = .light
                try add("light-wellness-expanded-wellness", other, tab: .wellness)
                other.settings.appearance.theme = vm.settings.appearance.theme
                other.settings.appearance.notchStyle = .island
                try add("island-wellness-expanded-wellness", other, tab: .wellness)
            }
            if name == "wellness-wander" {
                try add("wellness-wander-expanded-wellness", vm, tab: .wellness)
                try add("wellness-wander-expanded-wellness-numbers", vm, tab: .wellness, topic: .wander)
            }
            if name == "calendar-detail", let d = vm.calendar.detail {
                try add("calendar-detail-expanded-calendar-event", vm, tab: .calendar, calendarPage: .event(d.key))
                try add("calendar-detail-expanded-calendar-edit", vm, tab: .calendar, calendarPage: .edit(d.key))
                var invite = vm
                invite.calendar.detail?.canEdit = false
                invite.calendar.detail?.recurring = false
                try add("calendar-invite-expanded-calendar-event", invite, tab: .calendar, calendarPage: .event(d.key))
            }
            if name == "day" {
                // An 8-hour day seen at four times: morning, midday,
                // afternoon and evening (each icon and sign once).
                let hour = 3_600_000
                for (label, hoursIn) in [("morning", -1.5), ("midday", 3.0), ("afternoon", 6.0), ("evening", 10.5)] {
                    var at = vm
                    let start = snapshotNowMs - Int(hoursIn * Double(hour))
                    at.day?.startMs = start
                    at.day?.endMs = start + 8 * hour
                    at.compact.endsAtMs = start + 8 * hour
                    at.compact.totalSecs = 8 * 3600
                    try add("day-\(label)-closed", at, expanded: false)
                    try add("notchless-day-\(label)-closed", at, expanded: false, notchless: true)
                    try add("day-\(label)-expanded-home", at)
                    var tree = at
                    tree.settings.day.icons = .tree
                    try add("day-tree-\(label)-closed", tree, expanded: false)
                    try add("day-tree-\(label)-expanded-home", tree)
                }
                var treeSettings = vm
                treeSettings.settings.day.enabled = true
                treeSettings.settings.day.icons = .tree
                try add("day-expanded-settings-day", treeSettings, tab: .settings, section: .day)
                var music = vm
                music.settings.home.tiles = [.cardStack(.media), HomeTile(.list, .big)]
                try add("day-music-card-expanded-home", music)
            }
            if name == "body" || name == "body-water" || name == "body-wander" {
                // The fixture is taken 5 min after a cup; move its times so
                // "now" is that moment.
                var at = vm
                let shift = snapshotNowMs - ((vm.body?.water?.lastMs ?? 0) + 5 * 60_000)
                func moved(_ g: GaugeView?) -> GaugeView? {
                    g.map {
                        var g = $0
                        g.emptyAtMs = g.emptyAtMs.map { $0 + shift }
                        g.lastMs = g.lastMs.map { $0 + shift }
                        return g
                    }
                }
                let (water, stretch) = (moved(vm.body?.water), moved(vm.body?.stretch))
                at.body?.water = water
                at.body?.stretch = stretch
                at.body?.wander = moved(vm.body?.wander)
                try add("\(name)-draining-expanded-home", at)
                if name == "body-wander", let w = at.body?.wander {
                    try add("body-wander-expanded-settings-day", at, tab: .settings, section: .day)
                    var closed = at
                    closed.compact = CompactView(
                        kind: .body, title: "Wander", value: "", endsAtMs: w.emptyAtMs, totalSecs: w.spanMs / 1000, count: 0)
                    closed.compactSecondary = nil
                    try add("body-wander-closed-gauge", closed, expanded: false)
                    var peek = at
                    peek.compact = CompactView(
                        kind: .nudge, title: "Wander", value: "+48% while you were away", endsAtMs: nil,
                        totalSecs: nil, count: 0, peek: .move)
                    peek.compactSecondary = nil
                    try add("body-wander-peek-closed", peek, expanded: false)
                }
                if name == "body", let st = stretch {
                    // The closed notch with the gauge that empties first.
                    var closed = at
                    closed.compact = CompactView(
                        kind: .body, title: "Stretch", value: "", endsAtMs: st.emptyAtMs,
                        totalSecs: st.spanMs / 1000, count: 0)
                    closed.compactSecondary = nil
                    try add("body-closed-gauge", closed, expanded: false)
                    try add("notchless-body-closed-gauge", closed, expanded: false, notchless: true)
                    var island = closed
                    island.settings.appearance.notchStyle = .island
                    try add("island-body-closed-gauge", island, expanded: false)
                }
                if name == "body" {
                    var light = at
                    light.settings.appearance.theme = .light
                    try add("body-draining-light-expanded-home", light)
                    try add("body-draining-expanded-settings-day", at, tab: .settings, section: .day)
                    try add("body-draining-expanded-settings-wellbeing", at, tab: .settings, section: .wellness)
                }
            }
            if name == "approval" {
                var long = vm
                long.agents.pending[0].truncated = true
                long.agents.pending[0].detail = String(
                    repeating: "rm -rf build && cargo build --release --target aarch64-apple-darwin && ", count: 8)
                long.agents.pending.append(long.agents.pending[0])
                long.agents.pending[1].id = "req-2"
                try add("approval-truncated-expanded", long)
                func asking(_ qs: [AgentQuestion]) -> ViewModel {
                    var v = vm
                    v.agents.pending[0].toolName = "AskUserQuestion"
                    v.agents.pending[0].questions = qs
                    return v
                }
                let pg = QuestionOption(label: "Postgres", description: "Relational, what the team already runs")
                let lite = QuestionOption(label: "SQLite", description: "Embedded, one file")
                let single = AgentQuestion(
                    header: "Database", question: "Which database should the service use?",
                    options: [pg, lite, QuestionOption(label: "DynamoDB", description: "Managed key-value")])
                let multi = AgentQuestion(
                    header: "Checks", question: "Which checks should run before merging?", multiSelect: true,
                    options: [
                        QuestionOption(label: "Unit tests", description: "cargo test"),
                        QuestionOption(label: "Clippy", description: "-D warnings"),
                        QuestionOption(label: "Benchmarks", description: "scripts/bench.sh"),
                    ])
                let open = AgentQuestion(header: "Name", question: "What should the new command be called?", options: [])
                try add("question-single-expanded", asking([single]))
                try add("question-multi-expanded", asking([multi]))
                try add("question-open-expanded", asking([open]))
                try add("question-steps-expanded", asking([single, multi, open]))
                // A question with a paragraph of context: its start, then More.
                let context = AgentQuestion(
                    header: "Manual test",
                    question:
                        "Everything is green and PR #55 is open with CI running. The one thing not yet exercised is "
                        + "the Calendar tab against your real calendar. Doing that means quitting your installed "
                        + "LiteNotch, opening the new build (dist/LiteNotch.app), clicking Allow on macOS\u{2019}s "
                        + "calendar prompt, then adding, editing and deleting one test event (it would briefly sync "
                        + "to your calendar account). How do you want to handle it before the v0.2.7-beta release?",
                    options: [
                        QuestionOption(
                            label: "I\u{2019}ll test it myself (Recommended)",
                            description:
                                "I launch the new build for you and give you a 2-minute checklist. You confirm it works, then I merge PR #55 and tag v0.2.7-beta."
                        ),
                        QuestionOption(
                            label: "Release without it",
                            description: "Merge and tag v0.2.7-beta once CI passes. The changelog and CLAUDE.md note the "
                                + "calendar writes were unit-tested against a fake store only."),
                        QuestionOption(label: "Wait, don\u{2019}t release", description: "Leave PR #55 open; no merge or tag."),
                    ])
                try add("question-long-expanded", asking([context]))
            }
            for tab in Tab.allCases {
                try add("\(name)-expanded-\(tab.rawValue)", vm, tab: tab)
            }
            try add("\(name)-expanded-agents-usage", vm, tab: .agents, pane: .usage)
            if name == "agent-activity" {
                try add("agent-activity-page-working", vm, tab: .agents, sessionPage: "s1")
                try add("agent-activity-page-reply", vm, tab: .agents, sessionPage: "s2")
                try add("agent-activity-page-codex", vm, tab: .agents, sessionPage: "codex:c1")
            }
            if name == "agent-history" {
                try add("agent-history-page", vm, tab: .agents, sessionPage: "s2")
            }
            if name == "wellness" {
                // Home's Wellness tile, small, wide and strip, in both styles.
                var island = vm
                island.settings.appearance.notchStyle = .island
                for (label, v) in [("", vm), ("island-", island)] {
                    var w = v
                    w.settings.home.tiles = [HomeTile.cardStack(), HomeTile(.wellness, .wide), HomeTile(.awake, .small)]
                    try add("home-\(label)wellness-wide-expanded-home", w)
                    w.settings.home.tiles = [HomeTile(.wellness, .strip), HomeTile(.timer, .wide), HomeTile(.awake, .small)]
                    try add("home-\(label)wellness-strip-expanded-home", w)
                }
            }
            if name == "idle" {
                // The Shelf: empty, a few files (one missing, one picked), full, in both styles.
                var on = vm
                on.settings.shelf.enabled = true
                var island = on
                island.settings.appearance.notchStyle = .island
                for (label, v) in [("", on), ("island-", island)] {
                    try add("shelf-\(label)empty-expanded-shelf", v, tab: .shelf, shelf: FileShelfStore(file: nil))
                    try add("shelf-\(label)some-expanded-shelf", v, tab: .shelf, shelf: .sample(count: 4, pick: 1))
                    try add("shelf-\(label)many-expanded-shelf", v, tab: .shelf, shelf: .sample(count: FileShelf.cap))
                }
                try add("shelf-off-expanded-shelf", vm, tab: .shelf)
            }
            if name == "utilities" {
                // Stand-in readings (`MacStore.sample`): every pane, Homebrew's page, Island.
                var all = vm
                all.settings.mac.buildFolders = true
                try add("utilities-expanded-mac", vm, tab: .mac)
                for p in UtilityPane.allCases {
                    try add("utilities-expanded-mac-\(p.rawValue)", all, tab: .mac, utilityPane: p)
                }
                try add("utilities-expanded-mac-brew", vm, tab: .mac, macPage: .brew)
                var island = vm
                island.settings.appearance.notchStyle = .island
                island.settings.mac.buildFolders = true
                try add("island-utilities-expanded-mac", island, tab: .mac)
                try add("island-utilities-expanded-mac-ports", island, tab: .mac, utilityPane: .ports)
                try add("island-utilities-expanded-mac-clean", island, tab: .mac, utilityPane: .clean)
            }
            if name == "media" {
                // Home's tiles: a preset, edit mode, in the four layouts.
                var island = vm
                island.settings.appearance.notchStyle = .island
                for (label, v) in [("", vm), ("island-", island)] {
                    for (preset, tiles) in HomeConfig.presets {
                        var p = v
                        p.settings.home.tiles = tiles
                        try add("home-\(label)\(preset)-expanded-home", p)
                    }
                    try add("home-\(label)edit-expanded-home", v, homeEditing: true)
                    try add("home-\(label)notchless-edit-expanded-home", v, notchless: true, homeEditing: true)
                    try add("home-\(label)notchless-default-expanded-home", v, notchless: true)
                }
                var strip = vm
                strip.settings.home.tiles = [
                    HomeTile(.nowPlaying, .strip), HomeTile(.usage, .wide), HomeTile(.awake, .small), HomeTile(.clipboard, .small),
                ]
                try add("home-strip-expanded-home", strip)
                // A stack of three beside the card, shown and in edit mode.
                for (label, v) in [("", vm), ("island-", island)] {
                    var stack = v
                    stack.settings.home.tiles = [
                        HomeTile.cardStack(), HomeTile([.timer, .agents, .notification], .wide, auto: true),
                        HomeTile(.awake, .small), HomeTile(.usage, .small),
                    ]
                    try add("home-\(label)stack-expanded-home", stack)
                    try add("home-\(label)stack-edit-expanded-home", stack, homeEditing: true)
                }
                for (period, group) in [(UsagePeriod.week, UsageGroup.projects), (.month, .projects), (.month, .models)] {
                    try add(
                        "media-expanded-agents-usage-\(period.rawValue)d-\(group.title.lowercased())", vm, tab: .agents,
                        pane: .usage, period: period, group: group)
                }
                var baht = vm
                baht.settings.agent.currency = .thb
                try add("media-expanded-agents-usage-baht", baht, tab: .agents, pane: .usage, period: .week)
            }
            if name == "pomodoro" {
                try add("pomodoro-expanded-timer-meeting", vm, tab: .timer, timerPane: .meeting)
                try add("timer-stopped-expanded-timer", vm, tab: .timer, timerPane: .countdown)
                var running = vm
                running.pomodoro = vm.pomodoro
                running.timer.runState = .running
                running.timer.endsAtMs = snapshotNowMs + 4 * 60_000 + 12_000
                running.compact = CompactView(
                    kind: .timer, title: "Timer", value: "",
                    endsAtMs: running.timer.endsAtMs, totalSecs: 300, count: 0)
                try add("timer-running-expanded-timer", running, tab: .timer, timerPane: .countdown)
                try add("timer-running-closed", running, expanded: false)
                var done = vm
                done.timer.runState = .done
                done.timer.remainingSecs = 0
                try add("timer-done-expanded-timer", done, tab: .timer, timerPane: .countdown)
                for state in ["running", "over", "paused", "finished"] {
                    let m = meeting(vm, state)
                    try add("meeting-\(state)-expanded-timer", m, tab: .timer, timerPane: .meeting)
                    if state != "finished" { try add("meeting-\(state)-closed", m, expanded: false) }
                }
                try add("meeting-running-expanded-home", meeting(vm, "running"))
                var long = vm
                long.meeting.items[1].name = "A very long agenda item name that will not fit in the row"
                long.meeting.title = "Quarterly planning with the platform team"
                try add("meeting-long-expanded-timer", long, tab: .timer, timerPane: .meeting)
                try add("meeting-long-running-expanded-timer", meeting(long, "over"), tab: .timer, timerPane: .meeting)
                var light = meeting(vm, "running")
                light.settings.appearance.theme = .light
                try add("light-meeting-running-expanded-timer", light, tab: .timer, timerPane: .meeting)
                try add("light-meeting-running-closed", light, expanded: false)
                light.meeting = vm.meeting
                try add("light-pomodoro-expanded-timer-meeting", light, tab: .timer, timerPane: .meeting)
            }
            if name == "banner" {
                var light = vm
                light.settings.appearance.theme = .light
                try add("light-banner-closed", light, expanded: false)
                light.settings.appearance.closedNotch = .theme
                try add("light-matched-banner-closed", light, expanded: false, notchless: true)
            }
            // "Closed notch: Match theme" in the light theme: every closed
            // activity, plus the toast above. Without a notch: with one the
            // closed shape stays black.
            if name != "banner" && name != "idle" {
                var matched = vm
                matched.settings.appearance.theme = .light
                matched.settings.appearance.closedNotch = .theme
                try add("light-matched-\(name)-closed", matched, expanded: false, notchless: true)
                var darkMatched = vm
                darkMatched.settings.appearance.theme = .dark
                darkMatched.settings.appearance.closedNotch = .theme
                try add("dark-matched-\(name)-closed", darkMatched, expanded: false, notchless: true)
            }
            if name == "media" {
                var colored = vm
                colored.colors = ["#FF9E0A", "#0A84FF", "#30D158", "#1E1E1E", "#F5F5F7", "#BF5AF2"]
                try add("media-expanded-clipboard-colors", colored, tab: .clipboard)
                if let img = vm.clipboard.items.first(where: { $0.kind == .image }) {
                    try add("media-expanded-clipboard-preview-image", vm, tab: .clipboard, clipPreview: img.id)
                }
                if let f = vm.clipboard.items.first(where: { $0.kind == .files }) {
                    try add("media-expanded-clipboard-preview-files", vm, tab: .clipboard, clipPreview: f.id)
                }
                var light = colored
                light.settings.appearance.theme = .light
                for tab in [Tab.home, .music, .timer, .clipboard, .inbox] {
                    try add("light-media-expanded-\(tab.rawValue)", light, tab: tab)
                }
                try add("light-media-expanded-agents-usage", light, tab: .agents, pane: .usage)
                try add("light-media-expanded-agents", light, tab: .agents)
                try add("light-media-expanded-settings-look", light, tab: .settings, section: .look)
                try add("light-media-expanded-settings-keepAwake", light, tab: .settings, section: .keepAwake)
                try add("light-media-closed", light, expanded: false)
                var blue = vm
                blue.settings.appearance.accent = "#0A84FF"
                try add("accent-blue-expanded-settings-look", blue, tab: .settings, section: .look)
                try add("accent-blue-expanded-home", blue)
                var purpleLight = light
                purpleLight.settings.appearance.accent = "#BF5AF2"
                try add("accent-purple-light-expanded-home", purpleLight)
                // A colour that is no preset: the hue strip shows, knob on purple.
                var custom = vm
                custom.settings.appearance.accent = "#BF5AF2"
                try add("accent-custom-expanded-settings-look", custom, tab: .settings, section: .look)
                // Black/white: white on the dark panel, black on the light one.
                var mono = vm
                mono.settings.appearance.accent = "mono"
                try add("accent-mono-expanded-settings-look", mono, tab: .settings, section: .look)
                try add("accent-mono-expanded-home", mono)
                // The awkward accents in both themes, panel and closed notch.
                for (label, hex) in [
                    ("orange", "#FF9E0A"), ("navy", "#0A1F5C"), ("yellow", "#FFFF26"), ("strip", "#2626FF"), ("green", "#30D158"),
                ] {
                    for theme: ThemeChoice in [.dark, .light] {
                        var v = vm
                        v.settings.appearance.accent = hex
                        v.settings.appearance.theme = theme
                        let n = "accent-\(label)-\(theme == .dark ? "dark" : "light")"
                        try add("\(n)-home", v)
                        try add("\(n)-timer", v, tab: .timer)
                        try add("\(n)-settings", v, tab: .settings)
                        try add("\(n)-usage", v, tab: .agents, pane: .usage)
                        try add("\(n)-closed", v, expanded: false)
                    }
                }
                var monoLight = light
                monoLight.settings.appearance.accent = "mono"
                try add("accent-mono-light-expanded-settings-look", monoLight, tab: .settings, section: .look)
                try add("accent-mono-light-expanded-home", monoLight)
                // Liquid Glass chosen. ImageRenderer draws no glass (the
                // window server makes it), so these show the Solid fallback
                // and the Settings row as this build and system offer it.
                var glass = vm
                glass.settings.appearance.material = .glass
                try add("glass-media-expanded-home", glass)
                try add("glass-media-expanded-settings-look", glass, tab: .settings, section: .look)
                try add("glass-media-closed", glass, expanded: false)
                var bad = vm
                bad.settings.appearance.accent = "not a colour"
                try add("accent-invalid-expanded-timer", bad, tab: .timer)
            }
            if name == "approval" {
                var light = vm
                light.settings.appearance.theme = .light
                try add("light-approval-expanded", light)
            }
            if name == "media" {
                for section in SettingsSection.allCases where section != .general {
                    try add("media-expanded-settings-\(section.rawValue)", vm, tab: .settings, section: section)
                }
                // Other apps' notifications switched on, permission still missing.
                var waiting = vm
                waiting.settings.notify.system = true
                try add("media-expanded-inbox-permission", waiting, tab: .inbox, accessibilityNeeded: true)
                try add(
                    "media-expanded-settings-notifications-permission", waiting, tab: .settings,
                    section: .notifications, accessibilityNeeded: true)
                // Not playing, not controllable, long names.
                var paused = vm
                paused.media?.playing = false
                paused.media?.controllable = false
                paused.media?.app = "Google Chrome"
                paused.media?.title = "A very long video title that keeps going well past the edge of the panel and then some"
                paused.media?.artist = ""
                paused.media?.album = ""
                try add("media-expanded-music-long", paused, tab: .music)
                try add("media-expanded-home-long", paused, tab: .home)
            }
            if name == "media", var codex = vm.usage.codex {
                // Codex last used long ago: every window has reset since.
                codex.primary?.resetsAtMs = snapshotNowMs - 60_000
                codex.secondary?.resetsAtMs = snapshotNowMs - 60_000
                var quiet = vm
                quiet.usage.codex = codex
                try add("codex-reset-expanded-agents-usage", quiet, tab: .agents, pane: .usage)
            }
            if name == "idle" {
                var empty = vm
                empty.usage.week = []
                empty.usage.models = []
                empty.usage.projects = []
                empty.usage.summary = ""
                empty.usage.today = TokenTotals(input: 0, output: 0, cacheRead: 0, cacheWrite: 0, messages: 0)
                try add("idle-expanded-agents-usage-empty", empty, tab: .agents, pane: .usage)
                var off = vm
                off.settings.media.enabled = false
                try add("idle-expanded-music-off", off, tab: .music)
            }
            if name == "caffeine" {
                var pending = vm
                pending.caffeine.lid = .pending
                pending.caffeine.guardText = "On battery at 18%: lid-closed mode needs power or 25% charge."
                try add("caffeine-expanded-settings-keepAwake", pending, tab: .settings, section: .keepAwake)
            }
        }
        return written
    }

    /// The fixture's agenda in one of the states the core can report.
    static func meeting(_ vm: ViewModel, _ state: String) -> ViewModel {
        var v = vm
        var m = v.meeting
        guard m.items.count >= 3 else { return v }
        let now = snapshotNowMs
        switch state {
        case "running", "over", "paused":
            m.items[0].state = .done
            m.items[0].elapsedSecs = m.items[0].plannedSecs + 45
            m.items[1].state = .running
            m.current = 1
            let stretch = 120
            if state == "paused" {
                m.runState = .paused
                m.items[1].elapsedSecs = 300
                m.endsAtMs = nil
                m.runningSinceMs = nil
                m.remainingSecs = m.items[1].plannedSecs - 300
            } else {
                m.runState = .running
                m.runningSinceMs = now - stretch * 1000
                let spent = state == "over" ? m.items[1].plannedSecs + 65 : 300
                m.items[1].elapsedSecs = spent - stretch
                m.endsAtMs = now + (m.items[1].plannedSecs - spent) * 1000
                m.remainingSecs = 0
            }
            m.totalElapsedSecs = m.items[0].elapsedSecs + m.items[1].elapsedSecs
        case "finished":
            m.runState = .finished
            m.current = nil
            for i in m.items.indices {
                m.items[i].state = .done
                m.items[i].elapsedSecs = m.items[i].plannedSecs + (i % 2 == 0 ? 75 : -110)
            }
            m.totalElapsedSecs = m.items.reduce(0) { $0 + $1.elapsedSecs }
        default:
            break
        }
        v.meeting = m
        if MeetingMath.isActive(m), let item = MeetingMath.currentItem(m) {
            v.compact = CompactView(
                kind: .meeting, title: item.name, value: m.runState == .paused ? "Paused" : "",
                endsAtMs: m.endsAtMs, totalSecs: item.plannedSecs, count: 0)
        }
        return v
    }

    /// Every Utilities store with fixed stand-ins: nothing on this Mac is read
    /// (disk, ports, updates, Downloads, build folders, sound devices, apps).
    @MainActor
    static func standInUtilities(_ model: AppModel) {
        model.mac = .sample()
        let audio = AudioDevices(system: StandInAudio(), report: { _ in })
        audio.start()
        model.audio = audio
        model.mixer = VolumeMixer(system: StandInMixer(), defaults: UserDefaults(suiteName: "litenotch.snapshot") ?? .standard)
        model.equalizer = Equalizer(system: StandInEqualizer())
    }

    @MainActor
    static func write(
        _ vm: ViewModel, expanded: Bool, tab: Tab, section: SettingsSection = .general,
        pane: AgentsPane = .sessions, period: UsagePeriod = .now, group: UsageGroup = .projects,
        timerPane: TimerPane = .focus, clipPreview: Int? = nil,
        calendarPage: CalendarPage = .list, topic: WellnessTopic? = nil, accessibilityNeeded: Bool = false, notchless: Bool = false,
        homeEditing: Bool = false,
        sessionPage: String? = nil, macPage: MacPage = .main, utilityPane: UtilityPane = .overview,
        shelf: FileShelfStore? = nil, nowMs: Int = snapshotNowMs, backdrop: Bool = false,
        zoom: CGFloat = 1, marqueeShift: Int = 0, liveGlass: Bool = false,
        size: CGSize, to url: URL
    ) throws -> URL? {
        let model = AppModel(bridge: MockBridge())
        if notchless {
            model.primary.notch = NotchGeometry.fallbackSize
            model.primary.hasNotch = false
            model.primary.menuBarHeight = 24
        }
        model.setForSnapshot(
            vm, expanded: expanded, tab: tab, section: section, pane: pane,
            timerPane: timerPane, clipPreview: clipPreview, calendarPage: calendarPage,
            accessibilityNeeded: accessibilityNeeded)
        model.primary.homeEditing = homeEditing
        if tab == .shelf { model.shelf = shelf ?? FileShelfStore(file: nil) }
        if tab == .mac {
            standInUtilities(model)
            model.primary.macPage = macPage
            model.primary.utilityPane = utilityPane
        }
        // A view model carries lyrics only while their view is on screen.
        // Set either way: the choice is saved, so a render must not inherit the last one.
        model.primary.setLyrics(vm.lyrics != nil && tab == .music)
        model.primary.sessionPage = sessionPage
        model.primary.usagePeriod = period
        model.primary.usageGroup = group
        if let topic {
            model.primary.wellnessTopic = topic
            model.primary.wellnessNumbers = true
        }
        // "System" renders dark; light variants set the theme explicitly.
        let scheme: ColorScheme = vm.settings.appearance.theme == .light ? .light : .dark
        let root = NotchRootView(model: model.primary)
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshot, true)
            .environment(\.clock, NotchClock(frozenMs: nowMs))
            .environment(\.marqueeShift, marqueeShift)
            // Laid out at its real size, then enlarged from the top edge.
            .frame(width: size.width / zoom, height: size.height / zoom, alignment: .top)
            // README previews: where the camera housing sits, so the shape
            // can be read against the real notch.
            .overlay(alignment: .top) {
                if backdrop && model.primary.hasNotch {
                    NotchHousing().frame(width: model.primary.notch.width, height: model.primary.notch.height)
                }
            }
            .scaleEffect(zoom, anchor: .top)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(backdrop ? AnyView(PreviewRenderer.backdrop) : AnyView(Color(white: 0.5)))
        let cg: CGImage
        if liveGlass {
            guard let shot = WindowShot.capture(root, size: size, theme: vm.settings.appearance.theme) else { return nil }
            cg = shot
        } else {
            let renderer = ImageRenderer(content: root)
            renderer.scale = 2
            guard let shot = renderer.cgImage else { return nil }
            cg = shot
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        try data.write(to: url)
        return url
    }
}

/// A view drawn by the window server, so Liquid Glass shows (`ImageRenderer`
/// never draws it): hosted in a window past the edge of every display and
/// captured from there. The same trick as the social card's `CardShots`.
@MainActor
enum WindowShot {
    /// Glass follows the window's NSAppearance, not SwiftUI's colorScheme,
    /// so the window takes the theme as the panel's does (`NotchPanel`);
    /// System is dark here, as the previews are.
    static func window<V: View>(_ view: V, size: CGSize, theme: ThemeChoice) -> NSWindow {
        let win = ShotWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: theme == .light ? .aqua : .darkAqua)
        win.ignoresMouseEvents = true
        win.isReleasedWhenClosed = false
        win.contentView = NSHostingView(rootView: view)
        return win
    }

    static func capture<V: View>(_ view: V, size: CGSize, theme: ThemeChoice) -> CGImage? {
        let win = window(view, size: size, theme: theme)
        let x = (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 4000
        win.setFrameOrigin(CGPoint(x: x, y: 0))
        win.orderFrontRegardless()
        defer { win.orderOut(nil) }
        // Gone from the SDK headers, still the one call that captures our own window at once.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // The window server sometimes has no full picture yet (the first
        // frames of a run went missing, and a GIF ends at its first gap): wait longer and ask again.
        for attempt in 1...4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.4 * Double(attempt)))
            if let shot = unsafeBitCast(sym, to: Capture.self)(.null, 1 << 3, UInt32(win.windowNumber), 1 | 1 << 3)?.takeRetainedValue(),
                shot.width == Int(size.width * win.backingScaleFactor), shot.height == Int(size.height * win.backingScaleFactor)
            {
                return shot
            }
        }
        return nil
    }
}

/// Never key (a key window would take the keyboard), yet drawn with the
/// active appearance as the open panel claims it (`NotchPanel`): without it
/// Liquid Glass drew its inactive grey frost, lighter than the app's.
final class ShotWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}

/// The hardware notch over a preview: black, as the camera housing is, so
/// the panel's top merges with it as on the Mac (a dashed outline read as
/// part of the app and left a lit hole in the panel's top).
struct NotchHousing: View {
    var body: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous)
            .fill(Color.black)
            .allowsHitTesting(false)
    }
}

/// Two devices for the Utilities snapshots; nothing is read or set.
final class StandInAudio: AudioSystem {
    func devices() -> [AudioDevice] {
        [
            AudioDevice(id: 1, name: "Studio Display Speakers", output: true, input: false, hidden: false),
            AudioDevice(id: 2, name: "Studio Display Microphone", output: false, input: true, hidden: false),
        ]
    }
    func current(output: Bool) -> AudioObjectID? { output ? 1 : 2 }
    func setCurrent(_ id: AudioObjectID, output: Bool) {}
    func micInUse() -> Bool { false }
    func watch(_ changed: @escaping () -> Void) {}
    func unwatch() {}
}
