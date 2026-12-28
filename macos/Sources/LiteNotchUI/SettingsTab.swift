import Carbon.HIToolbox
import SwiftUI

extension SettingsSection {
    var title: String {
        switch self {
        case .general: return "General"
        case .look: return "Look"
        case .notch: return "Notch"
        case .timer: return "Timer & breaks"
        case .music: return "Music"
        case .notifications: return "Notifications"
        case .calendar: return "Calendar"
        case .notes: return "Notes"
        case .wellness: return "Wellness"
        case .clipboard: return "Clipboard"
        case .agents: return "Agents"
        case .keepAwake: return "Keep awake"
        case .utilities: return "Utilities"
        case .keyboard: return "Keyboard"
        case .privacy: return "Privacy"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintbrush"
        case .notch: return "rectangle.topthird.inset.filled"
        case .timer: return "timer"
        case .music: return "music.note"
        case .notifications: return "bell"
        case .calendar: return "calendar"
        case .notes: return "note.text"
        case .wellness: return "figure.mind.and.body"
        case .clipboard: return "list.clipboard"
        case .agents: return "apple.terminal"
        case .keepAwake: return "cup.and.heat.waves"
        case .utilities: return "wrench.and.screwdriver"
        case .keyboard: return "keyboard"
        case .privacy: return "hand.raised"
        }
    }
}

/// What the sidebar's search looks in: a section's name and its row labels.
/// A new row in a pane gets its label here too (`SettingsSearchTests` checks).
enum SettingsSearch {
    static func labels(_ s: SettingsSection) -> [String] {
        switch s {
        case .general:
            return [
                "Launch at login", "Open on hover", "Show on every display", "Start tour again", "Quit LiteNotch", "Updates",
                "Check for updates", "Check automatically",
            ]
        case .look:
            return [
                "Style", "Notch style", "Attached", "Island", "Closed notch", "Shrink", "Shrink in full screen", "Theme",
                "Accent", "Custom", "Panel", "Liquid Glass", "Tab bar", "Pages", "Quick switches",
            ]
        case .notch:
            return [
                "Show two at once", "Dot when an agent is waiting", "Count the waiting agents", "Countdown ring", "Order",
                "Preview", "Microphone in use", "Camera in use", "Briefly show a new song", "Briefly show a new speaker",
                "Briefly show battery changes",
                "Briefly show when the Mac is hot", "Volume and brightness in the notch", "Already allowed it?",
            ]
        case .agents:
            return [
                "Claude Code", "Claude Desktop", "Codex", "Antigravity", "Hooks", "Limits in the notch", "Usage gauges",
                "Gauge colour", "Show cost in", "Baht to a dollar", "Notify me near a usage limit", "Show agent activity",
                "Wait for my answer", "Approval",
            ]
        case .notifications:
            return [
                "Show notifications", "Notifications from other apps", "Accessibility", "Banner stays for",
                "Hold during focus", "Already allowed it?", "Quiet times", "Quiet during meetings",
            ]
        case .timer:
            return [
                "Focus", "Pomodoro", "Short break", "Long break", "Rounds before a long break", "Auto-start breaks",
                "Auto-start focus", "Briefly show time left", "Sound when time is up", "Sound", "Breaks",
                "Briefly show a few words after a break", "Notify me if I keep working on a break",
            ]
        case .wellness:
            return [
                "Day progress", "Starts", "Ends", "Days", "Icon", "Animate",
                "Eye break", "Water", "Stretch", "Wander", "Big gauges card", "Water and stretch", "Show Wellness tab",
                "History",
            ]
        case .music:
            return [
                "Show now playing", "Progress ring", "Lyrics",
            ]
        case .calendar: return ["Show calendar events", "Notify me before it starts", "Notify me when it starts"]
        case .clipboard:
            return [
                "Clipboard history", "Keep after restart", "History size", "Skip passwords", "Shortcut",
                "Latest screenshot in Clipboard",
            ]
        case .keepAwake:
            return [
                "What stays awake", "With the lid closed", "Lid mode ends after", "Stop keeping awake below", "Battery",
                "Keep awake now for",
            ]
        case .notes: return ["Show Notes tab", "Shortcuts while typing in a note"]
        case .utilities:
            return [
                "Show Utilities tab", "Show Shelf tab", "Sound devices", "Speaker", "Microphone", "Headphones", "Startup disk",
                "Battery health",
                "Updates", "macOS updates", "Homebrew updates", "Clean up", "Build folders", "Projects folder",
            ]
        case .keyboard:
            return [
                "Open the panel with a shortcut", "Keys", "Open history with a shortcut", "In the open panel",
                "Use keys in the panel", "Previous tab", "Next tab", "Previous page", "Next page", "Reset keys", "Keys inside a page",
            ]
        case .privacy:
            return [
                "Permissions", "Accessibility", "Calendars", "Automation", "Keychain", "Launch at login",
                "Talks to the internet", "GitHub", "lrclib.net", "claude.ai", "api.anthropic.com", "Apple software update",
                "formulae.brew.sh", "Antigravity on this Mac",
                "Usage statistics (stays on this Mac)", "Stored counts",
                "Kept on this Mac",
            ]
        }
    }

    /// Each row's caption, by row title, so a search finds words that are
    /// only in the help text. `SettingsSearchTests` checks every literal
    /// caption is here, so it cannot drift from the panes.
    static let help: [String: String] = [
        "Quit LiteNotch": "It has no Dock icon; quit it here.",
        "Open on hover": "Clicking the notch always opens it.",
        "Show on every display": "Off: the built-in or main display only.",
        "Open the panel with a shortcut": "From any app; the same keys close it.",
        "Use keys in the panel":
            "The arrow keys and tab shortcuts work in the panel after you open it with the shortcut, or, with On click too, after you click the notch or the open panel. Opening by hovering leaves your keys with the app you are in.",
        "Previous page": "Sub-pages, such as Home's cards.",
        "Shortcut": "Opening history from any app is set in Keyboard.",
        "Reset keys": "\u{2190} \u{2192} for tabs, \u{2325}\u{2191} \u{2325}\u{2193} for pages.",
        "Keys inside a page":
            "Tab moves between buttons, \u{2191} \u{2193} through a list, Return opens a row, Space plays or starts, a letter searches, Esc goes back. Press ? on any page for its keys.",
        "Announce for VoiceOver": "Says when an agent needs approval (name and tool) or a notification shows (title only).",
        "Start tour again": "A short hands-on tour of the notch, step by step.",
        "Style": "Attached hangs from the top. Island floats in the menu bar.",
        "Shrink": "A thin strip instead of the closed notch. Nothing beside the notch; notes still show.",
        "Shrink in full screen": "A thin strip in full screen; notes still show.",
        "Briefly show a new song": "Its title, when the song changes.",
        "Briefly show a new speaker": "Its name, as when AirPods connect.",
        "Briefly show battery changes": "Charger in or out, and 20% and 10% left.",
        "Briefly show when the Mac is hot": "When macOS reports it running warm or hot.",
        "Volume and brightness in the notch": "In place of macOS\u{2019}s own overlay. Taking the keys needs Accessibility.",
        "Show Utilities tab": "Sound devices, free space, caches, downloads and macOS updates.",
        "Show Shelf tab": "Drop files on the notch to keep them at hand, then drag them out or send them by AirDrop.",
        "Battery health": "Capacity and charge cycles, under the disk.",
        "macOS updates": "Checked when the tab opens. Software Update installs them.",
        "Homebrew updates": "Lists what Homebrew could upgrade, with its own brew command. LiteNotch never upgrades anything.",
        "Build folders": "Lists build folders inside a folder you choose.",
        "Custom": "Drag, or pick from the screen.",
        "Check automatically": "At start and once a day. This contacts GitHub; with it off nothing is sent until you press the button.",
        "Briefly show time left": "Before a focus session or the timer ends.",
        "Sound when time is up": "When a timer, a focus session or a break ends.",
        "Briefly show a few words after a break": "A short line of encouragement.",
        "Notify me if I keep working on a break": "Checks for keyboard or mouse use during a break.",
        "Eye break": "Blink and look away, every so many minutes.",
        "Water": "Runs down as you work; tap a cup to refill.",
        "Stretch": "Runs down as you work; tap once per stretch.",
        "Wander": "Runs down at the Mac, fills while you\u{2019}re away.",
        "Big gauges card": "What the gauges card shows. Pick each tile's cards in Edit Home.",
        "Show Wellness tab":
            "Screen time, breaks, app switches, water and stretch, and what your agents did. Counted and kept on this Mac only.",
        "Day progress": "How much of your working day has passed.",
        "Animate": "The sun turns slowly, the tree sways.",
        "Show now playing": "See and control what\u{2019}s playing in any app.",
        "Progress ring": "Fills around the artwork as the song plays.",
        "Show notifications": "Off: no new banners or inbox items, LiteNotch\u{2019}s own alerts too. Approvals still show.",
        "Hold during focus": "Approvals, calendar, timer, meeting, keep-awake, urgent script and 95% limit alerts still show.",
        "Quiet during meetings": "No wellbeing reminders during events. Needs Calendar.",
        "Show Notes tab": "Your Apple Notes in the notch. Asks to control Notes.",
        "Keep after restart": "Saved on this Mac. Off: gone when LiteNotch quits.",
        "Skip passwords": "Ignores what password managers copy.",
        "Open history with a shortcut": "A list at the pointer; Return pastes.",
        "Latest screenshot in Clipboard": "The last 10 minutes\u{2019} newest, to copy or drag out.",
        "Limits in the notch": "While that agent is in front.",
        "Gauge colour": "By usage: green, orange when running fast, red when full.",
        "Show cost in": "Estimated at API list prices, in Agents \u{203A} Usage.",
        "Show agent activity": "Sessions and requests from connected agents.",
        "Wait for my answer": "Then the agent asks in its terminal instead.",
        "Lid mode ends after": "Counts only with the lid shut or nobody there.",
        "Usage statistics (stays on this Mac)": "Daily counts only. Nothing leaves this Mac.",
    ]

    /// One search result: a section by its name, or one row in it.
    struct Hit: Hashable {
        var section: SettingsSection
        var label: String?
    }

    /// Every section and row whose name, or row whose caption, has `query`,
    /// in sidebar order; none while it is blank.
    static func results(_ query: String) -> [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var hits: [Hit] = []
        for s in SettingsSection.allCases {
            if s.title.localizedCaseInsensitiveContains(q) { hits.append(Hit(section: s)) }
            for l in labels(s) where l.localizedCaseInsensitiveContains(q) || (help[l]?.localizedCaseInsensitiveContains(q) ?? false) {
                let hit = Hit(section: s, label: l)
                if !hits.contains(hit) { hits.append(hit) }
            }
        }
        return hits
    }

    /// The sections to list for `query`: all of them while it is blank.
    static func matches(_ query: String) -> [SettingsSection] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return SettingsSection.allCases }
        let found = Set(results(q).map(\.section))
        return SettingsSection.allCases.filter(found.contains)
    }
}

extension View {
    /// A Settings row a search can scroll to (`id` = its title), lit while
    /// it is the one a result opened.
    func found(_ title: String, _ focus: String?) -> some View {
        id(title).background(
            squircle(NT.radiusControl).fill(focus == title ? NT.foundWash : .clear).padding(-NSpace.xs)
                .animation(NMotion.fast, value: focus == title))
    }
}

/// The counts cannot be brought back, so it asks first.
struct ClearCountsPill: View {
    let send: (ShellCommand) -> Void

    var body: some View {
        ConfirmPill(title: "Clear counts", question: "Clear counts?", height: NControl.small) { send(.analyticsClear) }
    }
}

/// Categories on the left, one category's options on the right.
struct SettingsTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState

    @Environment(\.clock) private var clock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: Settings
    @State private var pending: DispatchWorkItem?
    /// The hue strip was asked for (it also shows for a custom accent).
    @State private var customAccent = false
    /// The clipboard shortcut's keys are being recorded.
    @State private var recording = false
    @State private var recordingKey: WritableKeyPath<Settings, String> = \.clipboard.shortcutKey
    @State private var recorder: Any?
    @State private var search = ""
    @FocusState private var searching: Bool

    /// `search`: a query already typed (tests and renders).
    init(vm: ViewModel, model: PanelState, search: String = "") {
        self.vm = vm
        self.model = model
        _draft = State(initialValue: vm.settings)
        _search = State(initialValue: search)
    }

    private var send: (ShellCommand) -> Void { model.send }

    var body: some View {
        HStack(alignment: .top, spacing: NSpace.m) {
            VStack(spacing: NSpace.xs) {
                SearchField(
                    prompt: "Search", text: $search, focused: $searching, height: NControl.regular,
                    onTap: { model.requestKeyboard(true) }, onSubmit: { searching = false }
                )
                .onExitCommand {
                    search = ""
                    searching = false
                }
                sidebar
            }
            .frame(width: NB.sidebarWidth)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                model.settingsSidebarFrame = $0
            }
            .onChange(of: search) { _, q in
                // Stay on the shown section while it still matches.
                let found = SettingsSearch.matches(q)
                if !q.isEmpty, !found.contains(model.settingsSection), let first = found.first {
                    model.settingsSection = first
                }
            }
            .onChange(of: searching) { _, f in model.requestKeyboard(f) }
            .onChange(of: model.searchRequest) { _, r in
                guard let r else { return }
                search += r.text
                searching = true
            }
            .onDisappear { if searching { model.requestKeyboard(false) } }
            ScrollViewReader { proxy in
                NotchScroll {
                    VStack(alignment: .leading, spacing: NSpace.xs) { pane }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                // A turn later, when the pane has been laid out.
                .onAppear { if let f = model.settingsFocus { DispatchQueue.main.async { proxy.scrollTo(f, anchor: .top) } } }
                .onChange(of: model.settingsFocus) { _, f in if let f { withAnimation(NMotion.fast) { proxy.scrollTo(f, anchor: .top) } } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(model.settingsSection)
            .paneSlide(model, reduceMotion: reduceMotion)
        }
        .onChange(of: draft) { _, new in schedule(new) }
        .onChange(of: vm.settings) { _, incoming in
            if pending == nil && incoming != draft { draft = incoming }
        }
    }

    private func schedule(_ s: Settings) {
        // Cancel first: a draft that is back at the current value must not
        // leave an older edit waiting to be sent.
        pending?.cancel()
        pending = nil
        guard s != vm.settings else { return }
        let work = DispatchWorkItem {
            pending = nil
            send(.setSettings(s))
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: Sidebar

    /// Scrolls: with more sections than fit, a fixed column made the whole
    /// tab taller than the panel and cut off the bottom of the pane beside it.
    private var sidebar: some View {
        ScrollViewReader { proxy in
            NotchScroll {
                VStack(spacing: 0) {
                    if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                        searchResults
                    } else {
                        sectionList
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            // A section opened from elsewhere (a notification, Home) may be
            // one of those below the fold.
            // Centred, so the row is never half under the edge; a turn later,
            // when the list has been laid out.
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(model.settingsSection, anchor: .center) } }
            .onChange(of: model.settingsSection) { _, section in proxy.scrollTo(section) }
        }
    }

    /// Each match as "row" over "section", so it says where it is.
    @ViewBuilder private var searchResults: some View {
        let hits = SettingsSearch.results(search)
        if hits.isEmpty { EmptyRowText(title: "No matches") }
        ForEach(hits, id: \.self) { hit in
            let on = hit.section == model.settingsSection && hit.label == model.settingsFocus
            Button {
                open(hit)
            } label: {
                HStack(spacing: NSpace.s) {
                    Image(systemName: hit.section.symbol).glyph(NB.sidebarGlyph).foregroundStyle(NB.text3)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: hit.label ?? hit.section.title).nfont(on ? .emphasis : .body).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(NB.text1)
                        if hit.label != nil {
                            Text(verbatim: hit.section.title).nfont(.caption).lineLimit(1).foregroundStyle(NB.text3)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, NSpace.s).padding(.vertical, NSpace.xxs)
                .frame(minHeight: NB.sidebarRow)
                .background(on ? NB.control : Color.clear, in: squircle(NB.radiusButton))
                .contentShape(Rectangle())
                .rowHover(inset: 0)
            }
            .buttonStyle(.plain)
            .keyFocus(squircle(NB.radiusButton)) { open(hit) }
            .accessibilityLabel(Text(verbatim: [hit.label, hit.section.title].compactMap { $0 }.joined(separator: ", ")))
        }
    }

    /// Opens a result's section, scrolled to its row, which is lit briefly.
    private func open(_ hit: SettingsSearch.Hit) {
        model.settingsSection = hit.section
        model.settingsFocus = hit.label
        guard let label = hit.label else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak model] in
            if model?.settingsFocus == label { model?.settingsFocus = nil }
        }
    }

    @ViewBuilder private var sectionList: some View {
        ForEach(SettingsSearch.matches(search), id: \.self) { s in
            let on = s == model.settingsSection
            Button {
                model.settingsSection = s
                model.settingsFocus = nil
            } label: {
                HStack(spacing: NSpace.s) {
                    Image(systemName: s.symbol).glyph(NB.sidebarGlyph).activeSymbol(on)
                        .foregroundStyle(on ? NB.text1 : NB.text3)
                        .frame(width: 20)
                    // Two lines for the long names; cut off, "Timer & brea\u{2026}" said nothing.
                    Text(verbatim: s.title).nfont(on ? .emphasis : .body).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(on ? NB.text1 : NB.text2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, NSpace.s)
                .frame(minHeight: NB.sidebarRow)
                .background(on ? NB.control : Color.clear, in: squircle(NB.radiusButton))
                .contentShape(Rectangle())
                .rowHover(inset: 0)
            }
            .buttonStyle(.plain)
            .keyFocus(squircle(NB.radiusButton)) {
                model.settingsSection = s
                model.settingsFocus = nil
            }
            .accessibilityAddTraits(on ? .isSelected : [])
            .id(s)
        }
    }

    // MARK: Panes

    @ViewBuilder private var pane: some View {
        switch model.settingsSection {
        case .general: general
        case .look: look
        case .notch: notch
        case .utilities: utilities
        case .timer: timer
        case .music: music
        case .notifications: notifications
        case .calendar: calendar
        case .notes: notes
        case .wellness: wellness
        case .clipboard: clipboard
        case .agents: agents
        case .keepAwake: keepAwake
        case .keyboard: keyboard
        case .privacy: privacy
        }
    }

    /// The one header between groups of rows, in every section.
    private func header(_ title: String) -> some View {
        SectionLabel(text: title).padding(.top, NSpace.xs).padding(.leading, NSpace.xs).found(title, model.settingsFocus)
    }

    /// One group of rows on a tile-coloured panel (direction B).
    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NSpace.m) { content() }
            .padding(.horizontal, NSpace.l)
            .padding(.vertical, NSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tileBackground(squircle(NB.radiusPanel))
    }

    @ViewBuilder private var general: some View {
        // First: with no Dock icon this is the only way out.
        panel {
            row("Quit LiteNotch", caption: "It has no Dock icon; quit it here.") {
                TextPill(title: "Quit", tint: NT.text1, height: NControl.small) { model.app?.onQuit() }
                    .help("Quit LiteNotch")
            }
        }
        panel {
            if let app = model.app { LaunchAtLoginRow(app: app) }
            toggle(
                "Open on hover", $draft.general.hoverToExpand,
                caption: "Clicking the notch always opens it.")
            toggle(
                "Show on every display", $draft.general.allScreens,
                caption: "Off: the built-in or main display only.")
        }
        panel {
            row("Start tour again", caption: "A short hands-on tour of the notch, step by step.") {
                TextPill(title: "Start", tint: NT.text1, height: NControl.small) { model.app?.startTour(on: model) }
                    .help("Start the guided tour")
            }
        }
        header("Updates")
        panel { updateBlock }
    }

    @ViewBuilder private var look: some View {
        header("Shape")
        panel {
            row("Style", caption: "Attached hangs from the top. Island floats in the menu bar.") {
                SegmentedPill(
                    options: [(NotchStyle.attached, "Attached"), (NotchStyle.island, "Island")],
                    selection: Binding(
                        get: { draft.appearance.notchStyle == .island ? .island : .attached },
                        set: { draft.appearance.notchStyle = $0 }),
                    label: "Notch style", height: NControl.small)
            }
            // A display with a camera housing always draws the closed notch black,
            // so the choice is offered only on one without.
            if !model.hasNotch {
                wideRow("Shrink", caption: "A thin strip instead of the closed notch.") {
                    SegmentedPill(
                        options: [
                            (ShrinkChoice.off, "Default"), (ShrinkChoice.whenEmpty, "When empty"),
                            (ShrinkChoice.always, "Always"),
                        ],
                        selection: Binding(
                            get: { draft.appearance.shrink == .unknown ? .off : draft.appearance.shrink },
                            set: { draft.appearance.shrink = $0 }),
                        label: "Shrink", height: NControl.small)
                }
            }
            // Already always shrunk: nothing left to choose for full screen.
            if draft.appearance.shrink != .always {
                toggle(
                    "Shrink in full screen", $draft.general.shrinkFullScreen,
                    caption: model.hasNotch
                        ? "Only the notch in full screen; notes still show."
                        : "A thin strip in full screen; notes still show.")
            }
            if !model.hasNotch {
                row("Closed notch") {
                    SegmentedPill(
                        options: [(ClosedNotchChoice.dark, "Always dark"), (ClosedNotchChoice.theme, "Match theme")],
                        selection: Binding(
                            get: { draft.appearance.closedNotch == .unknown ? .dark : draft.appearance.closedNotch },
                            set: { draft.appearance.closedNotch = $0 }),
                        label: "Closed notch", height: NControl.small)
                }
            } else {
                // Beside a camera housing the only useful choice is to keep
                // the sides clear: an empty notch already is just the notch.
                row("Shrink", caption: "Nothing beside the notch; notes still show.") {
                    SegmentedPill(
                        options: [(ShrinkChoice.off, "Default"), (ShrinkChoice.always, "Always")],
                        selection: Binding(
                            get: { draft.appearance.shrink == .always ? .always : .off },
                            set: { draft.appearance.shrink = $0 }),
                        label: "Shrink", height: NControl.small)
                }
            }
        }
        header("Colour and material")
        panel {
            row("Theme") {
                SegmentedPill(
                    options: [(ThemeChoice.system, "System"), (ThemeChoice.dark, "Dark"), (ThemeChoice.light, "Light")],
                    selection: Binding(
                        get: { draft.appearance.theme == .unknown ? .system : draft.appearance.theme },
                        set: { draft.appearance.theme = $0 }),
                    label: "Theme", height: NControl.small)
            }
            accentRow
            materialRow
        }
        tabBarEditor
    }

    /// Which pages the tab bar shows and in which order, and its switches.
    @ViewBuilder private var tabBarEditor: some View {
        let fits = TabBar.fits(hasNotch: model.hasNotch, island: draft.appearance.notchStyle == .island)
        header("Tab bar")
        panel {
            Text(verbatim: "Pages: \(fits) fit in the bar; the rest are under the grid button.")
                .nfont(.caption).foregroundStyle(NT.text3)
            ForEach(draft.tabBar.pages, id: \.self) { t in
                let shown = !draft.tabBar.hidden.contains(t)
                editorRow(t.symbol, t.title, shown: shown, canShow: t != .home) {
                    draft.tabBar.toggleHidden(t)
                } move: {
                    draft.tabBar.move(t, by: $0)
                }
            }
            Text(verbatim: "Quick switches: up to \(TabBarConfig.maxToggles).")
                .nfont(.caption).foregroundStyle(NT.text3)
            let off = BarToggle.allCases.filter { !draft.tabBar.toggles.contains($0) }
            ForEach(draft.tabBar.toggles + off, id: \.self) { t in
                let shown = draft.tabBar.toggles.contains(t)
                editorRow(
                    t.symbol, t.title, shown: shown,
                    canShow: shown || draft.tabBar.toggles.count < TabBarConfig.maxToggles
                ) {
                    draft.tabBar.toggleShown(t)
                } move: {
                    draft.tabBar.move(t, by: $0)
                }
            }
        }
    }

    private func editorRow(
        _ symbol: String, _ title: String, shown: Bool, canShow: Bool,
        eye: @escaping () -> Void, move: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: NSpace.m) {
            SymbolIcon(name: symbol, size: NGlyph.regular).foregroundStyle(NT.text3).frame(width: NControl.regular)
            Text(verbatim: title).nfont(.body).foregroundStyle(shown ? NT.text1 : NT.text3)
            Spacer(minLength: 0)
            IconButton(
                symbol: shown ? "eye" : "eye.slash", label: "\(shown ? "Hide" : "Show") \(title)", frame: NControl.regular, action: eye
            )
            .disabled(!canShow).opacity(canShow ? 1 : NT.disabledOpacity)
            IconButton(symbol: "chevron.up", label: "Move up \(title)", frame: NControl.regular) { move(-1) }
            IconButton(symbol: "chevron.down", label: "Move down \(title)", frame: NControl.regular) { move(1) }
        }
    }

    @ViewBuilder private var notch: some View {
        NotchPriorityPane(
            config: $draft.notch, ring: $draft.agent.approvalRing,
            island: draft.appearance.notchStyle == .island, hasNotch: model.hasNotch,
            appearance: draft.appearance
        )
        .environment(\.dayIcons, draft.day.icons)
        .environment(\.dayMotion, draft.day.motion)
        header("Brief notes")
        panel {
            toggle(
                "Briefly show a new song", $draft.peek.trackChange,
                caption: "Its title, when the song changes.")
            toggle(
                "Briefly show a new speaker", $draft.peek.soundOutput,
                caption: "Its name, as when AirPods connect.")
            toggle(
                "Briefly show battery changes", $draft.peek.battery,
                caption: "Charger in or out, and 20% and 10% left.")
            toggle(
                "Briefly show when the Mac is hot", $draft.peek.thermal,
                caption: "When macOS reports it running warm or hot.")
            toggle(
                "Volume and brightness in the notch", $draft.peek.levelHud,
                caption: "In place of macOS\u{2019}s own overlay. Taking the keys needs Accessibility.")
            if draft.peek.levelHud && model.levelHudNeedsAccess {
                warningRow("Allow LiteNotch to take the volume and brightness keys in System Settings") {
                    TextPill(title: "Open Settings", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        model.app?.onOpenAccessibilitySettings()
                    }
                    .help("Opens Privacy & Security \u{203A} Accessibility")
                }
                row("Already allowed it?", tint: NT.text2) {
                    TextPill(title: "Reset and ask again", tint: NT.text1, height: NControl.small) { model.app?.onResetAccessibility() }
                        .help("macOS forgets the permission when LiteNotch is updated")
                }
            }
        }
    }

    /// One group per utility, so each has room for its own choices
    /// (Dec 2026: the user found them cramped in one list).
    @ViewBuilder private var utilities: some View {
        panel {
            toggle(
                "Show Utilities tab", $draft.mac.enabled,
                caption: "Sound devices, free space, caches, downloads and macOS updates.")
            toggle(
                "Show Shelf tab", $draft.shelf.enabled,
                caption: "Drop files on the notch to keep them at hand, then drag them out or send them by AirDrop.")
        }
        // Here even with the tab off: the only other place to pick them.
        if let audio = model.app?.audio {
            header("Sound devices")
            panel { AudioRows(devices: audio) }
        }
        if draft.mac.enabled {
            header("Startup disk")
            panel {
                toggle(
                    "Battery health", $draft.mac.batteryHealth,
                    caption: "Capacity and charge cycles, under the disk.")
            }
            header("Updates")
            panel {
                row("macOS updates", caption: "Checked when the tab opens. Software Update installs them.") {
                    TextPill(title: "Software Update", tint: NT.text1, height: NControl.small) {
                        NSWorkspace.shared.open(MacText.softwareUpdateURL)
                    }
                }
                toggle(
                    "Homebrew updates", $draft.mac.brew,
                    caption: "Lists what Homebrew could upgrade, with its own brew command. LiteNotch never upgrades anything.")
            }
            header("Clean up")
            panel {
                toggle(
                    "Build folders", $draft.mac.buildFolders,
                    caption: "Lists build folders inside a folder you choose.")
                if draft.mac.buildFolders {
                    row(
                        "Projects folder",
                        caption: draft.mac.buildRoot.isEmpty
                            ? "None chosen yet." : MacText.visible((draft.mac.buildRoot as NSString).abbreviatingWithTildeInPath)
                    ) {
                        TextPill(title: "Choose", tint: NT.text1, height: NControl.small) {
                            MacTab.chooseBuildRoot { draft.mac.buildRoot = $0 }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var accentRow: some View {
        row("Accent") {
            HStack(spacing: NSpace.xs) {
                namedSwatch(.system, help: "Use the accent colour chosen in macOS", label: "System accent") {
                    Circle().fill(NT.color(NT.systemAccent() ?? AppearanceConfig.defaultAccent))
                        .overlay(
                            Image(systemName: "apple.logo").font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white).offset(y: -0.5))
                }
                namedSwatch(.mono, help: "Black or white, whichever the theme calls for", label: "Black and white") {
                    Circle().fill(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.5), .init(color: .white, location: 0.5)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .overlay(Circle().strokeBorder(NT.hairline, lineWidth: 1))
                }
                ForEach(AccentPresets.all, id: \.self) { hex in swatch(hex) }
                customSwatch
            }
        }
        if customAccent || accentChoice.isCustom {
            row("Custom", caption: "Drag, or pick from the screen.") {
                HStack(spacing: NSpace.s) {
                    HueStrip(hue: accentHue) { draft.appearance.accent = ColorMath.hex(ColorMath.fromHue($0)) }
                    IconButton(
                        symbol: "eyedropper", label: "Pick from the screen", size: NGlyph.small, frame: 22,
                        help: "Pick the accent from anywhere on the screen"
                    ) { model.app?.pickAccent() }
                }
            }
        }
    }

    /// This version, the button that asks whether there is a newer one, and
    /// what to do when there is. Only the button (or the opt-in daily check)
    /// contacts GitHub.
    @ViewBuilder private var updateBlock: some View {
        let u = vm.update
        row("LiteNotch \(u.current)", caption: UpdateText.caption(u)) {
            TextPill(
                title: "Check for updates", tint: NT.text1, height: NControl.small, loading: u.status == .checking
            ) { send(.updateCheck) }
            .help("Asks GitHub for the newest release")
        }
        if u.status == .available, let latest = u.latest {
            row("Version \(latest) is available") {
                HStack(spacing: NSpace.s) {
                    TextPill(title: "Copy update command", tint: .black, background: NT.allowFill, height: NControl.small) {
                        model.app?.copyText(UpdateText.command(u))
                    }
                    .help(UpdateText.command(u))
                    if let page = UpdateText.releasePage(u.url) {
                        TextPill(title: "Release page", tint: NT.text1, height: NControl.small) { model.app?.openURL(page) }
                    }
                }
            }
            VText("Paste the command in Terminal if you installed with Homebrew. Otherwise download the new version from the release page.")
                .nfont(.caption).foregroundStyle(NT.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        toggle(
            "Check automatically", $draft.general.checkUpdates,
            caption: "At start and once a day. This contacts GitHub; with it off nothing is sent until you press the button."
        )
    }

    /// Solid or Liquid Glass for the open panel. Shown everywhere so the
    /// choice is discoverable, disabled (with the reason) where glass cannot
    /// be drawn; a saved Glass then draws as Solid. Without a notch the
    /// caption says the closed notch follows when it matches the theme.
    private var materialRow: some View {
        let reason = GlassSupport.unavailableReason
        let caption =
            reason.map { "Liquid Glass: \($0)" }
            ?? (model.hasNotch ? "" : "Also covers a closed notch that matches the theme.")
        return row("Panel", caption: caption) {
            SegmentedPill(
                options: [(MaterialChoice.solid, "Solid"), (MaterialChoice.glass, "Glass")],
                selection: Binding(
                    get: { draft.appearance.material == .glass && reason == nil ? .glass : .solid },
                    set: { draft.appearance.material = $0 }),
                label: "Panel material", height: NControl.small
            )
            .dimmedWhenDisabled(reason != nil)
            .help(reason ?? "Liquid Glass lets the desktop show through the open panel")
        }
    }

    private var accentChoice: AccentChoice { AccentChoice(draft.appearance.accent) }

    /// Where the knob sits: only a custom colour has a place on the strip.
    private var accentHue: Double? {
        guard accentChoice.isCustom, case .color(let hex) = accentChoice, let c = ColorMath.parse(hex) else { return nil }
        return ColorMath.hue(of: c)
    }

    private func namedSwatch<Fill: View>(
        _ choice: AccentChoice, help: String, label: String,
        @ViewBuilder fill: () -> Fill
    ) -> some View {
        swatchButton(on: accentChoice == choice, help: help, label: label, fill: fill) {
            draft.appearance.accent = choice.raw
        }
    }

    /// Opens the hue strip; selected while the accent is a custom colour.
    private var customSwatch: some View {
        swatchButton(on: accentChoice.isCustom, help: "Choose any colour", label: "Custom accent") {
            Circle().fill(AngularGradient(colors: HueStrip.colors, center: .center))
        } action: {
            customAccent.toggle()
        }
    }

    private func swatch(_ hex: String) -> some View {
        swatchButton(on: accentChoice == .color(hex), help: "Use \(hex) as the accent", label: "Accent \(hex)") {
            Circle().fill(NT.color(hex))
        } action: {
            draft.appearance.accent = hex
        }
    }

    /// A round colour button, ringed while it is the one in use.
    private func swatchButton<Fill: View>(
        on: Bool, help: String, label: String,
        @ViewBuilder fill: () -> Fill, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            fill()
                .frame(width: 15, height: 15)
                .padding(2.5)
                .overlay(Circle().strokeBorder(on ? NT.text1 : Color.clear, lineWidth: 1.5))
                .frame(width: NControl.regular, height: NControl.regular)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var timer: some View {
        header("Pomodoro")
        panel {
            stepper("Focus", minutes($draft.pomodoro.focusSecs), SettingsLimits.pomodoroMinutes, unit: "min")
            stepper("Short break", minutes($draft.pomodoro.shortBreakSecs), SettingsLimits.pomodoroMinutes, unit: "min")
            stepper("Long break", minutes($draft.pomodoro.longBreakSecs), SettingsLimits.pomodoroMinutes, unit: "min")
            stepper("Rounds before a long break", $draft.pomodoro.roundsBeforeLong, SettingsLimits.rounds)
            toggle("Auto-start breaks", $draft.pomodoro.autoStartBreaks)
            toggle("Auto-start focus", $draft.pomodoro.autoStartFocus)
        }
        header("Timers")
        panel {
            wideRow("Briefly show time left", caption: "Before a focus session or the timer ends.") {
                SegmentedPill(
                    options: SettingsLimits.timeWarningSecs.map { ($0, $0 == 0 ? "Off" : $0 == 600 ? "10 min" : "\($0 / 60)") },
                    selection: $draft.peek.timeWarningSecs, label: "Time left heads-up", height: NControl.small)
            }
            toggle(
                "Sound when time is up", $draft.sound.enabled,
                caption: "When a timer, a focus session or a break ends.")
            if draft.sound.enabled {
                row("Sound") {
                    SoundPicker(name: $draft.sound.name) { send(.soundPreview(name: $0)) }
                }
            }
        }
        header("Breaks")
        panel {
            toggle(
                "Briefly show a few words after a break", $draft.peek.breakQuote,
                caption: "A short line of encouragement.")
            toggle(
                "Notify me if I keep working on a break", $draft.peek.stillWorking,
                caption: "Checks for keyboard or mouse use during a break.")
        }
    }

    @ViewBuilder private var wellness: some View {
        header("Day")
        dayProgress
        header("Eye break")
        panel {
            wideRow("Eye break", caption: "Blink and look away, every so many minutes.") {
                SegmentedPill(
                    options: SettingsLimits.eyeBreakMins.map { ($0, $0 == 0 ? "Off" : $0 == 20 ? "20 min" : "\($0)") },
                    selection: $draft.peek.eyeBreakMins, label: "Eye break", height: NControl.small)
            }
        }
        header("Water and stretch")
        panel {
            toggle(
                "Water", gauge($draft.body.waterMins, SettingsLimits.waterMins),
                caption: "Runs down as you work; tap a cup to refill.")
            toggle(
                "Stretch", gauge($draft.body.stretchMins, SettingsLimits.stretchMins),
                caption: "Runs down as you work; tap once per stretch.")
            toggle(
                "Wander", $draft.body.wander,
                caption: "Runs down at the Mac, fills while you\u{2019}re away.")
            // Which cards a tile shows moved to Home's own edit mode (Dec 2026 review).
            row(
                "Big gauges card",
                caption: "What the gauges card shows. Pick each tile's cards in Edit Home."
            ) {
                SegmentedPill(
                    options: [(BodyShow.water, "Water"), (.both, "Water and stretch")],
                    selection: $draft.body.show, label: "Big gauges card", height: NControl.small,
                    symbols: ["drop", "figure.flexibility"])
            }
            .opacity(bodyOn ? 1 : NT.disabledOpacity)
        }
        header("Wellness tab")
        panel {
            toggle(
                "Show Wellness tab", $draft.wellness.enabled,
                caption:
                    "Screen time, breaks, app switches, water and stretch, and what your agents did. Counted and kept on this Mac only.")
            Text(
                verbatim:
                    "Agent numbers are counts and times read from the Claude Code and Codex session logs on this Mac, never their text."
            )
            .nfont(.caption).foregroundStyle(NB.text2).fixedSize(horizontal: false, vertical: true)
            if vm.wellnessKept > 0 {
                row("History", caption: "\(vm.wellnessKept) of the last 90 days. Turning Wellness off keeps it.") {
                    ConfirmPill(title: "Delete history", question: "Delete for good?", height: NControl.small) { send(.wellnessClear) }
                }
            }
        }
    }

    @ViewBuilder private var dayProgress: some View {
        panel {
            toggle(
                "Day progress", $draft.day.enabled,
                caption: "How much of your working day has passed.")
            if draft.day.enabled {
                DayHoursPicker(
                    start: $draft.day.startMin, end: $draft.day.endMin,
                    requestKeyboard: { [weak model] on in model?.requestKeyboard(on) })
                row("Days") { WeekdayPicker(days: $draft.day.days) }
                wideRow(
                    "Icon",
                    caption: draft.day.icons == .tree
                        ? "A plant that grows through the day."
                        : "Sun and moon by the time of day."
                ) {
                    SegmentedPill(
                        options: [(DayIcons.sun, "Default"), (.tree, "Grow a tree")],
                        selection: $draft.day.icons, label: "Icon", height: NControl.small
                    ) { icon in
                        switch icon {
                        case .sun: Image(systemName: "sun.max.fill").glyph(NGlyph.small, .semibold)
                        case .tree: GrowthIcon(stage: .tree, size: 13, color: NT.grow)
                        }
                    }
                }
                toggle(
                    "Animate", $draft.day.motion,
                    caption: "The sun turns slowly, the tree sways.")
            }
        }
    }

    private var bodyOn: Bool { draft.body.waterMins > 0 || draft.body.stretchMins > 0 || draft.body.wander }

    @ViewBuilder private var music: some View {
        panel {
            toggle(
                "Show now playing", $draft.media.enabled,
                caption: "See and control what\u{2019}s playing in any app.")
            toggle(
                "Progress ring", $draft.media.progressRing,
                caption: "Fills around the artwork as the song plays.")
            toggle("Lyrics", $draft.media.lyrics, caption: LyricsText.privacy)
        }
    }

    @ViewBuilder private var notifications: some View {
        panel {
            toggle(
                "Show notifications", $draft.notify.enabled,
                caption: "Off: no new banners or inbox items, LiteNotch\u{2019}s own alerts too. Approvals still show.")
            toggle("Notifications from other apps", $draft.notify.system, caption: systemCaption)
            if draft.notify.system && model.accessibilityNeeded {
                warningRow("Allow LiteNotch to read other apps\u{2019} notifications in System Settings") {
                    TextPill(title: "Open Settings", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        model.app?.onOpenAccessibilitySettings()
                    }
                    .help("Opens Privacy & Security \u{203A} Accessibility")
                }
                row("Already allowed it?", tint: NT.text2) {
                    TextPill(title: "Reset and ask again", tint: NT.text1, height: NControl.small) { model.app?.onResetAccessibility() }
                        .help("macOS forgets the permission when LiteNotch is updated")
                }
            }
            stepper("Banner stays for", $draft.notify.bannerSecs, SettingsLimits.bannerSecs, unit: "s")
        }
        // Both keep things back while you are busy, so they sit together.
        header("Quiet times")
        panel {
            toggle(
                "Hold during focus", $draft.notify.dndDuringFocus,
                caption: "Approvals, calendar, timer, meeting, keep-awake, urgent script and 95% limit alerts still show.")
            toggle(
                "Quiet during meetings", $draft.peek.quietInMeetings,
                caption: "No wellbeing reminders during events. Needs Calendar.")
        }
    }

    private var systemCaption: String {
        if !draft.notify.system { return "Copies other apps\u{2019} banners into the inbox. Needs Accessibility." }
        // While permission is missing the row below says what to do.
        return model.accessibilityNeeded
            ? "Waiting for permission."
            : "Other apps\u{2019} banners land in the inbox."
    }

    @ViewBuilder private var calendar: some View {
        panel {
            toggle("Show calendar events", $draft.calendar.enabled, caption: calendarCaption)
            if draft.calendar.enabled && model.calendarAccess == .denied {
                warningRow("Allow LiteNotch to see your calendars in System Settings") {
                    TextPill(title: "Open Settings", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        model.app?.onOpenCalendarSettings()
                    }
                    .help("Opens Privacy & Security \u{203A} Calendars. Choose Full Access.")
                }
            }
            Group {
                stepper(
                    "Notify me before it starts", $draft.calendar.alertMinutes, SettingsLimits.alertMinutes, unit: "min",
                    caption: draft.calendar.alertMinutes == 0 ? "No reminder." : "0 turns the reminder off.")
                toggle("Notify me when it starts", $draft.calendar.alertAtStart)
            }
            .dimmedWhenDisabled(!draft.calendar.enabled)
        }
    }

    @ViewBuilder private var notes: some View {
        panel {
            toggle(
                "Show Notes tab", $draft.notes.enabled,
                caption: "Your Apple Notes in the notch. Asks to control Notes.")
        }
        header("Shortcuts while typing in a note")
        panel {
            ForEach(NotesText.shortcuts, id: \.keys) { s in
                HStack(spacing: NSpace.m) {
                    Text(verbatim: s.action).nfont(.body).foregroundStyle(NT.text1)
                    Spacer(minLength: NSpace.xs)
                    Text(verbatim: s.keys).nfont(.body).foregroundStyle(NT.text2)
                }
            }
        }
        Text(verbatim: NotesText.limits).nfont(.caption).foregroundStyle(NB.text2)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, NSpace.xs)
    }

    private var calendarCaption: String {
        if !draft.calendar.enabled {
            return "A Calendar tab and reminders. Asks to see your calendars."
        }
        switch model.calendarAccess {
        case .granted:
            return "From the Calendar app. All-day events get no reminder."
        case .denied: return "Waiting for permission."
        case .unknown: return "Asking for permission\u{2026}"
        }
    }

    @ViewBuilder private var clipboard: some View {
        panel {
            toggle("Clipboard history", $draft.clipboard.enabled)
            Group {
                toggle(
                    "Keep after restart", $draft.general.persistClipboard,
                    caption: "Saved on this Mac. Off: gone when LiteNotch quits.")
                stepper("History size", $draft.clipboard.maxItems, SettingsLimits.clipboardItems, step: 10, unit: "items")
                toggle(
                    "Skip passwords", $draft.clipboard.ignoreConcealed,
                    caption: "Ignores what password managers copy.")
            }
            .dimmedWhenDisabled(!draft.clipboard.enabled)
        }
        panel {
            row("Shortcut", caption: "Opening history from any app is set in Keyboard.") {
                TextPill(title: SettingsSection.keyboard.title, tint: NT.text1, height: NControl.small) {
                    model.settingsSection = .keyboard
                }
            }
        }
        header("Screenshots")
        panel {
            toggle(
                "Latest screenshot in Clipboard", $draft.clipboard.screenshots,
                caption: "The last 10 minutes\u{2019} newest, to copy or drag out.")
        }
    }

    /// Every key LiteNotch listens for, in one place.
    @ViewBuilder private var keyboard: some View {
        panel {
            toggle(
                "Open the panel with a shortcut", $draft.general.panelShortcut,
                caption: "From any app; the same keys close it.")
            if draft.general.panelShortcut {
                keysRow(\.general.panelShortcutKey)
            }
        }
        panel {
            toggle(
                "Open history with a shortcut", $draft.clipboard.shortcut,
                caption: "A list at the pointer; Return pastes.")
            if draft.clipboard.shortcut {
                keysRow(\.clipboard.shortcutKey).dimmedWhenDisabled(!draft.clipboard.enabled)
            }
        }
        // A shortcut left on still takes its keys from every app, so it stays switchable with history off.
        .dimmedWhenDisabled(!draft.clipboard.enabled && !draft.clipboard.shortcut)
        header("In the open panel")
        panel {
            row("Use keys in the panel", caption: SettingsSearch.help["Use keys in the panel"] ?? "") {
                SegmentedPill(
                    options: [(false, "Shortcut only"), (true, "On click too")],
                    selection: $draft.keyboard.keysOnClick, label: "Use keys in the panel", height: NControl.small)
            }
            navKeyRow("Previous tab", \.keyboard.prevTab)
            navKeyRow("Next tab", \.keyboard.nextTab)
            navKeyRow("Previous page", \.keyboard.prevPage)
            navKeyRow("Next page", \.keyboard.nextPage)
            row("Reset keys", caption: SettingsSearch.help["Reset keys"] ?? "") {
                TextPill(title: "Reset", tint: NT.text1, height: NControl.small) {
                    let on = draft.keyboard.keysOnClick
                    draft.keyboard = .default
                    draft.keyboard.keysOnClick = on
                }
            }
            row("Keys inside a page", caption: SettingsSearch.help["Keys inside a page"] ?? "") { EmptyView() }
        }
    }

    /// A key in the open panel: any modifiers with an arrow, letter or digit.
    private func navKeyRow(_ title: String, _ key: WritableKeyPath<Settings, String>) -> some View {
        row(title, caption: SettingsSearch.help[title] ?? "") {
            TextPill(
                title: recording && recordingKey == key
                    ? "Press keys\u{2026}" : NavBinding(draft[keyPath: key])?.display ?? "\u{2014}",
                height: NControl.small
            ) { recording ? stopRecording() : startRecording(key, nav: true) }
            .help("Click, then press the key to use")
        }
    }

    /// A shortcut's keys: click, then press new ones.
    private func keysRow(_ key: WritableKeyPath<Settings, String>) -> some View {
        row("Keys", caption: recording ? "Press the new keys, or Escape." : "Needs \u{2303}, \u{2325} or \u{2318}.") {
            TextPill(
                title: recording && recordingKey == key
                    ? "Press keys\u{2026}" : ShortcutKey(draft[keyPath: key])?.display ?? "\u{2014}",
                height: NControl.small
            ) { recording ? stopRecording() : startRecording(key) }
            .help("Click, then press the keys to use")
        }
    }

    private func startRecording(_ key: WritableKeyPath<Settings, String>, nav: Bool = false) {
        recording = true
        recordingKey = key
        model.requestKeyboard(true)
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == UInt16(kVK_Escape) {
                stopRecording()
            } else if let text = nav
                ? NavBinding.text(
                    keyCode: Int(e.keyCode), modifiers: e.modifierFlags, characters: e.charactersIgnoringModifiers)
                : ShortcutKey.text(modifiers: e.modifierFlags, characters: e.charactersIgnoringModifiers)
            {
                draft[keyPath: recordingKey] = text
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        recording = false
        model.requestKeyboard(false)
    }

    /// Every agent first, each with its own Connect, then how they behave.
    @ViewBuilder private var agents: some View {
        header("Agents")
        panel {
            AgentList(agent: $draft.agent, vm: vm, model: model)
            if let warning = AgentsText.otherCopies(
                found: vm.agents.otherCopies ?? 0,
                missing: vm.agents.otherCopiesMissing ?? 0)
            {
                warningRow(warning) {
                    TextPill(title: "Remove them", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                        send(.hooksClean)
                    }
                    .help("Removes the other copies\u{2019} hooks from Claude Code\u{2019}s settings. This copy stays connected.")
                }
            }
            if let note = AgentsText.activityOnlyNote(vm.agents.connectors ?? []) {
                VText(note).nfont(.caption).foregroundStyle(NT.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        header("Limits & cost")
        panel {
            row("Limits in the notch", caption: "While that agent is in front.") {
                SegmentedPill(
                    options: [(UsageNotchChoice.off, "Off"), (.ring, "Ring"), (.bar, "Bar")],
                    selection: Binding(
                        get: { UsageNotchChoice(draft.agent) },
                        set: { $0.apply(to: &draft.agent) }),
                    label: "Limits in the notch", height: NControl.small)
            }
            if draft.agent.usageGauges {
                row("Gauge colour", caption: "By usage: green, orange when running fast, red when full.") {
                    SegmentedPill(
                        options: [(GaugeColors.accent, "Accent"), (.usage, "By usage")],
                        selection: Binding(
                            get: { draft.agent.gaugeColors == .usage ? .usage : .accent },
                            set: { draft.agent.gaugeColors = $0 }),
                        label: "Gauge colour", height: NControl.small)
                }
            }
            row("Show cost in", caption: "Estimated at API list prices, in Agents \u{203A} Usage.") {
                SegmentedPill(
                    options: [(Currency.usd, "Dollars"), (.thb, "Baht")],
                    selection: Binding(
                        get: { draft.agent.currency == .thb ? .thb : .usd },
                        set: { draft.agent.currency = $0 }),
                    label: "Show cost in", height: NControl.small)
            }
            if draft.agent.currency == .thb {
                stepper(
                    "Baht to a dollar", $draft.agent.thbPerUsd, SettingsLimits.thbPerUsd, step: 1, unit: "\u{0E3F}",
                    caption: "Your own rate; LiteNotch fetches none.")
            }
            toggle(
                "Notify me near a usage limit", $draft.general.usageAlerts)
        }
        header("Approvals")
        panel {
            toggle(
                "Show agent activity", $draft.agent.enabled,
                caption: "Sessions and requests from connected agents.")
            stepper(
                "Wait for my answer", $draft.agent.approvalTimeoutSecs, SettingsLimits.approvalSecs, step: 15, unit: "s",
                caption: "Then the agent asks in its terminal instead.")
        }
    }

    @ViewBuilder private var keepAwake: some View {
        let c = vm.caffeine
        panel {
            row("What stays awake") {
                SegmentedPill(
                    options: [(AwakeMode.display, "System and screen"), (AwakeMode.system, "System only")],
                    selection: Binding(
                        get: { draft.caffeine.defaultMode == .system ? .system : .display },
                        set: { draft.caffeine.defaultMode = $0 }),
                    label: "Default keep-awake mode", height: NControl.small,
                    helps: [
                        "The Mac and the display both stay on.",
                        "The Mac stays awake, but the display may sleep.",
                    ])
            }
            row("With the lid closed", caption: c.lid == .pending ? "" : lidCaption(c)) {
                NotchToggle(isOn: $draft.caffeine.lidClosed, label: "Keep awake with lid closed")
            }
            if c.lid == .pending {
                WarningText(text: lidCaption(c)).nfont(.caption)
            }
            if draft.caffeine.lidClosed {
                row(
                    "Lid mode ends after",
                    caption: "Counts only with the lid shut or nobody there."
                ) {
                    SegmentedPill(
                        options: SettingsLimits.lidLimitHours.map { ($0, "\($0)h") },
                        selection: $draft.caffeine.lidLimitHours,
                        label: "Lid mode limit", height: NControl.small)
                }
            }
            if let g = c.guardText, !g.isEmpty {
                VText(g).nfont(.caption).foregroundStyle(NT.text2).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            stepper("Stop keeping awake below", $draft.caffeine.batteryFloorPct, SettingsLimits.batteryFloor, step: 5, unit: "%")
            VText("0 % means no limit: awake until the battery runs out.")
                .nfont(.caption).foregroundStyle(NT.text2)
                .fixedSize(horizontal: false, vertical: true)
            if c.mode != .off && c.mode != .unknown && c.untilMs != nil {
                // Time left is in minutes, so the same pace as the tab bar's cup.
                EverySecond(interval: 30) { now in awakeRow(c, nowMs: now) }
            } else {
                awakeRow(c, nowMs: clock.ms())
            }
        }
    }

    private func awakeRow(_ c: CaffeineView, nowMs: Int) -> some View {
        row("Keep awake now for", caption: awakeCaption(c, nowMs: nowMs)) {
            HStack(spacing: NSpace.xs) {
                chip("30m", 1800)
                chip("1h", 3600)
                chip("2h", 7200)
                chip("\u{221E}", nil)
            }
        }
    }

    /// While on: for how long. The chips start a new stretch, so none of
    /// them is shown as selected; this line says what is running.
    private func awakeCaption(_ c: CaffeineView, nowMs: Int) -> String {
        guard c.mode != .off && c.mode != .unknown else {
            return "Off. Pick one to start now, or click the cup in the tab bar."
        }
        return KeepAwakeText.help(on: true, untilMs: c.untilMs, nowMs: nowMs, lid: c.lid == .on)
            .replacingOccurrences(of: " Click to stop.", with: "")
    }

    /// The lid choice is saved, so the caption says what it does at each moment.
    private func lidCaption(_ c: CaffeineView) -> String {
        switch c.lid {
        case .pending: return "Waiting for your password\u{2026}"
        case .on: return "The Mac stays awake with the lid closed."
        default:
            return draft.caffeine.lidClosed
                ? "Every time keep awake is on. Asks for an admin password once."
                : "The Mac sleeps when the lid closes."
        }
    }

    private var activateMode: AwakeMode {
        let current = vm.caffeine.mode
        if current != .off && current != .unknown { return current }
        let d = draft.caffeine.defaultMode
        return d == .off || d == .unknown ? .display : d
    }

    private func chip(_ title: String, _ secs: Int?) -> some View {
        let c = vm.caffeine
        // Only "until turned off" can be told apart from the view model.
        let selected = secs == nil && c.mode != .off && c.mode != .unknown && c.untilMs == nil
        return Button {
            send(.caffeineActivate(mode: activateMode, durationSecs: secs))
        } label: {
            Text(verbatim: title).nfont(.captionStrong).foregroundStyle(NT.text1)
                .lineLimit(1).fixedSize()
                .frame(minWidth: 22).padding(.horizontal, NSpace.s).frame(height: NControl.small)
                .background(NT.fillHi, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? NT.text1 : Color.clear, lineWidth: 1.5))
                .contentShape(Capsule())
                .controlHover(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(secs == nil ? "Keep the Mac awake until you turn it off" : "Keep the Mac awake for \(title)")
        .accessibilityLabel(Text(verbatim: secs == nil ? "Keep awake indefinitely" : "Keep awake for \(title)"))
    }

    @ViewBuilder private var privacy: some View {
        header("Permissions")
        panel {
            let rows = PrivacyText.permissions(
                model.app?.permissions ?? PermissionSnapshot(), calendar: model.calendarAccess,
                login: model.app?.launchAtLogin ?? .off, settings: draft)
            ForEach(rows, id: \.title) { PermissionRowView(row: $0) }
        }
        .onAppear { model.app?.refreshPermissions() }
        header("Talks to the internet")
        panel {
            let online = PrivacyText.online(draft)
            if online.isEmpty {
                VText("Nothing that is on sends anything out. Check for updates in General asks GitHub only when pressed.")
                    .nfont(.caption).foregroundStyle(NB.text2).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(online, id: \.host) { o in
                row(o.host, caption: o.what, tint: o.local ? NT.text2 : NT.text1) {
                    TextPill(title: o.section.title, tint: NT.text1, height: NControl.small) { model.settingsSection = o.section }
                        .help("Turn it off in Settings \u{203A} \(o.section.title)")
                }
            }
        }
        header("Usage statistics")
        panel {
            toggle(
                "Usage statistics (stays on this Mac)", $draft.analytics.enabled,
                caption: "Daily counts only. Nothing leaves this Mac.")
            VStack(spacing: NSpace.xxs) {
                ForEach(Array(vm.analytics.prefix(5).enumerated()), id: \.offset) { _, f in
                    HStack {
                        Text(verbatim: Format.featureName(f.feature)).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(verbatim: "\(f.count)").nfont(.caption).monospacedDigit().foregroundStyle(NT.text1)
                    }
                }
                if vm.analytics.isEmpty {
                    Text(verbatim: "Nothing counted yet").nfont(.caption).foregroundStyle(NT.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, NSpace.xxs)
            row("Stored counts") {
                ClearCountsPill(send: send)
            }
        }
        header("Kept on this Mac")
        panel {
            wideRow(
                "Kept on this Mac",
                caption: """
                    Settings, daily counts, picked colours, the meeting agenda and water and stretch levels.
                    Clipboard history, only with Keep after restart.
                    Images and formatting of copies, cleared on quit without Keep after restart.
                    Album artwork.
                    Connecting an agent adds LiteNotch's hook to that agent's settings file.
                    """
            ) { EmptyView() }
        }
    }

    // MARK: Rows

    private func minutes(_ b: Binding<Int>) -> Binding<Int> {
        Binding(get: { b.wrappedValue / 60 }, set: { b.wrappedValue = $0 * 60 })
    }

    private func row<C: View>(
        _ title: String, caption: String = "", tint: Color = NT.text1,
        captionTint: Color = NB.text2,
        @ViewBuilder _ control: () -> C
    ) -> some View {
        HStack(alignment: .center, spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                Text(verbatim: title).nfont(.body).foregroundStyle(tint).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !caption.isEmpty {
                    Text(verbatim: caption).nfont(.caption).foregroundStyle(captionTint)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            control()
        }
        .frame(minHeight: 22)
        .found(title, model.settingsFocus)
    }

    /// A row whose control is too wide to share a line with its caption:
    /// title and caption on top, the control below, so neither is cut off.
    private func wideRow<C: View>(
        _ title: String, caption: String = "",
        @ViewBuilder _ control: () -> C
    ) -> some View {
        VStack(alignment: .leading, spacing: NSpace.xs) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                Text(verbatim: title).nfont(.body).foregroundStyle(NT.text1)
                if !caption.isEmpty {
                    Text(verbatim: caption).nfont(.caption).foregroundStyle(NB.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            control()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .found(title, model.settingsFocus)
    }

    /// A row whose text is a warning (amber, with an icon).
    private func warningRow<C: View>(_ text: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(alignment: .center, spacing: NSpace.m) {
            WarningText(text: text).nfont(.body)
            Spacer(minLength: 4)
            control()
        }
        .frame(minHeight: 22)
    }

    /// On or off for a gauge: on is its one length (`SettingsLimits`). A
    /// length saved before, when there was a choice, stays until turned off.
    private func gauge(_ mins: Binding<Int>, _ on: Int) -> Binding<Bool> {
        Binding(get: { mins.wrappedValue > 0 }, set: { mins.wrappedValue = $0 ? on : 0 })
    }

    private func toggle(_ title: String, _ b: Binding<Bool>, caption: String = "") -> some View {
        row(title, caption: caption) { NotchToggle(isOn: b, label: title) }
    }

    private func stepper(
        _ title: String, _ b: Binding<Int>, _ r: ClosedRange<Int>, step: Int = 1,
        unit: String = "", caption: String = ""
    ) -> some View {
        row(title, caption: caption) {
            HStack(spacing: NSpace.s) {
                MiniStepper(value: b, range: r, step: step, label: title)
                if !unit.isEmpty {
                    Text(verbatim: unit).nfont(.caption).foregroundStyle(NT.text3)
                        .frame(minWidth: 24, alignment: .leading)
                }
            }
        }
    }
}

/// A strip of every hue: click or drag along it to choose one. The knob
/// shows the current colour's place, when it has one.
struct HueStrip: View {
    var hue: Double?
    var width: CGFloat = 150
    let pick: (Double) -> Void

    /// The strip's colours, left to right (and around the custom swatch).
    static let colors: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        let c = ColorMath.fromHue($0)
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    /// The hue under a point `x` along a strip `width` wide.
    static func hue(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        // Just short of 1, which is the same red as 0.
        return min(max(Double(x / width), 0), 0.999)
    }

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: Self.colors, startPoint: .leading, endPoint: .trailing))
            .frame(width: width, height: 14)
            .overlay(alignment: .leading) {
                if let hue {
                    Circle().fill(Color.white)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
                        .frame(width: 12, height: 12)
                        .offset(x: 1 + CGFloat(hue) * (width - 14))
                        .allowsHitTesting(false)
                }
            }
            .frame(height: NControl.regular)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { pick(Self.hue(at: $0.location.x, width: width)) })
            .help("Click or drag to choose a colour")
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Accent hue"))
            .accessibilityValue(Text(verbatim: hue.map { "\(Int(($0 * 360).rounded())) degrees" } ?? "not set"))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1.0 / 24 : -1.0 / 24
                let next = (hue ?? 0) + step
                pick(next - floor(next))
            }
    }
}

/// Steps through the system alert sounds, playing each as it is chosen.
struct SoundPicker: View {
    @Binding var name: String
    let preview: (String) -> Void

    /// The name `step` places from `name` in the list, wrapping round; the
    /// default when `name` is not a known sound.
    static func next(after name: String, step: Int) -> String {
        let all = SoundConfig.sounds
        guard let i = all.firstIndex(of: name) else { return SoundConfig.defaultName }
        return all[((i + step) % all.count + all.count) % all.count]
    }

    var body: some View {
        HStack(spacing: NSpace.xxs) {
            arrow("chevron.left", "Previous sound", step: -1)
            Button {
                preview(name)
            } label: {
                HStack(spacing: NSpace.xs) {
                    Image(systemName: "speaker.wave.2.fill").glyph(NGlyph.tiny)
                    Text(verbatim: name).nfont(.bodyMedium).lineLimit(1)
                }
                .foregroundStyle(NT.text1)
                .frame(minWidth: 92, minHeight: 22)
                .contentShape(Rectangle())
                .controlHover(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Play \(name)")
            .accessibilityLabel(Text(verbatim: "Sound: \(name). Click to play."))
            arrow("chevron.right", "Next sound", step: 1)
        }
        .background(NT.fill, in: RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
    }

    private func arrow(_ symbol: String, _ label: String, step: Int) -> some View {
        Button {
            name = Self.next(after: name, step: step)
            preview(name)
        } label: {
            Image(systemName: symbol).glyph(NGlyph.tiny, .bold)
                .foregroundStyle(NT.text2)
                .frame(width: NControl.regular, height: NControl.regular)
                .contentShape(Rectangle())
                .controlHover(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// Text for the Agents settings; pure so it can be unit tested.
public enum AgentsText {
    /// An agent connected before limits existed; its button is "Add limits".
    static let olderConnection = "Connected \u{00B7} no limits yet"
    /// The line under a connector's name.
    public static func connectorCaption(_ c: ConnectorView) -> String {
        if c.installed ?? false { return "Connected" }
        return c.present ? "Not connected" : "Not found on this Mac"
    }

    /// Says which connected-or-connectable agents cannot show Allow / Deny,
    /// so nobody looks for buttons that are not there; nil when all can.
    public static func activityOnlyNote(_ connectors: [ConnectorView]) -> String? {
        let names = connectors.filter { !$0.approvals }.map(\.name)
        guard !names.isEmpty else { return nil }
        let list: String
        switch names.count {
        case 1: list = names[0]
        case 2: list = "\(names[0]) and \(names[1])"
        default: list = names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
        let (verb, their) = names.count == 1 ? ("has", "its") : ("have", "their")
        let need = names.count == 1 ? "it needs" : "they need"
        return "\(list) \(verb) no approval hook, so the notch shows \(their) activity "
            + "and when \(need) you, not Allow and Deny."
    }

    /// Whether any agent, Claude Code or another, is connected.
    public static func anyConnected(_ agents: AgentsView) -> Bool {
        (agents.hooksInstalled ?? false) || (agents.connectors ?? []).contains { $0.installed ?? false }
    }

    /// The warning when other copies of LiteNotch are registered with Claude
    /// Code; nil when there are none.
    public static func otherCopies(found: Int, missing: Int) -> String? {
        guard found > 0 else { return nil }
        let missing = min(max(missing, 0), found)
        let what = found == 1 ? "1 other copy of LiteNotch also runs" : "\(found) other copies of LiteNotch also run"
        let gone: String
        switch (missing, found) {
        case (0, _): gone = ""
        case (1, 1): gone = " It no longer exists."
        case (let m, let f) where m == f: gone = " None of them exist any more."
        case (let m, _): gone = " \(m) of them no longer exist."
        }
        return "\(what) on every Claude Code event.\(gone)"
    }
}

/// Seven letters, Monday first; a click turns a working day on or off.
struct WeekdayPicker: View {
    @Binding var days: Int
    private static let letters = ["M", "T", "W", "T", "F", "S", "S"]
    private static let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    var body: some View {
        HStack(spacing: NSpace.xxs) {
            ForEach(0..<7, id: \.self) { i in
                let on = days & (1 << i) != 0
                Button {
                    days ^= 1 << i
                } label: {
                    Text(verbatim: Self.letters[i]).nfont(.caption)
                        .foregroundStyle(on ? NT.onAccent : NT.text2)
                        .frame(width: 20, height: 20)
                        .background(on ? NT.accent : NT.hairline, in: Circle())
                        .accentEdged(Circle(), on)
                        .frame(width: NControl.regular, height: NControl.regular)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: Self.names[i]))
                .accessibilityValue(Text(verbatim: on ? "Working day" : "Day off"))
            }
        }
    }
}

/// "Launch at login". Its own view because it follows `AppModel` (the system's
/// answer), not the settings draft, and re-reads that answer when it appears:
/// the user may have changed it in System Settings meanwhile.
struct LaunchAtLoginRow: View {
    @ObservedObject var app: AppModel

    var body: some View {
        let status = app.launchAtLogin
        HStack(alignment: .center, spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                Text(verbatim: LoginItemStatus.title).nfont(.body).foregroundStyle(NT.text1)
                Text(verbatim: status.caption).nfont(.caption)
                    .foregroundStyle(status == .off || status == .on ? NT.text3 : NT.text2)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if status == .needsApproval {
                TextPill(title: "Open", tint: NT.text1, height: NControl.small) { app.loginItem.openSystemSettings() }
                    .help("Opens Login Items in System Settings")
            }
            NotchToggle(
                isOn: Binding(
                    get: { status.isOn || status == .needsApproval },
                    set: { app.setLaunchAtLogin($0) }),
                label: LoginItemStatus.title)
        }
        .frame(minHeight: 22)
        .onAppear { app.refreshLaunchAtLogin() }
    }
}
