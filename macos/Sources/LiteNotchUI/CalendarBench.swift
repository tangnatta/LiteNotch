import AppKit

#if LITENOTCH_BENCH
    // Benchmark builds only (`build-app.sh --bench`): the Calendar tab on a
    // stand-in calendar, so a run never asks for the real one, and its window
    // read further and further as scrolling through months does
    // (`calendarscroll`).

    /// Ten events a day with realistic text, in memory.
    final class BenchCalendarSource: CalendarSource {
        var access: CalendarAccess { .granted }
        var onChange: (() -> Void)?
        func requestAccess(_ done: @escaping (Bool) -> Void) { done(true) }
        func events(from: Date, to: Date, _ done: @escaping ([CalendarEventInput]) -> Void) {
            let day = 86_400_000
            let a = Int(from.timeIntervalSince1970 * 1000) / day
            let b = Int(to.timeIntervalSince1970 * 1000) / day
            var out: [CalendarEventInput] = []
            for d in a..<b {
                for k in 0..<10 {
                    let s = d * day + (8 + k) * 3_600_000
                    var e = CalendarEventInput(
                        id: "bench-\(d)-\(k)", title: "Weekly sync with the platform team \(k)", startMs: s,
                        endMs: s + 2_700_000)
                    e.calendar = "Work"
                    e.location = "Meeting room \(k) / https://meet.example.com/abc-defg-hij"
                    out.append(e)
                }
            }
            done(out)
        }
        func detail(id: String, startMs: Int, _ done: @escaping (EventDetailInput?) -> Void) { done(nil) }
        func writableCalendars(_ done: @escaping ([CalendarChoice], String?) -> Void) { done([], nil) }
        func save(_ draft: EventDraft, _ done: @escaping (CalendarWriteResult) -> Void) {}
        func delete(id: String, startMs: Int, _ done: @escaping (CalendarWriteResult) -> Void) {}
    }

    @MainActor
    public enum CalendarBench {
        /// Starts a calendar observer on the stand-in source, kept for the run.
        public static func start(model: AppModel) {
            let o = CalendarObserver(model: model, source: BenchCalendarSource(), now: Date.init, debounce: 0)
            o.start()
            observer = o
        }
        private static var observer: CalendarObserver?

        /// One step of scrolling the real list with the wheel, as a person
        /// does: up into the past for 100 steps, then down for 100.
        public static func step(_ n: Int) {
            let up = n % 200 < 100
            for w in NSApp.windows where w.isVisible {
                guard let list = scrollViews(in: w.contentView).first(where: { $0.documentView?.frame.height ?? 0 > 400 }),
                    let e = CGEvent(
                        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: up ? 300 : -300, wheel2: 0,
                        wheel3: 0)
                else { continue }
                // Over the list: the event's place is otherwise the real pointer's.
                let p = w.convertPoint(toScreen: list.convert(NSPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil))
                e.location = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
                if let ev = NSEvent(cgEvent: e) { list.scrollWheel(with: ev) }
            }
        }
        private static func scrollViews(in view: NSView?) -> [NSScrollView] {
            guard let view else { return [] }
            return (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews(in: $0) }
        }
    }
#endif
