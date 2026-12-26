import AppKit

#if LITENOTCH_BENCH
    // Benchmark builds only (`build-app.sh --bench`): the Notes tab on a
    // stand-in source, so a run never asks to control Notes, and typing into
    // the open note's editor for the `notestyping` scenario.

    /// One long note in memory: a title, styled paragraphs, the three lists
    /// and a table, about 200 lines.
    public final class BenchNotesSource: NotesSource {
        private var bodies: [String: String] = [:]
        private let count: Int
        /// `count` notes (`bench`, `bench-1`, …); note `i` has 200 + 400·(i mod 10) lines.
        public init(count: Int = 1) { self.count = count }
        private static func make(lines n: Int) -> String {
            var b = NoteStyle()
            b.bold = true
            var t = NoteStyle()
            (t.size, t.bold) = (1, true)
            var lines = [NoteLine(runs: [NoteRun("Benchmark note", t)])]
            for i in 0..<n / 5 {
                lines.append(NoteLine(runs: [NoteRun("Paragraph \(i) with "), NoteRun("bold", b), NoteRun(" text in it.")]))
                lines.append(NoteLine(list: .bullet, depth: 1, runs: [NoteRun("bullet \(i)")]))
                lines.append(NoteLine(list: .dash, depth: 2, runs: [NoteRun("dash \(i)")]))
                lines.append(NoteLine(runs: [NoteRun("between \(i)")]))
                lines.append(NoteLine(list: .number, depth: 1, runs: [NoteRun("step \(i)")]))
            }
            lines.append(NoteLine(cells: (0..<5).map { r in (0..<4).map { c in [NoteRun("r\(r)c\(c)")] } }))
            lines.append(NoteLine(runs: [NoteRun("end")]))
            return NoteDoc.empty.html(lines: lines)
        }
        private func html(_ id: String) -> String {
            if let h = bodies[id] { return h }
            let i = Int(id.dropFirst(6)) ?? 0
            let h = Self.make(lines: 200 + 400 * (i % 10))
            bodies[id] = h
            return h
        }
        public func list() async throws -> [NoteSummary] {
            (0..<count).map { i in
                NoteSummary(id: i == 0 ? "bench" : "bench-\(i)", name: "Benchmark note \(i)", modified: 0, locked: false)
            }
        }
        public func read(id: String) async throws -> NoteBody {
            let h = html(id)
            return NoteBody(id: id, text: NoteDoc(html: h)?.text ?? "", html: h, attachments: 0, locked: false)
        }
        public func write(id: String, html: String) async throws { bodies[id] = html }
        public func create(html: String) async throws -> String { "bench" }
        public func delete(id: String) async throws {}
        public func show(id: String) {}
        public func search(_ query: String) async throws -> [String] {
            (0..<count).map { $0 == 0 ? "bench" : "bench-\($0)" }.filter { html($0).localizedStandardContains(query) }
        }
    }

    @MainActor
    public enum NotesBench {
        /// Types `text` at the end of the open note's editor, as keystrokes do.
        /// The open note's text view, set by the editor when it is made.
        static weak var textView: NoteTextView?

        public static func type(_ text: String) {
            guard let tv = textView, tv.window != nil, tv.isEditable else { return }
            let end = (tv.string as NSString).length
            if tv.selectedRange().location != end { tv.setSelectedRange(NSRange(location: end, length: 0)) }
            if text == "\n" {
                tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            } else {
                tv.insertText(text, replacementRange: tv.selectedRange())
            }
        }
    }
#endif
