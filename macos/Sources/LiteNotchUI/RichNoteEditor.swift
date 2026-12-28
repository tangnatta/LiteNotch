import AppKit
import SwiftUI

// The Notes tab's editor: an AppKit text view (TextKit 1, which draws
// tables) showing a note's lines with Notes' styles. Each character carries
// its `NoteStyle` (`.noteStyle`); fonts and colours are only drawn from it,
// so what is saved is always the style, never a font picked up by pasting.
// Links are shown, never opened (no `.link` attribute).

extension NSAttributedString.Key {
    static let noteStyle = NSAttributedString.Key("litenotch.noteStyle")
    /// A list marker (`• `, `– `, `1. ` with its indent): drawn, not text.
    /// Only text carrying it is a marker, so a typed "1. " stays text.
    static let noteMarker = NSAttributedString.Key("litenotch.noteMarker")
}

/// A `NoteStyle` as an attribute value; equal values let runs merge.
final class NoteStyleBox: NSObject {
    let style: NoteStyle
    init(_ style: NoteStyle) { self.style = style }
    override func isEqual(_ object: Any?) -> Bool { (object as? NoteStyleBox)?.style == style }
    override var hash: Int { style.hashValue }
}

public enum RichNoteText {
    static func style(_ value: Any?) -> NoteStyle { (value as? NoteStyleBox)?.style ?? NoteStyle() }

    static func font(_ s: NoteStyle) -> NSFont {
        let size: CGFloat =
            switch s.size {
            case 1: NType.heading.size
            case 2: NType.title.size
            default: NType.body.size
            }
        var f =
            s.mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: s.bold ? .bold : .regular)
            : NSFont.systemFont(ofSize: size, weight: s.bold ? .bold : .regular)
        if s.italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    static func color(hex: String) -> NSColor? {
        guard hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// How a style is drawn; every key is set, so a style turned off is undrawn.
    static func display(_ s: NoteStyle) -> [NSAttributedString.Key: Any] {
        [
            .font: font(s),
            .foregroundColor: s.link != nil ? NSColor(NT.accentText) : s.color.flatMap(color(hex:)) ?? NSColor(NT.text1),
            .underlineStyle: s.underline || s.link != nil ? NSUnderlineStyle.single.rawValue : 0,
            .strikethroughStyle: s.strike ? NSUnderlineStyle.single.rawValue : 0,
        ]
    }

    static func attributes(_ s: NoteStyle) -> [NSAttributedString.Key: Any] {
        display(s).merging([.noteStyle: NoteStyleBox(s)]) { a, _ in a }
    }

    static let markerColor = NSColor(NT.text3)

    static var markerAttributes: [NSAttributedString.Key: Any] {
        var a = attributes(NoteStyle())
        a[.foregroundColor] = markerColor
        a[.noteMarker] = true
        return a
    }

    /// The marker at the start of paragraph `p`, its length and what it says.
    static func marker(_ a: NSAttributedString, _ p: NSRange) -> (length: Int, depth: Int, list: NoteLine.List) {
        guard p.length > 0 else { return (0, 0, .none) }
        var r = NSRange()
        guard a.attribute(.noteMarker, at: p.location, longestEffectiveRange: &r, in: p) != nil else { return (0, 0, .none) }
        let (depth, body, kind) = NoteDoc.itemDepth((a.string as NSString).substring(with: r))
        // A marker partly deleted is no list; its leftovers are dropped.
        return body.isEmpty ? (r.length, depth, kind) : (r.length, 0, .none)
    }

    // MARK: Lines to text

    public static func attributed(_ lines: [NoteLine]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var counter = NoteRich.Counter()
        for (i, l) in lines.enumerated() {
            let number = counter.next(l)
            if let rows = l.cells {
                out.append(table(rows))
                continue
            }
            let marker = NoteRich.marker(l.list, depth: l.depth, number: number)
            if !marker.isEmpty { out.append(NSAttributedString(string: marker, attributes: markerAttributes)) }
            for r in l.runs { out.append(NSAttributedString(string: r.text, attributes: attributes(r.style))) }
            if i < lines.count - 1 { out.append(NSAttributedString(string: "\n", attributes: attributes(NoteStyle()))) }
        }
        return out
    }

    /// A table: one paragraph per cell, each ending in its own newline.
    static func table(_ rows: [[[NoteRun]]]) -> NSAttributedString {
        let t = NSTextTable()
        t.numberOfColumns = max(rows.map(\.count).max() ?? 1, 1)
        t.collapsesBorders = true
        let out = NSMutableAttributedString()
        for (r, row) in rows.enumerated() {
            for c in 0..<t.numberOfColumns {
                let block = NSTextTableBlock(table: t, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                block.setBorderColor(NSColor(NT.text3))
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setWidth(NSpace.xs, type: .absoluteValueType, for: .padding)
                let ps = NSMutableParagraphStyle()
                ps.textBlocks = [block]
                let cell = NSMutableAttributedString()
                for run in c < row.count ? row[c] : [] {
                    cell.append(NSAttributedString(string: run.text, attributes: attributes(run.style)))
                }
                cell.append(NSAttributedString(string: "\n", attributes: attributes(NoteStyle())))
                cell.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: cell.length))
                out.append(cell)
            }
        }
        return out
    }

    // MARK: Text to lines

    /// Paragraph ranges without their newline, as `components(separatedBy:)` cuts.
    static func paragraphs(_ s: NSString) -> [NSRange] {
        var out: [NSRange] = []
        var loc = 0
        while true {
            let nl = s.range(of: "\n", options: .literal, range: NSRange(location: loc, length: s.length - loc))
            guard nl.location != NSNotFound else {
                out.append(NSRange(location: loc, length: s.length - loc))
                return out
            }
            out.append(NSRange(location: loc, length: nl.location - loc))
            loc = nl.location + 1
        }
    }

    static func block(_ a: NSAttributedString, _ p: NSRange) -> NSTextTableBlock? {
        guard p.location < a.length else { return nil }
        return (a.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first
            as? NSTextTableBlock
    }

    static func runs(_ a: NSAttributedString, _ range: NSRange) -> [NoteRun] {
        var out: [NoteRun] = []
        guard range.length > 0 else { return out }
        a.enumerateAttribute(.noteStyle, in: range) { v, r, _ in
            // Pictures pasted in cannot be saved to Notes.
            // A UTF-16 scan, not `replacingOccurrences`: that folds character
            // clusters and was most of a keystroke in a long note (Dec 2026).
            let raw = (a.string as NSString).substring(with: r)
            let text = raw.utf16.contains(0xFFFC) ? String(raw.unicodeScalars.filter { $0 != "\u{FFFC}" }) : raw
            out.append(NoteRun(text, style(v)))
        }
        return NoteRich.merged(out)
    }

    /// Each line with the range it takes (a table: all its cells).
    static func lineRanges(_ a: NSAttributedString) -> [(line: NoteLine, range: NSRange)] {
        let s = a.string as NSString
        var out: [(NoteLine, NSRange)] = []
        var table: (t: NSTextTable, rows: [[[NoteRun]]], range: NSRange)?
        func endTable() {
            if let tb = table { out.append((NoteLine(cells: tb.rows), tb.range)) }
            table = nil
        }
        let ps = paragraphs(s)
        for (k, p) in ps.enumerated() {
            if let b = block(a, p) {
                if table?.t !== b.table {
                    endTable()
                    table = (b.table, [], p)
                }
                while table!.rows.count <= b.startingRow { table!.rows.append([]) }
                while table!.rows[b.startingRow].count <= b.startingColumn { table!.rows[b.startingRow].append([]) }
                var cell = table!.rows[b.startingRow][b.startingColumn]
                let more = runs(a, p)
                if !cell.isEmpty && !more.isEmpty { cell.append(NoteRun(" ")) }
                table!.rows[b.startingRow][b.startingColumn] = cell + more
                table!.range = NSUnionRange(table!.range, NSRange(location: p.location, length: p.length + 1))
                continue
            }
            let afterTable = table != nil
            endTable()
            // The empty paragraph after a table that ends the note is where the caret goes, not a line.
            if afterTable, k == ps.count - 1, p.length == 0 { continue }
            let m = marker(a, p)
            out.append(
                (
                    NoteLine(
                        list: m.list, depth: m.depth, runs: runs(a, NSRange(location: p.location + m.length, length: p.length - m.length))),
                    p
                ))
        }
        endTable()
        return out
    }

    public static func lines(_ a: NSAttributedString) -> [NoteLine] { lineRanges(a).map(\.line) }

    /// `lineRanges` after an edit that stayed inside one plain paragraph:
    /// that line is read again and the ranges after it shift, so a key in a
    /// 3800-line note does not parse it all (17 % CPU browsing notes, Dec
    /// 2026). `edited` is the changed span in the new text, `old` the result
    /// before it. Anything else (a newline, a table, an empty line) reads all.
    static func lineRanges(
        _ a: NSAttributedString, after old: [(line: NoteLine, range: NSRange)], length: Int, edited: NSRange
    ) -> [(line: NoteLine, range: NSRange)] {
        let s = a.string as NSString
        guard NSMaxRange(edited) <= s.length,
            s.range(of: "\n", options: .literal, range: edited).location == NSNotFound
        else { return lineRanges(a) }
        let delta = s.length - length
        var p = s.paragraphRange(for: edited)
        if NSMaxRange(p) > p.location, NSMaxRange(p) <= s.length, s.character(at: NSMaxRange(p) - 1) == 10 { p.length -= 1 }
        guard p.length > 0, block(a, p) == nil,
            let i = old.firstIndex(where: { $0.range.location == p.location }),
            old[i].line.cells == nil, old[i].range.length + delta == p.length
        else { return lineRanges(a) }
        var out = old
        let m = marker(a, p)
        out[i] = (
            NoteLine(list: m.list, depth: m.depth, runs: runs(a, NSRange(location: p.location + m.length, length: p.length - m.length))), p
        )
        for k in (i + 1)..<out.count { out[k].range.location += delta }
        return out
    }

    /// Draws every character from its style and greys the list markers, in
    /// the whole paragraphs that `range` touches (all of the text when nil).
    /// Only the edited paragraphs: restyling all of a 200-line note on every
    /// key made AppKit lay it all out again (14 % CPU typing, Dec 2026).
    static func restyle(_ st: NSTextStorage, in range: NSRange? = nil) {
        let s = st.string as NSString
        let full =
            range.map { s.paragraphRange(for: NSIntersectionRange($0, NSRange(location: 0, length: s.length))) }
            ?? NSRange(location: 0, length: s.length)
        guard full.length > 0 else { return }
        st.beginEditing()
        st.enumerateAttribute(.noteStyle, in: full) { v, r, _ in
            st.addAttributes(attributes(style(v)), range: r)
        }
        for p in paragraphs(s) where NSIntersectionRange(p, full).length > 0 || p.location == full.location {
            guard block(st, p) == nil else { continue }
            let m = marker(st, p)
            guard m.length > 0 else { continue }
            st.addAttributes(
                [.foregroundColor: markerColor, .font: font(NoteStyle())], range: NSRange(location: p.location, length: m.length))
        }
        st.endEditing()
    }
}

/// What the toolbar asks of the editor.
@MainActor
public final class RichNoteController: ObservableObject {
    weak var textView: NSTextView?

    /// What the toolbar shows as on: the style every selected character
    /// has (each flag on only if on throughout), or what typing would get.
    @Published public private(set) var current = NoteStyle()
    /// The list kind of the line with the caret.
    @Published public private(set) var currentList: NoteLine.List = .none

    func refreshState() {
        guard let tv = textView, let st = tv.textStorage else { return }
        let sel = tv.selectedRange()
        var s: NoteStyle
        if sel.length == 0 {
            s = RichNoteText.style(tv.typingAttributes[.noteStyle])
        } else {
            var styles: [NoteStyle] = []
            st.enumerateAttribute(.noteStyle, in: sel) { v, r, _ in
                if st.attribute(.noteMarker, at: r.location, effectiveRange: nil) == nil { styles.append(RichNoteText.style(v)) }
            }
            s = styles.first ?? NoteStyle()
            for o in styles.dropFirst() {
                s.bold = s.bold && o.bold
                s.italic = s.italic && o.italic
                s.underline = s.underline && o.underline
                s.strike = s.strike && o.strike
                s.mono = s.mono && o.mono
                if s.size != o.size { s.size = 0 }
            }
        }
        let para = (tv.string as NSString).paragraphRange(for: NSRange(location: sel.location, length: 0))
        // The last line has no newline to leave out; cutting one char there split an empty item's marker.
        let ends = para.length > 0 && (tv.string as NSString).character(at: NSMaxRange(para) - 1) == 10
        let list = RichNoteText.marker(st, NSRange(location: para.location, length: para.length - (ends ? 1 : 0))).list
        if s != current { current = s }
        if list != currentList { currentList = list }
    }

    /// Notes' own shortcuts. Returns whether the key was one.
    public func shortcut(_ key: String, shift: Bool) -> Bool {
        switch (key.lowercased(), shift) {
        case ("b", false): toggle(\.bold)
        case ("i", false): toggle(\.italic)
        case ("u", false): toggle(\.underline)
        case ("x", true): toggle(\.strike)
        case ("t", true): paragraph(.title)
        case ("h", true): paragraph(.heading)
        case ("b", true): paragraph(.body)
        case ("m", true): paragraph(.mono)
        case ("7", true), ("&", true): list(.bullet)
        case ("8", true), ("*", true): list(.dash)
        case ("9", true), ("(", true): list(.number)
        default: return false
        }
        return true
    }

    public enum Paragraph { case title, heading, body, mono }

    private var storage: NSTextStorage? { textView?.textStorage }

    /// B, I, U, S: on for the whole selection unless all of it has it already.
    public func toggle(_ key: WritableKeyPath<NoteStyle, Bool>) {
        guard let tv = textView, let st = storage else { return }
        let sel = tv.selectedRange()
        if sel.length == 0 {
            var s = RichNoteText.style(tv.typingAttributes[.noteStyle])
            s[keyPath: key].toggle()
            tv.typingAttributes = RichNoteText.attributes(s).merging(tv.typingAttributes) { a, _ in a }
            refreshState()
            return
        }
        var all = true
        st.enumerateAttribute(.noteStyle, in: sel) { v, _, _ in if !RichNoteText.style(v)[keyPath: key] { all = false } }
        restyle(sel) { $0[keyPath: key] = !all }
    }

    /// Notes' Aa styles, for the whole lines the selection touches.
    public func paragraph(_ p: Paragraph) {
        guard let tv = textView else { return }
        let s = tv.string as NSString
        var range = s.paragraphRange(for: tv.selectedRange())
        if range.length > 0, s.character(at: range.location + range.length - 1) == 10 { range.length -= 1 }
        let change: (inout NoteStyle) -> Void = {
            switch p {
            case .title: ($0.size, $0.bold, $0.mono) = (1, true, false)
            case .heading: ($0.size, $0.bold, $0.mono) = (2, true, false)
            case .body: ($0.size, $0.bold, $0.mono) = (0, false, false)
            case .mono: ($0.size, $0.bold, $0.mono) = (0, false, true)
            }
        }
        var typing = RichNoteText.style(tv.typingAttributes[.noteStyle])
        change(&typing)
        tv.typingAttributes = RichNoteText.attributes(typing).merging(tv.typingAttributes) { a, _ in a }
        if range.length > 0 { restyle(range, change) }
        refreshState()
    }

    private func restyle(_ range: NSRange, _ change: (inout NoteStyle) -> Void) {
        guard let tv = textView, let st = storage, tv.shouldChangeText(in: range, replacementString: nil) else { return }
        st.beginEditing()
        st.enumerateAttribute(.noteStyle, in: range) { v, r, _ in
            var s = RichNoteText.style(v)
            change(&s)
            st.addAttribute(.noteStyle, value: NoteStyleBox(s), range: r)
        }
        st.endEditing()
        tv.didChangeText()
        refreshState()
    }

    // MARK: Whole-line changes (lists, tables), redrawn from the lines

    private func lineRanges() -> [(line: NoteLine, range: NSRange)] {
        storage.map { RichNoteText.lineRanges($0) } ?? []
    }

    /// The lines the selection touches.
    private func selected(_ ranges: [(line: NoteLine, range: NSRange)]) -> [Int] {
        guard let sel = textView?.selectedRange() else { return [] }
        let hit = ranges.indices.filter {
            let r = ranges[$0].range
            return NSIntersectionRange(r, sel).length > 0
                || (sel.location >= r.location && sel.location <= r.location + r.length)
        }
        return hit.isEmpty ? (ranges.isEmpty ? [] : [ranges.count - 1]) : hit
    }

    private func replace(with lines: [NoteLine], caret: Int? = nil) {
        guard let tv = textView, let st = storage else { return }
        let full = NSRange(location: 0, length: st.length)
        let new = RichNoteText.attributed(lines)
        guard tv.shouldChangeText(in: full, replacementString: new.string) else { return }
        let at = caret ?? tv.selectedRange().location
        st.replaceCharacters(in: full, with: new)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: min(at, st.length), length: 0))
    }

    /// Selects lines `first...last` again after a redraw.
    private func select(_ first: Int, _ last: Int) {
        let ranges = lineRanges()
        guard ranges.indices.contains(first), ranges.indices.contains(last) else { return }
        textView?.setSelectedRange(NSUnionRange(ranges[first].range, ranges[last].range))
    }

    /// Bulleted, Dashed or Numbered: the chosen kind, or plain lines again
    /// when they are that kind already.
    public func list(_ kind: NoteLine.List) {
        let ranges = lineRanges()
        let hit = selected(ranges).filter { ranges[$0].line.cells == nil }
        guard !hit.isEmpty else { return }
        var lines = ranges.map(\.line)
        let off = hit.allSatisfy { lines[$0].list == kind }
        for i in hit {
            lines[i].list = off ? .none : kind
            lines[i].depth = off ? 0 : max(lines[i].depth, 1)
        }
        replace(with: lines)
        if let first = hit.first, let last = hit.last { select(first, last) }
        refreshState()
    }

    public var inTable: Bool {
        let ranges = lineRanges()
        return selected(ranges).contains { ranges[$0].line.cells != nil }
    }

    /// A 2 × 2 table after the line with the caret.
    public func insertTable() {
        let ranges = lineRanges()
        var lines = ranges.map(\.line)
        let at = (selected(ranges).last ?? lines.count - 1) + 1
        lines.insert(NoteLine(cells: [[[], []], [[], []]]), at: at)
        if at == lines.count - 1 { lines.append(NoteLine()) }
        replace(with: lines, caret: ranges.indices.contains(at - 1) ? ranges[at - 1].range.location + ranges[at - 1].range.length + 1 : 0)
    }

    public enum TableChange { case addRow, addColumn, removeRow, removeColumn, remove }

    public func table(_ change: TableChange) {
        guard let tv = textView, let st = storage else { return }
        let ranges = lineRanges()
        guard let i = selected(ranges).first(where: { ranges[$0].line.cells != nil }), var rows = ranges[i].line.cells else { return }
        let caret = tv.selectedRange().location
        let b = caret < st.length ? RichNoteText.block(st, NSRange(location: caret, length: 0)) : nil
        let row = b?.startingRow ?? rows.count - 1
        let column = b?.startingColumn ?? 0
        let width = rows.map(\.count).max() ?? 1
        var lines = ranges.map(\.line)
        switch change {
        case .addRow: rows.insert(Array(repeating: [], count: width), at: min(row + 1, rows.count))
        case .addColumn:
            rows = rows.map { r in
                var r = r; r.insert([], at: min(column + 1, r.count)); return r
            }
        case .removeRow where rows.count > 1: rows.remove(at: min(row, rows.count - 1))
        case .removeColumn where width > 1:
            rows = rows.map { r in
                var r = r; if column < r.count { r.remove(at: column) }; return r
            }
        case .remove, .removeRow, .removeColumn:
            lines.remove(at: i)
            replace(with: lines, caret: ranges[i].range.location)
            return
        }
        lines[i].cells = rows
        replace(with: lines, caret: ranges[i].range.location)
    }
}

/// Clicking in the editor asks the panel for the keyboard.
final class NoteTextView: NSTextView {
    var onClick: (() -> Void)?
    weak var controller: RichNoteController?

    /// ⌘B, ⌘I, ⌘U, ⇧⌘X and Notes' other style keys, while typing here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if isEditable, window?.firstResponder === self, flags.subtracting(.shift) == .command,
            let key = event.charactersIgnoringModifiers, let c = controller,
            MainActor.assumeIsolated({ c.shortcut(key, shift: flags.contains(.shift)) })
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func mouseDown(with event: NSEvent) {
        onClick?()
        super.mouseDown(with: event)
    }
}

struct RichNoteEditor: NSViewRepresentable {
    let lines: [NoteLine]
    let revision: Int
    let editable: Bool
    let controller: RichNoteController
    let onChange: ([NoteLine]) -> Void
    let onClick: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1: built by hand, since only it lays out `NSTextTable`.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let tv = NoteTextView(frame: .zero, textContainer: container)
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isVerticallyResizable = true
        // Built by hand, so the default maxSize is the .zero frame: without this the
        // view never grew past the scroll view and the last lines were unreachable.
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = [.width]
        tv.textContainerInset = .zero
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.insertionPointColor = NSColor(NT.accentText)
        tv.delegate = context.coordinator
        tv.onClick = onClick
        tv.controller = controller
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = tv
        controller.textView = tv
        #if LITENOTCH_BENCH
            NotesBench.textView = tv
        #endif
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NoteTextView else { return }
        context.coordinator.parent = self
        tv.isEditable = editable
        tv.onClick = onClick
        tv.controller = controller
        controller.textView = tv
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            context.coordinator.load(lines, into: tv)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichNoteEditor
        var revision: Int?
        private var loading = false

        init(_ parent: RichNoteEditor) { self.parent = parent }

        func load(_ lines: [NoteLine], into tv: NSTextView) {
            loading = true
            let at = tv.selectedRange().location
            tv.textStorage?.setAttributedString(RichNoteText.attributed(lines))
            tv.setSelectedRange(NSRange(location: min(at, tv.string.utf16.count), length: 0))
            tv.typingAttributes = RichNoteText.attributes(NoteStyle())
            tv.undoManager?.removeAllActions()
            parsed = nil
            change = nil
            loading = false
        }

        /// Where the text is about to change, so only that is restyled.
        private var edited: NSRange?

        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            let r = NSRange(location: range.location, length: replacementString.map { ($0 as NSString).length } ?? range.length)
            edited = edited.map { NSUnionRange($0, r) } ?? r
            change = change.map { NSUnionRange($0, r) } ?? r
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !loading, let tv = notification.object as? NSTextView, let st = tv.textStorage else { return }
            // Restyling under marked text would end a Thai or Japanese composition.
            if !tv.hasMarkedText(), autoList(tv, st) { return }
            if !tv.hasMarkedText() {
                RichNoteText.restyle(st, in: edited.map { NSUnionRange($0, tv.selectedRange()) } ?? tv.selectedRange())
                edited = nil
            }
            let um = tv.undoManager
            let span = (um?.isUndoing == true || um?.isRedoing == true) ? nil : change
            change = nil
            let ranges =
                span.flatMap { e in parsed.map { RichNoteText.lineRanges(st, after: $0.ranges, length: $0.length, edited: e) } }
                ?? RichNoteText.lineRanges(st)
            parsed = (ranges, st.length)
            parent.onChange(ranges.map(\.line))
            parent.controller.refreshState()
        }

        /// The last parse and the span typed since, so a key reads one line again.
        private var parsed: (ranges: [(line: NoteLine, range: NSRange)], length: Int)?
        private var change: NSRange?

        /// A space typed after `-`, `*` or `1.` at the start of a plain line
        /// makes it a list item, as in Notes. Only live typing: a loaded
        /// line reading `1. https://…` stays plain.
        private func autoList(_ tv: NSTextView, _ st: NSTextStorage) -> Bool {
            let sel = tv.selectedRange()
            guard sel.length == 0, let e = edited, e.length == 1, NSMaxRange(e) == sel.location else { return false }
            let s = st.string as NSString
            let para = s.paragraphRange(for: NSRange(location: sel.location, length: 0))
            let typed = NSRange(location: para.location, length: sel.location - para.location)
            let prefix = s.substring(with: typed)
            let kind: NoteLine.List
            switch prefix {
            case "- ": kind = .dash
            case "* ": kind = .bullet
            case _ where prefix.range(of: #"^[0-9]+\. $"#, options: .regularExpression) != nil: kind = .number
            default: return false
            }
            guard RichNoteText.marker(st, typed).list == .none, RichNoteText.block(st, typed) == nil else { return false }
            let m = NoteRich.marker(kind, depth: 1, number: 1)
            edited = nil
            insert(m, at: typed, in: tv, marker: (m as NSString).length)
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            parent.controller.refreshState()
        }

        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            let s = tv.string as NSString
            let sel = tv.selectedRange()
            let para = s.paragraphRange(for: NSRange(location: sel.location, length: 0))
            guard RichNoteText.block(tv.textStorage ?? NSTextStorage(), NSRange(location: para.location, length: 0)) == nil
            else { return false }
            guard let st = tv.textStorage else { return false }
            var line = s.substring(with: para)
            if line.hasSuffix("\n") { line.removeLast() }
            let lineRange = NSRange(location: para.location, length: (line as NSString).length)
            let m = RichNoteText.marker(st, lineRange)
            let kind = m.list, depth = m.depth
            let body1 = RichNoteText.attributes(NoteStyle())
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if kind != .none {
                    if lineRange.length == m.length {
                        // Return on an empty item ends the list.
                        tv.insertText("", replacementRange: NSRange(location: para.location, length: m.length))
                        tv.typingAttributes = body1
                        return true
                    }
                    let number = Int(line.drop(while: { $0 == " " }).prefix(while: \.isNumber)) ?? 0
                    let next = NoteRich.marker(kind, depth: depth, number: number + 1)
                    insert("\n" + next, at: sel, in: tv, marker: (next as NSString).length)
                    return true
                }
                // After a title or heading Notes goes back to body text.
                if RichNoteText.style(tv.typingAttributes[.noteStyle]).size > 0 {
                    tv.insertText("\n", replacementRange: sel)
                    tv.typingAttributes = body1
                    return true
                }
                return false
            case #selector(NSResponder.deleteBackward(_:))
            where kind != .none && sel.length == 0 && sel.location == para.location + m.length:
                // One Backspace right after a marker takes the whole marker, as in Notes.
                insert("", at: NSRange(location: para.location, length: m.length), in: tv, marker: 0)
                return true
            case #selector(NSResponder.insertTab(_:)) where kind != .none:
                insert("  ", at: NSRange(location: para.location, length: 0), in: tv, marker: 2)
                return true
            case #selector(NSResponder.insertBacktab(_:)) where kind != .none && line.hasPrefix("  "):
                insert("", at: NSRange(location: para.location, length: 2), in: tv, marker: 0)
                return true
            default:
                return false
            }
        }

        /// Inserts `text` whose last `marker` characters are a list marker.
        private func insert(_ text: String, at range: NSRange, in tv: NSTextView, marker: Int) {
            guard let st = tv.textStorage, tv.shouldChangeText(in: range, replacementString: text) else { return }
            let old = tv.selectedRange()
            let a = NSMutableAttributedString(string: text, attributes: RichNoteText.attributes(NoteStyle()))
            let length = (text as NSString).length
            a.addAttributes(RichNoteText.markerAttributes, range: NSRange(location: length - marker, length: marker))
            st.replaceCharacters(in: range, with: a)
            tv.didChangeText()
            // A caret past the change moves with its text (Tab indents the line it is on).
            let end = range.location + range.length
            let at = old.length == 0 && old.location >= end ? old.location + length - range.length : range.location + length
            tv.setSelectedRange(NSRange(location: at, length: 0))
            tv.typingAttributes = RichNoteText.attributes(NoteStyle())
        }

        /// Text typed after a marker is never part of it.
        func textView(
            _ textView: NSTextView, shouldChangeTypingAttributes old: [String: Any],
            toAttributes new: [NSAttributedString.Key: Any]
        ) -> [NSAttributedString.Key: Any] {
            var a = new
            a[.noteMarker] = nil
            // Below a table that ends the note the caret is on a new line, not in the last cell.
            let at = textView.selectedRange().location
            if let st = textView.textStorage, at == st.length, at > 0, (st.string as NSString).character(at: at - 1) == 10,
                let ps = a[.paragraphStyle] as? NSParagraphStyle, !ps.textBlocks.isEmpty
            {
                a[.paragraphStyle] = NSParagraphStyle.default
            }
            return a
        }
    }
}
