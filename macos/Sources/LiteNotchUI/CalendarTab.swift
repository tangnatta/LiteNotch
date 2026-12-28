import SwiftUI

// The Calendar tab: the days around today, past ones too, under a strip
// of date circles (the days on screen lit), one event in full, and a form
// to add or change an event. Shown only while Settings › Calendar is on.
// Invitation text arrives sanitized by the core and is drawn verbatim; a
// link in an event is shown and can be copied, never opened.

struct CalendarTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.clock) private var clock

    var body: some View {
        Group {
            if !vm.settings.calendar.enabled {
                OffState(
                    symbol: "calendar", title: "Calendar is off",
                    hint: "Turn it on to see your next events here and add or change them."
                ) {
                    guard var s = model.view?.settings else { return }
                    s.calendar.enabled = true
                    model.send(.setSettings(s))
                }
            } else if model.calendarAccess == .denied {
                EmptyState(
                    symbol: "calendar.badge.exclamationmark", title: "Calendar needs permission",
                    hint: "Allow LiteNotch under Privacy & Security \u{203A} Calendars, with full access."
                ) {
                    TextPill(title: "Open Settings") { model.app?.onOpenCalendarSettings() }
                }
            } else if model.calendarAccess == .unknown && model.app?.calendarEditor != nil {
                EmptyState(
                    symbol: "calendar", title: "Waiting for permission",
                    hint: "Answer the macOS question to see your events here.")
            } else {
                switch model.calendarPage {
                case .list: CalendarList(vm: vm, model: model)
                case .event(let key): EventPage(vm: vm, model: model, key: key)
                case .edit(let key):
                    if let d = vm.calendar.detail, d.key == key, d.canEdit {
                        EventForm(model: model, draft: .editing(d), recurring: d.recurring)
                    } else {
                        EventPage(vm: vm, model: model, key: key)
                    }
                case .new:
                    EventForm(
                        model: model, draft: .new(now: Date(ms: clock.ms()), calendarId: nil),
                        recurring: false)
                }
            }
        }
        // The window of days lives as long as the tab: an event page and
        // back keeps it (and the list's place); another tab lets it go.
        .onAppear { model.browseCalendar(nowMs: clock.ms()) }
        // Turned on from the off page: the tab is already here.
        .onChange(of: vm.settings.calendar.enabled) { _, on in
            if on { model.browseCalendar(nowMs: clock.ms()) }
        }
        // Building the list for a new window frees as much as it keeps;
        // without this the footprint sat 5–15 MB above what is in use.
        .onChange(of: vm.calendar.range) { _, _ in
            PanelState.releaseFreedMemory(after: PanelState.releaseDelay, stillClosed: { true })
        }
        .onDisappear { model.endCalendarBrowse() }
    }
}

// MARK: - List

private struct CalendarList: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.isSnapshot) private var snapshot

    /// The days whose section is on screen in the list, for the strip
    /// only: the list itself does not redraw as they change.
    @StateObject private var lit = LitDays()
    /// The grouped days, worked out again only when the events or the
    /// day change (not on every redraw of a scroll).
    @State private var cache = DaysCache()
    /// The list's height and its sections' frames, as last laid out. Not
    /// state: they change on every frame of a scroll; `shown` is what
    /// changes the view.
    @State private var geometry = ListGeometry()
    /// The day at the top of the list.
    @State private var top: Int?
    /// Where the list was placed; moving off it means the user scrolled,
    /// and only then does nearing an end read further.
    @State private var placedAt: Int?
    @State private var scrolled = false
    /// Today, asked for after the window slid away from it: scrolled to
    /// once its days come.
    @State private var pendingJump: Int?
    private static let space = CalendarListSpace.name

    /// The tab's own window has come (until then the list is the upcoming
    /// events only, which leaves out today's that ended).
    private var loaded: Bool { snapshot || vm.calendar.range != nil || model.app?.calendarEditor == nil }

    var body: some View {
        EverySecond(interval: 30) { now in
            let today = CalendarText.dayStart(now)
            let shownWindow = vm.calendar.range.map { CalendarWindow(fromMs: $0.fromMs, toMs: $0.toMs) }
            let all = cache.days(CalendarText.listed(vm.calendar, nowMs: now), window: shownWindow, nowMs: now)
            // A still image cannot scroll: it starts at today.
            let days = snapshot ? all.filter { $0.startMs >= today } : all
            list(days, now: now, today: today)
                .onAppear { place(today) }
                .onChange(of: loaded) { _, _ in place(today) }
        }
        // ↑ ↓ moved to a day off screen: bring it to the top.
        .onChange(of: model.listSelection) { _, id in
            guard model.tab == .calendar, let d = id.flatMap(CalendarText.row)?.day, !lit.shown.contains(d) else { return }
            withAnimation(NMotion.base) { top = d }
        }
        .onChange(of: top) { _, t in
            guard let t else { return }
            model.calendarTopDay = t
            if t != placedAt { scrolled = true }
            // Days on screen that did not match it may now (`readFurther`).
            moved { _ in }
        }
    }

    /// Where the list starts, once the window has come: where it was (back
    /// from an event page), else today.
    private func place(_ today: Int) {
        guard top == nil, loaded else { return }
        let target = model.calendarTopDay ?? today
        placedAt = target
        model.calendarTopDay = target
        top = target
    }

    private func jump(to id: Int) {
        withAnimation(NMotion.base) { top = id }
    }

    @ViewBuilder private func list(_ days: [CalendarText.Day], now: Int, today: Int) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.s) {
                // On the left, where the strip starts: back to today from
                // however far it scrolled.
                TextPill(title: "Today", height: NControl.small) {
                    // As on opening: today at the top and at the strip's left.
                    placedAt = today
                    scrolled = false
                    if days.contains(where: { $0.id == today }) {
                        jump(to: today)
                    } else {
                        // The window slid past it: read around today again.
                        pendingJump = today
                        model.recenterCalendar(nowMs: now)
                    }
                }
                .fixedSize()
                .help("Back to today")
                // Opens with today at its left edge; after the user scrolls,
                // it follows the list as little as it can.
                DateStrip(
                    days: days, litDays: lit, fallback: placedAt ?? today, today: today, lead: scrolled ? nil : placedAt,
                    model: model, select: jump)
                if let notice = model.calendarNotice {
                    Label {
                        Text(verbatim: notice)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                    }
                    .nfont(.caption).foregroundStyle(NT.text2)
                    .fixedSize()
                    .accessibilityAddTraits(.updatesFrequently)
                }
                Spacer(minLength: 4)
                TextPill(title: "New event", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                    // A click: the form may take the keyboard.
                    model.requestKeyboard(true)
                    model.calendarPage = .new
                }
                .fixedSize()
                .help("Add an event to your calendar")
            }
            .padding(.horizontal, NSpace.xs)
            NotchScroll {
                LazyVStack(alignment: .leading, spacing: NSpace.xxs) {
                    if loading(back: true) { LoadingRow(label: "Loading more days") }
                    ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                        DaySection(day: day, first: i == 0, now: now, loaded: loaded, selected: model.listSelection, model: model)
                            .equatable()
                            .id(day.id)
                            .background(FrameReporter(id: day.id, report: moved))
                    }
                    if loading(back: false) { LoadingRow(label: "Loading more days") }
                    if vm.calendar.range?.truncated == true {
                        TextPill(title: "More in Calendar", height: NControl.small) {
                            model.app?.calendarEditor?.showInCalendar(startMs: days.last?.startMs ?? now)
                        }
                        .padding(.horizontal, NSpace.xs).padding(.vertical, NSpace.s)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $top, anchor: .top)
            .coordinateSpace(name: Self.space)
            .background(
                GeometryReader { g in
                    Color.clear
                        .onAppear { moved { $0.height = g.size.height } }
                        .onChange(of: g.size.height) { _, h in moved { $0.height = h } }
                }
            )
            .onAppear { geometry.days = days }
            .onChange(of: days) { old, d in
                // Days came above: keep the one that was at the top there,
                // or the list shows the new oldest days and reads again.
                if let a = geometry.anchor, d.first?.id != old.first?.id, d.contains(where: { $0.id == a }) {
                    geometry.anchor = nil
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { top = a }
                }
                moved { $0.days = d }
                if let j = pendingJump, d.contains(where: { $0.id == j }) {
                    pendingJump = nil
                    DispatchQueue.main.async { top = j }
                }
            }
        }
    }

    /// Days asked for that way have not come yet.
    private func loading(back: Bool) -> Bool {
        guard !snapshot, let w = model.calendarWindow, let r = vm.calendar.range else { return false }
        return back ? w.fromMs < r.fromMs : w.toMs > r.toMs
    }

    /// Something in the list moved or changed: work out the days on screen
    /// once this frame is done, however many sections reported.
    private func moved(_ change: (ListGeometry) -> Void) {
        change(geometry)
        guard !geometry.pending else { return }
        geometry.pending = true
        DispatchQueue.main.async {
            geometry.pending = false
            update()
        }
    }

    /// State changes only when the set of days on screen does.
    private func update() {
        let days = geometry.days
        let onScreen = CalendarText.shownDays(days.map(\.id), frames: geometry.frames, height: geometry.height)
        if onScreen != lit.shown { lit.shown = onScreen }
        model.calendarLit = onScreen
        reachFurther(onScreen, days: days)
    }

    /// Days near an end are on screen after the user scrolled: read two
    /// more weeks that way, once the window asked for last has come. The
    /// first read goes at once; one right after another waits out the
    /// rest of `spacing`, so a long fling does not read back to back.
    private func reachFurther(_ onScreen: [Int], days: [CalendarText.Day]) {
        geometry.readWork?.cancel()
        guard scrolled, !snapshot, let w = model.calendarWindow, let r = vm.calendar.range,
            r.fromMs == w.fromMs, r.toMs == w.toMs,
            let end = CalendarText.readFurther(onScreen, ids: days.map(\.id), lastFrom: geometry.readFrom, top: top)
        else { return }
        let geometry = geometry
        let work = DispatchWorkItem { [model] in
            guard model.calendarWindow == w else { return }
            geometry.lastRead = Date()
            geometry.readFrom = onScreen.first
            // Days added above must not move what the user is looking at.
            geometry.anchor = end == .start ? onScreen.first : nil
            model.extendCalendar(back: end == .start)
        }
        geometry.readWork = work
        let wait = CalendarText.readDelay(sinceLast: geometry.lastRead.map { Date().timeIntervalSince($0) })
        if wait == 0 { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work) }
    }
}

/// One day of the list. Equatable, so a scroll that only changes which
/// days are lit, or the day at the top, does not rebuild it.
private struct DaySection: View, Equatable {
    let day: CalendarText.Day
    let first: Bool
    let now: Int
    let loaded: Bool
    /// The event ↑ ↓ are on.
    let selected: String?
    let model: PanelState

    static func == (a: Self, b: Self) -> Bool {
        a.day == b.day && a.first == b.first && a.now == b.now && a.loaded == b.loaded && a.selected == b.selected
            && a.model === b.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            if !first { Hairline().padding(.horizontal, NSpace.xs).padding(.vertical, NSpace.xs) }
            Text(verbatim: day.title).nfont(.caption).foregroundStyle(NT.text3)
                .padding(.horizontal, NSpace.xs).padding(.top, first ? 4 : 0)
                .accessibilityAddTraits(.isHeader)
            if day.events.isEmpty {
                Text(verbatim: loaded ? "Nothing today" : "\u{2026}")
                    .nfont(.body).foregroundStyle(NT.text3)
                    .padding(.horizontal, NSpace.s).frame(minHeight: 30, alignment: .leading)
            }
            ForEach(day.events, id: \.key) { e in
                EventRow(event: e, nowMs: now) { model.calendarPage = .event(e.key) }
                    .keySelected(selected == CalendarText.rowID(day: day.id, key: e.key), inset: 0)
            }
        }
    }
}

/// Each section says where it is whenever that changes. Not a preference:
/// after the list jumps to today (`scrollPosition`) none was delivered, so
/// only today was lit until a scroll.
private struct FrameReporter: View {
    let id: Int
    let report: ((ListGeometry) -> Void) -> Void

    var body: some View {
        GeometryReader { g in
            let frame = g.frame(in: .named(CalendarListSpace.name))
            Color.clear
                .onAppear { report { $0.frames[id] = frame } }
                .onChange(of: frame) { _, f in report { $0.frames[id] = f } }
                // A lazy stack lets go of sections far off screen.
                .onDisappear { report { $0.frames[id] = nil } }
        }
    }
}

private enum CalendarListSpace { static let name = "calendar-list" }

/// The days on screen, apart from the list's own state.
private final class LitDays: ObservableObject {
    @Published var shown: [Int] = []
}

/// The list's days for the events last seen, kept across redraws.
private final class DaysCache {
    private var events: [CalendarEvent] = []
    private var today = 0
    private var window: CalendarWindow?
    private var result: [CalendarText.Day]?

    func days(_ events: [CalendarEvent], window: CalendarWindow?, nowMs: Int) -> [CalendarText.Day] {
        let today = CalendarText.dayStart(nowMs)
        if let result, today == self.today, window == self.window, events == self.events { return result }
        let days = CalendarText.withToday(CalendarText.days(events, nowMs: nowMs), nowMs: nowMs, window: window)
        self.events = events
        self.today = today
        self.window = window
        result = days
        return days
    }
}

/// Where the Calendar list's sections are, kept across renders without
/// causing any: they change on every frame of a scroll.
private final class ListGeometry {
    var days: [CalendarText.Day] = []
    var frames: [Int: CGRect] = [:]
    var height: CGFloat = 0
    /// An update is already queued for this frame.
    var pending = false
    /// The next read, while it waits out the spacing.
    var readWork: DispatchWorkItem?
    /// When the last read went out.
    var lastRead: Date?
    /// The first day on screen when it went out.
    var readFrom: Int?
    /// The day to keep at the top when days arrive above it.
    var anchor: Int?
}

/// A circle per day with events, and today always, marked with a ring;
/// one pill behind the days on screen in the list below slides as
/// the list scrolls. A click scrolls the list to that day. Scrolls
/// sideways, and a sideways swipe over it scrolls it instead of changing
/// tab.
private struct DateStrip: View {
    let days: [CalendarText.Day]
    @ObservedObject var litDays: LitDays
    /// Lit until the list has reported: the day it was placed on.
    let fallback: Int
    let today: Int
    /// The day kept at the left edge while the list is where it opened
    /// (today); nil once the user has scrolled.
    let lead: Int?
    let model: PanelState
    let select: (Int) -> Void

    static let gap: CGFloat = 4
    private static var motion: Animation? { NMotion.base }

    private var lit: Set<Int> { Set(litDays.shown.isEmpty ? [fallback] : litDays.shown) }

    /// The first and last lit circle.
    private var litSpan: ClosedRange<Int>? {
        guard let a = days.firstIndex(where: { lit.contains($0.id) }),
            let b = days.lastIndex(where: { lit.contains($0.id) })
        else { return nil }
        return a...b
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) { circles }
                .background(StripFrameReporter(model: model))
                .onAppear { align(proxy) }
                .onChange(of: lead) { _, _ in align(proxy) }
                // Past days arriving push the circles right: put the lead
                // back at the edge, or keep the lit ones in view.
                .onChange(of: days.map(\.id)) { _, _ in align(proxy) }
                .onChange(of: litSpan) { _, _ in
                    if lead == nil { reveal(proxy, animated: true) }
                }
        }
    }

    private var circles: some View {
        let pitch = DateCircle.size + Self.gap
        let span = litSpan
        // Not lazy: a LazyHStack takes all the height offered, which made
        // the strip tall and the pill square, and saved no measurable time
        // (the circles are Equatable, so a scroll redraws only lit ones).
        // The strip is drawn twice: plain, then lit (accent behind) masked
        // by the pill, so as the pill slides each circle's colours flip
        // exactly under its edge instead of cross-fading (which blurred).
        return row(lit: false)
            .overlay(alignment: .leading) {
                if let span {
                    row(lit: true)
                        .background(NT.accent)
                        .mask(alignment: .leading) {
                            Capsule()
                                .frame(width: CGFloat(span.count) * pitch - Self.gap, height: DateCircle.size)
                                .offset(x: CGFloat(span.lowerBound) * pitch)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // Keyed on the days, not their places: past days arriving move
            // every index, and the pill must not slide for that.
            .animation(Self.motion, value: lit)
            .padding(.vertical, NSpace.xxs)
    }

    private func row(lit: Bool) -> some View {
        HStack(spacing: Self.gap) {
            ForEach(days) { day in
                DateCircle(day: day, lit: lit, today: day.id == today) { select(day.id) }
                    .equatable()
                    .id(lit ? -day.id - 1 : day.id)  // scrollTo must find only the plain row
            }
        }
    }

    /// The lead day at the left edge (after this layout, so it counts
    /// circles that just arrived); without one, the lit ones in view.
    private func align(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            if let lead, days.contains(where: { $0.id == lead }) {
                proxy.scrollTo(lead, anchor: .leading)
            } else {
                reveal(proxy, animated: false)
            }
        }
    }

    /// Brings the first lit circle into view, as little as needed, so the
    /// strip does not jump while the list scrolls.
    private func reveal(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let span = litSpan else { return }
        let id = days[span.lowerBound].id
        if animated {
            withAnimation(Self.motion) { proxy.scrollTo(id) }
        } else {
            proxy.scrollTo(id)
        }
    }
}

/// Equatable without its action, so a scroll redraws only the circles
/// whose lit state changes.
private struct DateCircle: View, Equatable {
    let day: CalendarText.Day
    let lit: Bool
    var today = false
    let action: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.day == b.day && a.lit == b.lit && a.today == b.today }

    static let size: CGFloat = 30

    var body: some View {
        let label = CalendarText.circleLabel(dayStartMs: day.startMs)
        Button(action: action) {
            VStack(spacing: -1) {
                Text(verbatim: label.weekday).nfont(.badge)
                Text(verbatim: label.day).nfont(.emphasis).monospacedDigit()
            }
            .foregroundStyle(lit ? NT.onAccent : today ? NT.accentText : NT.text2)
            .frame(width: Self.size, height: Self.size)
            // The lit ones sit on the strip's sliding pill; today keeps a
            // ring either way, so it can be found while scrolling.
            .background(Circle().fill(NB.tile).opacity(lit ? 0 : 1))
            .overlay(
                Circle().strokeBorder(lit ? NT.onAccent.opacity(0.55) : NT.accentText, lineWidth: 1.5)
                    .opacity(today ? 1 : 0)
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(day.title)
        .accessibilityLabel(Text(verbatim: day.title))
        .accessibilityAddTraits(lit ? .isSelected : [])
        .accessibilityHint(Text(verbatim: "Shows this day's events"))
    }
}

/// Tells the panel where the date strip is while it scrolls sideways, so
/// a sideways swipe there scrolls it instead of changing tab.
private struct StripFrameReporter: View {
    let model: PanelState

    var body: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            Color.clear
                .onAppear { model.calendarStripFrame = frame }
                .onChange(of: frame) { _, f in model.calendarStripFrame = f }
                .onDisappear { model.calendarStripFrame = .null }
        }
    }
}

private struct EventRow: View {
    let event: CalendarEvent
    let nowMs: Int
    let open: () -> Void

    var body: some View {
        let ended = event.endMs <= nowMs
        let running = event.startMs <= nowMs && !ended
        let times = event.allDay ? "All day" : CalendarText.timeRange(startMs: event.startMs, endMs: event.endMs)
        Button(action: open) {
            HStack(spacing: NSpace.m) {
                Capsule().fill(event.color.map(NT.color) ?? NT.text3)
                    .frame(width: 3, height: 26)
                    .accessibilityHidden(true)
                Text(verbatim: times)
                    .nfont(.body).monospacedDigit()
                    .foregroundStyle(running && !event.allDay ? NT.accentText : ended ? NT.text3 : NT.text2)
                    .lineLimit(1)
                    // 24-hour times fit 112 pt; 12-hour ones take what they need.
                    .fixedSize()
                    .frame(minWidth: 112, alignment: .leading)
                VStack(alignment: .leading, spacing: NSpace.xxs) {
                    VText(event.title).nfont(.emphasis).foregroundStyle(ended ? NT.text2 : NT.text1).lineLimit(1)
                    let place = CalendarText.place(event)
                    if !place.isEmpty {
                        VText(place).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if ended || running && event.allDay {
                    EmptyView()
                } else if running {
                    Text(verbatim: "Now").nfont(.captionStrong).foregroundStyle(NT.accentText)
                } else {
                    Text(verbatim: Format.startsIn(startMs: event.startMs, nowMs: nowMs))
                        .nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1).fixedSize()
                }
                Chevron()
            }
            .padding(.horizontal, NSpace.s)
            .frame(minHeight: 34)
            .contentShape(Rectangle())
            .rowHover(inset: 0)
        }
        .buttonStyle(.plain)
        .help("Show this event")
        .accessibilityLabel(
            Text(
                verbatim: [
                    event.title, times,
                    CalendarText.place(event),
                    ended ? "ended" : running ? "now" : "starts \(Format.startsIn(startMs: event.startMs, nowMs: nowMs))",
                ].filter { !$0.isEmpty }.joined(separator: ", ")
            )
        )
        .accessibilityHint(Text(verbatim: "Opens the event"))
    }
}

// MARK: - One event

private struct EventPage: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    let key: String

    @Environment(\.clock) private var clock
    @State private var error: String?
    @State private var busy = false
    @State private var copied = false

    /// The core's full detail once it has come; the list's line until then.
    private var detail: EventDetail? { vm.calendar.detail.flatMap { $0.key == key ? $0 : nil } }
    private var listed: CalendarEvent? {
        vm.calendar.events.first { $0.key == key } ?? vm.calendar.range?.events.first { $0.key == key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            header
            if let error {
                WarningText(text: error).nfont(.caption).padding(.horizontal, NSpace.xs)
            }
            if let d = detail {
                NotchScroll { fields(d) }
            } else if let e = listed {
                NotchScroll {
                    fields(
                        EventDetail(
                            id: e.id, title: e.title, startMs: e.startMs, endMs: e.endMs, calendar: e.calendar,
                            color: e.color, location: e.location, notes: "", notesTruncated: false, url: "",
                            organizer: "", attendees: [], attendeesMore: 0, recurring: false, canEdit: false))
                }
            } else {
                EmptyState(
                    symbol: "calendar.badge.minus", title: "This event is not listed any more",
                    hint: "It was deleted or moved, or it has ended.")
            }
        }
        .onAppear(perform: request)
        .onChange(of: key) { _, _ in
            copied = false
            error = nil
            request()
        }
    }

    private func request() {
        guard detail == nil, let e = listed else { return }
        model.app?.calendarEditor?.open(id: e.id, startMs: e.startMs)
    }

    private func back() {
        model.calendarPage = .list
        model.app?.calendarEditor?.close()
    }

    private var header: some View {
        HStack(spacing: NSpace.s) {
            BackButton(action: back)
            VText(detail?.title ?? listed?.title ?? "Event")
                .nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let d = detail {
                if d.canEdit {
                    TextPill(title: "Edit", height: NControl.small) {
                        model.requestKeyboard(true)
                        model.calendarPage = .edit(key)
                    }
                    .help("Change the title, time or place")
                    ConfirmPill(
                        title: "Delete", question: d.recurring ? "Delete this one?" : "Delete event?",
                        help: d.recurring ? "Delete this occurrence; the others stay" : "Delete it from your calendar",
                        enabled: !busy, height: NControl.small, action: { delete(d) })
                } else {
                    TextPill(title: "Open Calendar", height: NControl.small) {
                        model.app?.calendarEditor?.showInCalendar(startMs: d.startMs)
                    }
                    .help("An event with guests, or in a calendar that cannot be changed here")
                }
            }
        }
        .padding(.leading, -6)
        .padding(.trailing, NSpace.xs)
    }

    private func delete(_ d: EventDetail) {
        guard let editor = model.app?.calendarEditor else { return }
        busy = true
        error = nil
        editor.delete(id: d.id, startMs: d.startMs) { result in
            busy = false
            switch result {
            case .done:
                model.calendarPage = .list
                model.showCalendarNotice("Deleted")
                editor.close()
            case .failed(let why): error = why
            }
        }
    }

    @ViewBuilder private func fields(_ d: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            field("When") {
                VText(
                    CalendarText.when(
                        startMs: d.startMs, endMs: d.endMs, nowMs: clock.ms(),
                        allDay: listed?.allDay ?? false)
                )
                .nfont(.body).foregroundStyle(NT.text1)
                if d.recurring {
                    Text(verbatim: CalendarText.repeatsNote)
                        .nfont(.caption).foregroundStyle(NT.text3)
                }
                if !d.canEdit && !d.attendees.isEmpty {
                    Text(verbatim: "Has guests: change it in Calendar, which tells them.")
                        .nfont(.caption).foregroundStyle(NT.text3)
                }
            }
            if !d.calendar.isEmpty {
                field("Calendar") {
                    HStack(spacing: NSpace.xs) {
                        if let hex = d.color {
                            Circle().fill(NT.color(hex)).frame(width: 7, height: 7).accessibilityHidden(true)
                        }
                        VText(d.calendar).nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                    }
                }
            }
            if !d.location.isEmpty {
                field("Where") { VText(d.location).nfont(.body).foregroundStyle(NT.text1).lineLimit(2) }
            }
            if !d.url.isEmpty {
                field("Link") {
                    HStack(spacing: NSpace.s) {
                        Text(verbatim: d.url).nfont(.body).foregroundStyle(NT.text2)
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        TextPill(title: copied ? "Copied" : "Copy", height: 20) {
                            model.app?.copyText(d.url)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                        }
                        .frame(minWidth: 60, alignment: .leading)
                        .help("Copy the link. LiteNotch does not open links from invitations.")
                    }
                }
            }
            // Only when the organizer is not already one of the guests,
            // where their label says so.
            if !d.organizer.isEmpty && !d.attendees.isEmpty && !d.attendees.contains(where: { $0.name == d.organizer }) {
                field("Organizer") { VText(d.organizer).nfont(.body).foregroundStyle(NT.text1).lineLimit(1) }
            }
            if !d.attendees.isEmpty {
                field(d.attendees.count + d.attendeesMore == 1 ? "Guest" : "Guests") {
                    // Two to a row; plain stacks so the label lines up with
                    // the first row's text.
                    ForEach(Array(stride(from: 0, to: d.attendees.count, by: 2)), id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                            AttendeeLabel(attendee: d.attendees[i], organizer: d.organizer).frame(maxWidth: .infinity, alignment: .leading)
                            Group {
                                if i + 1 < d.attendees.count {
                                    AttendeeLabel(attendee: d.attendees[i + 1], organizer: d.organizer)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if d.attendeesMore > 0 {
                        Text(verbatim: "and \(d.attendeesMore) more").nfont(.caption).foregroundStyle(NT.text3)
                    }
                }
            }
            if !d.notes.isEmpty {
                field("Notes") {
                    Text(verbatim: d.notes).nfont(.body).foregroundStyle(NT.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if d.notesTruncated {
                        Text(verbatim: "The rest is in Calendar.").nfont(.caption).foregroundStyle(NT.text3)
                    }
                }
            }
        }
        .padding(.horizontal, NSpace.xs)
        .padding(.bottom, NSpace.xs)
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
            Text(verbatim: label).nfont(.caption).foregroundStyle(NT.text3)
                .frame(width: 62, alignment: .leading)
            VStack(alignment: .leading, spacing: NSpace.xxs) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AttendeeLabel: View {
    let attendee: Attendee
    var organizer = ""

    var body: some View {
        let (symbol, tint, said) = CalendarText.status(attendee.status)
        let name = CalendarText.guestName(attendee, organizer: organizer)
        HStack(spacing: NSpace.xs) {
            Image(systemName: symbol).glyph(NGlyph.tiny).foregroundStyle(tint).frame(width: 12)
            VText(name).nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(name), \(said)"))
        .help("\(name): \(said)")
    }
}

// MARK: - Form

private struct EventForm: View {
    @ObservedObject var model: PanelState
    let recurring: Bool

    @Environment(\.isSnapshot) private var snapshot
    @State private var draft: EventDraft
    @State private var choices: [CalendarChoice] = []
    @State private var choicesLoaded = false
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focus: Field?

    private enum Field { case title, location, url, notes }

    init(model: PanelState, draft: EventDraft, recurring: Bool) {
        self.model = model
        self.recurring = recurring
        _draft = State(initialValue: draft)
    }

    private var canSave: Bool { !busy && blocked == nil }

    /// Why Save cannot be clicked, or nil when it can.
    private var blocked: String? {
        if let p = draft.problem { return p }
        return draft.isNew || draft.isChanged ? nil : "No changes yet"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.s) {
                BackButton(label: "Cancel", action: cancel)
                Text(verbatim: draft.isNew ? "New event" : "Edit event").nfont(.title).foregroundStyle(NT.text1)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                // A failed save, else why Save cannot be clicked yet.
                if let error, !busy {
                    WarningText(text: error).nfont(.caption).lineLimit(2)
                } else if let why = blocked, !busy {
                    Text(verbatim: why).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                }
                TextPill(
                    title: draft.isNew ? "Add" : "Save",
                    tint: canSave ? NT.onAccent : NT.text2,
                    background: canSave ? NT.accent : NT.accent.opacity(0.22),
                    height: NControl.small, weight: .semibold, loading: busy, action: save
                )
                .disabled(!canSave)
                .help(blocked ?? (draft.isNew ? "Add it to your calendar" : "Save the changes"))
            }
            .padding(.leading, -6)
            .padding(.trailing, NSpace.xs)
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.s) {
                    row("Title") { text($draft.title, "Event title", .title) }
                    row("Starts") {
                        date(
                            Binding(get: { draft.start }, set: { draft.moveStart(to: $0) }), label: "Starts")
                    }
                    row("Ends") {
                        date($draft.end, label: "Ends")
                        Text(verbatim: CalendarText.length(startMs: draft.start.ms, endMs: draft.end.ms))
                            .nfont(.caption).foregroundStyle(NT.text3)
                    }
                    if draft.isNew {
                        row("Calendar") { calendarMenu }
                    }
                    row("Where") { text($draft.location, "Location (optional)", .location) }
                    row("Link") { text($draft.url, "Video call or web page (optional)", .url) }
                    notesRow
                    if recurring {
                        Text(verbatim: CalendarText.repeatsNote)
                            .nfont(.caption).foregroundStyle(NT.text3)
                    }
                    // EventKit cannot invite anyone, and changing a meeting
                    // with guests belongs to Calendar, which tells them.
                    Text(verbatim: draft.isNew ? CalendarText.guestsNote : CalendarText.guestsNoteEdit)
                        .nfont(.caption).foregroundStyle(NT.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, NSpace.xs)
                .padding(.bottom, NSpace.xs)
            }
        }
        .onAppear {
            // The keyboard only after a click (New event, Edit, a field):
            // never because the panel opened on this page by hovering.
            if draft.isNew { loadCalendars() }
            if draft.isNew && model.keyboardRequested { DispatchQueue.main.async { focus = .title } }
        }
        .onDisappear { model.requestKeyboard(false) }
        .onExitCommand(perform: cancel)
    }

    private func loadCalendars() {
        guard let editor = model.app?.calendarEditor else { return }
        editor.calendars { list, fallback in
            choices = list
            choicesLoaded = true
            if draft.calendarId == nil || !list.contains(where: { $0.id == draft.calendarId }) {
                draft.calendarId = fallback
            }
        }
    }

    private func cancel() {
        guard let o = draft.original else {
            model.calendarPage = .list
            return
        }
        model.calendarPage = .event("\(o.startMs)-\(o.id)")
    }

    private func save() {
        guard canSave, let editor = model.app?.calendarEditor else { return }
        busy = true
        error = nil
        let original = draft.original
        editor.save(draft) { result in
            busy = false
            switch result {
            case .done(let start):
                if let o = original {
                    let at = start ?? o.startMs
                    model.calendarPage = .event("\(at)-\(o.id)")
                    editor.open(id: o.id, startMs: at)
                    model.showCalendarNotice("Saved")
                } else {
                    model.calendarPage = .list
                    model.showCalendarNotice("Added")
                }
            case .failed(let why):
                error = why
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: label).nfont(.caption).foregroundStyle(NT.text3)
                .frame(width: 62, alignment: .leading)
            HStack(spacing: NSpace.m) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func box<C: View>(_ content: C) -> some View {
        content
            .padding(.horizontal, NSpace.s)
            .frame(height: NControl.regular)
            .tileBackground(squircle(NB.radiusButton))
    }

    /// Several lines; Return starts a new one (Save is the button).
    @ViewBuilder private var notesRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
            Text(verbatim: "Notes").nfont(.caption).foregroundStyle(NT.text3)
                .frame(width: 62, alignment: .leading)
            Group {
                if !draft.notesEditable {
                    Text(verbatim: "Longer than shown here: change the notes in Calendar.")
                        .nfont(.caption).foregroundStyle(NT.text3)
                } else if snapshot {
                    VText(draft.notes.isEmpty ? "Agenda, details (optional)" : draft.notes)
                        .nfont(.body).foregroundStyle(draft.notes.isEmpty ? NT.text3 : NT.text1)
                        .lineLimit(1...5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, NSpace.s).padding(.vertical, NSpace.xs)
                        .tileBackground(squircle(NB.radiusButton))
                } else {
                    TextField(
                        "", text: $draft.notes,
                        prompt: Text(verbatim: "Agenda, details (optional)").foregroundColor(NT.text3), axis: .vertical
                    )
                    .lineLimit(2...5)
                    .textFieldStyle(.plain)
                    .font(NType.body.font)
                    .foregroundStyle(NT.text1)
                    .focused($focus, equals: .notes)
                    .simultaneousGesture(TapGesture().onEnded { model.requestKeyboard(true) })
                    .accessibilityLabel(Text(verbatim: "Notes"))
                    .padding(.horizontal, NSpace.s).padding(.vertical, NSpace.xs)
                    .tileBackground(squircle(NB.radiusButton))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func text(_ value: Binding<String>, _ prompt: String, _ field: Field) -> some View {
        if snapshot {
            box(
                VText(value.wrappedValue.isEmpty ? prompt : value.wrappedValue)
                    .nfont(.body).foregroundStyle(value.wrappedValue.isEmpty ? NT.text3 : NT.text1).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading))
        } else {
            box(
                TextField("", text: value, prompt: Text(verbatim: prompt).foregroundColor(NT.text3))
                    .textFieldStyle(.plain)
                    .font(NType.body.font)
                    .foregroundStyle(NT.text1)
                    .focused($focus, equals: field)
                    .onSubmit(save)
                    .simultaneousGesture(TapGesture().onEnded { model.requestKeyboard(true) })
                    .accessibilityLabel(Text(verbatim: prompt)))
        }
    }

    @ViewBuilder private func date(_ value: Binding<Date>, label: String) -> some View {
        if snapshot {
            box(
                Text(verbatim: CalendarText.fieldDate(value.wrappedValue))
                    .nfont(.body).monospacedDigit().foregroundStyle(NT.text1))
        } else {
            DatePicker("", selection: value, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .datePickerStyle(.stepperField)
                .font(NType.body.font)
                .fixedSize()
                .accessibilityLabel(Text(verbatim: label))
        }
    }

    @ViewBuilder private var calendarMenu: some View {
        let chosen = choices.first { $0.id == draft.calendarId }
        if choices.isEmpty {
            let editor = model.app?.calendarEditor != nil
            box(
                Text(
                    verbatim: !editor ? "Default calendar" : (choicesLoaded ? "No calendar takes new events" : "Loading\u{2026}")
                )
                .nfont(.body).foregroundStyle(NT.text3))
        } else {
            Menu {
                ForEach(choices) { c in
                    Button(c.title) { draft.calendarId = c.id }
                }
            } label: {
                box(
                    HStack(spacing: NSpace.xs) {
                        if let hex = chosen?.color {
                            Circle().fill(NT.color(hex)).frame(width: 7, height: 7)
                        }
                        Text(verbatim: chosen?.title ?? "Choose").nfont(.body).foregroundStyle(NT.text1)
                        Image(systemName: "chevron.up.chevron.down").glyph(NGlyph.tiny).foregroundStyle(NT.text3)
                    })
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: "Calendar"))
        }
    }
}

// MARK: - Text

extension CalendarText {
    /// What the list shows: the tab's window once it has come, else the
    /// upcoming events the core already has.
    public static func listed(_ c: CalendarView, nowMs: Int) -> [CalendarEvent] {
        c.range?.events ?? c.upcoming(nowMs: nowMs)
    }

    /// The days with today among them, empty if it has no events, so the
    /// strip and the list always have a today to show and go back to.
    /// Not when the window shown has slid away from today: an empty today
    /// at its end would say there is nothing today.
    static func withToday(
        _ days: [Day], nowMs: Int, window: CalendarWindow? = nil, calendar: Calendar = .current
    ) -> [Day] {
        let today = dayStart(nowMs, calendar: calendar)
        if let window, !window.contains(today) { return days }
        guard !days.contains(where: { $0.startMs == today }) else { return days }
        var out = days
        let i = out.firstIndex { $0.startMs > today } ?? out.count
        out.insert(Day(startMs: today, title: "Today", events: []), at: i)
        return out
    }

    /// A drawn row's id for ↑ ↓: an event over several days has a row on each,
    /// and one id per event lit every one of them.
    static func rowID(day: Int, key: String) -> String { "\(day)/\(key)" }
    /// The day and the event of a row id.
    static func row(_ id: String) -> (day: Int, key: String)? {
        guard let slash = id.firstIndex(of: "/"), let day = Int(id[..<slash]) else { return nil }
        return (day, String(id[id.index(after: slash)...]))
    }
    /// Every drawn row, in list order.
    static func rowIDs(_ days: [Day]) -> [String] {
        days.flatMap { d in d.events.map { rowID(day: d.id, key: $0.key) } }
    }

    /// Local midnight that starts the day of `ms`.
    static func dayStart(_ ms: Int, calendar: Calendar = .current) -> Int {
        calendar.startOfDay(for: Date(ms: ms)).ms
    }

    /// One day of the list.
    public struct Day: Equatable, Identifiable {
        /// Local midnight that starts the day; also its id.
        public var startMs: Int
        public var title: String
        public var events: [CalendarEvent]
        public var id: Int { startMs }
    }

    /// The most days one event is listed on (the tab's window is at most
    /// 56 days, the core keeps 120).
    static let maxSpread = 120

    /// The events under every day they cover, from the day they start to
    /// the day they end (an end at midnight does not count that day), in
    /// the order given; an exam from 30 Nov to 11 Dec is under each of
    /// those days. Days without events are left out.
    public static func days(
        _ events: [CalendarEvent], nowMs: Int, calendar: Calendar = .current, locale: Locale = .current
    ) -> [Day] {
        let today = calendar.startOfDay(for: Date(ms: nowMs))
        var byDay: [Int: [CalendarEvent]] = [:]
        for e in events {
            var day = calendar.startOfDay(for: Date(ms: e.startMs))
            for _ in 0..<maxSpread {
                byDay[day.ms, default: []].append(e)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next.ms < e.endMs else { break }
                day = next
            }
        }
        return byDay.keys.sorted().map { ms in
            Day(startMs: ms, title: title(Date(ms: ms), today: today, calendar: calendar, locale: locale), events: byDay[ms] ?? [])
        }
    }

    /// `Today`, `Yesterday`, `Tomorrow`, else `Monday 16 Nov` (with the
    /// year when it is not this one).
    static func title(_ day: Date, today: Date, calendar: Calendar, locale: Locale) -> String {
        switch calendar.dateComponents([.day], from: today, to: day).day ?? 0 {
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .weekday(.wide).day().month(.abbreviated)
            return day.formatted(calendar.isDate(day, equalTo: today, toGranularity: .year) ? style : style.year())
        }
    }

    /// A date circle's two lines: `Fri` over `28`.
    static func circleLabel(
        dayStartMs: Int, calendar: Calendar = .current, locale: Locale = .current
    ) -> (weekday: String, day: String) {
        let d = Date(ms: dayStartMs)
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return (d.formatted(style.weekday(.abbreviated)), d.formatted(style.day()))
    }

    /// How many days from an end of the list the next weeks are read, so
    /// they come while the user still scrolls through loaded days.
    static let readAhead = 7
    /// The least time between two reads further.
    static let spacing: TimeInterval = 0.15

    /// How long a read further waits: none for the first or after a pause,
    /// the rest of `spacing` right after another.
    static func readDelay(sinceLast: TimeInterval?) -> TimeInterval {
        guard let sinceLast else { return 0 }
        return max(0, spacing - sinceLast)
    }

    enum ListEnd { case start, end }

    /// The end to read further toward: near one, and never twice from the
    /// same first day on screen, so only the user scrolling on reads again.
    /// Without that, days arriving above kept reading, older and older,
    /// with nobody scrolling.
    ///
    /// `top` is the day SwiftUI holds at the top. When days arrive above, a
    /// slow Mac draws the new oldest ones for a frame or two before the list
    /// is back in its place; `top` stays right meanwhile, so days on screen
    /// away from it are not where the user scrolled to.
    static func readFurther(_ onScreen: [Int], ids: [Int], lastFrom: Int?, top: Int?) -> ListEnd? {
        guard onScreen.first != lastFrom else { return nil }
        if let top, let first = onScreen.first, let t = ids.firstIndex(of: top), let i = ids.firstIndex(of: first),
            abs(t - i) > 2
        {
            return nil
        }
        return nearEnd(onScreen, ids: ids)
    }

    /// The end of the list the days on screen are within `readAhead` of.
    static func nearEnd(_ onScreen: [Int], ids: [Int]) -> ListEnd? {
        guard let first = onScreen.first, let last = onScreen.last,
            let i = ids.firstIndex(of: first), let j = ids.firstIndex(of: last)
        else { return nil }
        if i < readAhead { return .start }
        if j >= ids.count - readAhead { return .end }
        return nil
    }

    /// The days (in list order) whose section shows in a list `height`
    /// tall, from each section's frame in the list's own coordinates. A
    /// section only peeking in (under 1 pt) does not count; with no frames
    /// yet, nothing does.
    static func shownDays(_ ids: [Int], frames: [Int: CGRect], height: CGFloat) -> [Int] {
        guard height > 0 else { return [] }
        return ids.filter { id in
            guard let f = frames[id] else { return false }
            return f.maxY > 1 && f.minY < height - 1
        }
    }

    /// `10:30 – 11:00`; the end's weekday too when it ends on another day.
    public static func timeRange(
        startMs: Int, endMs: Int, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let style = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let start = Date(ms: startMs)
        let end = Date(ms: endMs)
        if calendar.isDate(start, inSameDayAs: end) || end == calendar.startOfDay(for: end) && endMs - startMs <= 86_400_000 {
            return "\(start.formatted(style)) \u{2013} \(end.formatted(style))"
        }
        let weekday = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated)
        return "\(start.formatted(style)) \u{2013} \(end.formatted(weekday)) \(end.formatted(style))"
    }

    /// `30 min`, `1 h`, `1 h 15 min`, `2 d 3 h`.
    public static func length(startMs: Int, endMs: Int) -> String {
        let minutes = max(0, (endMs - startMs) / 60_000)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 {
            return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min"
        }
        return hours % 24 == 0 ? "\(hours / 24) d" : "\(hours / 24) d \(hours % 24) h"
    }

    /// The event page's "When": the day, the times and how long.
    public static func when(
        startMs: Int, endMs: Int, nowMs: Int, allDay: Bool = false, calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        // The day it starts; one still running counts as today.
        let today = calendar.startOfDay(for: Date(ms: nowMs))
        let own = calendar.startOfDay(for: Date(ms: startMs))
        let day = title(endMs > nowMs ? max(own, today) : own, today: today, calendar: calendar, locale: locale)
        if allDay {
            // Ends at the last second of its last day, or the next midnight.
            let days = max(1, Int((Double(endMs - startMs) / 86_400_000).rounded()))
            return days == 1 ? "\(day), all day" : "\(day), all day \u{b7} \(days) days"
        }
        let range = timeRange(startMs: startMs, endMs: endMs, calendar: calendar, locale: locale)
        return "\(day), \(range) \u{b7} \(length(startMs: startMs, endMs: endMs))"
    }

    /// Said under the event form.
    static let guestsNote = "To invite people, add the event, then open it in Calendar."
    static let guestsNoteEdit = "To invite people, open the event in Calendar."

    /// Said wherever a repeating event can be changed.
    static let repeatsNote = "Repeats. Changes here apply to this occurrence only."

    /// `Sam Lee (organizer)`, `Jordan Park (you)`.
    static func guestName(_ a: Attendee, organizer: String) -> String {
        if a.me { return "\(a.name) (you)" }
        if !organizer.isEmpty && a.name == organizer { return "\(a.name) (organizer)" }
        return a.name
    }

    /// The location, then the calendar.
    public static func place(_ e: CalendarEvent) -> String {
        [e.location, e.calendar].filter { !$0.isEmpty }.joined(separator: " \u{b7} ")
    }

    /// How a snapshot draws a date field.
    static func fieldDate(_ d: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        d.formatted(
            Date.FormatStyle(
                date: .abbreviated, time: .shortened, locale: locale, calendar: calendar,
                timeZone: calendar.timeZone))
    }

    /// Icon, colour and words for an attendee's answer.
    static func status(_ s: AttendeeStatus) -> (String, Color, String) {
        switch s {
        case .accepted: return ("checkmark.circle.fill", NT.allow, "Going")
        case .declined: return ("xmark.circle.fill", NT.deny, "Not going")
        case .tentative: return ("questionmark.circle.fill", NT.warning, "Maybe")
        case .pending, .unknown: return ("circle", NT.text3, "No answer yet")
        }
    }
}

/// The days the Calendar tab has asked for, local midnight to midnight: two
/// weeks back and four ahead at first, then two more weeks either way as
/// the list nears an end, up to 8 weeks in all (the core takes 120 days).
/// Full, it slides: two weeks more that way, two fewer at the other end,
/// so scrolling never stops at a date with more events beyond it. Each
/// read sends the whole window and rebuilds the list, so it is kept small
/// (16 weeks in steps of 4 cost up to 100 % CPU and 130 MB peaks while
/// scrolling through months).
public struct CalendarWindow: Equatable {
    public var fromMs: Int
    public var toMs: Int

    static let back = 14
    static let ahead = 28
    static let step = 14
    static let maxDays = 56

    static func around(nowMs: Int, calendar: Calendar = .current) -> CalendarWindow {
        let today = calendar.startOfDay(for: Date(ms: nowMs))
        return CalendarWindow(
            fromMs: (calendar.date(byAdding: .day, value: -back, to: today) ?? today).ms,
            toMs: (calendar.date(byAdding: .day, value: ahead, to: today) ?? today).ms)
    }

    /// Days covered, by the calendar (a summer-time change keeps it whole).
    func days(calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: Date(ms: fromMs), to: Date(ms: toMs)).day ?? 0
    }

    /// Two more weeks that way, or what is left of the 8; full, the
    /// window slides two weeks that way instead.
    func extended(back: Bool, calendar: Calendar = .current) -> CalendarWindow {
        func add(_ days: Int, to ms: Int) -> Int {
            (calendar.date(byAdding: .day, value: days, to: Date(ms: ms)) ?? Date(ms: ms)).ms
        }
        let room = Self.maxDays - days(calendar: calendar)
        let grow = min(Self.step, max(0, room))
        let slide = Self.step - grow
        var w = self
        if back {
            w.fromMs = add(-Self.step, to: fromMs)
            w.toMs = add(-slide, to: toMs)
        } else {
            w.toMs = add(Self.step, to: toMs)
            w.fromMs = add(slide, to: fromMs)
        }
        return w
    }

    func contains(_ ms: Int) -> Bool { ms >= fromMs && ms < toMs }
}
