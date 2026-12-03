import AppKit
import EventKit
import Foundation

// The real calendars through EventKit. `CalendarObserver` holds the logic
// and is tested against a fake `CalendarSource`.

final class EventKitSource: CalendarSource {
    private var store = EKEventStore()
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "dev.litenotch.calendar", qos: .utility)
    var onChange: (() -> Void)?

    init() { observe() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func observe() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: nil
        ) { [weak self] _ in self?.onChange?() }
    }

    var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .notDetermined: return .unknown
        default: return .denied
        }
    }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { [weak self] ok, _ in
            // A store made before access was granted may stay empty.
            if ok, let self {
                self.queue.sync {
                    self.store = EKEventStore()
                    self.observe()
                }
            }
            done(ok)
        }
    }

    func events(from: Date, to: Date, _ done: @escaping ([CalendarEventInput]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let predicate = self.store.predicateForEvents(withStart: from, end: to, calendars: nil)
            done(self.store.events(matching: predicate).compactMap(Self.input))
        }
    }

    /// The one occurrence of `id` that starts at `startMs`. A repeating
    /// event's occurrences share an id, so the start tells them apart. On `queue`.
    private func occurrence(id: String, startMs: Int) -> EKEvent? {
        let start = Date(ms: startMs)
        let predicate = store.predicateForEvents(
            withStart: start.addingTimeInterval(-1), end: start.addingTimeInterval(1), calendars: nil)
        let matches = store.events(matching: predicate).filter {
            $0.eventIdentifier == id && $0.startDate.map { $0.ms == startMs } == true
        }
        // Two occurrences moved onto the same start cannot be told apart:
        // change neither rather than perhaps the wrong one.
        return matches.count == 1 ? matches[0] : nil
    }

    /// A calendar that allows changes, and no guests. Changing someone
    /// else's invitation would change only the user's copy; changing or
    /// deleting one's own meeting makes the calendar server write to every
    /// guest, which deserves Calendar's own questions. Both go to Calendar.
    static func canEdit(_ e: EKEvent) -> Bool {
        guard e.calendar?.allowsContentModifications == true else { return false }
        return (e.attendees ?? []).isEmpty
    }

    static func status(_ s: EKParticipantStatus) -> AttendeeStatus {
        switch s {
        case .accepted: return .accepted
        case .declined: return .declined
        case .tentative: return .tentative
        case .pending: return .pending
        default: return .unknown
        }
    }

    /// A person's name, or their address when the invitation has none.
    static func name(_ p: EKParticipant) -> String {
        if let n = p.name, !n.isEmpty { return n }
        let address = p.url.absoluteString
        return address.hasPrefix("mailto:") ? String(address.dropFirst(7)) : address
    }

    func detail(id: String, startMs: Int, _ done: @escaping (EventDetailInput?) -> Void) {
        queue.async { [weak self] in
            guard let self, let e = self.occurrence(id: id, startMs: startMs), let end = e.endDate else {
                return done(nil)
            }
            done(
                EventDetailInput(
                    id: id, title: e.title ?? "", startMs: startMs, endMs: end.ms,
                    calendar: e.calendar?.title ?? "",
                    color: e.calendar.flatMap { ColorMath.hex(of: $0.color) },
                    location: e.location ?? "", notes: e.notes ?? "",
                    url: e.url?.absoluteString ?? "",
                    organizer: e.organizer.map(Self.name) ?? "",
                    attendees: (e.attendees ?? []).map {
                        (name: Self.name($0), status: Self.status($0.participantStatus), me: $0.isCurrentUser)
                    },
                    recurring: e.hasRecurrenceRules, canEdit: Self.canEdit(e)))
        }
    }

    func writableCalendars(_ done: @escaping ([CalendarChoice], String?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let calendars = self.store.calendars(for: .event).filter(\.allowsContentModifications)
            let list = Self.choices(
                calendars.map {
                    (
                        id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "",
                        color: ColorMath.hex(of: $0.color)
                    )
                })
            let fallback = self.store.defaultCalendarForNewEvents?.calendarIdentifier
            done(list, list.contains { $0.id == fallback } ? fallback : list.first?.id)
        }
    }

    /// A shared calendar's name is chosen by someone else, so it is cleaned
    /// like invitation text, and the account is added where two names are
    /// the same, so one cannot pass for the other.
    static func choices(_ raw: [(id: String, title: String, account: String, color: String?)]) -> [CalendarChoice] {
        func clean(_ s: String) -> String {
            // Invisible and direction marks first (shown as U+FFFD, as in
            // invitation text), then other control characters as spaces.
            let marked = ApprovalPresentation.visible(s)
            let line = String(
                String.UnicodeScalarView(
                    marked.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
            let words = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return String(words.prefix(60))
        }
        let titles = raw.map { clean($0.title) }
        return zip(raw, titles).map { r, title in
            let twice = titles.filter { $0 == title }.count > 1
            let account = clean(r.account)
            return CalendarChoice(
                id: r.id, title: twice && !account.isEmpty ? "\(title) \u{b7} \(account)" : title, color: r.color)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            if let problem = draft.problem { return done(.failed(problem)) }
            let event: EKEvent
            if let o = draft.original {
                guard let found = self.occurrence(id: o.id, startMs: o.startMs) else {
                    return done(.failed(eventGone))
                }
                guard Self.canEdit(found) else { return done(.failed(eventLocked)) }
                event = found
            } else {
                guard let id = draft.calendarId, let calendar = self.store.calendar(withIdentifier: id),
                    calendar.allowsContentModifications
                else { return done(.failed("That calendar does not take new events.")) }
                event = EKEvent(eventStore: self.store)
                event.calendar = calendar
            }
            let c = draft.changes
            if let t = c.title { event.title = t }
            if let s = c.start { event.startDate = s }
            if let e = c.end { event.endDate = e }
            if let l = c.location { event.location = l.isEmpty ? nil : l }
            if let n = c.notes { event.notes = n.isEmpty ? nil : n }
            if let u = c.url { event.url = u.isEmpty ? nil : URL(string: u) }
            do {
                // One occurrence only: a repeating event's others stay as they are.
                try self.store.save(event, span: .thisEvent, commit: true)
                done(.done(startMs: event.startDate?.ms))
            } catch {
                self.store.reset()
                done(.failed("Calendar did not save it: \(error.localizedDescription)"))
            }
        }
    }

    func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let e = self.occurrence(id: id, startMs: startMs) else { return done(.failed(eventGone)) }
            guard Self.canEdit(e) else { return done(.failed(eventLocked)) }
            do {
                try self.store.remove(e, span: .thisEvent, commit: true)
                done(.done(startMs: nil))
            } catch {
                self.store.reset()
                done(.failed("Calendar did not delete it: \(error.localizedDescription)"))
            }
        }
    }

    /// Nil for cancelled events and invitations the user declined. All-day
    /// ones are kept for the Calendar tab; the core never announces them.
    static func input(_ e: EKEvent) -> CalendarEventInput? {
        guard e.status != .canceled, let start = e.startDate, let end = e.endDate,
            let id = e.eventIdentifier
        else { return nil }
        if let me = e.attendees?.first(where: \.isCurrentUser), me.participantStatus == .declined {
            return nil
        }
        return CalendarEventInput(
            id: id, title: e.title ?? "",
            // The same conversion as `occurrence` compares against.
            startMs: start.ms,
            endMs: end.ms,
            allDay: e.isAllDay,
            calendar: e.calendar?.title ?? "",
            color: e.calendar.flatMap { ColorMath.hex(of: $0.color) },
            location: e.location ?? "")
    }
}
