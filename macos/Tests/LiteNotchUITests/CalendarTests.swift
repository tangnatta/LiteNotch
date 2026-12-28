import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// A calendar store that answers at once with whatever the test put in it.
private final class FakeCalendar: CalendarSource {
    var access: CalendarAccess
    var grants = true
    var stored: [CalendarEventInput] = []
    var asked = 0
    var reads: [(Date, Date)] = []
    var onChange: (() -> Void)?

    init(access: CalendarAccess) { self.access = access }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        asked += 1
        access = grants ? .granted : .denied
        done(grants)
    }

    func events(from: Date, to: Date, _ done: @escaping ([CalendarEventInput]) -> Void) {
        reads.append((from, to))
        done(stored)
    }

    var details: [String: EventDetailInput] = [:]
    var choices: [CalendarChoice] = [CalendarChoice(id: "work", title: "Work", color: "#1BADF8")]
    var saved: [EventDraft] = []
    var deleted: [String] = []
    var writeResult = CalendarWriteResult.done(startMs: nil)

    func detail(id: String, startMs: Int, _ done: @escaping (EventDetailInput?) -> Void) {
        done(details["\(startMs)-\(id)"])
    }

    func writableCalendars(_ done: @escaping ([CalendarChoice], String?) -> Void) {
        done(choices, choices.first?.id)
    }

    func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) {
        saved.append(draft)
        done(writeResult)
    }

    func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) {
        deleted.append("\(startMs)-\(id)")
        done(writeResult)
    }
}

final class CalendarTests: XCTestCase {
    private let t0 = 1_794_400_000_000

    // MARK: Decoding and commands

    func testTheCalendarFixtureDecodesWithItsEventsAndCountdown() throws {
        let vm = try fixture("calendar")
        XCTAssertTrue(vm.settings.calendar.enabled)
        XCTAssertEqual(vm.settings.calendar.alertMinutes, 5)
        XCTAssertEqual(vm.calendar.events.map(\.title), ["Design review", "1:1 with Sam", "Dentist"])
        XCTAssertEqual(vm.calendar.events[0].color, "#1BADF8")
        XCTAssertEqual(vm.calendar.events[0].location, "Room 3")
        // Inside the reminder time the closed notch counts down to the start.
        XCTAssertEqual(vm.compact.kind, .calendar)
        XCTAssertEqual(vm.compact.endsAtMs, vm.calendar.events[0].startMs)
        XCTAssertGreaterThan(NotchGeometry.wingWidth(for: vm.compact), 0)
        XCTAssertGreaterThan(NotchGeometry.islandWingWidth(for: vm.compact), 0)
    }

    func testTheCalendarIsOffByDefaultAndAViewModelWithoutItStillDecodes() throws {
        let idle = try fixture("idle")
        XCTAssertFalse(idle.settings.calendar.enabled)
        XCTAssertTrue(idle.calendar.events.isEmpty)

        // What a core from before the calendar sends.
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: e.encode(idle)) as? [String: Any])
        old.removeValue(forKey: "calendar")
        var settings = try XCTUnwrap(old["settings"] as? [String: Any])
        settings.removeValue(forKey: "calendar")
        old["settings"] = settings
        let vm = try ViewModel.decode(JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(vm.calendar, .empty)
        XCTAssertEqual(vm.settings.calendar, .default)
    }

    func testCalendarEventsAreSentInTheShapeTheCoreReads() throws {
        let command = ShellCommand.calendarEvents([
            CalendarEventInput(
                id: "e1", title: "Stand-up", startMs: 10, endMs: 20, calendar: "Work",
                color: "#FF3B30", location: "Room 3"),
            CalendarEventInput(id: "e2", title: "Lunch", startMs: 30, endMs: 40),
        ])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(command.encode().utf8)) as? [String: Any])
        XCTAssertEqual(sent["cmd"] as? String, "calendar_events")
        let events = try XCTUnwrap(sent["events"] as? [[String: Any]])
        XCTAssertEqual(
            events[0] as NSDictionary,
            [
                "id": "e1", "title": "Stand-up", "start_ms": 10, "end_ms": 20, "all_day": false,
                "calendar": "Work", "color": "#FF3B30", "location": "Room 3",
            ] as NSDictionary)
        XCTAssertTrue(events[1]["color"] is NSNull)
    }

    func testCalendarSettingsRoundTripInSnakeCase() throws {
        var settings = try fixture("idle").settings
        settings.calendar = CalendarConfig(enabled: true, alertMinutes: 15, alertAtStart: false)
        let sent = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(ShellCommand.setSettings(settings).encode().utf8)) as? [String: Any])
        let calendar = try XCTUnwrap((sent["settings"] as? [String: Any])?["calendar"] as? [String: Any])
        XCTAssertEqual(
            calendar as NSDictionary,
            ["enabled": true, "alert_minutes": 15, "alert_at_start": false] as NSDictionary)
    }

    // MARK: Text

    func testWhenAnEventStartsIsSaidInRoundedUpMinutes() {
        func at(_ secs: Int) -> String { Format.startsIn(startMs: t0 + secs * 1000, nowMs: t0) }
        XCTAssertEqual(at(0), "now")
        XCTAssertEqual(at(-600), "now")
        XCTAssertEqual(at(20), "in 1m")
        XCTAssertEqual(at(240), "in 4m")
        XCTAssertEqual(at(241), "in 5m")
        XCTAssertEqual(at(3600), "in 1h")
        XCTAssertEqual(at(8040), "in 2h 14m")
        XCTAssertEqual(at(27 * 3600), "in 1d 3h")
    }

    func testEventTimesNameTheDayOnlyWhenItIsNotToday() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_GB")
        // 2026-11-12 12:00 UTC, a Thursday. (Hours of two digits: whether 9 is
        // written 09 follows the system's own setting.)
        let now = 1_794_477_600_000 + 2 * 3_600_000
        func time(startHours: Int, minutes: Int) -> String {
            let start = now + startHours * 3_600_000
            return Format.eventTime(
                startMs: start, endMs: start + minutes * 60_000, nowMs: now,
                calendar: utc, locale: locale)
        }
        XCTAssertEqual(time(startHours: 2, minutes: 30), "14:00 \u{2013} 14:30")
        XCTAssertEqual(time(startHours: -1, minutes: 90), "11:00 \u{2013} 12:30", "one that is running")
        XCTAssertEqual(time(startHours: 23, minutes: 60), "Tomorrow 11:00 \u{2013} 12:00")
        XCTAssertEqual(time(startHours: 47, minutes: 60), "Sat 11:00 \u{2013} 12:00")

        let event = CalendarEvent(
            id: "e", title: "Review", startMs: now + 2 * 3_600_000,
            endMs: now + 3 * 3_600_000, location: "Room 3")
        XCTAssertEqual(
            CalendarText.detail(event, nowMs: now, calendar: utc, locale: locale),
            "14:00 \u{2013} 15:00 \u{b7} Room 3")
    }

    func testHomeShowsTheFirstEventThatHasNotEnded() {
        let view = CalendarView(events: [
            CalendarEvent(id: "a", title: "A", startMs: t0, endMs: t0 + 1000),
            CalendarEvent(id: "b", title: "B", startMs: t0 + 2000, endMs: t0 + 3000),
            CalendarEvent(id: "c", title: "C", startMs: t0 + 4000, endMs: t0 + 5000),
        ])
        XCTAssertEqual(view.current(nowMs: t0)?.id, "a")
        XCTAssertEqual(view.later(nowMs: t0), 2)
        // The view model is not re-sent every second; an ended event is skipped here.
        XCTAssertEqual(view.current(nowMs: t0 + 1000)?.id, "b")
        XCTAssertEqual(view.later(nowMs: t0 + 1000), 1)
        XCTAssertNil(view.current(nowMs: t0 + 5000))
        XCTAssertEqual(view.later(nowMs: t0 + 5000), 0)
    }

    // MARK: Observer

    private func drain() {
        // The observer hops to the main queue up to three times per change.
        for _ in 0..<4 {
            let done = expectation(description: "main queue")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { done.fulfill() }
            wait(for: [done], timeout: 2)
        }
    }

    private func make(access: CalendarAccess, enabled: Bool) throws
        -> (AppModel, MockBridge, FakeCalendar, CalendarObserver)
    {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        let source = FakeCalendar(access: access)
        source.stored = [CalendarEventInput(id: "e1", title: "Stand-up", startMs: t0, endMs: t0 + 60_000)]
        let now = Date(timeIntervalSince1970: Double(t0) / 1000)
        let observer = CalendarObserver(model: model, source: source, now: { now }, debounce: 0)
        observer.start()
        try set(model, enabled: enabled)
        return (model, bridge, source, observer)
    }

    private func set(_ model: AppModel, enabled: Bool) throws {
        var vm = try fixture("idle")
        vm.settings.calendar.enabled = enabled
        model.apply(vm)
        drain()
    }

    private func eventLists(_ bridge: MockBridge) -> [[String]] {
        bridge.sentObjects.filter { $0["cmd"] as? String == "calendar_events" }.map {
            (($0["events"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        }
    }

    func testNothingIsAskedOrReadWhileTheCalendarIsOff() throws {
        let (model, bridge, source, observer) = try make(access: .unknown, enabled: false)
        defer { observer.stop() }
        source.onChange?()
        drain()
        XCTAssertEqual(source.asked, 0)
        XCTAssertTrue(source.reads.isEmpty)
        XCTAssertTrue(eventLists(bridge).isEmpty)
        XCTAssertEqual(model.calendarAccess, .unknown)
    }

    func testTurningItOnAsksOnceThenSendsTheNextTwoDays() throws {
        let (model, bridge, source, observer) = try make(access: .unknown, enabled: true)
        defer { observer.stop() }
        XCTAssertEqual(source.asked, 1)
        XCTAssertEqual(model.calendarAccess, .granted)
        XCTAssertEqual(eventLists(bridge), [["e1"]])
        let read = try XCTUnwrap(source.reads.first)
        XCTAssertEqual(read.1.timeIntervalSince(read.0), 48 * 3600)
        XCTAssertEqual(Int(read.0.timeIntervalSince1970 * 1000), t0)
    }

    func testARefusalIsReportedAndNothingIsSentOrAskedAgain() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        let source = FakeCalendar(access: .unknown)
        source.grants = false
        let observer = CalendarObserver(model: model, source: source, now: Date.init, debounce: 0)
        observer.start()
        defer { observer.stop() }
        try set(model, enabled: true)
        XCTAssertEqual(model.calendarAccess, .denied)
        XCTAssertTrue(eventLists(bridge).isEmpty)

        try set(model, enabled: false)
        try set(model, enabled: true)
        XCTAssertEqual(source.asked, 1, "macOS shows its question only once")

        // Allowed later in System Settings: noticed when the panel opens.
        source.access = .granted
        source.stored = [CalendarEventInput(id: "e9", title: "Later", startMs: 1, endMs: 2)]
        model.panelOpened.send()
        drain()
        XCTAssertEqual(model.calendarAccess, .granted)
        XCTAssertEqual(eventLists(bridge), [["e9"]])
    }

    func testAChangedCalendarIsSentAgainAndAnUnchangedOneIsNot() throws {
        // The observer holds the model weakly, as the app delegate owns both.
        let (model, bridge, source, observer) = try make(access: .granted, enabled: true)
        defer {
            observer.stop()
            _ = model
        }
        XCTAssertEqual(eventLists(bridge), [["e1"]])

        source.onChange?()
        drain()
        XCTAssertEqual(eventLists(bridge), [["e1"]], "same events: the core is left alone")
        XCTAssertEqual(source.reads.count, 2)

        source.stored.append(CalendarEventInput(id: "e2", title: "Review", startMs: t0, endMs: t0 + 1))
        source.onChange?()
        source.onChange?()
        source.onChange?()
        drain()
        XCTAssertEqual(eventLists(bridge), [["e1"], ["e1", "e2"]])
        XCTAssertEqual(source.reads.count, 3, "a burst of changes is one read")
    }

    func testTurningItOffAndOnSendsTheEventsAgain() throws {
        let (model, bridge, _, observer) = try make(access: .granted, enabled: true)
        defer { observer.stop() }
        try set(model, enabled: false)
        try set(model, enabled: true)
        XCTAssertEqual(eventLists(bridge), [["e1"], ["e1"]], "the core forgot them when it was turned off")
    }

    // MARK: Navigation

    func testACalendarNotificationOpensItsEventAndSettingsHaveACalendarSection() throws {
        let model = AppModel(bridge: MockBridge())
        model.apply(try fixture("calendar"))
        let panel = model.primary
        panel.selectTab(.clipboard)
        let reminder = try XCTUnwrap(model.view?.inbox.history.first { $0.source == "calendar" })
        let first = try XCTUnwrap(model.view?.calendar.events.first)
        XCTAssertEqual(reminder.open, .tab(.calendar, pane: first.key))
        panel.follow(reminder.open)
        XCTAssertEqual(panel.tab, .calendar)
        XCTAssertEqual(panel.calendarPage, .event(first.key))
        XCTAssertTrue(panel.expanded)
        panel.follow(.tab(.calendar, pane: nil))
        XCTAssertEqual(panel.calendarPage, .list)

        panel.follow(.tab(.settings, pane: "calendar"))
        XCTAssertEqual(panel.settingsSection, .calendar)
        XCTAssertEqual(SettingsSection.calendar.title, "Calendar")
        XCTAssertEqual(Format.featureName("calendar_alert"), "Calendar reminders")
    }

    // MARK: The Calendar tab

    func testTheDetailFixtureDecodes() throws {
        let vm = try fixture("calendar-detail")
        let d = try XCTUnwrap(vm.calendar.detail)
        XCTAssertEqual(d.key, vm.calendar.events[0].key)
        XCTAssertEqual(d.attendees.map(\.status), [.accepted, .accepted, .tentative, .pending])
        XCTAssertTrue(d.attendees[1].me)
        XCTAssertTrue(d.canEdit && d.recurring)
        XCTAssertTrue(d.notes.contains("\n"))
    }

    func testTheCalendarAndNotesPagesAreInTheBarOnlyWhileOn() throws {
        var s = try fixture("idle").settings
        XCTAssertEqual(TabBar.pages(nil), [.home, .music, .timer, .clipboard, .agents])
        XCTAssertEqual(TabBar.pages(s), [.home, .music, .timer, .clipboard, .agents])
        s.calendar.enabled = true
        s.notes.enabled = true
        XCTAssertEqual(TabBar.pages(s), [.home, .music, .timer, .clipboard, .agents, .calendar, .notes])
        XCTAssertEqual(TabBar.left(s, fits: 5), [.home, .music, .timer, .clipboard, .agents])
        XCTAssertEqual(TabBar.more(s, fits: 5), [.calendar, .notes], "beside a notch the rest go under the grid")
        XCTAssertEqual(TabBar.more(s, fits: 8), [])
    }

    func testOpeningAnEventSendsItsDetailBoundedAndClosingSaysSo() throws {
        let (model, bridge, source, observer) = try make(access: .granted, enabled: true)
        defer {
            observer.stop()
            _ = model
        }
        source.details["\(t0)-e1"] = EventDetailInput(
            id: "e1", title: "Stand-up", startMs: t0, endMs: t0 + 60_000,
            notes: String(repeating: "n", count: 20_000),
            attendees: Array(repeating: (name: "P", status: .accepted, me: false), count: 500),
            canEdit: true)
        observer.open(id: "e1", startMs: t0)
        observer.open(id: "gone", startMs: t0)
        drain()
        let sent = bridge.sentObjects.filter { $0["cmd"] as? String == "calendar_detail" }
        XCTAssertEqual(sent.count, 1, "an event that is gone sends nothing")
        let detail = try XCTUnwrap(sent.first?["detail"] as? [String: Any])
        XCTAssertEqual((detail["notes"] as? String)?.count, EventDetailInput.maxNotes)
        XCTAssertEqual((detail["attendees"] as? [Any])?.count, EventDetailInput.maxAttendees)
        XCTAssertEqual(detail["can_edit"] as? Bool, true)
        XCTAssertEqual((detail["attendees"] as? [[String: Any]])?.first?["status"] as? String, "accepted")

        observer.close()
        XCTAssertEqual(bridge.sentObjects.last?["cmd"] as? String, "calendar_detail_close")
    }

    func testNothingIsReadOrWrittenWhileTheCalendarIsOffOrNotAllowed() throws {
        for (access, enabled) in [(CalendarAccess.granted, false), (.denied, true)] {
            let (model, bridge, source, observer) = try make(access: access, enabled: enabled)
            defer { _ = model }
            source.details["\(t0)-e1"] = EventDetailInput(id: "e1", title: "S", startMs: t0, endMs: t0 + 1)
            observer.open(id: "e1", startMs: t0)
            var results: [CalendarWriteResult] = []
            observer.save(.new(now: Date(), calendarId: "work")) { results.append($0) }
            observer.delete(id: "e1", startMs: t0) { results.append($0) }
            var listed: [CalendarChoice]?
            observer.calendars { list, _ in listed = list }
            drain()
            observer.stop()
            XCTAssertFalse(bridge.sentObjects.contains { $0["cmd"] as? String == "calendar_detail" })
            XCTAssertTrue(source.saved.isEmpty && source.deleted.isEmpty)
            XCTAssertEqual(results.count, 2)
            XCTAssertTrue(results.allSatisfy { if case .failed = $0 { true } else { false } })
            XCTAssertEqual(listed, [])
        }
    }

    func testSavingAndDeletingGoThroughTheSourceAndReadTheListAgain() throws {
        let (model, bridge, source, observer) = try make(access: .granted, enabled: true)
        defer { observer.stop() }
        XCTAssertTrue(model.calendarEditor === observer)
        let reads = source.reads.count
        var draft = EventDraft.new(now: Date(ms: t0), calendarId: "work")
        draft.title = "Focus block"
        var results: [CalendarWriteResult] = []
        observer.save(draft) { results.append($0) }
        drain()
        observer.delete(id: "e1", startMs: t0) { results.append($0) }
        drain()
        XCTAssertEqual(source.saved.map(\.title), ["Focus block"])
        XCTAssertEqual(source.deleted, ["\(t0)-e1"])
        XCTAssertEqual(results, [.done(startMs: nil), .done(startMs: nil)])
        XCTAssertEqual(source.reads.count, reads + 2, "each write reads the list at once")
        _ = bridge

        source.writeResult = .failed("nope")
        observer.save(draft) { results.append($0) }
        drain()
        XCTAssertEqual(results.last, .failed("nope"))
        XCTAssertEqual(source.reads.count, reads + 2, "a failed write changes nothing to read")
        var listed: ([CalendarChoice], String?)?
        observer.calendars { listed = ($0, $1) }
        drain()
        XCTAssertEqual(listed?.0.map(\.id), ["work"])
        XCTAssertEqual(listed?.1, "work")
        observer.stop()
        XCTAssertNil(model.calendarEditor)
    }

    // MARK: Drafts

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func testANewEventStartsAtTheNextHalfHourAndLastsHalfAnHour() {
        // 2026-11-12 14:00 UTC.
        let base = 1_794_477_600_000 + 4 * 3_600_000
        let at = { (mins: Int) in EventDraft.new(now: Date(ms: base + mins * 60_000), calendarId: "c", calendar: self.utc) }
        XCTAssertEqual(at(0).start.ms, base + 30 * 60_000)
        XCTAssertEqual(at(10).start.ms, base + 30 * 60_000)
        XCTAssertEqual(at(30).start.ms, base + 60 * 60_000)
        XCTAssertEqual(at(59).start.ms, base + 60 * 60_000)
        XCTAssertEqual(at(10).end.timeIntervalSince(at(10).start), 30 * 60)
        XCTAssertTrue(at(0).isNew)
    }

    func testADraftSaysWhyItCannotBeSaved() {
        var d = EventDraft.new(now: Date(ms: t0), calendarId: "c")
        XCTAssertEqual(d.problem, "Add a title")
        d.title = "   "
        XCTAssertEqual(d.problem, "Add a title")
        d.title = "Plan"
        XCTAssertNil(d.problem)
        d.title = String(repeating: "x", count: EventDraft.maxTitle + 1)
        XCTAssertEqual(d.problem, "The title is too long")
        d.title = "Plan"
        d.location = String(repeating: "x", count: EventDraft.maxLocation + 1)
        XCTAssertEqual(d.problem, "The location is too long")
        d.location = ""
        d.end = d.start
        XCTAssertEqual(d.problem, "It ends before it starts")
        d.end = d.start.addingTimeInterval(EventDraft.maxLength + 60)
        XCTAssertEqual(d.problem, "Events here can last up to 14 days")
        d.end = d.start.addingTimeInterval(3600)
        d.calendarId = nil
        XCTAssertEqual(d.problem, "No calendar to add it to")
    }

    func testMovingTheStartKeepsTheLength() {
        var d = EventDraft.new(now: Date(ms: t0), calendarId: "c")
        d.end = d.start.addingTimeInterval(45 * 60)
        d.moveStart(to: d.start.addingTimeInterval(3600))
        XCTAssertEqual(d.end.timeIntervalSince(d.start), 45 * 60)
    }

    func testAChangeWritesOnlyTheFieldsTheUserChanged() throws {
        let detail = try XCTUnwrap(try fixture("calendar-detail").calendar.detail)
        var d = EventDraft.editing(detail)
        XCTAssertFalse(d.isNew)
        XCTAssertNil(d.calendarId)
        XCTAssertFalse(d.isChanged, "an untouched form writes nothing, so a shortened title is not saved")
        XCTAssertTrue(d.changes.isEmpty)
        d.title = "  \(detail.title)  "
        XCTAssertFalse(d.isChanged, "spaces around it are not a change")
        d.location = "Room 4"
        XCTAssertEqual(d.changes, EventDraft.Changes(title: nil, start: nil, end: nil, location: "Room 4"))
        d.moveStart(to: d.start.addingTimeInterval(900))
        XCTAssertNotNil(d.changes.start)
        XCTAssertNotNil(d.changes.end)
        XCTAssertNil(d.problem)
    }

    func testEventDetailIsSentInTheShapeTheCoreReads() throws {
        let command = ShellCommand.calendarDetail(
            EventDetailInput(
                id: "e1", title: "T", startMs: 10, endMs: 20, calendar: "Work", color: nil, location: "L",
                notes: "a\nb", url: "https://x.example", organizer: "O",
                attendees: [(name: "A", status: .tentative, me: true)], recurring: true, canEdit: false))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(command.encode().utf8)) as? [String: Any])
        XCTAssertEqual(sent["cmd"] as? String, "calendar_detail")
        let d = try XCTUnwrap(sent["detail"] as? [String: Any])
        XCTAssertEqual(
            Set(d.keys),
            [
                "id", "title", "start_ms", "end_ms", "calendar", "color", "location", "notes", "url", "organizer",
                "attendees", "recurring", "can_edit",
            ])
        XCTAssertTrue(d["color"] is NSNull)
        XCTAssertEqual(
            (d["attendees"] as? [[String: Any]])?.first as NSDictionary?,
            ["name": "A", "status": "tentative", "me": true] as NSDictionary)
        XCTAssertEqual(ShellCommand.calendarDetailClose.encode(), #"{"cmd":"calendar_detail_close"}"#)
    }

    // MARK: Text for the tab

    func testTheListGroupsByDayAndAnOvernightEventIsOnBothDays() {
        let locale = Locale(identifier: "en_GB")
        // 2026-11-12 12:00 UTC, a Thursday.
        let now = 1_794_477_600_000 + 2 * 3_600_000
        let h = 3_600_000
        let events = [
            CalendarEvent(id: "a", title: "Overnight", startMs: now - 14 * h, endMs: now + h),
            CalendarEvent(id: "b", title: "Lunch", startMs: now + h, endMs: now + 2 * h),
            CalendarEvent(id: "c", title: "Early", startMs: now + 20 * h, endMs: now + 21 * h),
            CalendarEvent(id: "d", title: "Sat", startMs: now + 46 * h, endMs: now + 47 * h),
        ]
        let days = CalendarText.days(events, nowMs: now, calendar: utc, locale: locale)
        XCTAssertEqual(days.map(\.title), ["Yesterday", "Today", "Tomorrow", "Saturday 14 Nov"])
        XCTAssertEqual(days.map { $0.events.map(\.id) }, [["a"], ["a", "b"], ["c"], ["d"]])
        let midnight = 1_794_441_600_000  // 2026-11-12 00:00 UTC
        XCTAssertEqual(
            days.map(\.startMs), [midnight - 24 * h, midnight, midnight + 24 * h, midnight + 48 * h],
            "ids are the days' midnights")
    }

    func testAnEventOverSeveralDaysIsListedOnEachOfThem() {
        let locale = Locale(identifier: "en_GB")
        let now = 1_794_477_600_000 + 2 * 3_600_000  // Thursday 12 Nov 2026, 12:00 UTC
        let d = 86_400_000
        let midnight = 1_794_441_600_000
        let events = [
            // All day, 30 Nov to 11 Dec: ends at midnight starting 12 Dec.
            CalendarEvent(id: "exam", title: "Exam", startMs: midnight + 18 * d, endMs: midnight + 30 * d, allDay: true),
            CalendarEvent(id: "x", title: "Talk", startMs: midnight + 20 * d + 3_600_000, endMs: midnight + 20 * d + 7_200_000),
        ]
        let days = CalendarText.days(events, nowMs: now, calendar: utc, locale: locale)
        XCTAssertEqual(days.count, 12, "30 Nov to 11 Dec, the end's own midnight left out")
        XCTAssertEqual(days.first?.title, "Monday 30 Nov")
        XCTAssertEqual(days.last?.title, "Friday 11 Dec")
        XCTAssertTrue(days.allSatisfy { $0.events.first?.id == "exam" })
        XCTAssertEqual(days[2].events.map(\.id), ["exam", "x"], "with that day's own events, in order")
        XCTAssertEqual(
            CalendarText.when(startMs: events[0].startMs, endMs: events[0].endMs, nowMs: now, allDay: true, calendar: utc, locale: locale),
            "Monday 30 Nov, all day \u{b7} 12 days", "the event page still names the day it starts")

        let forever = CalendarEvent(id: "f", title: "Long", startMs: midnight, endMs: midnight + 1000 * d)
        XCTAssertEqual(CalendarText.days([forever], nowMs: now, calendar: utc).count, CalendarText.maxSpread, "capped")
    }

    func testPastDaysKeepTheirOwnDateAndTodayIsAlwaysThere() {
        let locale = Locale(identifier: "en_GB")
        let now = 1_794_477_600_000 + 2 * 3_600_000  // Thursday 12 Nov 2026, 12:00 UTC
        let h = 3_600_000
        let events = [
            CalendarEvent(id: "a", title: "Tue", startMs: now - 48 * h, endMs: now - 47 * h),
            CalendarEvent(id: "b", title: "Wed", startMs: now - 24 * h, endMs: now - 23 * h),
            CalendarEvent(id: "c", title: "Over", startMs: now - 3 * h, endMs: now - 2 * h),
            CalendarEvent(id: "d", title: "Overnight", startMs: now - 14 * h, endMs: now + h),
            CalendarEvent(id: "e", title: "Next year", startMs: now + 60 * 24 * h, endMs: now + 60 * 24 * h + h),
        ]
        let days = CalendarText.days(events, nowMs: now, calendar: utc, locale: locale)
        XCTAssertEqual(days.map(\.title), ["Tuesday 10 Nov", "Yesterday", "Today", "Monday, 11 Jan 2027"])
        XCTAssertEqual(
            days.map { $0.events.map(\.id) }, [["a"], ["b", "d"], ["c", "d"]] + [["e"]],
            "one still running from yesterday is on both days; one that ended stays on its day")
        XCTAssertEqual(CalendarText.withToday(days, nowMs: now, calendar: utc), days, "today is there already")
        let noToday = [days[0], days[3]]
        let filled = CalendarText.withToday(noToday, nowMs: now, calendar: utc)
        XCTAssertEqual(filled.map(\.title), ["Tuesday 10 Nov", "Today", "Monday, 11 Jan 2027"])
        XCTAssertEqual(filled[1].startMs, days[2].startMs)
        XCTAssertTrue(filled[1].events.isEmpty, "an empty today, so there is always one to go back to")
        XCTAssertEqual(CalendarText.withToday([], nowMs: now, calendar: utc).map(\.title), ["Today"])
    }

    func testAllDayEventsDecodeWithAnOlderCoreAndSayAllDay() throws {
        let old = #"{"id": "a", "title": "Holiday", "start_ms": 0, "end_ms": 86400000, "calendar": "", "color": null, "location": ""}"#
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        XCTAssertFalse(try d.decode(CalendarEvent.self, from: Data(old.utf8)).allDay, "missing: a timed event")
        let new = old.replacingOccurrences(of: #""location": """#, with: #""location": "", "all_day": true"#)
        XCTAssertTrue(try d.decode(CalendarEvent.self, from: Data(new.utf8)).allDay)

        let locale = Locale(identifier: "en_GB")
        let midnight = 1_794_441_600_000  // Thursday 12 Nov 2026 UTC
        let day = 86_400_000
        XCTAssertEqual(
            CalendarText.when(
                startMs: midnight, endMs: midnight + day - 1000, nowMs: midnight + 1000, allDay: true, calendar: utc,
                locale: locale), "Today, all day")
        XCTAssertEqual(
            CalendarText.when(
                startMs: midnight, endMs: midnight + 3 * day - 1000, nowMs: midnight, allDay: true, calendar: utc,
                locale: locale), "Today, all day \u{b7} 3 days")
    }

    func testTheWindowGrowsToEightWeeksThenSlidesSoScrollingNeverStops() {
        let now = 1_794_477_600_000 + 2 * 3_600_000
        let w = CalendarWindow.around(nowMs: now, calendar: utc)
        let midnight = 1_794_441_600_000
        let d = 86_400_000
        XCTAssertEqual(w.fromMs, midnight - 14 * d)
        XCTAssertEqual(w.toMs, midnight + 28 * d)
        let full = w.extended(back: true, calendar: utc)
        XCTAssertEqual(full.fromMs, midnight - 28 * d, "two weeks further back")
        XCTAssertEqual(full.toMs, w.toMs, "still growing")
        XCTAssertEqual(full.days(calendar: utc), CalendarWindow.maxDays)
        // Full, it slides rather than stopping: older events keep coming.
        let slid = full.extended(back: true, calendar: utc).extended(back: true, calendar: utc)
            .extended(back: true, calendar: utc)
        XCTAssertEqual(slid.fromMs, midnight - 70 * d)
        XCTAssertEqual(slid.toMs, midnight - 14 * d)
        XCTAssertEqual(slid.days(calendar: utc), CalendarWindow.maxDays)
        XCTAssertFalse(slid.contains(midnight), "today slid out")
        let ahead = slid.extended(back: false, calendar: utc)
        XCTAssertEqual(ahead.days(calendar: utc), CalendarWindow.maxDays)
        XCTAssertEqual(ahead.toMs, midnight)
        XCTAssertLessThan(ahead.toMs - ahead.fromMs, 120 * d, "inside what the core takes")

        // A window away from today gets no empty today at its end.
        XCTAssertEqual(CalendarText.withToday([], nowMs: now, window: slid, calendar: utc), [])
        XCTAssertEqual(CalendarText.withToday([], nowMs: now, window: w, calendar: utc).map(\.title), ["Today"])
    }

    func testTheTabsWindowIsReadSentAndReadAgainOnAChangeUntilItCloses() throws {
        let (model, bridge, source, observer) = try make(access: .granted, enabled: true)
        defer { observer.stop() }
        let ranges = {
            bridge.sentObjects.filter { $0["cmd"] as? String == "calendar_range" }
        }
        observer.browse(fromMs: t0 - 1000, toMs: t0 + 5000)
        drain()
        XCTAssertEqual(ranges().count, 1)
        XCTAssertEqual(ranges().last?["from_ms"] as? Int, t0 - 1000)
        XCTAssertEqual(ranges().last?["to_ms"] as? Int, t0 + 5000)
        XCTAssertEqual(source.reads.last.map { $0.0.ms }, t0 - 1000)
        observer.browse(fromMs: t0 - 1000, toMs: t0 + 5000)
        drain()
        XCTAssertEqual(ranges().count, 1, "the same window is not read again")

        source.stored.append(CalendarEventInput(id: "e2", title: "Lunch", startMs: t0 + 10, endMs: t0 + 20))
        source.onChange?()
        drain()
        XCTAssertEqual(ranges().count, 2, "a change in the calendars reaches the tab too")
        XCTAssertEqual((ranges().last?["events"] as? [[String: Any]])?.count, 2)

        observer.endBrowse()
        XCTAssertEqual(bridge.sentObjects.last?["cmd"] as? String, "calendar_range_close")
        source.onChange?()
        drain()
        XCTAssertEqual(ranges().count, 2, "closed: not read any more")
        _ = model
    }

    func testOpeningTheTabBrowsesAndLeavingItLetsGo() throws {
        let (model, bridge, _, observer) = try make(access: .granted, enabled: true)
        defer { observer.stop() }
        let p = model.primary
        p.browseCalendar(nowMs: t0)
        drain()
        let first = try XCTUnwrap(p.calendarWindow)
        XCTAssertEqual(bridge.sentObjects.last?["cmd"] as? String, "calendar_range")
        p.calendarTopDay = 42
        p.browseCalendar(nowMs: t0 + 86_400_000)
        XCTAssertEqual(p.calendarWindow, first, "back from an event page: the same window")
        p.extendCalendar(back: true)
        XCTAssertLessThan(try XCTUnwrap(p.calendarWindow).fromMs, first.fromMs)
        p.endCalendarBrowse()
        XCTAssertNil(p.calendarWindow)
        XCTAssertNil(p.calendarTopDay, "next time it opens on today")
        XCTAssertEqual(bridge.sentObjects.last?["cmd"] as? String, "calendar_range_close")
    }

    func testTheFormWritesNotesAndALinkOnlyWhenChanged() throws {
        var new = EventDraft.new(now: Date(ms: t0), calendarId: "work")
        new.title = "Plan"
        new.notes = "  Agenda\n- one\n"
        new.url = "meet.example/abc"
        XCTAssertNil(new.problem)
        XCTAssertEqual(new.changes.notes, "Agenda\n- one")
        XCTAssertEqual(new.changes.url, "https://meet.example/abc", "a bare address gets https")
        new.url = "not a link"
        XCTAssertEqual(new.problem, "The link is not a web address")
        new.url = String(repeating: "a", count: EventDraft.maxURL) + ".com"
        XCTAssertEqual(new.problem, "The link is too long")

        let detail = EventDetail(
            id: "e1", title: "Plan", startMs: t0, endMs: t0 + 1_800_000, calendar: "Work", color: nil,
            location: "", notes: "Agenda", notesTruncated: false, url: "https://meet.example/abc", organizer: "",
            attendees: [], attendeesMore: 0, recurring: false, canEdit: true)
        var edit = EventDraft.editing(detail)
        XCTAssertFalse(edit.isChanged)
        edit.notes = "Agenda\nand more"
        XCTAssertEqual(edit.changes, EventDraft.Changes(title: nil, start: nil, end: nil, location: nil, notes: "Agenda\nand more"))
        edit.notes = "Agenda"
        edit.url = ""
        XCTAssertEqual(edit.changes.url, "", "emptied: the link is removed")

        var long = detail
        long.notesTruncated = true
        var locked = EventDraft.editing(long)
        XCTAssertFalse(locked.notesEditable)
        locked.notes = "short"
        XCTAssertNil(locked.changes.notes, "notes cut short on the page are never written back")
    }

    func testDaysWithoutEventsGetNoCircleAndLaterDaysKeepTheirDate() {
        let locale = Locale(identifier: "en_GB")
        let now = 1_794_477_600_000 + 2 * 3_600_000  // Thursday 12 Nov, 12:00 UTC
        let d = 86_400_000
        let events = [
            CalendarEvent(id: "a", title: "Thu", startMs: now + 3_600_000, endMs: now + 7_200_000),
            CalendarEvent(id: "b", title: "Mon", startMs: now + 4 * d, endMs: now + 4 * d + 3_600_000),
            CalendarEvent(id: "c", title: "Wed", startMs: now + 6 * d, endMs: now + 6 * d + 3_600_000),
        ]
        let days = CalendarText.days(events, nowMs: now, calendar: utc, locale: locale)
        XCTAssertEqual(days.map(\.title), ["Today", "Monday 16 Nov", "Wednesday 18 Nov"])
        let labels = days.map { CalendarText.circleLabel(dayStartMs: $0.startMs, calendar: utc, locale: locale) }
        XCTAssertEqual(labels.map(\.weekday), ["Thu", "Mon", "Wed"])
        XCTAssertEqual(labels.map(\.day), ["12", "16", "18"])
    }

    func testTheNextWeeksAreReadBeforeTheListReachesItsEnd() {
        let ids = Array(0..<30)
        XCTAssertEqual(CalendarText.nearEnd([10, 11, 12], ids: ids), nil, "the middle reads nothing")
        XCTAssertEqual(CalendarText.nearEnd([6, 7], ids: ids), .start, "seven days from the start")
        XCTAssertEqual(CalendarText.nearEnd([7, 8], ids: ids), nil)
        XCTAssertEqual(CalendarText.nearEnd([22, 23], ids: ids), .end, "seven days from the end")
        XCTAssertEqual(CalendarText.nearEnd([21, 22], ids: ids), nil)
        XCTAssertEqual(CalendarText.nearEnd([], ids: ids), nil, "not laid out yet")
        // Never twice from the same first day: days arriving above once
        // kept the list near its start and it read on by itself.
        XCTAssertEqual(CalendarText.readFurther([4, 5], ids: ids, lastFrom: nil, top: nil), .start)
        XCTAssertEqual(CalendarText.readFurther([4, 5], ids: ids, lastFrom: 4, top: nil), nil, "read from here already")
        XCTAssertEqual(CalendarText.readFurther([3, 4], ids: ids, lastFrom: 4, top: nil), .start, "the user scrolled on")
        // Weeks came above: for a frame the oldest days showed while the
        // list still stood on day 14. Nobody scrolled there.
        let grown = Array(0..<56)
        XCTAssertEqual(CalendarText.readFurther([0, 1, 2], ids: grown, lastFrom: 14, top: 14), nil)
        XCTAssertEqual(CalendarText.readFurther([0, 1, 2], ids: grown, lastFrom: 14, top: 0), .start)
        XCTAssertEqual(CalendarText.readFurther([3, 4], ids: grown, lastFrom: 14, top: 4), .start, "a day off is the same place")
        // The first read goes at once; only one right after another waits.
        XCTAssertEqual(CalendarText.readDelay(sinceLast: nil), 0)
        XCTAssertEqual(CalendarText.readDelay(sinceLast: 5), 0, "after a pause, at once")
        XCTAssertEqual(CalendarText.readDelay(sinceLast: 0.05), 0.1, accuracy: 0.0001)
    }

    func testTheStripLightsTheDaysWhoseSectionIsOnScreen() {
        let ids = [1, 2, 3, 4]
        let frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: -120, width: 300, height: 100),  // scrolled past
            2: CGRect(x: 0, y: -20, width: 300, height: 80),  // its end still shows
            3: CGRect(x: 0, y: 60, width: 300, height: 80),
            4: CGRect(x: 0, y: 140, width: 300, height: 80),  // starts below the list
        ]
        XCTAssertEqual(CalendarText.shownDays(ids, frames: frames, height: 140), [2, 3])
        XCTAssertEqual(CalendarText.shownDays(ids, frames: frames, height: 200), [2, 3, 4])
        XCTAssertEqual(CalendarText.shownDays(ids, frames: frames, height: 0), [], "not laid out yet")
        XCTAssertEqual(
            CalendarText.shownDays(ids, frames: [1: CGRect(x: 0, y: -99.5, width: 300, height: 100)], height: 140), [],
            "half a point peeking in does not count")
    }

    func testTimesAndLengthsReadNaturally() {
        let locale = Locale(identifier: "en_GB")
        let noon = 1_794_477_600_000 + 2 * 3_600_000
        let h = 3_600_000
        XCTAssertEqual(
            CalendarText.timeRange(startMs: noon, endMs: noon + h / 2, calendar: utc, locale: locale),
            "12:00 \u{2013} 12:30")
        XCTAssertFalse(
            CalendarText.timeRange(startMs: noon, endMs: noon + 12 * h, calendar: utc, locale: locale).contains("Fri"),
            "ending at midnight is still the same evening")
        XCTAssertEqual(
            CalendarText.timeRange(startMs: noon, endMs: noon + 22 * h, calendar: utc, locale: locale),
            "12:00 \u{2013} Fri 10:00")
        XCTAssertEqual(CalendarText.length(startMs: 0, endMs: 30 * 60_000), "30 min")
        XCTAssertEqual(CalendarText.length(startMs: 0, endMs: h), "1 h")
        XCTAssertEqual(CalendarText.length(startMs: 0, endMs: h + 15 * 60_000), "1 h 15 min")
        XCTAssertEqual(CalendarText.length(startMs: 0, endMs: 51 * h), "2 d 3 h")
        XCTAssertEqual(
            CalendarText.when(startMs: noon + h, endMs: noon + 2 * h, nowMs: noon, calendar: utc, locale: locale),
            "Today, 13:00 \u{2013} 14:00 \u{b7} 1 h")
        XCTAssertEqual(
            CalendarText.place(CalendarEvent(id: "", title: "", startMs: 0, endMs: 1, calendar: "Work", location: "Room 3")),
            "Room 3 \u{b7} Work")
    }

    func testGuestsSayWhoIsTheUserAndWhoOrganizes() {
        let sam = Attendee(name: "Sam", status: .accepted, me: false)
        let me = Attendee(name: "Jo", status: .accepted, me: true)
        XCTAssertEqual(CalendarText.guestName(sam, organizer: "Sam"), "Sam (organizer)")
        XCTAssertEqual(CalendarText.guestName(sam, organizer: ""), "Sam")
        XCTAssertEqual(CalendarText.guestName(me, organizer: "Jo"), "Jo (you)")
    }

    func testAChangeIsConfirmedOnTheListForAFewSeconds() {
        let panel = AppModel(bridge: MockBridge()).primary
        panel.showCalendarNotice("Added", for: 0.05)
        XCTAssertEqual(panel.calendarNotice, "Added")
        panel.showCalendarNotice("Deleted", for: 0.2)
        let gone = expectation(description: "cleared")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(panel.calendarNotice, "Deleted", "a newer notice is not cut short by the older timer")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                XCTAssertNil(panel.calendarNotice)
                gone.fulfill()
            }
        }
        wait(for: [gone], timeout: 2)
    }

    /// From review: a form left open came back on a later hover with its
    /// title field ready to take the keyboard, so typing meant for another
    /// app could end up in an event, and Return would save it.
    func testAFormLeftOpenIsDroppedWhenThePanelClosesAndHoverNeverTakesTheKeyboard() throws {
        let model = AppModel(bridge: MockBridge())
        model.apply(try fixture("calendar-detail"))
        let p = model.primary
        let key = try XCTUnwrap(model.view?.calendar.detail?.key)
        p.selectTab(.calendar)
        p.open()
        p.requestKeyboard(true)
        p.calendarPage = .new
        p.close()
        XCTAssertEqual(p.calendarPage, .list)
        XCTAssertFalse(p.keyboardRequested)
        p.calendarPage = .edit(key)
        p.open()
        p.close()
        XCTAssertEqual(p.calendarPage, .event(key), "an edit goes back to its event, unsaved")
        p.hoverChanged(true)
        XCTAssertFalse(p.keyboardRequested)
    }

    func testCalendarNamesAreCleanedAndTwinsSayTheirAccount() {
        let list = EventKitSource.choices([
            (id: "a", title: "Home", account: "iCloud", color: nil),
            (id: "b", title: "Ho\u{202E}me\n", account: "Google", color: nil),
            (id: "c", title: "Home", account: "Shared by Pat", color: nil),
            (id: "d", title: "Work", account: "iCloud", color: nil),
        ])
        XCTAssertEqual(
            list.map(\.title), ["Home \u{b7} iCloud", "Home \u{b7} Shared by Pat", "Ho\u{FFFD}me", "Work"])
    }

    // MARK: The list in a real window

    /// "On first open it fills only today": with three days on screen the
    /// strip lights all three as soon as the window of days has come.
    /// The window of days lives as long as the tab: opening an event page
    /// and coming back keeps it. The appear/disappear handlers once sat on
    /// a `Group`, which hands them to each page, so a page change let the
    /// window go and the list reopened on today.
    func testAnEventPageKeepsTheWindowOfDays() throws {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("idle")
        vm.settings.calendar.enabled = true
        model.apply(vm)
        model.calendarAccess = .granted
        model.calendarEditor = StillEditor()
        let p = model.primary
        p.open()
        p.selectTab(.calendar)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 190), styleMask: [.borderless], backing: .buffered,
            defer: false)
        let host = NSHostingView(rootView: CalendarTab(vm: try XCTUnwrap(model.view), model: p))
        window.contentView = host
        window.orderFront(nil)
        defer { Self.closeWindow(window) }
        spin(0.3)
        let opened = try XCTUnwrap(p.calendarWindow, "the tab reads a window of days")
        p.extendCalendar(back: true)
        let wider = try XCTUnwrap(p.calendarWindow)
        XCTAssertNotEqual(wider, opened)
        p.calendarPage = .event("1-x")
        spin(0.3)
        XCTAssertEqual(p.calendarWindow, wider, "an event page keeps the window")
        p.calendarPage = .list
        spin(0.3)
        XCTAssertEqual(p.calendarWindow, wider, "and so does coming back")
    }

    func testOnOpeningTheStripLightsEveryDayOnScreen() throws {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("idle")
        vm.settings.calendar.enabled = true
        model.apply(vm)
        model.calendarAccess = .granted
        let editor = StillEditor()
        model.calendarEditor = editor
        let p = model.primary
        p.open()
        p.selectTab(.calendar)

        let now = Date().ms
        let day = 86_400_000
        let today = CalendarText.dayStart(now)
        func event(_ id: String, _ dayOffset: Int, _ hour: Int, allDay: Bool = false) -> CalendarEvent {
            let start = today + dayOffset * day + (allDay ? 0 : hour * 3_600_000)
            return CalendarEvent(
                id: id, title: id, startMs: start, endMs: allDay ? start + day - 1000 : start + 3_600_000,
                allDay: allDay)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 190), styleMask: [.borderless], backing: .buffered,
            defer: false)
        let host = NSHostingView(rootView: CalendarTab(vm: try XCTUnwrap(model.view), model: p))
        window.contentView = host
        window.orderFront(nil)
        defer { Self.closeWindow(window) }
        spin(0.3)

        // The window of days comes a moment later, past days with it.
        vm.calendar.range = CalendarRange(
            fromMs: today - 14 * day, toMs: today + 28 * day,
            events: [
                event("past1", -9, 10), event("past2", -5, 10), event("past3", -2, 10),
                event("lab1", 0, 0, allDay: true), event("lab2", 1, 9), event("lab3", 1, 13),
                event("mon", 2, 10), event("later", 9, 10),
            ])
        model.apply(vm)
        host.rootView = CalendarTab(vm: try XCTUnwrap(model.view), model: p)
        spin(0.6)

        let lit = p.calendarLit
        XCTAssertEqual(lit.first, today, "the list opens on today")
        XCTAssertGreaterThanOrEqual(lit.count, 2, "every day on screen is lit, not today alone: \(lit)")
        XCTAssertFalse(lit.contains { $0 < today }, "no past day is on screen on opening")
        // A LazyHStack once took all the height offered: a tall strip and
        // a square pill. The strip is one row of circles.
        XCTAssertLessThanOrEqual(p.calendarStripFrame.height, 40, "the strip is one row: \(p.calendarStripFrame)")
    }

    func testScrollingToTheTopReadsOnceAndTheListStaysPut() throws {
        try scrollToTheTop(by: 400)
    }

    /// At the top in one go. On a slow Mac this one read on by itself most
    /// often (`readFurther`, Dec 2026).
    func testAFlingToTheTopStaysPutToo() throws {
        try scrollToTheTop(by: 8000)
    }

    private func scrollToTheTop(by pixels: Int32) throws {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture("idle")
        vm.settings.calendar.enabled = true
        model.apply(vm)
        model.calendarAccess = .granted
        let editor = AnsweringEditor()
        model.calendarEditor = editor
        let p = model.primary
        p.open()
        p.selectTab(.calendar)
        let day = 86_400_000
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 190), styleMask: [.borderless], backing: .buffered,
            defer: false)
        let host = NSHostingView(rootView: CalendarTab(vm: try XCTUnwrap(model.view), model: p))
        window.contentView = host
        window.orderFront(nil)
        defer { Self.closeWindow(window) }
        // Every read is answered at once, an event on each day, like a
        // busy calendar; the tab is drawn again with each answer.
        editor.answer = { from, to in
            vm.calendar.range = CalendarRange(
                fromMs: from, toMs: to,
                events: stride(from: from, to: to, by: day).map {
                    CalendarEvent(id: "e\($0)", title: "Event", startMs: $0 + 36_000_000, endMs: $0 + 39_600_000)
                })
            model.apply(vm)
            host.rootView = CalendarTab(vm: try! XCTUnwrap(model.view), model: p)
        }
        p.browseCalendar(nowMs: Date().ms)
        spin(0.5)
        // A busy machine may take longer to lay the list out on today.
        let today = CalendarText.dayStart(Date().ms)
        func list() -> NSScrollView? {
            Self.scrollViews(in: host).first { $0.documentView?.frame.height ?? 0 > 400 }
        }
        for _ in 0..<100 where list() == nil || p.calendarLit.first != today { spin(0.1) }
        // Occluded here (screen locked or asleep, a full-screen app over it), SwiftUI's
        // scroll view does not move on wheel events. CI's runner reports the window
        // not visible yet scrolls it, so there the test always runs.
        if ProcessInfo.processInfo.environment["CI"] == nil, !window.occlusionState.contains(.visible) {
            throw XCTSkip("the test window is not visible, so the list cannot scroll")
        }
        let opened = editor.reads
        // The user scrolls to the very top and stops. The answer to the
        // read that causes is held until then, so a slow machine (CI)
        // cannot still be scrolling when the older days arrive.
        editor.held = true
        let scroll = try XCTUnwrap(list())
        // Until it is there, not a number of times: a busy machine may not
        // have laid the list out yet, and drops the first ones.
        for _ in 0..<60 where p.calendarLit.first != today - 14 * day {
            let e = try XCTUnwrap(
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0))
            scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: e)))
            spin(0.05)
        }
        spin(0.5)
        XCTAssertEqual(p.calendarLit.first.map { ($0 - today) / day }, -14, "at the top of the first window")
        XCTAssertEqual(editor.reads - opened, 1, "reaching the top reads further, once")
        editor.release()
        spin(2)
        // The old rows go before the new ones are drawn: none for a moment.
        for _ in 0..<100 where p.calendarLit.isEmpty { spin(0.1) }
        // Where the day lands exactly is up to SwiftUI (a day either way);
        // it must not run to the new oldest days.
        let after = try XCTUnwrap(p.calendarLit.first.map { ($0 - today) / day })
        XCTAssertLessThanOrEqual(abs(after + 14), 1, "the day at the top stays there, the new days above it")
        XCTAssertEqual(editor.reads - opened, 1, "nothing more read with nobody scrolling")
    }

    /// Gone, not only hidden: a hidden window kept its hosted tab, still
    /// scrolling and reading, and a later test's window lost Tab on CI.
    private static func closeWindow(_ window: NSWindow) {
        window.isReleasedWhenClosed = false
        window.contentView = nil
        window.close()
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
}

/// An editor that reads nothing: the test hands the window of days over itself.
private final class StillEditor: CalendarEditing {
    func open(id: String, startMs: Int) {}
    func close() {}
    func calendars(_ done: @escaping ([CalendarChoice], String?) -> Void) { done([], nil) }
    func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) { done(.failed("")) }
    func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) { done(.failed("")) }
    func showInCalendar(startMs: Int) {}
    func browse(fromMs: Int, toMs: Int) {}
    func endBrowse() {}
}

/// Answers every read of the tab's window at once and counts them.
private final class AnsweringEditor: CalendarEditing {
    var reads = 0
    var answer: ((Int, Int) -> Void)?
    /// Answers wait while this is on, until `release`.
    var held = false
    private var waiting: [(Int, Int)] = []

    func release() {
        held = false
        waiting.forEach { answer?($0.0, $0.1) }
        waiting = []
    }
    func open(id: String, startMs: Int) {}
    func close() {}
    func calendars(_ done: @escaping ([CalendarChoice], String?) -> Void) { done([], nil) }
    func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) { done(.failed("")) }
    func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) { done(.failed("")) }
    func showInCalendar(startMs: Int) {}
    func browse(fromMs: Int, toMs: Int) {
        reads += 1
        if held {
            waiting.append((fromMs, toMs))
        } else {
            DispatchQueue.main.async { self.answer?(fromMs, toMs) }
        }
    }
    func endBrowse() {}
}
