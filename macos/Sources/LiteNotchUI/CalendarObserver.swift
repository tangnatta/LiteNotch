import AppKit
import Combine
import EventKit
import Foundation

// The user's calendars, through EventKit: whatever accounts the Calendar app
// shows (iCloud, Google, Exchange, …). Event-driven: the events are read
// again when the calendar database says it changed, on a new day and after
// waking, never on a timer. The core decides when to alert. Events are
// written only from the Calendar tab, on the user's click (`CalendarEditing`).

/// Whether LiteNotch may read the calendars.
public enum CalendarAccess: Equatable {
    /// Not asked yet.
    case unknown
    case granted
    /// Refused, restricted, or allowed to add events only.
    case denied
}

/// One event as `calendar_events` takes it.
public struct CalendarEventInput: Equatable {
    public var id: String
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var allDay: Bool
    public var calendar: String
    /// `#RRGGBB`.
    public var color: String?
    public var location: String

    public init(
        id: String, title: String, startMs: Int, endMs: Int, allDay: Bool = false,
        calendar: String = "", color: String? = nil, location: String = ""
    ) {
        self.id = id
        self.title = title
        self.startMs = startMs
        self.endMs = endMs
        self.allDay = allDay
        self.calendar = calendar
        self.color = color
        self.location = location
    }

    var object: [String: Any] {
        [
            "id": id, "title": title, "start_ms": startMs, "end_ms": endMs, "all_day": allDay,
            "calendar": calendar, "color": color.map { $0 as Any } ?? NSNull(), "location": location,
        ]
    }
}

/// One event in full as `calendar_detail` takes it. Bounded here so the
/// command stays small; the core sanitizes and caps it again.
public struct EventDetailInput: Equatable {
    public var id: String
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var calendar: String = ""
    public var color: String? = nil
    public var location: String = ""
    public var notes: String = ""
    public var url: String = ""
    public var organizer: String = ""
    public var attendees: [(name: String, status: AttendeeStatus, me: Bool)] = []
    public var recurring = false
    public var canEdit = false

    /// Far more than the core keeps (2000 characters, 30 people); only a bound.
    static let maxNotes = 8000
    static let maxAttendees = 200

    public static func == (a: Self, b: Self) -> Bool {
        a.object as NSDictionary == b.object as NSDictionary
    }

    var object: [String: Any] {
        [
            "id": id, "title": title, "start_ms": startMs, "end_ms": endMs, "calendar": calendar,
            "color": color.map { $0 as Any } ?? NSNull(), "location": location,
            "notes": String(notes.prefix(Self.maxNotes)), "url": url, "organizer": organizer,
            "attendees": attendees.prefix(Self.maxAttendees).map {
                ["name": $0.name, "status": $0.status.rawValue, "me": $0.me] as [String: Any]
            },
            "recurring": recurring, "can_edit": canEdit,
        ]
    }
}

/// What the observer needs from the calendar store; tests use a fake.
protocol CalendarSource: AnyObject {
    var access: CalendarAccess { get }
    /// Asks the user. `done` may be called on any thread.
    func requestAccess(_ done: @escaping (Bool) -> Void)
    /// Timed events overlapping the range. `done` may be called on any thread.
    func events(from: Date, to: Date, _ done: @escaping ([CalendarEventInput]) -> Void)
    /// Called (on any thread) when the calendars changed.
    var onChange: (() -> Void)? { get set }
    /// One occurrence in full; nil when it is gone. `done` on any thread.
    func detail(id: String, startMs: Int, _ done: @escaping (EventDetailInput?) -> Void)
    /// Calendars that take new events, and the default one's id.
    func writableCalendars(_ done: @escaping ([CalendarChoice], String?) -> Void)
    func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void)
    func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void)
}

/// Said when the occurrence asked for is no longer there.
let eventGone = "This event changed in Calendar. Open it again from the list."
/// Said when the event may not be changed here.
let eventLocked = "This event can only be changed in Calendar."

/// Follows `settings.calendar.enabled`: asks for access once, then keeps the
/// core's list of upcoming events current. Also does what the Calendar tab
/// asks (`CalendarEditing`).
public final class CalendarObserver: CalendarEditing {
    /// How far ahead events are read. Two days, re-read every midnight, so
    /// at least a full day is always covered.
    static let horizon: TimeInterval = 48 * 3600
    /// Changes arrive in bursts (a sync touches many events).
    static let settle: TimeInterval = 1

    private weak var model: AppModel?
    private let source: CalendarSource
    private let now: () -> Date
    private let debounce: TimeInterval

    private var cancellables: Set<AnyCancellable> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var wanted = false
    private var asked = false
    private var pending: DispatchWorkItem?
    /// What the core was last given, so an unchanged calendar sends nothing.
    private var sent: [CalendarEventInput]?
    /// The days the Calendar tab is browsing, and what it was last given.
    private var browsing: (from: Int, to: Int)?
    private var sentRange: (from: Int, to: Int, events: [CalendarEventInput])?

    public convenience init(model: AppModel) {
        self.init(model: model, source: EventKitSource(), now: Date.init, debounce: Self.settle)
    }

    init(model: AppModel, source: CalendarSource, now: @escaping () -> Date, debounce: TimeInterval) {
        self.model = model
        self.source = source
        self.now = now
        self.debounce = debounce
    }

    deinit { stop() }

    /// Starts following the setting. Main thread.
    public func start() {
        guard cancellables.isEmpty, let model else { return }
        model.calendarEditor = self
        source.onChange = { [weak self] in DispatchQueue.main.async { self?.changed() } }
        model.$view
            .map { $0?.settings.calendar.enabled ?? false }
            .removeDuplicates()
            .sink { [weak self] on in self?.settingChanged(on) }
            .store(in: &cancellables)
        // Access may have been given in System Settings meanwhile.
        model.panelOpened
            .sink { [weak self] _ in self?.accessMayHaveChanged() }
            .store(in: &cancellables)
        let day = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.changed() }
        observers.append((NotificationCenter.default, day))
        let workspace = NSWorkspace.shared.notificationCenter
        let wake = workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.changed() }
        observers.append((workspace, wake))
    }

    public func stop() {
        cancellables.removeAll()
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
        pending?.cancel()
        pending = nil
        source.onChange = nil
        if model?.calendarEditor === self { model?.calendarEditor = nil }
    }

    // MARK: The Calendar tab

    /// The calendar may be read and written: the setting is on and access given.
    private var ready: Bool { wanted && source.access == .granted }

    public func open(id: String, startMs: Int) {
        guard ready else { return }
        source.detail(id: id, startMs: startMs) { [weak self] detail in
            DispatchQueue.main.async {
                guard let self, self.ready, let detail else { return }
                self.model?.send(.calendarDetail(detail))
            }
        }
    }

    public func close() {
        model?.send(.calendarDetailClose)
    }

    public func calendars(_ done: @escaping ([CalendarChoice], String?) -> Void) {
        guard ready else { return done([], nil) }
        source.writableCalendars { list, fallback in DispatchQueue.main.async { done(list, fallback) } }
    }

    public func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) {
        guard ready else { return done(.failed("Calendar access is off.")) }
        source.save(draft) { [weak self] result in
            DispatchQueue.main.async {
                // Read the list at once rather than after the change settles,
                // so the tab does not show the old times meanwhile.
                if case .done = result { self?.load() }
                done(result)
            }
        }
    }

    public func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) {
        guard ready else { return done(.failed("Calendar access is off.")) }
        source.delete(id: id, startMs: startMs) { [weak self] result in
            DispatchQueue.main.async {
                if case .done = result { self?.load() }
                done(result)
            }
        }
    }

    public func browse(fromMs: Int, toMs: Int) {
        guard browsing.map({ $0 != (fromMs, toMs) }) ?? true else { return }
        browsing = (fromMs, toMs)
        loadRange()
    }

    public func endBrowse() {
        guard browsing != nil else { return }
        browsing = nil
        sentRange = nil
        model?.send(.calendarRangeClose)
    }

    /// Brings Calendar forward. No link from the event is followed.
    public func showInCalendar(startMs: Int) {
        model?.activateApp(.app(bundleId: CalendarText.appBundleId, tty: nil))
    }

    private func settingChanged(_ on: Bool) {
        wanted = on
        sent = nil
        sentRange = nil
        guard on else { return }
        switch source.access {
        case .granted:
            model?.calendarAccess = .granted
            load()
        case .denied:
            model?.calendarAccess = .denied
        case .unknown:
            model?.calendarAccess = .unknown
            guard !asked else { return }
            asked = true
            source.requestAccess { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.model?.calendarAccess = ok ? .granted : .denied
                    if ok && self.wanted { self.load() }
                }
            }
        }
    }

    private func accessMayHaveChanged() {
        guard wanted, let model else { return }
        let access = source.access
        guard access != model.calendarAccess, access != .unknown else { return }
        model.calendarAccess = access
        if access == .granted { load() }
    }

    /// The calendars changed, or time moved: read again, once things settle.
    func changed() {
        guard wanted, source.access == .granted else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.load() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
    }

    private func load() {
        loadRange()
        let from = now()
        source.events(from: from, to: from.addingTimeInterval(Self.horizon)) { [weak self] events in
            DispatchQueue.main.async {
                guard let self, self.wanted, events != self.sent else { return }
                self.sent = events
                self.model?.send(.calendarEvents(events))
            }
        }
    }

    private func loadRange() {
        guard ready, let (from, to) = browsing else { return }
        source.events(from: Date(ms: from), to: Date(ms: to)) { [weak self] events in
            DispatchQueue.main.async {
                guard let self, self.ready, let b = self.browsing, b == (from, to) else { return }
                if let s = self.sentRange, s.from == from, s.to == to, s.events == events { return }
                self.sentRange = (from, to, events)
                self.model?.send(.calendarRange(fromMs: from, toMs: to, events: events))
            }
        }
    }
}
