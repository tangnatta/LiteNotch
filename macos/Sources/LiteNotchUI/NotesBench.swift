import AppKit

#if LITENOTCH_BENCH
    // Benchmark builds only (`build-app.sh --bench`): the Notes tab on a
    // stand-in source, so a run never asks to control Notes, and typing into
    // the open note's editor for the `notestyping` scenario.

    /// One long note in memory: a title, styled paragraphs, the three lists
    /// and a table, about 200 lines.
    public final class BenchNotesSource: NotesSource {
        private var html: String
        public init() {
            var b = NoteStyle()
            b.bold = true
            var t = NoteStyle()
            (t.size, t.bold) = (1, true)
            var lines = [NoteLine(runs: [NoteRun("Benchmark note", t)])]
            for i in 0..<40 {
                lines.append(NoteLine(runs: [NoteRun("Paragraph \(i) with "), NoteRun("bold", b), NoteRun(" text in it.")]))
                lines.append(NoteLine(list: .bullet, depth: 1, runs: [NoteRun("bullet \(i)")]))
                lines.append(NoteLine(list: .dash, depth: 2, runs: [NoteRun("dash \(i)")]))
                lines.append(NoteLine(runs: [NoteRun("between \(i)")]))
                lines.append(NoteLine(list: .number, depth: 1, runs: [NoteRun("step \(i)")]))
            }
            lines.append(NoteLine(cells: (0..<5).map { r in (0..<4).map { c in [NoteRun("r\(r)c\(c)")] } }))
            lines.append(NoteLine(runs: [NoteRun("end")]))
            html = NoteDoc.empty.html(lines: lines)
        }
        public func list() async throws -> [NoteSummary] {
            [NoteSummary(id: "bench", name: "Benchmark note", modified: 0, locked: false)]
        }
        public func read(id: String) async throws -> NoteBody {
            NoteBody(id: id, text: NoteDoc(html: html)?.text ?? "", html: html, attachments: 0, locked: false)
        }
        public func write(id: String, html: String) async throws { self.html = html }
        public func create(html: String) async throws -> String { "bench" }
        public func delete(id: String) async throws {}
        public func show(id: String) {}
        public func search(_ query: String) async throws -> [String] {
            html.localizedStandardContains(query) ? ["bench"] : []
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
