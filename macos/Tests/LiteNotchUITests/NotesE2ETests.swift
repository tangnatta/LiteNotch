import AppKit
import XCTest

@testable import LiteNotchUI

/// LiteNotch's Notes tab against the real Notes app: a scratch note is made,
/// edited from the store, changed "in Notes", brought to a conflict, and
/// deleted again. It needs the Automation permission for Notes, so it runs
/// only with `LITENOTCH_NOTES_E2E=1`:
/// `LITENOTCH_NOTES_E2E=1 swift test --package-path macos --filter NotesE2ETests`
@MainActor
final class NotesE2ETests: XCTestCase {
    private var made: [String] = []
    private let source = OsaNotesSource()

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["LITENOTCH_NOTES_E2E"] == "1" else {
            throw XCTSkip("Set LITENOTCH_NOTES_E2E=1 to run against the real Notes app.")
        }
    }

    override func tearDown() async throws {
        for id in made {
            _ = try? await OsaNotesSource.run(
                "function run(argv) { const n = Application('Notes').notes.byId(argv[0]); if (n.exists()) n.delete(); return 'ok'; }",
                [id])
        }
    }

    private func scratch(_ html: String) async throws -> String {
        let id = try await source.create(html: html)
        made.append(id)
        return id
    }

    func testEditSyncConflictAndMarkdownThroughTheRealNotes() async throws {
        let title = "LiteNotch e2e \(UUID().uuidString.prefix(8))"
        let id = try await scratch(
            "<div><b>\(title)</b></div><div>first <i>mixed</i> line</div>"
                + "<ul class=\"Apple-dash-list\"><li>one</li><ul class=\"Apple-dash-list\"><li>nested</li></ul></ul>"
                + "<div>then</div><ol><li>step</li></ol>")
        let store = NotesStore(source: source)
        await store.refresh()
        XCTAssertNil(store.error)
        XCTAssertTrue(store.notes.contains { $0.id == id && $0.name == title }, "the new note is listed")

        // Notes reads its own HTML back as the lines LiteNotch edits.
        await store.openNote(id)
        let open = try XCTUnwrap(store.open)
        XCTAssertTrue(open.editable, NotesText.readOnlyReason(open))
        XCTAssertEqual(open.text, "\(title)\nfirst mixed line\n\u{2013} one\n  \u{2013} nested\nthen\n1. step")

        // An unchanged note writes back as itself.
        let before = try await source.read(id: id)
        let doc = try XCTUnwrap(NoteDoc(html: before.html))
        try await source.write(id: id, html: doc.html(for: doc.text))
        let again = try await source.read(id: id)
        XCTAssertEqual(NotesText.text(again), NotesText.text(before))

        // Typing here reaches Notes with the formatting of untouched lines.
        store.edit(open.text + "\n2. added\nlast line")
        await store.flush()
        XCTAssertNil(store.error)
        let written = try await source.read(id: id)
        XCTAssertEqual(NotesText.text(written), open.text + "\n2. added\nlast line")
        XCTAssertTrue(written.html.contains("<b>\(title)</b>"), written.html)
        XCTAssertTrue(written.html.contains("<i>mixed</i>"), written.html)
        XCTAssertTrue(written.text.contains("last line"), "Notes' own plaintext")

        // A change made in Notes is taken.
        let theirsHTML = NoteDoc(html: written.html)!.html(for: NotesText.text(written) + "\nfrom Notes")
        try await source.write(id: id, html: theirsHTML)
        await store.sync()
        XCTAssertEqual(store.open?.text.hasSuffix("from Notes"), true)
        XCTAssertNil(store.conflict)

        // Both sides changed: nothing is written until the user picks.
        let base = try XCTUnwrap(store.open?.text)
        store.saveDelay = 60_000_000_000
        store.edit(base + "\nmine")
        try await source.write(id: id, html: NoteDoc(html: theirsHTML)!.html(for: base + "\ntheirs"))
        await store.flush()
        XCTAssertEqual(store.conflict?.hasSuffix("theirs"), true)
        let inNotes = try await source.read(id: id)
        XCTAssertEqual(NotesText.text(inNotes).hasSuffix("theirs"), true)
        let count = try await source.list().count
        await store.resolve(.both)
        let after = try await source.list()
        XCTAssertEqual(after.count, count + 1, "Keep both made a note of the editor's text")
        if let copy = after.first(where: { !made.contains($0.id) && $0.name == title }) { made.append(copy.id) }
        XCTAssertEqual(store.open?.text.hasSuffix("theirs"), true)

        // Markdown of what Notes holds now.
        let md = try XCTUnwrap(store.markdown)
        XCTAssertTrue(md.hasPrefix("# \(title)\nfirst *mixed* line\n- one\n  - nested\nthen\n1. step\n2. added"), md)

        // Deleted in Notes: the text stays and can be saved as a new note.
        _ = try await OsaNotesSource.run(
            "function run(argv) { Application('Notes').notes.byId(argv[0]).delete(); return 'ok'; }", [id])
        await store.sync()
        XCTAssertTrue(store.missing)
        await store.resolve(.mine)
        XCTAssertFalse(store.missing)
        let saved = try XCTUnwrap(store.open?.id)
        made.append(saved)
        XCTAssertNotEqual(saved, id)
        let savedBody = try await source.read(id: saved)
        XCTAssertEqual(NotesText.text(savedBody), store.open?.text)
    }

    /// Every note on this Mac, read only: each editable one maps to lines
    /// and back unchanged, and each gives Markdown. Nothing is written.
    func testEveryNoteOnThisMacReadsAndWouldWriteBackUnchanged() async throws {
        var editable = 0, readOnly: [String] = []
        for n in try await source.list() where !n.locked {
            let body = try await source.read(id: n.id)
            if let doc = NoteDoc(html: body.html), NotesText.editable(body) {
                editable += 1
                XCTAssertEqual(NoteDoc(html: doc.html(for: doc.text)), doc, n.id)
                XCTAssertEqual(doc.html(lines: doc.contents), NoteDoc(html: body.html).map { $0.html(lines: $0.contents) }, n.id)
                XCTAssertEqual(NoteDoc(html: doc.html(lines: doc.contents)), doc, "rich write of an unchanged note: \(n.id)")
                let shown = RichNoteText.lines(RichNoteText.attributed(doc.contents))
                let common = min(shown.count, doc.contents.count)
                if let k = (0..<common).first(where: { shown[$0] != doc.contents[$0] })
                    ?? (shown.count != doc.contents.count ? common : nil)
                {
                    let was = doc.contents.indices.contains(k) ? doc.contents[k] : nil
                    let now = shown.indices.contains(k) ? shown[k] : nil
                    XCTFail(
                        "editor changes line \(k) of \(n.id): \(String(describing: was?.list)) \(was?.depth ?? -1) \(was?.plain.prefix(6).unicodeScalars.map { $0.value } ?? []) -> \(String(describing: now?.list)) \(now?.depth ?? -1) \(now?.plain.prefix(6).unicodeScalars.map { $0.value } ?? [])"
                    )
                }
            } else {
                readOnly.append(body.locked ? "locked" : body.pictures > 0 ? "picture" : "layout")
            }
            // U+FFFC stands for an attachment, which Markdown leaves out.
            if body.text.contains(where: { $0 != "\u{FFFC}" && !$0.isWhitespace }) {
                XCTAssertFalse(NoteMarkdown.from(html: body.html).isEmpty, n.id)
            }
        }
        print("Notes e2e: \(editable) editable, read-only: \(readOnly)")
    }

    private func style(_ f: (inout NoteStyle) -> Void) -> NoteStyle {
        var s = NoteStyle()
        f(&s)
        return s
    }

    /// Everything the Notes tab supports, end to end against the real Notes:
    /// typing and deleting text, Return and Tab, ⌘-key events into the real
    /// text view (bold, italic, underline, strikethrough, title without bold,
    /// heading, monostyled, body, the three lists), a red word and a link
    /// that must survive edits around them, a table built from the menu
    /// (cells typed and styled, rows and columns added and removed, a second
    /// table inserted and removed), saved through the store, read back from
    /// Notes line for line, stable on the next sync, as Markdown, and deleted.
    func testEverySupportedFeatureThroughTheRealNotes() async throws {
        let title = "LiteNotch full \(UUID().uuidString.prefix(8))"
        let id = try await scratch(
            "<div><b><span style=\"font-size: 24px\">\(title)</span></b></div>"
                + "<div>keep <font color=\"#FF0000\">red</font> and <a href=\"https://example.com/\">link</a></div>"
                + "<div>words to style</div><div>heading line</div><div>mono line</div>"
                + "<div>body line</div><div>delete me please</div><div>end</div>")
        let store = NotesStore(source: source)
        store.saveDelay = 60_000_000_000  // saved by `flush` only
        await store.openNote(id)
        let open = try XCTUnwrap(store.open)
        XCTAssertTrue(open.editable, NotesText.readOnlyReason(open))
        XCTAssertTrue(open.lines[1].runs.contains { $0.style.color == "#FF0000" }, "Notes keeps a text colour")
        XCTAssertTrue(open.lines[1].runs.contains { $0.style.link == "https://example.com/" }, "and a link")

        // The real editor, as the tab builds it, in a window that is never shown.
        let rich = RichNoteController()
        let editor = RichNoteEditor(
            lines: open.lines, revision: open.revision, editable: true, controller: rich,
            onChange: { store.edit(lines: $0) }, onClick: {})
        let coordinator = editor.makeCoordinator()
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 400, height: 1e6))
        layout.addTextContainer(container)
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 2000), textContainer: container)
        tv.isRichText = true
        tv.allowsUndo = true
        tv.delegate = coordinator
        tv.controller = rich
        rich.textView = tv
        let window = NSWindow(contentRect: tv.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = tv
        XCTAssertTrue(window.makeFirstResponder(tv))
        coordinator.load(open.lines, into: tv)

        var ns: NSString { tv.string as NSString }
        func select(_ s: String) { tv.setSelectedRange(ns.range(of: s)) }
        func caret(after s: String) {
            let r = ns.range(of: s)
            tv.setSelectedRange(NSRange(location: r.location + r.length, length: 0))
        }
        func type(_ s: String) { tv.insertText(s, replacementRange: tv.selectedRange()) }
        func press(_ command: Selector) { tv.doCommand(by: command) }
        func key(_ c: String, shift: Bool = false) {
            let e = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: shift ? [.command, .shift] : .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c,
                isARepeat: false, keyCode: 0)!
            XCTAssertTrue(tv.performKeyEquivalent(with: e), "\(shift ? "⇧" : "")⌘\(c)")
        }
        let newline = #selector(NSResponder.insertNewline(_:))
        let tab = #selector(NSResponder.insertTab(_:))
        func cell(_ row: Int, _ column: Int) {
            for p in RichNoteText.paragraphs(ns) {
                if let b = RichNoteText.block(tv.textStorage!, p), b.startingRow == row, b.startingColumn == column {
                    return tv.setSelectedRange(NSRange(location: p.location + p.length, length: 0))
                }
            }
            XCTFail("no cell \(row), \(column)")
        }

        // Text.
        tv.setSelectedRange(NSRange(location: ns.range(of: "keep").location, length: 0))
        type("typed ")
        select("me ")
        type("")
        // Character styles by keyboard, each showing in the toolbar.
        select(title)
        key("b")
        XCTAssertFalse(rich.current.bold)
        XCTAssertEqual(rich.current.size, 1)
        select("words")
        key("b")
        key("i")
        XCTAssertTrue(rich.current.bold && rich.current.italic)
        select("to")
        key("u")
        select("style")
        key("x", shift: true)
        XCTAssertTrue(rich.current.strike)
        // Paragraph styles.
        caret(after: "heading")
        key("h", shift: true)
        caret(after: "mono")
        key("m", shift: true)
        caret(after: "body")
        key("t", shift: true)
        key("b", shift: true)
        XCTAssertEqual(rich.current.size, 0, "body again")
        // Lists: typed, continued by Return, nested by Tab, ended by Return.
        caret(after: "end")
        press(newline)
        type("bullet one")
        key("7", shift: true)
        XCTAssertEqual(rich.currentList, .bullet)
        caret(after: "bullet one")
        press(newline)
        type("bullet two")
        press(tab)
        press(newline)
        press(newline)  // on an empty item: the list ends
        type("between 1")
        press(newline)
        type("dash a")
        key("8", shift: true)
        caret(after: "dash a")
        press(newline)
        type("dash b")
        press(newline)
        press(newline)
        type("between 2")
        press(newline)
        type("num a")
        key("9", shift: true)
        caret(after: "num a")
        press(newline)
        type("num b")
        XCTAssertTrue(ns.contains("2. num b"), "Return numbers the next item")
        press(newline)
        press(newline)
        // A table from the menu.
        rich.insertTable()
        cell(0, 0)
        type("c1")
        cell(0, 1)
        type("c2")
        select("c2")
        key("b")
        cell(1, 0)
        type("c3")
        cell(1, 1)
        type("c4")
        cell(1, 0)
        rich.table(.addRow)
        cell(0, 0)
        rich.table(.addColumn)
        XCTAssertEqual(RichNoteText.lines(tv.textStorage!).first { $0.cells != nil }?.cells?.first?.count, 3)
        cell(0, 1)
        rich.table(.removeColumn)
        cell(2, 0)
        rich.table(.removeRow)
        tv.setSelectedRange(NSRange(location: ns.length, length: 0))
        type("after table")
        // A second table, inserted and removed again.
        caret(after: "delete please")
        rich.insertTable()
        cell(0, 0)
        rich.table(.remove)

        let plain = NoteStyle()
        func s(_ f: (inout NoteStyle) -> Void) -> NoteStyle {
            var x = plain
            f(&x)
            return x
        }
        let expected: [NoteLine] = [
            NoteLine(runs: [NoteRun(title, s { $0.size = 1 })]),
            NoteLine(runs: [NoteRun("typed ")] + open.lines[1].runs),
            NoteLine(runs: [
                NoteRun("words", s { ($0.bold, $0.italic) = (true, true) }), NoteRun(" "), NoteRun("to", s { $0.underline = true }),
                NoteRun(" "), NoteRun("style", s { $0.strike = true }),
            ]),
            NoteLine(runs: [NoteRun("heading line", s { ($0.size, $0.bold) = (2, true) })]),
            NoteLine(runs: [NoteRun("mono line", s { $0.mono = true })]),
            NoteLine(runs: [NoteRun("body line")]),
            NoteLine(runs: [NoteRun("delete please")]),
            NoteLine(runs: [NoteRun("end")]),
            NoteLine(list: .bullet, depth: 1, runs: [NoteRun("bullet one")]),
            NoteLine(list: .bullet, depth: 2, runs: [NoteRun("bullet two")]),
            NoteLine(runs: [NoteRun("between 1")]),
            NoteLine(list: .dash, depth: 1, runs: [NoteRun("dash a")]),
            NoteLine(list: .dash, depth: 1, runs: [NoteRun("dash b")]),
            NoteLine(runs: [NoteRun("between 2")]),
            NoteLine(list: .number, depth: 1, runs: [NoteRun("num a")]),
            NoteLine(list: .number, depth: 1, runs: [NoteRun("num b")]),
            NoteLine(),
            NoteLine(cells: [
                [[NoteRun("c1")], [NoteRun("c2", s { $0.bold = true })]],
                [[NoteRun("c3")], [NoteRun("c4")]],
            ]),
            NoteLine(runs: [NoteRun("after table")]),
        ]
        print("EDITOR-DUMP", tv.string.debugDescription)
        for l in RichNoteText.lines(tv.textStorage!) { print("EDITOR-LINE", l.list, l.depth, l.plain.debugDescription, l.cells != nil) }
        XCTAssertEqual(store.open?.lines, expected, "the editor's lines")

        // Saved, and Notes holds exactly that.
        await store.flush()
        XCTAssertNil(store.error)
        XCTAssertNil(store.conflict)
        let back = try await source.read(id: id)
        let saved = try XCTUnwrap(NoteDoc(html: back.html), back.html).contents
        XCTAssertEqual(saved.count, expected.count)
        for (k, (got, want)) in zip(saved, expected).enumerated() { XCTAssertEqual(got, want, "line \(k)") }
        XCTAssertEqual(back.text.components(separatedBy: "\n").first, title, "Notes' name for it")

        // Nothing more to write, no conflict from Notes' own rewriting.
        await store.sync()
        XCTAssertNil(store.conflict)
        XCTAssertEqual(store.open?.lines, saved)

        // Markdown for Notion and Obsidian.
        let md = try XCTUnwrap(store.markdown)
        for piece in [
            "# \(title)", "## heading line", "`mono line`", "***words***", "~~style~~", "[link](https://example.com/)",
            "- bullet one", "  - bullet two", "- dash a", "1. num a", "2. num b", "| c1 | **c2** |", "| c3 | c4 |",
        ] {
            XCTAssertTrue(md.contains(piece), "\(piece) in:\n\(md)")
        }

        // Delete: gone from the list.
        await store.deleteOpen()
        XCTAssertNil(store.open)
        let listed = try await source.list()
        XCTAssertFalse(listed.contains { $0.id == id })
    }
}
