import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI

// Keys inside a page, after no control took them (`NotchPanel.keyDown`).
// Only while the panel holds the keyboard and no field is typing; never
// under an approval. The mapping is pure and unit-tested (`PageKeyTests`).

/// A key a page may use.
public enum PageKey: Equatable {
    case up, down, enter, space, delete, help
    /// "/" (empty) or a letter or digit typed outside a field: search for it.
    case type(String)
}

/// What a page does with it.
public enum PageAction: Equatable {
    /// Moves the list's selection by this many rows.
    case select(Int)
    /// The selected row's main action: copy, open the terminal, the event, the note.
    case open
    /// ⌫ on the selected row: arms, then deletes on the second press.
    case delete
    case playPause, focusToggle, timerToggle, drink
    /// Utilities › Volume mixer: mute or unmute the selected row.
    case mute
    /// Utilities: the sidebar's next (1) or previous (-1) page.
    case pane(Int)
    case search(String)
    case help
}

enum PageKeys {
    /// The key, or nil when a page has no use for it.
    static func key(keyCode: Int, characters: String?, flags: NSEvent.ModifierFlags) -> PageKey? {
        let mods = flags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return nil }
        let shift = flags.contains(.shift)
        switch keyCode {
        case kVK_UpArrow where !shift: return .up
        case kVK_DownArrow where !shift: return .down
        case kVK_Return where !shift, kVK_ANSI_KeypadEnter where !shift: return .enter
        case kVK_Space where !shift: return .space
        case kVK_Delete where !shift, kVK_ForwardDelete where !shift: return .delete
        default: break
        }
        guard let c = characters, c.count == 1, let ch = c.first else { return nil }
        if ch == "?" { return .help }
        if ch == "/" { return .type("") }
        return ch.isLetter || ch.isNumber ? .type(c) : nil
    }

    /// What decides a page's keys.
    struct Context: Equatable {
        var tab: Tab
        var timerPane: TimerPane = .focus
        var agentsPane: AgentsPane = .sessions
        /// A sub-level is showing (a session, an event, a note, a preview):
        /// its list keys are off, Esc goes back first.
        var deeper = false
        var calendarList = true
        /// Utilities is on and shows its pages (not Homebrew's list): ↑ ↓ walk its sidebar.
        var utilities = false
        /// The volume mixer's page: ↑ ↓ walk its rows, then on to the next page.
        var mixer = false
        /// A page with a sidebar and no list (Settings, Wellness, Agents › Usage): ↑ ↓ walk the sidebar.
        var sidebar = false

        /// A page whose rows ↑ ↓ walk.
        var list: Bool {
            guard !deeper else { return false }
            switch tab {
            case .clipboard, .inbox, .notes, .shelf: return true
            case .agents: return agentsPane == .sessions
            case .calendar: return calendarList
            default: return false
            }
        }
        /// Clipboard deletes a row, Shelf takes one off; the inbox's ✕ only marks one read.
        var deletes: Bool { list && (tab == .clipboard || tab == .shelf) }
        var searches: Bool { !deeper && (tab == .clipboard || tab == .notes || tab == .settings) }
    }

    static func action(_ key: PageKey, _ c: Context) -> PageAction? {
        switch key {
        case .help: return .help
        case .up: return c.list || c.mixer ? .select(-1) : c.utilities || c.sidebar ? .pane(-1) : nil
        case .down: return c.list || c.mixer ? .select(1) : c.utilities || c.sidebar ? .pane(1) : nil
        case .enter: return c.list ? .open : nil
        case .delete: return c.deletes ? .delete : nil
        case .type(let s): return c.searches ? .search(s) : nil
        case .space:
            switch c.tab {
            case .music: return .playPause
            case .timer where c.timerPane == .focus: return .focusToggle
            case .timer where c.timerPane == .countdown: return .timerToggle
            case .wellness: return .drink
            case .mac where c.mixer: return .mute
            default: return nil
            }
        }
    }

    /// The "?" sheet: the page's own keys, then the ones every page has.
    /// At most eight lines, so it fits the 220 pt a tab has (`OverflowTests`).
    static func help(_ c: Context) -> [(keys: String, what: String)] {
        var page: [(String, String)] = []
        if c.list {
            page.append(("\u{2191} \u{2193}", "Move through the list"))
            let open: [Tab: String] = [
                .clipboard: "Copy", .agents: "Open the terminal", .inbox: "Open", .calendar: "Open the event",
                .notes: "Open the note", .shelf: "Open the file",
            ]
            page.append(("Return", open[c.tab] ?? "Open"))
        }
        if c.mixer {
            page.append(("\u{2191} \u{2193}", "Move through the apps"))
        } else if c.utilities {
            page.append(("\u{2191} \u{2193}", "Other utilities"))
        } else if c.sidebar {
            page.append(("\u{2191} \u{2193}", c.tab == .agents ? "Back to the sessions" : "Other sections"))
        }
        if c.deletes { page.append(("\u{232B} \u{232B}", c.tab == .shelf ? "Take off the shelf" : "Delete")) }
        if c.searches { page.append(("/ or a letter", "Search")) }
        if let a = action(.space, c) {
            let what: [PageAction: String] = [
                .playPause: "Play or pause", .focusToggle: "Start or pause focus", .timerToggle: "Start or pause",
                .drink: "Drink a cup", .mute: "Mute or unmute",
            ]
            page.append(("Space", what[a] ?? ""))
        }
        return page + [
            ("Tab \u{21E7}Tab", "Move between controls"),
            ("Space Return", "Press the control"),
            ("\u{2190} \u{2192}", "Other tabs"),
            ("Esc", c.deeper ? "Back" : "Close"),
        ]
    }
}

extension PageAction: Hashable {}

/// A request from a key to focus a page's search field, with what was typed.
public struct SearchRequest: Equatable {
    public var serial: Int
    public var text: String
}

extension PanelState {
    var pageContext: PageKeys.Context {
        let deeper: Bool
        switch tab {
        case .clipboard: deeper = clipPreview != nil
        case .agents: deeper = sessionPage != nil
        case .calendar: deeper = calendarPage != .list
        case .notes: deeper = noteOpen
        case .mac: deeper = macPage != .main || utilityPane != .overview
        case .wellness: deeper = wellnessNumbers
        default: deeper = false
        }
        return PageKeys.Context(
            tab: tab, timerPane: timerPane, agentsPane: agentsPane, deeper: deeper, calendarList: calendarPage == .list,
            utilities: tab == .mac && macPage == .main && view?.settings.mac.enabled == true,
            mixer: tab == .mac && macPage == .main && view?.settings.mac.enabled == true
                && UtilityPane.current(utilityPane, in: utilityPanes) == .mixer,
            sidebar: tab == .settings || tab == .wellness || (tab == .agents && agentsPane == .usage))
    }

    /// The rows ↑ ↓ walk on this page, as ids, in the order shown.
    func listIDs(nowMs: Int = Int(Date().timeIntervalSince1970 * 1000)) -> [String] {
        guard let vm = view else { return [] }
        switch tab {
        case .clipboard: return clipFilter.apply(vm.clipboard.items).map { String($0.id) }
        case .agents: return vm.agents.sessions.map(\.id)
        case .inbox: return inboxRows.map { String($0.id) }
        // The rows as drawn (`CalendarList`): ended, all-day and every day of a long event too.
        case .calendar: return CalendarText.rowIDs(CalendarText.days(CalendarText.listed(vm.calendar, nowMs: nowMs), nowMs: nowMs))
        // shortcut: the whole list even while a search is typed; filter here if that matters.
        case .notes: return MainActor.assumeIsolated { app?.notes?.notes.map(\.id) ?? [] }
        case .shelf: return app?.shelf?.items.map(\.id) ?? []
        case .mac where pageContext.mixer: return MainActor.assumeIsolated { app?.mixer?.rowIDs ?? [] }
        default: return []
        }
    }

    /// Keys arrive on the main thread, where the Notes store lives.
    private var noteOpen: Bool { MainActor.assumeIsolated { app?.notes?.open != nil } }

    /// The inbox as shown: the banner first, then the history.
    var inboxRows: [NotificationItem] {
        guard let vm = view else { return [] }
        var r = vm.inbox.history
        if let b = vm.inbox.banner {
            r.removeAll { $0.id == b.id }
            r.insert(b, at: 0)
        }
        return r
    }

    /// The selected row of this page; Agents keeps its own.
    var selection: String? {
        get { tab == .agents ? sessionSelection : listSelection }
        set {
            if tab == .agents { sessionSelection = newValue } else { listSelection = newValue }
        }
    }

    /// A key no control took. True when the page used it.
    public func pageKey(_ key: PageKey) -> Bool {
        guard expanded, view?.agents.pending.isEmpty ?? true,
            let action = PageKeys.action(key, pageContext)
        else { return false }
        if action != .delete { deleteArmed = nil }
        switch action {
        case .help: keysHelp.toggle()
        case .select(let d):
            let ids = listIDs()
            if tab == .mac || tab == .agents {
                // Past the first or last row: the next page (the mixer's sidebar, Agents › Usage).
                let i = selection.flatMap { ids.firstIndex(of: $0) }
                if ids.isEmpty || (d < 0 && i == 0) || (d > 0 && i == ids.count - 1) {
                    selection = nil
                    return stepSubPage(forward: d > 0)
                }
            }
            guard !ids.isEmpty else { return false }
            // The list opens on today, two weeks below its first row: start there.
            if tab == .calendar, selection.flatMap(CalendarText.row) == nil {
                let today = CalendarText.dayStart(Int(Date().timeIntervalSince1970 * 1000))
                selection = ids.first { (CalendarText.row($0)?.day ?? 0) >= today } ?? ids.last
                return true
            }
            selection = Self.step(ids, from: selection, by: d)
        case .open:
            guard let id = selection, listIDs().contains(id) else { return false }
            openRow(id)
        case .delete:
            guard let id = selection else { return false }
            let ids = listIDs()
            guard let i = ids.firstIndex(of: id) else { return false }
            guard deleteArmed == id else {
                deleteArmed = id
                DispatchQueue.main.asyncAfter(deadline: .now() + ConfirmGate.window) { [weak self] in
                    if self?.deleteArmed == id { self?.deleteArmed = nil }
                }
                return true
            }
            deleteArmed = nil
            // The next row takes its place, else the one before.
            let rest = ids.filter { $0 != id }
            selection = rest.isEmpty ? nil : rest[min(i, rest.count - 1)]
            deleteRow(id)
        case .playPause: send(.media(.playPause))
        case .focusToggle: send(.pomodoroToggle)
        case .timerToggle: send(.timerToggle)
        case .drink: send(.bodyDrink)
        case .mute:
            guard let mixer = MainActor.assumeIsolated({ app?.mixer }) else { return false }
            let id = selection.flatMap { listIDs().contains($0) ? $0 : nil } ?? MixerText.outputRow
            MainActor.assumeIsolated { mixer.toggle(id) }
        case .pane(let d):
            switch tab {
            case .settings: return stepSettings(d)
            case .wellness where wellnessNumbers: return stepTopic(d)
            default: return stepSubPage(forward: d > 0)
            }
        case .search(let s):
            searchRequest = SearchRequest(serial: (searchRequest?.serial ?? 0) + 1, text: s)
            requestKeyboard(true)
        }
        return true
    }

    /// The next id `by` rows on, clamped to the list; the first or last when none is selected.
    static func step(_ ids: [String], from: String?, by d: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        let i = from.flatMap { ids.firstIndex(of: $0) }.map { $0 + d } ?? (d > 0 ? 0 : ids.count - 1)
        return ids[min(max(i, 0), ids.count - 1)]
    }

    /// ↑ ↓ on Settings: the sidebar's next section, stopping at the ends.
    private func stepSettings(_ d: Int) -> Bool {
        let all = SettingsSection.allCases
        guard let i = all.firstIndex(of: settingsSection), all.indices.contains(i + d) else { return false }
        settingsSection = all[i + d]
        settingsFocus = nil
        return true
    }

    /// ↑ ↓ on Wellness › All numbers: the next topic as listed; up from the first is Overview.
    private func stepTopic(_ d: Int) -> Bool {
        let topics = wellnessTopics.isEmpty ? WellnessTopic.allCases : wellnessTopics
        let j = (topics.firstIndex(of: wellnessTopic) ?? 0) + d
        if j < 0 {
            showWellness(numbers: false)
        } else if j < topics.count {
            wellnessTopic = topics[j]
        } else {
            return false
        }
        return true
    }

    private func openRow(_ id: String) {
        switch tab {
        case .clipboard: if let n = Int(id) { send(.clipCopy(id: n)) }
        case .agents:
            if let s = view?.agents.sessions.first(where: { $0.id == id }), s.app != nil { openSession(s) }
        case .inbox:
            if let n = inboxRows.first(where: { String($0.id) == id }) {
                openNotification(n, isBanner: n.id == view?.inbox.banner?.id)
            }
        case .calendar: if let key = CalendarText.row(id)?.key { calendarPage = .event(key) }
        case .notes: if let store = app?.notes { Task { await store.openNote(id) } }
        case .shelf: if let url = app?.shelf?.url(id) { NSWorkspace.shared.open(url) }
        default: break
        }
    }

    private func deleteRow(_ id: String) {
        if tab == .clipboard, let n = Int(id) { send(.clipRemove(id: n)) }
        if tab == .shelf { app?.shelf?.remove([id]) }
    }

    /// What Esc does next, most inward first; `.close` last.
    enum BackStep: Equatable {
        case help, homeEdit, lyrics, disarm, preview, session, calendar(CalendarPage), note, macPage, utilityOverview, numbers, popover
        case close
    }

    var backStep: BackStep {
        if keysHelp { return .help }
        if homeEditing { return .homeEdit }
        if lyricsOpen { return .lyrics }
        if deleteArmed != nil { return .disarm }
        switch tab {
        case .clipboard where clipPreview != nil: return .preview
        case .agents where sessionPage != nil: return .session
        case .calendar where calendarPage != .list:
            switch calendarPage {
            case .edit(let key): return .calendar(.event(key))
            default: return .calendar(.list)
            }
        case .notes where noteOpen: return .note
        case .mac where macPage != .main: return .macPage
        case .mac where utilityPane != .overview && view?.settings.mac.enabled == true: return .utilityOverview
        case .wellness where wellnessNumbers: return .numbers
        default: break
        }
        if moreOpen || pinned { return .popover }
        return .close
    }
}

/// The "?" sheet over the page: its keys, then every page's. "?" or Esc
/// hides it again.
struct KeysSheet: View {
    let lines: [(keys: String, what: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xs) {
            Text(verbatim: "Keys on this page").nfont(.emphasis).foregroundStyle(NT.text1)
                .padding(.bottom, NSpace.xxs)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: NSpace.m) {
                    Text(verbatim: line.keys).nfont(.captionStrong).foregroundStyle(NT.text1)
                        .frame(width: 96, alignment: .leading)
                    Text(verbatim: line.what).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
                }
            }
        }
        .padding(NSpace.l)
        .background(squircle(NB.radiusPopover).fill(NB.tile))
        .shadow(color: NB.popoverShadow, radius: NB.popoverShadowRadius)
        .accessibilityElement(children: .combine)
    }
}
