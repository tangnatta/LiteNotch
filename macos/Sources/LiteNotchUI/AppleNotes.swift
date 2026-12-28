import AppKit
import Foundation

// The Notes tab's model: every Apple Note listed, one open in a plain-text
// editor, kept in step with Notes.app. Notes has no change notification, so
// syncing is event-driven: when the tab opens, about a second after typing
// stops, and when Notes.app stops being the front app. A conflict (the note
// changed in Notes and here since the last sync) is never settled silently:
// the user keeps one side or both. Reading and writing go through a
// `NotesSource` (`OsaNotesSource` in the app, a fake in tests).

public struct NoteSummary: Equatable, Identifiable, Decodable {
    public var id: String
    public var name: String
    public var modified: Double  // seconds since 1970
    public var locked: Bool
}

public struct NoteBody: Equatable, Decodable {
    public var id: String
    public var text: String  // Notes' own `plaintext`
    public var html: String
    public var attachments: Int
    public var locked: Bool

    /// Attachments that are not tables: Notes counts each table as one, but
    /// a table is in the HTML and survives a write; a picture or file is not.
    public var pictures: Int {
        max(attachments - html.components(separatedBy: "<table").count + 1, 0)
    }
}

public protocol NotesSource: AnyObject {
    func list() async throws -> [NoteSummary]
    func read(id: String) async throws -> NoteBody
    /// Replaces the note's body; Notes takes the first line as its name.
    func write(id: String, html: String) async throws
    /// Makes a note in the default folder and returns its id.
    func create(html: String) async throws -> String
    /// Moves the note to Recently Deleted (Notes keeps it 30 days).
    func delete(id: String) async throws
    func show(id: String)
    /// Ids of unlocked notes whose text holds `query`, ignoring case and accents.
    func search(_ query: String) async throws -> [String]
}

public struct NotesError: Error, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// A line-by-line diff of a conflict, like `git diff`: Notes' version is
/// the old side, the editor's the new.
public enum NoteDiff {
    public enum Kind: Equatable { case same, mine, notes, skipped }
    public struct Row: Equatable {
        public let kind: Kind
        /// The line; for `skipped`, how many unchanged lines it stands for.
        public let text: String
    }

    /// Unchanged runs longer than `context * 2 + 1` keep `context` lines on
    /// each side of a change and fold the rest into one `skipped` row.
    public static func rows(mine: String, notes: String, context: Int = 2) -> [Row] {
        let a = notes.components(separatedBy: "\n"), b = mine.components(separatedBy: "\n")
        let m = NoteDoc.matches(a, b)  // mine index -> Notes index
        var out: [Row] = []
        var added: [Row] = []
        var i = 0
        // As git: within a change, Notes' lines (removed) before yours (added).
        func flush(to j: Int) {
            while i < j { out.append(Row(kind: .notes, text: a[i])); i += 1 }
            out += added
            added = []
        }
        for k in b.indices {
            if let j = m[k] {
                flush(to: j)
                out.append(Row(kind: .same, text: b[k]))
                i = j + 1
            } else {
                added.append(Row(kind: .mine, text: b[k]))
            }
        }
        flush(to: a.count)
        return fold(out, context)
    }

    /// The rows side by side: Notes' on the left, yours on the right. A
    /// change pairs its removed and added lines; the shorter side gets
    /// blanks (nil), so the lines after it stay level.
    public static func sideBySide(_ rows: [Row]) -> [(left: Row?, right: Row?)] {
        var out: [(left: Row?, right: Row?)] = []
        var r = 0
        while r < rows.count {
            guard rows[r].kind == .notes || rows[r].kind == .mine else {
                out.append((rows[r], rows[r]))
                r += 1
                continue
            }
            var left: [Row] = [], right: [Row] = []
            while r < rows.count, rows[r].kind == .notes { left.append(rows[r]); r += 1 }
            while r < rows.count, rows[r].kind == .mine { right.append(rows[r]); r += 1 }
            for k in 0..<max(left.count, right.count) {
                out.append((k < left.count ? left[k] : nil, k < right.count ? right[k] : nil))
            }
        }
        return out
    }

    private static func fold(_ rows: [Row], _ context: Int) -> [Row] {
        var out: [Row] = []
        var r = 0
        while r < rows.count {
            guard rows[r].kind == .same else { out.append(rows[r]); r += 1; continue }
            var e = r
            while e < rows.count, rows[e].kind == .same { e += 1 }
            let head = r == 0 ? 0 : context, tail = e == rows.count ? 0 : context
            if e - r > head + tail + 1 {
                out += rows[r..<r + head]
                out.append(Row(kind: .skipped, text: "\(e - r - head - tail)"))
                out += rows[e - tail..<e]
            } else {
                out += rows[r..<e]
            }
            r = e
        }
        return out
    }
}

public enum NotesText {
    /// Whether the note can be edited here without losing anything: not
    /// locked (scripts get no text), no picture or file (writing the body
    /// back drops it: tried on a scratch note, Dec 2026) and HTML that
    /// `NoteDoc` can map line for line.
    public static func editable(_ note: NoteBody) -> Bool {
        !note.locked && note.pictures == 0 && NoteDoc(html: note.html) != nil
    }

    /// The list's search: names holding `query`, whatever the case or accents.
    static func matching(_ notes: [NoteSummary], _ query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? notes : notes.filter { $0.name.localizedStandardContains(q) }
    }

    /// Name matches first, then notes found only by their text, each in list order.
    static func matching(_ notes: [NoteSummary], _ query: String, content: Set<String>) -> [NoteSummary] {
        let byName = matching(notes, query)
        let named = Set(byName.map(\.id))
        return byName + notes.filter { content.contains($0.id) && !named.contains($0.id) }
    }

    /// Asks the source after typing pauses; nil when cancelled (newer typing) or too short.
    static func searchContent(_ source: NotesSource, _ query: String, pause: Duration = .milliseconds(400)) async -> Set<String>? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, (try? await Task.sleep(for: pause)) != nil else { return nil }
        let ids = (try? await source.search(q)) ?? []
        return Task.isCancelled ? nil : Set(ids)
    }

    public static func count(_ n: Int) -> String { n == 1 ? "1 note" : "\(n) notes" }

    /// A list row's date: the time today, "Yesterday", else the short date.
    public static func rowDate(_ modified: Date, now: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if calendar.isDate(modified, inSameDayAs: now) { return modified.formatted(style) }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(modified, inSameDayAs: y) {
            return "Yesterday"
        }
        style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return modified.formatted(style)
    }

    /// Why an open note cannot be edited here, in one line.
    public static func readOnlyReason(_ o: NotesStore.Open) -> String {
        if o.locked { return "Locked: open it in Notes." }
        if o.attachments > 0 { return "Has a picture or file, which saving here would remove: edit it in Notes." }
        return "Laid out in a way this editor cannot keep: edit it in Notes."
    }

    /// Notes' keys the editor answers (`RichNoteController.shortcut`), for Settings › Notes.
    public static let shortcuts: [(action: String, keys: String)] = [
        ("Bold", "\u{2318}B"), ("Italic", "\u{2318}I"), ("Underline", "\u{2318}U"), ("Strikethrough", "\u{21E7}\u{2318}X"),
        ("Title", "\u{21E7}\u{2318}T"), ("Heading", "\u{21E7}\u{2318}H"), ("Body", "\u{21E7}\u{2318}B"),
        ("Monostyled", "\u{21E7}\u{2318}M"), ("Bulleted list", "\u{21E7}\u{2318}7"), ("Dashed list", "\u{21E7}\u{2318}8"),
        ("Numbered list", "\u{21E7}\u{2318}9"), ("Nest a list item", "Tab / \u{21E7}Tab"),
    ]

    /// What Notes does not let another app change, in one paragraph.
    public static let limits =
        "Notes with a picture, file or drawing, and locked notes, open read-only: Notes gives other apps no way to keep them. Checklists show as bullets without ticks, and highlight and block quote are not kept."

    /// The text the editor shows: `NoteDoc`'s lines, else Notes' plaintext.
    public static func text(_ note: NoteBody) -> String {
        text(note, doc: NoteDoc(html: note.html))
    }

    /// The same with the note's HTML already parsed.
    static func text(_ note: NoteBody, doc: NoteDoc?) -> String { doc?.text ?? note.text }

    /// Notes' HTML for plain text: one `div` per line, the first a heading
    /// when the note had one.
    public static func html(_ text: String, heading: Bool) -> String {
        text.components(separatedBy: "\n").enumerated().map { i, line in
            let body = line.isEmpty ? "<br>" : escape(line)
            return i == 0 && heading && !line.isEmpty ? "<div><h1>\(body)</h1></div>" : "<div>\(body)</div>"
        }.joined()
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
    ]

    /// The entities HTML also reads without a `;` that Notes uses.
    private static let legacy = [("amp", "&"), ("lt", "<"), ("gt", ">"), ("quot", "\""), ("nbsp", "\u{00A0}")]

    /// HTML text to plain text in one pass: the named entities above and any
    /// numeric one (`&#62;`, `&#x3E;`); anything else stays as written.
    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = Substring(s)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            if let semi = rest.prefix(12).firstIndex(of: ";") {
                let name = rest[rest.index(after: rest.startIndex)..<semi]
                var value = named[String(name)]
                if value == nil, name.hasPrefix("#") {
                    let hex = name.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                    let digits = name.dropFirst(hex ? 2 : 1)
                    if let n = UInt32(digits, radix: hex ? 16 : 10), let c = Unicode.Scalar(n) { value = String(c) }
                }
                if let value {
                    out += value
                    rest = rest[rest.index(after: semi)...]
                    continue
                }
            }
            // Notes writes some entities without their `;` (`=&gt x`); HTML reads
            // these as the character, and keeping them literal re-escaped them on
            // every save (`=>` became `=&ampampgt`).
            if let (name, value) = legacy.first(where: { rest.dropFirst().hasPrefix($0.0) }) {
                out += value
                rest = rest.dropFirst(name.count + 1)
                continue
            }
            out += "&"
            rest = rest.dropFirst()
        }
        return out + rest
    }
}

/// A note's HTML as editable lines: each top-level `div` is a line, each
/// list item a line written `• item`, `– item` or `1. item` (two spaces
/// more per nesting level), each table one line. Every line also carries its
/// content with formatting (`NoteLine`), which the rich editor edits.
/// Writing back keeps the HTML of every line whose content did not change,
/// so Notes' own markup is only rebuilt for lines the user edited.
/// Anything it cannot map (a picture, text outside a block, a line break in
/// the middle of a line) gives `nil`: such notes are edited in Notes.
public struct NoteDoc: Equatable {
    struct Line: Equatable {
        var text: String
        /// The line's HTML, `div` or `li`.
        var html: String
        /// For an item: its depth (1 = top) and its list's opening tag.
        var depth = 0
        var list = ""
        /// Around the line's one text run, when it has exactly one.
        var around: (String, String)?
        var content = NoteLine()

        static func == (a: Line, b: Line) -> Bool {
            a.text == b.text && a.html == b.html && a.depth == b.depth && a.list == b.list && a.content == b.content
        }
    }

    var lines: [Line]

    public var text: String { lines.map(\.text).joined(separator: "\n") }
    public var contents: [NoteLine] { lines.map(\.content) }

    static let bullet = "\u{2022} "
    static let dash = "\u{2013} "
    static let dashList = "<ul class=\"Apple-dash-list\">"
    static let empty = NoteDoc(lines: [])

    private init(lines: [Line]) { self.lines = lines }

    // MARK: Reading

    enum Token {
        case open(String, String)  // name, raw
        case close(String, String)
        case text(String)
    }

    static func tokens(_ html: String) -> [Token]? {
        var out: [Token] = []
        var i = html.startIndex
        while i < html.endIndex {
            if html[i] == "<" {
                guard let close = html[i...].firstIndex(of: ">") else { return nil }
                let raw = String(html[i...close])
                let inner = raw.dropFirst().dropLast()
                let isClose = inner.hasPrefix("/")
                let name = inner.drop(while: { $0 == "/" }).prefix(while: { $0.isLetter || $0.isNumber }).lowercased()
                guard !name.isEmpty else { return nil }
                out.append(isClose ? .close(name, raw) : .open(name, raw))
                i = html.index(after: close)
            } else {
                let next = html[i...].firstIndex(of: "<") ?? html.endIndex
                out.append(.text(String(html[i..<next])))
                i = next
            }
        }
        return out
    }

    /// The tokens up to the one closing the element opened at `start`.
    private static func element(_ t: [Token], _ start: Int) -> Int? {
        guard case .open(let name, _) = t[start] else { return nil }
        var depth = 0
        for j in start..<t.count {
            switch t[j] {
            case .open(let n, _) where n == name: depth += 1
            case .close(let n, _) where n == name:
                depth -= 1
                if depth == 0 { return j }
            default: break
            }
        }
        return nil
    }

    private static func raw(_ t: ArraySlice<Token>) -> String {
        t.map {
            switch $0 {
            case .open(_, let r), .close(_, let r): r
            case .text(let s): s
            }
        }.joined()
    }

    /// A line's text, runs and, when it is one run, what surrounds it. A
    /// `br` may only end the line (or be all of it).
    private static func line(_ t: ArraySlice<Token>, html: String, base: NoteStyle = NoteStyle()) -> Line? {
        let inner = t.dropFirst().dropLast()
        guard let runs = NoteRich.runs(inner, base: base) else { return nil }
        var spans: [Int] = []
        for (k, tok) in zip(inner.indices, inner) {
            if case .text(let s) = tok, !s.isEmpty { spans.append(k) }
        }
        var l = Line(text: runs.map(\.text).joined(), html: html, content: NoteLine(runs: runs))
        if spans.count == 1 {
            l.around = (raw(t[t.startIndex..<spans[0]]), raw(t[(spans[0] + 1)..<t.endIndex]))
        }
        return l
    }

    private static func blank(_ tok: Token) -> Bool {
        if case .text(let s) = tok { return s.allSatisfy(\.isWhitespace) }
        return false
    }

    /// A `div` holding Notes' table (`<object><table>`), as one line.
    private static func table(_ t: [Token], _ from: Int, _ to: Int) -> Line? {
        var rows: [[[NoteRun]]] = []
        var j = from + 1
        while j < to {
            switch t[j] {
            case .open("tr", _): rows.append([])
            case .open(let n, _) where n == "td" || n == "th":
                guard let end = element(t, j), !rows.isEmpty else { return nil }
                // A cell's lines (`div`s) read as one, joined by a space.
                var cell: [NoteRun] = []
                var k = j + 1
                while k < end {
                    if case .open("div", _) = t[k], let e = element(t, k) {
                        guard let r = NoteRich.runs(t[(k + 1)..<e]) else { return nil }
                        if !cell.isEmpty && !r.isEmpty { cell.append(NoteRun(" ")) }
                        cell += r
                        k = e + 1
                    } else if blank(t[k]) {
                        k += 1
                    } else {
                        guard let r = NoteRich.runs(t[k...k]) else { return nil }
                        cell += r
                        k += 1
                    }
                }
                rows[rows.count - 1].append(NoteRich.merged(cell))
                j = end
            case .open(let n, _) where ["object", "table", "tbody", "br"].contains(n): break
            case .close: break
            case let tok where blank(tok): break
            default: return nil
            }
            j += 1
        }
        guard !rows.isEmpty else { return nil }
        let content = NoteLine(cells: rows)
        let text = "\u{229E} " + rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: " / ")
        return Line(text: text, html: raw(t[from...to]), content: content)
    }

    private static func list(_ t: [Token], _ from: Int, _ to: Int, depth: Int, tag: String, into out: inout [Line]) -> Bool {
        var j = from + 1
        var number = 0
        let kind = NoteRich.kind(ofTag: tag)
        while j < to {
            if blank(t[j]) {
                j += 1
                continue
            }
            guard case .open(let n, let r) = t[j], let end = element(t, j) else { return false }
            switch n {
            case "li":
                guard var l = line(t[j...end], html: raw(t[j...end])) else { return false }
                l.depth = depth
                l.list = tag
                l.content.list = kind
                l.content.depth = depth
                number += 1
                l.text = NoteRich.marker(kind, depth: depth, number: number) + l.text
                out.append(l)
            case "ul", "ol":
                guard list(t, j, end, depth: depth + 1, tag: r, into: &out) else { return false }
            default: return false
            }
            j = end + 1
        }
        return true
    }

    public init?(html: String) {
        guard let t = Self.tokens(html) else { return nil }
        var out: [Line] = []
        var j = 0
        while j < t.count {
            if Self.blank(t[j]) {
                j += 1
                continue
            }
            guard case .open(let n, let r) = t[j], let end = Self.element(t, j) else { return nil }
            switch n {
            case "div" where t[(j + 1)..<end].contains(where: { if case .open("table", _) = $0 { true } else { false } }):
                guard let l = Self.table(t, j, end) else { return nil }
                out.append(l)
            case "div", "h1", "h2", "h3", "h4", "h5", "h6":
                var base = NoteStyle()
                NoteRich.apply(n, r, to: &base)
                guard let l = Self.line(t[j...end], html: Self.raw(t[j...end]), base: base) else { return nil }
                out.append(l)
            case "ul", "ol":
                guard Self.list(t, j, end, depth: 1, tag: r, into: &out) else { return nil }
            default: return nil
            }
            j = end + 1
        }
        lines = out
    }

    /// The editor's text for lines: markers before items, numbers counted
    /// per list and level.
    public static func text(_ lines: [NoteLine]) -> String {
        var counter = NoteRich.Counter()
        return lines.map { l in
            let number = counter.next(l)
            if let rows = l.cells {
                return "\u{229E} " + rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: " / ")
            }
            return NoteRich.marker(l.list, depth: l.depth, number: number) + l.plain
        }.joined(separator: "\n")
    }

    // MARK: Writing

    /// Depth of an edited line: `• `, `– ` or `1. ` after pairs of spaces;
    /// 0 for a plain line. Its list kind.
    static func itemDepth(_ s: String) -> (Int, String, NoteLine.List) {
        let spaces = s.prefix(while: { $0 == " " }).count
        let rest = s.dropFirst(spaces)
        if rest.hasPrefix(bullet) { return (spaces / 2 + 1, String(rest.dropFirst(bullet.count)), .bullet) }
        if rest.hasPrefix(dash) { return (spaces / 2 + 1, String(rest.dropFirst(dash.count)), .dash) }
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        if !digits.isEmpty, rest.dropFirst(digits.count).hasPrefix(". ") {
            return (spaces / 2 + 1, String(rest.dropFirst(digits.count + 2)), .number)
        }
        return (0, s, .none)
    }

    /// Indices of `new` items equal to an old one, matched in order:
    /// common ends first, the middle by longest common subsequence.
    static func matches<T: Equatable>(_ old: [T], _ new: [T]) -> [Int: Int] {
        var m: [Int: Int] = [:]
        var a = 0
        while a < old.count, a < new.count, old[a] == new[a] {
            m[a] = a
            a += 1
        }
        var bo = old.count, bn = new.count
        while bo > a, bn > a, old[bo - 1] == new[bn - 1] {
            bo -= 1
            bn -= 1
            m[bn] = bo
        }
        let o = Array(old[a..<bo]), n = Array(new[a..<bn])
        // shortcut: a middle over a million cells is taken as all changed; edits between syncs are small.
        guard !o.isEmpty, !n.isEmpty, o.count * n.count <= 1_000_000 else { return m }
        var lcs = Array(repeating: Array(repeating: 0, count: n.count + 1), count: o.count + 1)
        for i in stride(from: o.count - 1, through: 0, by: -1) {
            for k in stride(from: n.count - 1, through: 0, by: -1) {
                lcs[i][k] = o[i] == n[k] ? lcs[i + 1][k + 1] + 1 : max(lcs[i + 1][k], lcs[i][k + 1])
            }
        }
        var i = 0, k = 0
        while i < o.count, k < n.count {
            if o[i] == n[k] {
                m[a + k] = a + i
                i += 1
                k += 1
            } else if lcs[i + 1][k] >= lcs[i][k + 1] {
                i += 1
            } else {
                k += 1
            }
        }
        return m
    }

    /// The tag for a new item: the nearby list's (its class) when it is of
    /// the same kind, else Notes' own for that kind.
    private static func tag(_ kind: NoteLine.List, near: String?) -> String {
        near.flatMap { NoteRich.kind(ofTag: $0) == kind ? $0 : nil } ?? NoteRich.tag(kind)
    }

    /// The note's HTML with its lines replaced by plain `text` (markers for
    /// items); an edited line that was one run keeps that run's styling.
    public func html(for text: String) -> String {
        let new = text.components(separatedBy: "\n")
        let m = Self.matches(lines.map(\.text), new)
        var out: [Line] = []
        var lastOld = -1
        for (k, s) in new.enumerated() {
            if let o = m[k] {
                out.append(lines[o])
                lastOld = o
                continue
            }
            // The old line this one most likely replaces: the next unmatched one.
            let nextOld = lastOld + 1
            let replaced = nextOld < lines.count && !m.values.contains(nextOld) ? lines[nextOld] : nil
            if replaced != nil { lastOld = nextOld }
            let (depth, body, kind) = Self.itemDepth(s)
            let near = replaced.flatMap { $0.depth > 0 ? $0.list : nil } ?? out.last(where: { $0.depth > 0 })?.list
            var l = Line(text: s, html: "", depth: depth, list: depth > 0 ? Self.tag(kind, near: near) : "")
            if let r = replaced, let (pre, post) = r.around, (r.depth > 0) == (depth > 0), !body.isEmpty {
                l.html = pre + NotesText.escape(body) + post
            } else if depth > 0 {
                l.html = "<li>\(body.isEmpty ? "<br>" : NotesText.escape(body))</li>"
            } else {
                l.html = "<div>\(body.isEmpty ? "<br>" : NotesText.escape(body))</div>"
            }
            out.append(l)
        }
        return Self.assemble(out)
    }

    /// The note's HTML for `new` lines: a line whose content is unchanged
    /// keeps its HTML; the others are written in Notes' markup.
    public func html(lines new: [NoteLine]) -> String {
        let m = Self.matches(lines.map(\.content), new)
        var out: [Line] = []
        for (k, c) in new.enumerated() {
            if let o = m[k] {
                out.append(lines[o])
                continue
            }
            let near = out.last(where: { $0.depth > 0 })?.list
            out.append(
                Line(
                    text: "", html: NoteRich.html(c), depth: c.cells == nil ? c.depth : 0,
                    list: c.depth > 0 && c.cells == nil ? Self.tag(c.list, near: near) : "", content: c))
        }
        return Self.assemble(out)
    }

    private static func assemble(_ out: [Line]) -> String {
        var html = ""
        var open: [String] = []  // opening tags of the lists open now
        func close() { html += open.removeLast().hasPrefix("<ol") ? "</ol>" : "</ul>" }
        for l in out {
            let tag = l.list.isEmpty ? dashList : l.list
            while open.count > l.depth { close() }
            // Another kind of list at the same level is a list of its own.
            if l.depth > 0, open.count == l.depth, open[l.depth - 1] != tag { close() }
            while open.count < l.depth {
                html += tag
                open.append(tag)
            }
            html += l.html
        }
        while !open.isEmpty { close() }
        return html
    }
}

/// What a sync does, given the text at the last sync (`base`), the editor's
/// (`local`) and Notes' (`remote`).
public enum NotesSync: Equatable {
    case nothing, write, take, conflict

    public static func decide<T: Equatable>(base: T, local: T, remote: T) -> NotesSync {
        if local == remote { return .nothing }
        if remote == base { return .write }
        if local == base { return .take }
        return .conflict
    }
}

/// What a sync compares: a note's content with formatting when it can be
/// read as lines, else Notes' plain text.
struct NoteSnapshot: Equatable {
    var text: String
    var lines: [NoteLine]?

    static func == (a: NoteSnapshot, b: NoteSnapshot) -> Bool {
        if let x = a.lines, let y = b.lines { return x == y }
        return a.text == b.text
    }
}

@MainActor
public final class NotesStore: ObservableObject {
    public struct Open: Equatable {
        public var id: String
        /// The editor's text (markers before items); follows `lines`.
        public var text: String {
            get { textFromLines ? NoteDoc.text(lines) : storedText }
            set {
                storedText = newValue
                textFromLines = false
            }
        }
        var storedText: String
        /// Typing set only `lines`: the text is worked out when read, not on every key.
        var textFromLines = false
        /// The text's first line, without working out the rest.
        public var title: String {
            let t = textFromLines ? NoteDoc.text(Array(lines.prefix(1))) : storedText
            return String(t.prefix(while: { $0 != "\n" }))
        }
        /// Notes' text at the last sync.
        public var base: String
        public var editable: Bool
        public var heading: Bool
        /// Notes' HTML at the last sync, as lines; what a write keeps.
        var doc: NoteDoc?
        /// Notes' HTML at the last sync, for notes `doc` cannot hold.
        var html = ""
        var locked = false
        /// Pictures and files, not tables.
        var attachments = 0
        /// The editor's content with formatting.
        public var lines: [NoteLine] = []
        /// The content at the last sync.
        var baseLines: [NoteLine]?
        /// Goes up whenever `lines` change from outside the editor (opening,
        /// taking Notes' version), so the editor redraws only then.
        public var revision = 0
    }

    @Published public private(set) var notes: [NoteSummary] = []
    /// Typing changes `open` without publishing (`changed`): republishing on
    /// every key rebuilt the whole Notes pane (bench `notestyping`).
    public private(set) var open: Open? {
        get { openNote }
        set {
            objectWillChange.send()
            openNote = newValue
        }
    }
    private var openNote: Open?
    /// Notes' text when it and the editor both changed since the last sync.
    @Published public private(set) var conflict: String?
    private var conflictDoc: NoteDoc?
    /// The open note is gone from Notes; the editor still has its text.
    @Published public private(set) var missing = false
    @Published public private(set) var error: String?
    @Published public private(set) var loading = false
    /// A sync's write is on its way; `saved` once it got there, until typing.
    @Published public private(set) var saving = false
    @Published public private(set) var saved = false
    /// Truly no notes: a failed read says why instead.
    var isEmpty: Bool { notes.isEmpty && !loading && error == nil }

    let source: NotesSource
    /// Whether the tab is showing; Notes is only asked while it is.
    public var active = false {
        didSet { if active && !oldValue { Task { await refresh() } } }
    }
    private var saveTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var revisions = 0
    var saveDelay: UInt64 = 1_000_000_000

    public init(source: NotesSource) {
        self.source = source
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.Notes" else { return }
            Task { @MainActor in
                guard let self, self.active else { return }
                await self.refresh()
            }
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func attempt<T>(_ work: () async throws -> T) async -> T? {
        do {
            let r = try await work()
            error = nil
            return r
        } catch let e as NotesError {
            error = e.message
        } catch {
            self.error = "Notes did not answer."
        }
        return nil
    }

    private func nextRevision() -> Int {
        revisions += 1
        return revisions
    }

    /// Reads the list and, when a note is open, syncs it.
    public func refresh() async {
        loading = true
        if let list = await attempt({ try await source.list() }) { notes = list }
        loading = false
        await sync()
    }

    /// The open note as Notes has it now.
    private func load(_ id: String, _ body: NoteBody) -> Open {
        let doc = NoteDoc(html: body.html)
        let text = NotesText.text(body, doc: doc)
        return Open(
            id: id, storedText: text, base: text, editable: NotesText.editable(body),
            heading: body.html.hasPrefix("<div><h1>"), doc: doc, html: body.html,
            locked: body.locked, attachments: body.pictures, lines: doc?.contents ?? [], baseLines: doc?.contents,
            revision: nextRevision())
    }

    public func openNote(_ id: String) async {
        await flush()
        guard let body = await attempt({ try await source.read(id: id) }) else { return }
        open = load(id, body)
        conflict = nil
        missing = false
        saved = false
    }

    public func close() async {
        await flush()
        open = nil
        conflict = nil
        missing = false
    }

    /// Deletes the open note without saving pending typing first.
    public func deleteOpen() async {
        guard let id = open?.id else { return }
        saveTask?.cancel()
        guard await attempt({ try await source.delete(id: id) }) != nil else { return }
        open = nil
        conflict = nil
        missing = false
        notes.removeAll { $0.id == id }
    }

    public func newNote() async {
        await flush()
        guard let id = await attempt({ try await source.create(html: NotesText.html("New note", heading: true)) })
        else { return }
        await openNote(id)
        if let list = await attempt({ try await source.list() }) { notes = list }
    }

    /// Plain-text editing: markers make items; a changed line that was one
    /// run keeps its styling.
    public func edit(_ text: String) {
        guard let o = open, o.editable, conflict == nil, !missing, text != o.text else { return }
        let lines = o.doc.flatMap { NoteDoc(html: $0.html(for: text)) }?.contents ?? o.lines
        changed(text: text, lines: lines)
    }

    /// The rich editor's content.
    public func edit(lines: [NoteLine]) {
        guard let o = open, o.editable, conflict == nil, !missing, lines != o.lines else { return }
        changed(text: nil, lines: lines)
    }

    /// `text` nil: it follows `lines`, worked out only when read (not per key).
    private func changed(text: String?, lines: [NoteLine]) {
        var next = openNote
        if let text { next?.text = text } else { next?.textFromLines = true }
        next?.lines = lines
        // Only the header (the first line) shows typed text outside the editor.
        if next?.title != openNote?.title { objectWillChange.send() }
        openNote = next
        if saved { saved = false }
        saveTask?.cancel()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Saves pending typing now (leaving the note or the tab).
    public func flush() async {
        saveTask?.cancel()
        saveTask = nil
        await sync()
    }

    private func snapshot(_ o: Open) -> NoteSnapshot { NoteSnapshot(text: o.text, lines: o.doc == nil ? nil : o.lines) }

    /// Brings the open note and Notes in step, or reports a conflict.
    public func sync() async {
        guard let o = open, conflict == nil, !missing else { return }
        let remote: NoteBody
        do {
            remote = try await source.read(id: o.id)
        } catch let e as NotesError where e.message == OsaNotesMissing.message {
            missing = true
            return
        } catch {
            self.error = "Notes did not answer."
            return
        }
        guard let now = open, now.id == o.id else { return }
        // Typing that arrived while Notes was asked is the editor's content now.
        let local = snapshot(now)
        // Unchanged in Notes since the last sync: its HTML is parsed already.
        let remoteDoc = remote.html == now.html ? now.doc : NoteDoc(html: remote.html)
        let theirs = NoteSnapshot(text: NotesText.text(remote, doc: remoteDoc), lines: remoteDoc?.contents)
        switch NotesSync.decide(base: NoteSnapshot(text: o.base, lines: o.baseLines), local: local, remote: theirs) {
        case .nothing:
            open?.base = local.text
            open?.baseLines = remoteDoc?.contents
            open?.doc = remoteDoc
            open?.html = remote.html
        case .take:
            open = load(o.id, remote)
        case .conflict:
            conflict = theirs.text
            conflictDoc = remoteDoc
        case .write:
            // Notes' HTML now, not at the last sync: the same content, maybe restyled since.
            let html = (remoteDoc ?? .empty).html(lines: now.lines)
            // shortcut: a change in Notes between this read and the write is lost; Notes offers no compare-and-set.
            saving = true
            saved = false
            let written: Void? = await attempt({ try await source.write(id: o.id, html: html) })
            saving = false
            guard written != nil, open?.id == o.id else { return }
            saved = open?.lines == now.lines
            await settle(after: html, wrote: now)
        }
    }

    /// After a write, takes Notes' own rewrite of it as the base (it adds a
    /// `/` to links, turns a subheading bold, …), so that is not read as a
    /// change made in Notes next time. Typing since the write is kept.
    private func settle(after html: String, wrote: Open) async {
        let back = try? await source.read(id: wrote.id)
        guard let o = open, o.id == wrote.id else { return }
        let backDoc = back.flatMap { NoteDoc(html: $0.html) }
        let doc = backDoc ?? NoteDoc(html: html)
        open?.base = back.map { NotesText.text($0, doc: backDoc) } ?? wrote.text
        open?.baseLines = doc?.contents ?? wrote.lines
        open?.doc = doc
        open?.html = back?.html ?? html
        if o.lines == wrote.lines, let lines = doc?.contents, lines != o.lines {
            open?.lines = lines
            open?.text = NoteDoc.text(lines)
            open?.revision = nextRevision()
        }
    }

    /// The editor's content as HTML over the note's last-synced lines, so
    /// lists, titles and styled lines keep their formatting (also in a new note).
    private func mineHTML(_ o: Open) -> String {
        o.doc.map { $0.html(lines: o.lines) } ?? (o.html.isEmpty ? NotesText.html(o.text, heading: o.heading) : o.html)
    }

    /// The open note as Markdown, with the editor's unsaved typing.
    public var markdown: String? {
        guard let o = open else { return nil }
        if let theirs = conflict {
            return NoteMarkdown.from(html: conflictDoc.map { $0.html(lines: $0.contents) } ?? NotesText.html(theirs, heading: o.heading))
        }
        return NoteMarkdown.from(html: mineHTML(o))
    }

    public enum Keep { case mine, theirs, both }

    public func resolve(_ keep: Keep) async {
        guard let o = open else { return }
        let theirs = conflict
        switch keep {
        case .mine:
            let html = mineHTML(o)
            if missing {
                guard let id = await attempt({ try await source.create(html: html) }) else { return }
                open?.id = id
            } else {
                guard await attempt({ try await source.write(id: o.id, html: html) }) != nil else { return }
            }
            conflict = nil
            missing = false
            await settle(after: html, wrote: open ?? o)
        case .theirs, .both:
            guard theirs != nil else { return }
            if keep == .both {
                guard await attempt({ try await self.source.create(html: self.mineHTML(o)) }) != nil else { return }
            }
            if let body = try? await source.read(id: o.id) {
                open = load(o.id, body)
            } else {
                open?.text = theirs ?? o.text
                open?.base = open?.text ?? o.text
            }
        }
        conflict = nil
        conflictDoc = nil
        missing = false
        if let list = await attempt({ try await source.list() }) { notes = list }
    }
}

/// How `OsaNotesSource` says a note no longer exists.
public enum OsaNotesMissing {
    public static let message = "This note is no longer in Notes."
}

/// A note's HTML as Markdown for Notion or Obsidian (both read GitHub's
/// flavour): the first line a `#` title, Notes' headings, bold, italic,
/// strikethrough, monospaced text, links, lists (nested, numbered) and
/// tables. Pictures and other attachments are left out: their data is not
/// a file either app could find. Underline has no Markdown and is dropped.
public enum NoteMarkdown {
    private struct Run {
        var text: String
        var bold = false, italic = false, strike = false, code = false
        var href: String?
        /// Notes' title (1), heading (2) and subheading (3) styles.
        var heading = 0
        func sameStyle(_ o: Run) -> Bool {
            bold == o.bold && italic == o.italic && strike == o.strike && code == o.code && href == o.href
        }
    }

    public static func from(html: String) -> String {
        guard let t = NoteDoc.tokens(html) else {
            return NotesText.unescape(html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
        }
        var lines: [String] = []
        var runs: [Run] = []
        var prefix = ""
        var inBlock = 0
        var lists: [(ordered: Bool, n: Int)] = []
        var bold = 0, italic = 0, strike = 0, code = 0
        var hrefs: [String?] = []
        var fonts: [(heading: Int, code: Bool)] = []  // open `span` and `font` tags
        var breakPending = false
        var emitted = false  // a line came out of the block open now
        var rows: [[String]]?
        var row: [String] = []

        func flush(force: Bool) {
            breakPending = false
            guard !runs.isEmpty || force && !emitted else { return }
            // A line all in one heading style is a Markdown heading.
            let words = runs.filter { !$0.text.allSatisfy(\.isWhitespace) }
            let level = words.first?.heading ?? 0
            let heading = prefix.isEmpty && level > 0 && words.allSatisfy { $0.heading == level }
            if heading {
                runs = runs.map {
                    var r = $0; r.bold = false; return r
                }
            }
            let body = render(runs)
            runs = []
            if rows != nil { return }
            lines.append(
                heading ? String(repeating: "#", count: level) + " " + body : prefix.isEmpty ? escapeStart(body) : prefix + body)
            emitted = true
            // A line broken inside an item continues under it.
            prefix = String(repeating: " ", count: prefix.count)
        }

        for tok in t {
            switch tok {
            case .open(let n, let raw):
                switch n {
                case "div", "p":
                    if rows == nil { flush(force: false) }
                    if inBlock == 0 { prefix = "" }
                    inBlock += 1
                    emitted = false
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    flush(force: false)
                    prefix = String(repeating: "#", count: Int(String(n.last ?? "1")) ?? 1) + " "
                    inBlock += 1
                    emitted = false
                case "ul", "ol":
                    flush(force: false)
                    lists.append((n == "ol", 0))
                case "li":
                    flush(force: false)
                    let indent = String(repeating: "  ", count: max(lists.count - 1, 0))
                    if lists.isEmpty { lists.append((false, 0)) }
                    lists[lists.count - 1].n += 1
                    let l = lists[lists.count - 1]
                    prefix = indent + (l.ordered ? "\(l.n). " : "- ")
                    inBlock += 1
                    emitted = false
                case "br": if !runs.isEmpty { breakPending = true }
                case "b", "strong": bold += 1
                case "i", "em": italic += 1
                case "strike", "s", "del": strike += 1
                case "tt", "code", "pre": code += 1
                case "a": hrefs.append(attribute("href", raw))
                case "span", "font": fonts.append(style(raw))
                case "table": flush(force: false); rows = []
                case "tr": row = []
                case "td", "th": runs = []
                case "img", "object": emitted = true  // left out, and no empty line in its place
                default: break
                }
            case .close(let n, _):
                switch n {
                case "div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "li":
                    inBlock = max(inBlock - 1, 0)
                    if rows == nil {
                        flush(force: inBlock == 0 || n == "li")
                        if inBlock == 0 { prefix = "" }
                    }
                case "ul", "ol":
                    flush(force: false)
                    _ = lists.popLast()
                case "b", "strong": bold -= 1
                case "i", "em": italic -= 1
                case "strike", "s", "del": strike -= 1
                case "tt", "code", "pre": code -= 1
                case "a": _ = hrefs.popLast()
                case "span", "font": _ = fonts.popLast()
                case "td", "th":
                    row.append(render(runs).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "|", with: "\\|"))
                    runs = []
                case "tr": rows?.append(row)
                case "table":
                    for (k, r) in (rows ?? []).enumerated() {
                        lines.append("| " + r.joined(separator: " | ") + " |")
                        if k == 0 { lines.append("|" + String(repeating: " --- |", count: r.count)) }
                    }
                    rows = nil
                    runs = []
                    emitted = true
                default: break
                }
            case .text(let raw):
                // Newlines between tags are layout, not text.
                let s = NotesText.unescape(raw).replacingOccurrences(of: "\n", with: inBlock > 0 ? " " : "")
                guard inBlock > 0 || rows != nil || !s.allSatisfy(\.isWhitespace) else { continue }
                if breakPending, rows == nil { flush(force: true) }
                breakPending = false
                let mono = code > 0 || fonts.contains { $0.code }
                let level = fonts.map(\.heading).filter { $0 > 0 }.min() ?? 0
                runs.append(
                    Run(
                        text: s, bold: bold > 0, italic: italic > 0, strike: strike > 0, code: mono, href: hrefs.last ?? nil,
                        heading: level))
            }
        }
        flush(force: false)
        // Notes' first line is the note's name: a title in either app.
        if let i = lines.firstIndex(where: { !$0.isEmpty }), !lines[i].hasPrefix("#"), !lines[i].hasPrefix("- "),
            lines[i].first?.isNumber != true
        {
            var title = lines[i]
            if title.hasPrefix("**"), title.hasSuffix("**"), title.count > 4, !title.dropFirst(2).dropLast(2).contains("**") {
                title = String(title.dropFirst(2).dropLast(2))
            }
            lines[i] = "# " + title
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// What Notes' `span` or `font` says: its Title (24 px), Heading (18 px)
    /// and Subheading (the bold system face) styles, and Monostyled (Courier).
    private static func style(_ raw: String) -> (heading: Int, code: Bool) {
        let face = attribute("face", raw) ?? ""
        var heading = face == ".AppleSystemUIFontBold" ? 3 : 0
        if let r = raw.range(of: "font-size: "), let px = Double(raw[r.upperBound...].prefix(while: { $0.isNumber || $0 == "." })) {
            heading = px >= 24 ? 1 : px >= 18 ? 2 : heading
        }
        return (heading, ["Courier", "Menlo", "Monaco", "SF Mono", "Courier New"].contains(face))
    }

    private static func attribute(_ name: String, _ raw: String) -> String? {
        guard let r = raw.range(of: name + "=\"") else { return nil }
        let rest = raw[r.upperBound...]
        return rest.firstIndex(of: "\"").map { NotesText.unescape(String(rest[..<$0])) }
    }

    private static func render(_ runs: [Run]) -> String {
        var groups: [Run] = []
        for r in runs {
            if let last = groups.last, last.sameStyle(r) { groups[groups.count - 1].text += r.text } else { groups.append(r) }
        }
        return groups.map { g in
            // Markers hug the text: `**bold **` is not bold in Markdown.
            let core = g.text.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { return g.text }
            let lead = String(g.text.prefix(while: { $0 == " " || $0 == "\u{00A0}" }))
            let trail = String(g.text.reversed().prefix(while: { $0 == " " || $0 == "\u{00A0}" }))
            var m = g.code ? "`" + core + "`" : escape(core)
            if g.strike { m = "~~" + m + "~~" }
            if g.italic { m = "*" + m + "*" }
            if g.bold { m = "**" + m + "**" }
            if let h = g.href { m = "[" + m + "](" + h.replacingOccurrences(of: ")", with: "%29") + ")" }
            return lead + m + trail
        }.joined()
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for c in s {
            if "\\*_`[]<>".contains(c) { out.append("\\") }
            out.append(c)
        }
        return out
    }

    /// A plain line that would read as Markdown structure gets a backslash.
    private static func escapeStart(_ s: String) -> String {
        if let f = s.first, "#>+-".contains(f) { return "\\" + s }
        if let d = s.firstIndex(where: { !$0.isNumber }), d != s.startIndex, s[d] == "." {
            return s[..<d] + "\\" + s[d...]
        }
        return s
    }
}
