import Foundation

// A note's lines with their formatting: what the rich editor shows and what
// a write produces. Only styles that survive a write to Notes are here
// (tried on scratch notes, Dec 2026): bold, italic, underline, strikethrough,
// text colour, Title / Heading / Subheading, Monostyled, links, the three
// list kinds and tables. Highlight and block quote are dropped by Notes;
// checklists arrive as a plain bulleted list with no tick.

public struct NoteStyle: Hashable {
    public var bold = false, italic = false, underline = false, strike = false, mono = false
    /// Notes' Title (1, 24 px), Heading (2, 18 px), Subheading (3, the bold system face).
    public var size = 0
    /// `#RRGGBB` from `<font color>`.
    public var color: String?
    public var link: String?
    public init() {}
}

public struct NoteRun: Hashable {
    public var text: String
    public var style: NoteStyle
    public init(_ text: String, _ style: NoteStyle = NoteStyle()) {
        self.text = text
        self.style = style
    }
}

/// One line of a note as content: what two versions are compared by.
public struct NoteLine: Hashable {
    public enum List: Hashable { case none, bullet, dash, number }
    public var list: List = .none
    /// 1 = a top-level item; 0 for a plain line.
    public var depth = 0
    public var runs: [NoteRun] = []
    /// A table: rows of cells, each cell its runs.
    public var cells: [[[NoteRun]]]?

    public init(list: List = .none, depth: Int = 0, runs: [NoteRun] = [], cells: [[[NoteRun]]]? = nil) {
        self.list = list
        self.depth = depth
        self.runs = NoteRich.merged(runs)
        self.cells = cells.map { $0.map { $0.map(NoteRich.merged) } }
    }

    public var plain: String { runs.map(\.text).joined() }
}

public enum NoteRich {
    /// Adjacent runs of one style joined, empty ones dropped.
    static func merged(_ runs: [NoteRun]) -> [NoteRun] {
        var out: [NoteRun] = []
        for r in runs where !r.text.isEmpty {
            if let last = out.last, last.style == r.style { out[out.count - 1].text += r.text } else { out.append(r) }
        }
        return out
    }

    static func attribute(_ name: String, _ raw: String) -> String? {
        guard let r = raw.range(of: " " + name + "=\"") else { return nil }
        let rest = raw[r.upperBound...]
        return rest.firstIndex(of: "\"").map { NotesText.unescape(String(rest[..<$0])) }
    }

    static let monoFaces: Set<String> = ["Courier", "Menlo", "Monaco", "SF Mono", "Courier New"]

    /// The style inside an opening tag.
    static func apply(_ name: String, _ raw: String, to s: inout NoteStyle) {
        switch name {
        case "b", "strong": s.bold = true
        case "i", "em": s.italic = true
        case "u": s.underline = true
        case "strike", "s", "del": s.strike = true
        case "tt", "code", "pre": s.mono = true
        case "a": s.link = attribute("href", raw)
        case "h1": (s.size, s.bold) = (1, true)
        case "h2": (s.size, s.bold) = (2, true)
        case "h3", "h4", "h5", "h6": (s.size, s.bold) = (3, true)
        case "span", "font":
            let face = attribute("face", raw) ?? ""
            if monoFaces.contains(face) { s.mono = true }
            if face == ".AppleSystemUIFontBold", s.size == 0 { (s.size, s.bold) = (3, true) }
            if let c = attribute("color", raw), c.hasPrefix("#"), c.count == 7 { s.color = c.uppercased() }
            if let r = raw.range(of: "font-size: "),
                let px = Double(raw[r.upperBound...].prefix(while: { $0.isNumber || $0 == "." }))
            {
                // Notes' body is 13 px (`.AppleSystemUIFont` + 13px after a monostyled run): not a style.
                if px >= 24 { s.size = 1 } else if px >= 18 { s.size = 2 }
            }
        default: break
        }
    }

    /// The runs of a stretch of tokens; `nil` if it holds a block, a picture
    /// or a line break before more text.
    static func runs(_ t: ArraySlice<NoteDoc.Token>, base: NoteStyle = NoteStyle()) -> [NoteRun]? {
        var stack: [(String, NoteStyle)] = []
        var style = base
        var out: [NoteRun] = []
        var broke = false
        for tok in t {
            switch tok {
            case .text(let raw):
                let s = NotesText.unescape(raw)
                guard !s.isEmpty else { continue }
                if broke { return nil }
                guard !s.contains("\n") else {
                    if s.allSatisfy(\.isWhitespace) { continue }
                    return nil
                }
                out.append(NoteRun(s, style))
            case .open("br", _): if !out.isEmpty { broke = true }
            case .open(let n, _) where ["img", "table", "ul", "ol", "div", "object", "li", "p", "blockquote", "hr"].contains(n):
                return nil
            case .open(let n, let raw):
                guard !raw.hasSuffix("/>") else { continue }
                stack.append((n, style))
                apply(n, raw, to: &style)
            case .close(let n, _):
                if let k = stack.lastIndex(where: { $0.0 == n }) {
                    style = stack[k].1
                    stack.removeSubrange(k...)
                }
            }
        }
        return merged(out)
    }

    // MARK: Writing

    static func html(_ runs: [NoteRun]) -> String {
        let body = merged(runs).map { r in
            var h = NotesText.escape(r.text)
            let s = r.style
            if let l = s.link { h = "<a href=\"\(NotesText.escape(l).replacingOccurrences(of: "\"", with: "&quot;"))\">\(h)</a>" }
            if s.mono { h = "<font face=\"Courier\"><tt>\(h)</tt></font>" }
            if s.size == 1 { h = "<span style=\"font-size: 24px\">\(h)</span>" }
            if s.size == 2 { h = "<span style=\"font-size: 18px\">\(h)</span>" }
            if s.size == 3 { h = "<font face=\".AppleSystemUIFontBold\">\(h)</font>" }
            if let c = s.color { h = "<font color=\"\(c)\">\(h)</font>" }
            if s.strike { h = "<strike>\(h)</strike>" }
            if s.underline { h = "<u>\(h)</u>" }
            if s.italic { h = "<i>\(h)</i>" }
            if s.bold { h = "<b>\(h)</b>" }
            return h
        }.joined()
        return body.isEmpty ? "<br>" : body
    }

    static let tableOpen = "<table cellspacing=\"0\" cellpadding=\"0\" style=\"border-collapse: collapse; direction: ltr\">"
    static let cellOpen =
        "<td valign=\"top\" style=\"border-style: solid; border-width: 1.0px 1.0px 1.0px 1.0px; border-color: #ccc; padding: 3.0px 5.0px 3.0px 5.0px; min-width: 70px\">"

    /// A line's HTML: `div`, `li` or a table in Notes' own markup.
    static func html(_ l: NoteLine) -> String {
        if let rows = l.cells {
            let body = rows.map { "<tr>" + $0.map { cellOpen + "<div>\(html($0))</div></td>" }.joined() + "</tr>" }.joined()
            return "<div><object>\(tableOpen)<tbody>\(body)</tbody></table></object><br></div>"
        }
        return l.depth > 0 ? "<li>\(html(l.runs))</li>" : "<div>\(html(l.runs))</div>"
    }

    static func tag(_ list: NoteLine.List) -> String {
        switch list {
        case .number: "<ol>"
        case .dash: NoteDoc.dashList
        default: "<ul>"
        }
    }

    static func kind(ofTag tag: String) -> NoteLine.List {
        tag.hasPrefix("<ol") ? .number : tag.contains("Apple-dash-list") ? .dash : .bullet
    }

    /// Numbers items: per level, starting again for a new list.
    struct Counter {
        private var levels: [(kind: NoteLine.List, n: Int)] = []
        mutating func next(_ l: NoteLine) -> Int {
            guard l.depth > 0, l.cells == nil else {
                levels = []
                return 1
            }
            if levels.count > l.depth { levels.removeLast(levels.count - l.depth) }
            if levels.count == l.depth, levels[l.depth - 1].kind != l.list { levels.removeLast() }
            while levels.count < l.depth { levels.append((l.list, 0)) }
            levels[l.depth - 1].n += 1
            return levels[l.depth - 1].n
        }
    }

    /// The marker the editor writes before an item.
    public static func marker(_ list: NoteLine.List, depth: Int, number: Int) -> String {
        let indent = String(repeating: "  ", count: max(depth - 1, 0))
        switch list {
        case .none: return ""
        case .bullet: return indent + NoteDoc.bullet
        case .dash: return indent + NoteDoc.dash
        case .number: return indent + "\(number). "
        }
    }
}
