import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// The rich Notes editor: formatting read from Notes' HTML, written back
/// in Notes' markup, and the editor's text view to and from lines.
@MainActor
final class NotesRichTests: XCTestCase {
    /// Every style from Notes' Aa menu as Notes stores it (read back from
    /// scratch notes, Dec 2026), and a table.
    static let styled = """
        <div><b><span style="font-size: 24px">Title</span></b><br></div>
        <div><b><span style="font-size: 18px">Heading</span></b><br></div>
        <div><b><font face=".AppleSystemUIFontBold">Sub</font></b><br></div>
        <div>a <b>b</b> <i>i</i> <u>u</u> <strike>s</strike> <font color="#FF0000">red</font></div>
        <div><font face="Courier"><tt>mono</tt></font><font face=".AppleSystemUIFont"><span style="font-size: 13px"><tt><br></tt></span></font></div>
        <div><u><a href="https://a.b/">link</a></u><br></div>
        <ul><li>bullet</li></ul>
        <ul class="Apple-dash-list"><li>dash</li></ul>
        <ol><li>one</li><li>two</li></ol>
        <div><object><table cellspacing="0" cellpadding="0" style="border-collapse: collapse; direction: ltr">
        <tbody>
        <tr><td valign="top" style="border-style: solid"><div>a</div>
        </td><td valign="top" style="border-style: solid"><div><b>b</b></div>
        </td></tr>
        <tr><td valign="top" style="border-style: solid"><br></td><td valign="top" style="border-style: solid"><div>d</div>
        </td></tr>
        </tbody>
        </table></object><br></div>
        <div>end</div>
        """

    private func style(_ f: (inout NoteStyle) -> Void) -> NoteStyle {
        var s = NoteStyle()
        f(&s)
        return s
    }

    func testEveryStyleReadsFromNotesHTML() throws {
        let lines = try XCTUnwrap(NoteDoc(html: Self.styled)).contents
        XCTAssertEqual(lines[0].runs, [NoteRun("Title", style { ($0.size, $0.bold) = (1, true) })])
        XCTAssertEqual(lines[1].runs, [NoteRun("Heading", style { ($0.size, $0.bold) = (2, true) })])
        XCTAssertEqual(lines[2].runs, [NoteRun("Sub", style { ($0.size, $0.bold) = (3, true) })])
        XCTAssertEqual(
            lines[3].runs,
            [
                NoteRun("a "), NoteRun("b", style { $0.bold = true }), NoteRun(" "), NoteRun("i", style { $0.italic = true }),
                NoteRun(" "), NoteRun("u", style { $0.underline = true }), NoteRun(" "), NoteRun("s", style { $0.strike = true }),
                NoteRun(" "), NoteRun("red", style { $0.color = "#FF0000" }),
            ])
        XCTAssertEqual(lines[4].runs, [NoteRun("mono", style { $0.mono = true })])
        XCTAssertEqual(lines[5].runs, [NoteRun("link", style { ($0.underline, $0.link) = (true, "https://a.b/") })])
        XCTAssertEqual(lines[6].list, .bullet)
        XCTAssertEqual(lines[7].list, .dash)
        XCTAssertEqual([lines[8].list, lines[9].list], [.number, .number])
        XCTAssertEqual(lines[10].cells, [[[NoteRun("a")], [NoteRun("b", style { $0.bold = true })]], [[], [NoteRun("d")]]])
        XCTAssertEqual(lines[11].plain, "end")
        XCTAssertEqual(
            NoteDoc.text(lines).components(separatedBy: "\n")[6...9],
            ["\u{2022} bullet", "\u{2013} dash", "1. one", "2. two"])
    }

    func testUnchangedLinesWriteBackAsTheirOwnHTML() throws {
        let doc = try XCTUnwrap(NoteDoc(html: Self.styled))
        let same = doc.html(lines: doc.contents)
        XCTAssertEqual(NoteDoc(html: same), doc)
        XCTAssertTrue(same.contains("<font face=\".AppleSystemUIFontBold\">Sub</font>"), "a subheading Notes would not take back is kept")
    }

    func testAStyleChangeRewritesOnlyThatLine() throws {
        let doc = try XCTUnwrap(NoteDoc(html: Self.styled))
        var lines = doc.contents
        lines[11].runs = [NoteRun("end", style { $0.bold = true })]
        let html = doc.html(lines: lines)
        XCTAssertTrue(html.hasSuffix("<div><b>end</b></div>"))
        XCTAssertTrue(html.contains("<u><a href=\"https://a.b/\">link</a></u>"), "other lines untouched")
        XCTAssertEqual(NoteDoc(html: html)?.contents, lines)
    }

    func testNewStylesAreWrittenInNotesMarkup() throws {
        let lines = [
            NoteLine(runs: [NoteRun("T", style { ($0.size, $0.bold) = (1, true) })]),
            NoteLine(runs: [NoteRun("x", style { ($0.italic, $0.underline, $0.strike) = (true, true, true) })]),
            NoteLine(runs: [NoteRun("c", style { $0.mono = true })]),
            NoteLine(list: .dash, depth: 1, runs: [NoteRun("d")]),
            NoteLine(list: .number, depth: 1, runs: [NoteRun("n")]),
            NoteLine(cells: [[[NoteRun("a")], []]]),
        ]
        let html = NoteDoc.empty.html(lines: lines)
        XCTAssertTrue(html.hasPrefix("<div><b><span style=\"font-size: 24px\">T</span></b></div>"))
        XCTAssertTrue(html.contains("<div><i><u><strike>x</strike></u></i></div>"))
        XCTAssertTrue(html.contains("<font face=\"Courier\"><tt>c</tt></font>"))
        XCTAssertTrue(html.contains("<ul class=\"Apple-dash-list\"><li>d</li></ul><ol><li>n</li></ol>"))
        XCTAssertTrue(html.contains("<object><table"))
        XCTAssertEqual(NoteDoc(html: html)?.contents, lines, "what is written reads back the same")
    }

    func testATableIsNotAPicture() {
        let table = NoteBody(id: "t", text: "", html: Self.styled, attachments: 1, locked: false)
        XCTAssertEqual(table.pictures, 0)
        XCTAssertTrue(NotesText.editable(table), "Notes counts a table as an attachment, but it survives a write")
        let both = NoteBody(id: "p", text: "", html: Self.styled, attachments: 2, locked: false)
        XCTAssertEqual(both.pictures, 1)
        XCTAssertFalse(NotesText.editable(both))
    }

    func testTheEditorTextRoundTripsEveryLine() throws {
        let lines = try XCTUnwrap(NoteDoc(html: Self.styled)).contents
        let text = RichNoteText.attributed(lines)
        XCTAssertEqual(RichNoteText.lines(text), lines)
        // Fonts follow the style.
        let title = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(title?.pointSize, NType.heading.size)
        XCTAssertNil(text.attribute(.link, at: 0, effectiveRange: nil), "links are never clickable")
        // A plain line that looks like an item stays plain (a real note had "1. https://…").
        let lookalike = [NoteLine(runs: [NoteRun("1. https://x.y")]), NoteLine(runs: [NoteRun("\u{2022} not a list")])]
        XCTAssertEqual(RichNoteText.lines(RichNoteText.attributed(lookalike)), lookalike)
        // A table at the very end leaves room for the caret, not a line.
        let tableLast = [NoteLine(runs: [NoteRun("a")]), NoteLine(cells: [[[NoteRun("x")]]])]
        XCTAssertEqual(RichNoteText.lines(RichNoteText.attributed(tableLast)), tableLast)
    }

    /// A key in one plain line reads only that line again; every other edit
    /// reads the whole text. Either way the result is the full parse.
    func testAnEditInOneLineReadsOnlyThatLine() throws {
        let lines = try XCTUnwrap(NoteDoc(html: Self.styled)).contents + [NoteLine(runs: [NoteRun("tail")])]
        let st = NSTextStorage(attributedString: RichNoteText.attributed(lines))
        let typing = RichNoteText.attributes(NoteStyle())
        // (where, how much to replace, with what); a newline or a table cell falls back.
        let tailAt = (st.string as NSString).range(of: "tail").location
        let tableAt = st.length > 0 ? (0..<st.length).first { RichNoteText.block(st, NSRange(location: $0, length: 0)) != nil } : nil
        var edits: [(Int, Int, String)] = [(0, 0, "X"), (1, 1, ""), (tailAt, 0, "ab"), (tailAt + 1, 0, "\n"), (2, 0, "\u{FFFC}")]
        if let t = tableAt { edits.append((t, 0, "c")) }
        for (at, len, text) in edits {
            let old = RichNoteText.lineRanges(st)
            let length = st.length
            st.replaceCharacters(in: NSRange(location: at, length: len), with: NSAttributedString(string: text, attributes: typing))
            let edited = NSRange(location: at, length: (text as NSString).length)
            let fast = RichNoteText.lineRanges(st, after: old, length: length, edited: edited)
            let full = RichNoteText.lineRanges(st)
            XCTAssertEqual(fast.map(\.line), full.map(\.line), "edit at \(at)")
            XCTAssertEqual(fast.map(\.range), full.map(\.range), "edit at \(at)")
        }
    }

    private func editor(_ lines: [NoteLine]) -> (NSTextView, RichNoteController, () -> [NoteLine]) {
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.textStorage?.setAttributedString(RichNoteText.attributed(lines))
        let c = RichNoteController()
        c.textView = tv
        return (tv, c, { RichNoteText.lines(tv.textStorage!) })
    }

    func testToolbarStylesTheSelection() {
        let (tv, c, lines) = editor([NoteLine(runs: [NoteRun("hello world")])])
        tv.setSelectedRange(NSRange(location: 0, length: 5))
        c.toggle(\.bold)
        XCTAssertEqual(lines()[0].runs, [NoteRun("hello", style { $0.bold = true }), NoteRun(" world")])
        c.toggle(\.bold)
        XCTAssertEqual(lines()[0].runs, [NoteRun("hello world")], "a second press takes it off")
        c.paragraph(.title)
        XCTAssertEqual(lines()[0].runs, [NoteRun("hello world", style { ($0.size, $0.bold) = (1, true) })])
        c.paragraph(.mono)
        XCTAssertEqual(lines()[0].runs, [NoteRun("hello world", style { $0.mono = true })])
    }

    func testToolbarListsAndTables() {
        let (tv, c, lines) = editor([NoteLine(runs: [NoteRun("a")]), NoteLine(runs: [NoteRun("b")])])
        tv.setSelectedRange(NSRange(location: 0, length: 3))
        c.list(.number)
        XCTAssertEqual(lines().map(\.list), [.number, .number])
        XCTAssertEqual(tv.string, "1. a\n2. b")
        c.list(.number)
        XCTAssertEqual(lines().map(\.list), [.none, .none], "pressed again, plain lines")
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        c.insertTable()
        XCTAssertEqual(lines()[1].cells, [[[], []], [[], []]])
        tv.setSelectedRange(NSRange(location: 2, length: 0))  // first cell
        XCTAssertTrue(c.inTable)
        c.table(.addRow)
        c.table(.addColumn)
        XCTAssertEqual(lines()[1].cells?.count, 3)
        XCTAssertEqual(lines()[1].cells?[0].count, 3)
        tv.setSelectedRange(NSRange(location: 2, length: 0))
        c.table(.remove)
        XCTAssertEqual(lines().map(\.plain), ["a", "b"])
    }

    func testAStyleOnlyChangeIsSaved() async {
        let fake = FakeNotes()
        fake.set("a", "Title\nbody")
        let store = NotesStore(source: fake)
        store.saveDelay = 0
        await store.openNote("a")
        var lines = store.open!.lines
        lines[1].runs = [NoteRun("body", style { $0.italic = true })]
        store.edit(lines: lines)
        await store.flush()
        XCTAssertEqual(fake.writes, 1)
        XCTAssertTrue(fake.bodies["a"]!.contains("<div><i>body</i></div>"))
        XCTAssertNil(store.conflict)
        await store.sync()
        XCTAssertEqual(fake.writes, 1, "nothing more to write")
    }

    func testShortcutsAndToolbarStateFollowTheSelection() {
        let (tv, c, lines) = editor([NoteLine(runs: [NoteRun("hello world")]), NoteLine(runs: [NoteRun("x")])])
        tv.setSelectedRange(NSRange(location: 0, length: 5))
        XCTAssertTrue(c.shortcut("b", shift: false))
        XCTAssertTrue(c.shortcut("u", shift: false))
        XCTAssertTrue(c.shortcut("x", shift: true))
        XCTAssertFalse(c.shortcut("z", shift: false), "other keys pass on")
        XCTAssertEqual(lines()[0].runs.first, NoteRun("hello", style { ($0.bold, $0.underline, $0.strike) = (true, true, true) }))
        XCTAssertTrue(c.current.bold && c.current.underline && c.current.strike)
        XCTAssertFalse(c.current.italic)
        tv.setSelectedRange(NSRange(location: 0, length: 8))  // into plain text
        c.refreshState()
        XCTAssertFalse(c.current.bold, "bold only when all of the selection is")
        tv.setSelectedRange(NSRange(location: 12, length: 0))
        XCTAssertTrue(c.shortcut("9", shift: true))
        XCTAssertEqual(c.currentList, .number)
    }

    func testATitleNeedNotBeBold() throws {
        let line = try XCTUnwrap(NoteDoc(html: "<div><span style=\"font-size: 24px\">T</span><br></div>")).contents[0]
        XCTAssertEqual(line.runs, [NoteRun("T", style { $0.size = 1 })])
        let font = RichNoteText.attributed([line]).attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertFalse(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? true, "drawn without bold")
        let (tv, c, lines) = editor([NoteLine(runs: [NoteRun("T", style { ($0.size, $0.bold) = (1, true) })])])
        tv.setSelectedRange(NSRange(location: 0, length: 1))
        c.toggle(\.bold)
        XCTAssertEqual(lines()[0].runs, [NoteRun("T", style { $0.size = 1 })])
        XCTAssertEqual(NoteDoc.empty.html(lines: lines()), "<div><span style=\"font-size: 24px\">T</span></div>")
    }

    /// Typing in a list with Return and Tab, through the editor's own delegate.
    func testReturnAndTabInAList() {
        var saved: [NoteLine] = []
        let rich = RichNoteController()
        let editor = RichNoteEditor(
            lines: [], revision: 0, editable: true, controller: rich, onChange: { saved = $0 }, onClick: {})
        let co = editor.makeCoordinator()
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.delegate = co
        rich.textView = tv
        co.load([NoteLine(runs: [NoteRun("end")])], into: tv)
        func type(_ s: String) { tv.insertText(s, replacementRange: tv.selectedRange()) }
        tv.setSelectedRange(NSRange(location: 3, length: 0))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        type("one")
        XCTAssertTrue(rich.shortcut("7", shift: true))
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        type("two")
        tv.doCommand(by: #selector(NSResponder.insertTab(_:)))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        type("after")
        XCTAssertEqual(
            saved,
            [
                NoteLine(runs: [NoteRun("end")]), NoteLine(list: .bullet, depth: 1, runs: [NoteRun("one")]),
                NoteLine(list: .bullet, depth: 2, runs: [NoteRun("two")]), NoteLine(runs: [NoteRun("after")]),
            ])
    }

    /// Reported: `>` showed as `&gt;`. Every entity reads as its character,
    /// and what is written back cannot become markup.
    func testEntitiesReadAsTheirCharacters() throws {
        let doc = try XCTUnwrap(NoteDoc(html: "<div><b>a</b> &gt; &#62; &#x3E; &lt;b&gt; &amp;lt; &apos; &copy;</div>"))
        XCTAssertEqual(doc.contents[0].plain, "a > > > <b> &lt; ' &copy;")
        let line = NoteLine(runs: [NoteRun("x < y & <b>")])
        XCTAssertEqual(NoteDoc(html: NoteDoc.empty.html(lines: [line]))?.contents, [line])
    }

    /// Reported: typing `- ` at a line's start stayed plain text.
    func testTypingAMarkerAndSpaceStartsAList() {
        var saved: [NoteLine] = []
        let rich = RichNoteController()
        let editor = RichNoteEditor(
            lines: [], revision: 0, editable: true, controller: rich, onChange: { saved = $0 }, onClick: {})
        let co = editor.makeCoordinator()
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.delegate = co
        rich.textView = tv
        co.load([NoteLine(runs: [NoteRun("1. https://x")])], into: tv)
        func type(_ s: String) { for c in s { tv.insertText(String(c), replacementRange: tv.selectedRange()) } }
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        for (start, kind) in [("- ", NoteLine.List.dash), ("* ", .bullet), ("1. ", .number)] {
            tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            if saved.last?.list != NoteLine.List.none { tv.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
            type(start + "a")
            XCTAssertEqual(saved.last, NoteLine(list: kind, depth: 1, runs: [NoteRun("a")]), start)
        }
        XCTAssertEqual(saved.first, NoteLine(runs: [NoteRun("1. https://x")]), "a loaded line stays plain")
    }

    /// On an empty item at the end of the note the list button lights, and
    /// one Backspace takes the whole marker (it took two: space, then dash).
    func testAnEmptyItemLightsItsListAndOneBackspaceEndsIt() {
        var saved: [NoteLine] = []
        let rich = RichNoteController()
        let co = RichNoteEditor(lines: [], revision: 0, editable: true, controller: rich, onChange: { saved = $0 }, onClick: {})
            .makeCoordinator()
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.delegate = co
        rich.textView = tv
        co.load([NoteLine(runs: [NoteRun("Task")])], into: tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        for c in "- " { tv.insertText(String(c), replacementRange: tv.selectedRange()) }
        XCTAssertEqual(rich.currentList, .dash)
        tv.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(saved.last, NoteLine(runs: []))
        XCTAssertEqual(rich.currentList, NoteLine.List.none)
    }

    /// Typing below a table that ends the note starts a new line.
    func testTypingAfterATableAtTheEndIsANewLine() {
        let rich = RichNoteController()
        var saved: [NoteLine] = []
        let co = RichNoteEditor(lines: [], revision: 0, editable: true, controller: rich, onChange: { saved = $0 }, onClick: {})
            .makeCoordinator()
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.delegate = co
        rich.textView = tv
        co.load([NoteLine(runs: [NoteRun("a")]), NoteLine(cells: [[[NoteRun("x")]]])], into: tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.insertText("after", replacementRange: tv.selectedRange())
        XCTAssertEqual(saved, [NoteLine(runs: [NoteRun("a")]), NoteLine(cells: [[[NoteRun("x")]]]), NoteLine(runs: [NoteRun("after")])])
    }

    /// Typing restyles only the paragraphs it touched; restyling the whole
    /// note on every key cost 16.8 % CPU against 5 % (bench `notestyping`).
    func testRestyleTouchesOnlyTheEditedParagraphs() {
        let st = NSTextStorage(attributedString: RichNoteText.attributed([NoteLine(runs: [NoteRun("a")]), NoteLine(runs: [NoteRun("b")])]))
        st.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: st.length))
        RichNoteText.restyle(st, in: NSRange(location: 2, length: 0))
        XCTAssertEqual(st.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red, "first line left alone")
        XCTAssertNotEqual(st.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor, .red, "second line restyled")
    }

    /// Reported: `=>` became `=&gt` then `=&ampampgt` over syncs. Notes
    /// writes some entities without their `;` (`=&gt Sputum`), which HTML
    /// reads as the character; read literally, each save escaped it again.
    func testEntitiesWithoutSemicolonReadAsHTMLDoes() throws {
        let doc = try XCTUnwrap(NoteDoc(html: "<div>=&gt Sputum &amp x &lt;y &ampgt a;b</div>"))
        XCTAssertEqual(doc.contents[0].plain, "=> Sputum & x <y &gt a;b")
        let text = "=> & ; < a;b &gt; &amp ส่ง"
        var html = NoteDoc.empty.html(lines: [NoteLine(runs: [NoteRun(text)])])
        for _ in 0..<5 {
            // What Notes hands back: entities with their `;` dropped.
            html = html.replacingOccurrences(of: "&amp;", with: "&amp").replacingOccurrences(of: "&gt;", with: "&gt")
            let read = try XCTUnwrap(NoteDoc(html: html))
            XCTAssertEqual(read.contents[0].plain, text)
            html = read.html(lines: read.contents)
        }
    }

    /// Reported: a long note could not be scrolled to its last lines.
    func testALongNoteScrollsToItsLastLine() throws {
        let lines = (0..<80).map { NoteLine(runs: [NoteRun("line \($0)")]) }
        let editor = RichNoteEditor(
            lines: lines, revision: 0, editable: true, controller: RichNoteController(), onChange: { _ in }, onClick: {})
        let host = NSHostingView(rootView: editor.frame(width: 300, height: 150))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 150)
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
        let scroll = try XCTUnwrap(find(host))
        let tv = try XCTUnwrap(scroll.documentView as? NSTextView)
        let lm: NSLayoutManager = try XCTUnwrap(tv.layoutManager)
        let tc: NSTextContainer = try XCTUnwrap(tv.textContainer)
        lm.ensureLayout(for: tc)
        XCTAssertGreaterThanOrEqual(tv.frame.height, lm.usedRect(for: tc).height, "the document holds every line")
        XCTAssertGreaterThan(tv.frame.height, scroll.contentSize.height)
    }
}
