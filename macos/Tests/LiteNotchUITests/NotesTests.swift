import Combine
import JavaScriptCore
import XCTest

@testable import LiteNotchUI

/// Notes.app as a dictionary of HTML bodies; `plaintext` is the HTML with tags dropped, one line per div.
final class FakeNotes: NotesSource {
    var bodies: [String: String] = [:]
    var writes = 0
    var created: [String] = []
    var listFails = false
    /// Awaited inside `write`: a slow Notes.
    var onWrite: (@MainActor () async -> Void)?

    static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "</div>", with: "\n").replacingOccurrences(of: "<br>", with: "")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .newlines)
    }

    func set(_ id: String, _ text: String) { bodies[id] = NotesText.html(text, heading: false) }

    func list() async throws -> [NoteSummary] {
        if listFails { throw NotesError("Notes did not answer.") }
        return bodies.keys.sorted().map {
            NoteSummary(id: $0, name: String(Self.plain(bodies[$0]!).prefix(while: { $0 != "\n" })), modified: 0, locked: false)
        }
    }
    func read(id: String) async throws -> NoteBody {
        guard let h = bodies[id] else { throw NotesError(OsaNotesMissing.message) }
        return NoteBody(id: id, text: Self.plain(h), html: h, attachments: 0, locked: false)
    }
    func write(id: String, html: String) async throws {
        guard bodies[id] != nil else { throw NotesError(OsaNotesMissing.message) }
        await onWrite?()
        writes += 1
        bodies[id] = html
    }
    func create(html: String) async throws -> String {
        let id = "new\(created.count)"
        created.append(id)
        bodies[id] = html
        return id
    }
    func delete(id: String) async throws {
        guard bodies.removeValue(forKey: id) != nil else { throw NotesError(OsaNotesMissing.message) }
    }
    func show(id: String) {}
    var searches: [String] = []
    func search(_ query: String) async throws -> [String] {
        searches.append(query)
        return bodies.keys.sorted().filter { Self.plain(bodies[$0]!).localizedStandardContains(query) }
    }
}

@MainActor
final class NotesTests: XCTestCase {
    func testSearchListsNameMatchesThenContentMatchesInListOrder() {
        let notes = ["a", "b", "c", "d"].map { NoteSummary(id: $0, name: $0 == "c" ? "Milk" : $0, modified: 0, locked: false) }
        XCTAssertEqual(NotesText.matching(notes, "milk", content: ["d", "c", "a"]).map(\.id), ["c", "a", "d"])
        XCTAssertEqual(NotesText.matching(notes, "", content: []).count, 4)
    }

    func testContentSearchWaitsForAPauseAndNewTypingCancelsIt() async {
        let fake = FakeNotes()
        fake.set("x", "Groceries\ncafé au lait")
        let short = await NotesText.searchContent(fake, "c", pause: .zero)
        XCTAssertNil(short)
        let first = Task { await NotesText.searchContent(fake, "ca", pause: .seconds(5)) }
        first.cancel()
        let cancelled = await first.value
        XCTAssertNil(cancelled)
        let found = await NotesText.searchContent(fake, "café", pause: .zero)
        XCTAssertEqual(found, ["x"])
        XCTAssertEqual(fake.searches, ["café"])
    }

    func testSearchScriptFoldsCaseAndAccentsAndSkipsLockedNotes() {
        let ctx = JSContext()!
        ctx.evaluateScript(
            """
            const notesOf = (n, t, l) => ({ id: () => n, plaintext: () => t, passwordProtected: () => l });
            function Application() { return { folders: () => [
                { name: () => 'Notes', notes: notesOf(['a', 'b', 'c'], ['Café OK', 'cafe locked', 'tea'], [false, true, false]) },
                { name: () => 'Recently Deleted', notes: notesOf(['d'], ['cafe'], [false]) }] }; }
            """)
        ctx.evaluateScript(OsaNotesSource.searchScript)
        XCTAssertEqual(ctx.evaluateScript("run(['CAFE'])")?.toString(), #"["a"]"#)
    }
    func testEveryScriptSkipsRecentlyDeletedInEachLanguage() {
        let names = OsaNotesSource.deletedNames
        XCTAssertTrue(names.allSatisfy(\.isASCII), names)
        XCTAssertEqual(
            JSContext().evaluateScript(names)?.toArray() as? [String], OsaNotesSource.recentlyDeleted)
        XCTAssertTrue(OsaNotesSource.recentlyDeleted.contains("ที่ลบล่าสุด"))
        for script in [
            OsaNotesSource.listScript, OsaNotesSource.readScript, OsaNotesSource.writeScript, OsaNotesSource.deleteScript,
        ] {
            XCTAssertTrue(script.contains(names + ".includes("), script)
            XCTAssertFalse(script.contains("=== 'Recently Deleted'"), script)
        }
    }

    func testSearchMatchesNamesIgnoringCaseAndAccents() {
        let notes = ["Café list", "Plan", "ประชุม"].map { NoteSummary(id: $0, name: $0, modified: 0, locked: false) }
        func ids(_ q: String) -> [String] { NotesText.matching(notes, q).map(\.id) }
        XCTAssertEqual(ids(""), ["Café list", "Plan", "ประชุม"])
        XCTAssertEqual(ids("  "), ["Café list", "Plan", "ประชุม"])
        XCTAssertEqual(ids("CAFE"), ["Café list"])
        XCTAssertEqual(ids("ประ"), ["ประชุม"])
        XCTAssertEqual(ids("zzz"), [])
    }

    func testCountAndRowDate() {
        XCTAssertEqual(NotesText.count(0), "0 notes")
        XCTAssertEqual(NotesText.count(1), "1 note")
        XCTAssertEqual(NotesText.count(2), "2 notes")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let now = date(24, 0, 1)
        let time = NotesText.rowDate(date(24, 0), now: now, calendar: cal)
        XCTAssertTrue(time.contains("00") && !time.contains("2026"), time)
        XCTAssertEqual(NotesText.rowDate(date(23, 23, 59), now: now, calendar: cal), "Yesterday", "two minutes ago, another day")
        XCTAssertEqual(NotesText.rowDate(date(23, 0), now: now, calendar: cal), "Yesterday")
        let older = NotesText.rowDate(date(22, 23), now: now, calendar: cal)
        XCTAssertTrue(older.contains("22") && older.contains("2026"), older)
    }

    /// What the list's "Try again" does.
    func testRefreshAfterAFailureReadsTheListAndClearsTheError() async {
        let fake = FakeNotes()
        fake.set("n", "Hello")
        fake.listFails = true
        let store = NotesStore(source: fake)
        await store.refresh()
        XCTAssertEqual(store.error, "Notes did not answer.")
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertFalse(store.isEmpty, "a failed read is not \"No notes\"")
        fake.listFails = false
        await store.refresh()
        XCTAssertNil(store.error)
        XCTAssertEqual(store.notes.map(\.id), ["n"])
        XCTAssertFalse(store.loading)
    }

    func testDecide() {
        XCTAssertEqual(NotesSync.decide(base: "a", local: "a", remote: "a"), .nothing)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "a"), .write)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "a", remote: "c"), .take)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "c"), .conflict)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "b"), .nothing, "the same edit on both sides")
    }

    func testFormattedNotesAreEditableAndOnlyWhatCannotBeKeptIsNot() {
        func note(_ html: String, attachments: Int = 0, locked: Bool = false) -> NoteBody {
            NoteBody(id: "x", text: "", html: html, attachments: attachments, locked: locked)
        }
        XCTAssertTrue(NotesText.editable(note("<div><h1>Title</h1></div><div>a &amp; b</div><div><br></div>")))
        XCTAssertTrue(NotesText.editable(note("<div><b>bold</b></div>")))
        XCTAssertTrue(NotesText.editable(note("<ul><li>x</li></ul>")))
        XCTAssertTrue(NotesText.editable(note("<div style=\"x\">a</div>")))
        XCTAssertTrue(NotesText.editable(note("<h1>Title</h1>\n<h2>Heading</h2><div>a</div>")), "Notes' title and heading styles")
        XCTAssertFalse(NotesText.editable(note("<div>a</div>", attachments: 1)), "writing back drops attachments")
        XCTAssertFalse(NotesText.editable(note("", locked: true)))
        XCTAssertFalse(NotesText.editable(note("<div")), "an unclosed tag")
        XCTAssertFalse(NotesText.editable(note("<table><tr><td>a</td></tr></table>")))
        XCTAssertFalse(NotesText.editable(note("<div>a<br>b</div>")), "a break inside a line")
        XCTAssertFalse(NotesText.editable(note("loose text<div>a</div>")))
    }

    /// The shapes Notes really writes (from a real note, text replaced).
    static let real = """
        <div><b><span style="font-size: 24px">Plan</span></b><br></div>
        <div>first <i>mixed</i> line</div>
        <div><br></div>
        <ul class="Apple-dash-list">
        <li>one</li>
        <ul class="Apple-dash-list">
        <li>nested</li>
        </ul>
        <li>two</li>
        </ul>
        <div>end</div>
        """

    func testARealNoteReadsAsLinesWithBulletsAndIndents() throws {
        let doc = try XCTUnwrap(NoteDoc(html: Self.real))
        XCTAssertEqual(doc.text, "Plan\nfirst mixed line\n\n\u{2013} one\n  \u{2013} nested\n\u{2013} two\nend")
    }

    func testWritingBackKeepsEveryLineTheUserDidNotTouch() throws {
        let doc = try XCTUnwrap(NoteDoc(html: Self.real))
        let same = doc.html(for: doc.text)
        XCTAssertEqual(try XCTUnwrap(NoteDoc(html: same)), doc, "an unchanged note writes back as itself")
        XCTAssertTrue(same.contains("<span style=\"font-size: 24px\">Plan</span>"))
        XCTAssertTrue(same.contains("first <i>mixed</i> line"))
        XCTAssertTrue(same.contains("<ul class=\"Apple-dash-list\"><li>nested</li></ul>"), "nesting is rebuilt")
    }

    func testAnEditedOneStyleLineKeepsItsStyleAndNewBulletsBecomeItems() throws {
        let doc = try XCTUnwrap(NoteDoc(html: Self.real))
        let edited = doc.text.replacingOccurrences(of: "Plan", with: "Plan & more")
            .replacingOccurrences(of: "\u{2013} two", with: "\u{2013} two!\n\u{2013} three")
        let html = doc.html(for: edited)
        XCTAssertTrue(html.contains("<b><span style=\"font-size: 24px\">Plan &amp; more</span></b><br>"))
        XCTAssertTrue(html.contains("<li>two!</li><li>three</li></ul>"))
        XCTAssertEqual(NoteDoc(html: html)?.text, edited)
        // A mixed line that is edited loses only its own styling.
        let mixed = doc.html(for: doc.text.replacingOccurrences(of: "first mixed line", with: "first line"))
        XCTAssertTrue(mixed.contains("<div>first line</div>"))
        XCTAssertTrue(mixed.contains("font-size: 24px"))
    }

    func testTextIsEscapedAndRemovingAllListItemsClosesTheList() throws {
        let doc = try XCTUnwrap(NoteDoc(html: "<div>a</div><ul><li>x</li></ul>"))
        XCTAssertEqual(doc.html(for: "a <b> & c"), "<div>a &lt;b&gt; &amp; c</div>")
        XCTAssertEqual(doc.html(for: "a\n\u{2022} y\n    \u{2022} z"), "<div>a</div><ul><li>y</li><ul><ul><li>z</li></ul></ul></ul>")
    }

    func testHTMLRoundTripsAndEscapes() {
        let html = NotesText.html("Title\n\na <b> & c", heading: true)
        XCTAssertEqual(html, "<div><h1>Title</h1></div><div><br></div><div>a &lt;b&gt; &amp; c</div>")
        XCTAssertEqual(FakeNotes.plain(html), "Title\n\na <b> & c")
        XCTAssertTrue(NotesText.editable(NoteBody(id: "x", text: "", html: html, attachments: 0, locked: false)))
    }

    func testTypingIsWrittenAndNotesChangesAreTaken() async {
        let fake = FakeNotes()
        fake.set("n", "Hello")
        let store = NotesStore(source: fake)
        await store.refresh()
        XCTAssertEqual(store.notes.map(\.name), ["Hello"])
        await store.openNote("n")
        store.edit("Hello\nworld")
        await store.flush()
        XCTAssertEqual(FakeNotes.plain(fake.bodies["n"]!), "Hello\nworld")
        XCTAssertEqual(fake.writes, 1)
        await store.sync()
        XCTAssertEqual(fake.writes, 1, "nothing changed, nothing written")

        fake.set("n", "Edited in Notes")
        await store.sync()
        XCTAssertEqual(store.open?.text, "Edited in Notes")
        XCTAssertNil(store.conflict)
    }

    func testSavingShowsWhileTheWriteRunsThenSaved() async {
        let fake = FakeNotes()
        fake.set("n", "Hello")
        let store = NotesStore(source: fake)
        store.saveDelay = 60_000_000_000
        await store.openNote("n")
        XCTAssertFalse(store.saved)
        var during: [Bool] = []
        fake.onWrite = {
            try? await Task.sleep(nanoseconds: 20_000_000)
            during.append(await store.saving)
        }
        store.edit("Hello there")
        await store.flush()
        XCTAssertEqual(during, [true])
        XCTAssertFalse(store.saving)
        XCTAssertTrue(store.saved)
        store.edit("Hello there!")
        XCTAssertFalse(store.saved, "unsaved typing")
    }

    func testAConflictKeepsBoth() async {
        let fake = FakeNotes()
        fake.set("n", "Base")
        let store = NotesStore(source: fake)
        await store.openNote("n")
        store.edit("Mine")
        fake.set("n", "Theirs")
        await store.flush()
        XCTAssertEqual(store.conflict, "Theirs")
        XCTAssertEqual(fake.writes, 0, "nothing overwritten before the user chooses")
        store.edit("ignored while in conflict")
        XCTAssertEqual(store.open?.text, "Mine")

        await store.resolve(.both)
        XCTAssertNil(store.conflict)
        XCTAssertEqual(store.open?.text, "Theirs")
        XCTAssertEqual(FakeNotes.plain(fake.bodies["new0"]!), "Mine")
        XCTAssertEqual(store.notes.count, 2)
    }

    func testAConflictKeepsMineOrTheirs() async {
        let fake = FakeNotes()
        fake.set("n", "Base")
        let store = NotesStore(source: fake)
        await store.openNote("n")
        store.edit("Mine")
        fake.set("n", "Theirs")
        await store.flush()
        await store.resolve(.mine)
        XCTAssertEqual(FakeNotes.plain(fake.bodies["n"]!), "Mine")

        store.edit("Mine 2")
        fake.set("n", "Theirs 2")
        await store.flush()
        await store.resolve(.theirs)
        XCTAssertEqual(store.open?.text, "Theirs 2")
        XCTAssertEqual(FakeNotes.plain(fake.bodies["n"]!), "Theirs 2")
    }

    func testANoteDeletedInNotesKeepsTheTextAndCanBeSavedAgain() async {
        let fake = FakeNotes()
        fake.set("n", "Base")
        let store = NotesStore(source: fake)
        await store.openNote("n")
        store.edit("Unsaved")
        fake.bodies["n"] = nil
        await store.flush()
        XCTAssertTrue(store.missing)
        XCTAssertEqual(store.open?.text, "Unsaved")
        await store.resolve(.mine)
        XCTAssertFalse(store.missing)
        XCTAssertEqual(store.open?.id, "new0")
        XCTAssertEqual(FakeNotes.plain(fake.bodies["new0"]!), "Unsaved")
    }

    func testEditingAFormattedNoteSavesTheTextAndKeepsTheFormatting() async {
        let fake = FakeNotes()
        fake.bodies["n"] = "<div><b>Bold</b></div><ul><li>item</li></ul>"
        let store = NotesStore(source: fake)
        await store.openNote("n")
        XCTAssertEqual(store.open?.text, "Bold\n\u{2022} item")
        store.edit("Bolder\n\u{2022} item")
        await store.flush()
        XCTAssertEqual(fake.bodies["n"], "<div><b>Bolder</b></div><ul><li>item</li></ul>")
        XCTAssertEqual(fake.writes, 1)
        // The next sync sees its own write, not a change in Notes.
        await store.sync()
        XCTAssertEqual(fake.writes, 1)
        XCTAssertNil(store.conflict)
    }

    func testANoteWithAPictureStaysReadOnlyAndSaysWhy() async {
        final class Pictured: NotesSource {
            func list() async throws -> [NoteSummary] { [] }
            func read(id: String) async throws -> NoteBody {
                NoteBody(id: id, text: "a", html: "<div>a</div>", attachments: 1, locked: false)
            }
            var writes = 0
            func write(id: String, html: String) async throws { writes += 1 }
            func create(html: String) async throws -> String { "" }
            func delete(id: String) async throws {}
            func show(id: String) {}
            func search(_ query: String) async throws -> [String] { [] }
        }
        let source = Pictured()
        let store = NotesStore(source: source)
        await store.openNote("n")
        store.edit("changed")
        await store.flush()
        XCTAssertEqual(source.writes, 0)
        XCTAssertTrue(NotesText.readOnlyReason(store.open!).contains("picture"))
    }

    func testNewNote() async {
        let fake = FakeNotes()
        let store = NotesStore(source: fake)
        await store.newNote()
        XCTAssertEqual(store.open?.id, "new0")
        XCTAssertEqual(store.open?.text, "New note")
        XCTAssertEqual(store.notes.count, 1)
    }

    func testNumberedListsReadAsNumbersAndNewNumberedLinesBecomeItems() throws {
        let doc = try XCTUnwrap(NoteDoc(html: "<div>Steps</div><ol><li>one</li><li>two</li></ol>"))
        XCTAssertEqual(doc.text, "Steps\n1. one\n2. two")
        XCTAssertEqual(doc.html(for: doc.text + "\n3. three"), "<div>Steps</div><ol><li>one</li><li>two</li><li>three</li></ol>")
        XCTAssertEqual(
            doc.html(for: "Steps\n\u{2013} x"), "<div>Steps</div><ul class=\"Apple-dash-list\"><li>x</li></ul>",
            "a bullet where numbers were starts a bulleted list")
        XCTAssertEqual(
            try XCTUnwrap(NoteDoc(html: "<div>a</div>")).html(for: "a\n1. b"), "<div>a</div><ol><li>b</li></ol>")
    }

    func testMarkdownOfARealNote() {
        XCTAssertEqual(
            NoteMarkdown.from(html: Self.real),
            "# Plan\nfirst *mixed* line\n\n- one\n  - nested\n- two\nend")
    }

    func testMarkdownKeepsStylesLinksTablesAndEscapesText() {
        let html = """
            <div><h1>Title</h1></div>
            <div><b>bold </b>and <i>it</i>, <strike>gone</strike>, <tt>x*y</tt>, <a href="https://e.x/a)b">link</a></div>
            <div>2 * 3 = [6]</div>
            <div># not a heading</div>
            <div><br></div>
            <ol><li>first</li><li>second</li></ol>
            <div>one<br>two</div>
            <div><table><tr><td>a</td><td>b|c</td></tr><tr><td>1</td><td>2</td></tr></table></div>
            <div><img src="data:image/png;base64,AA"></div>
            <h2>Section</h2>
            """
        XCTAssertEqual(
            NoteMarkdown.from(html: html),
            """
            # Title
            **bold** and *it*, ~~gone~~, `x*y`, [link](https://e.x/a%29b)
            2 \\* 3 = \\[6\\]
            \\# not a heading

            1. first
            2. second
            one
            two
            | a | b\\|c |
            | --- | --- |
            | 1 | 2 |
            ## Section
            """)
    }

    func testCopyAsMarkdownIncludesUnsavedTyping() async {
        let fake = FakeNotes()
        fake.bodies["n"] = "<div><b>Title</b></div><ul><li>a</li></ul>"
        let store = NotesStore(source: fake)
        store.saveDelay = 60_000_000_000
        await store.openNote("n")
        store.edit("Title\n\u{2022} a\n\u{2022} b")
        XCTAssertEqual(store.markdown, "# Title\n- a\n- b")
        XCTAssertEqual(fake.writes, 0)
    }

    /// What Notes stores for its Title, Heading, Subheading, Monostyled and a
    /// link (read back from the real Notes, Dec 2026).
    func testMarkdownOfNotesOwnStyles() {
        let html = """
            <div><b><font face=".AppleSystemUIFontBold"><span style="font-size: 24px">T</span></font></b></div>
            <div><b><font face=".AppleSystemUIFontBold"><span style="font-size: 18px">H2</span></font></b></div>
            <div><b><font face=".AppleSystemUIFontBold">H3</font></b></div>
            <div><u>u</u> <font face="Courier"><span style="font-size: 12px">mono</span></font> <u><a href="https://x.y/">l</a></u><br></div>
            <div><object><table cellspacing="0"><tbody>
            <tr><td valign="top"><div>a</div>
            </td><td valign="top"><div>b</div>
            </td></tr>
            </tbody></table></object><br></div>
            """
        XCTAssertEqual(NoteMarkdown.from(html: html), "# T\n## H2\n### H3\nu `mono` [l](https://x.y/)\n| a | b |\n| --- | --- |")
    }

    func testDeleteRemovesTheOpenNoteWithoutSavingTyping() async {
        let fake = FakeNotes()
        fake.set("a", "Title\nbody")
        let store = NotesStore(source: fake)
        await store.refresh()
        await store.openNote("a")
        store.edit("Title\nbody typed")
        await store.deleteOpen()
        XCTAssertNil(store.open)
        XCTAssertNil(fake.bodies["a"])
        XCTAssertEqual(fake.writes, 0)
        XCTAssertTrue(store.notes.isEmpty)
    }

    /// Bench `notestyping`: publishing on every key rebuilt the whole Notes
    /// pane. Typing below the title is silent; the title (the header) is not.
    func testTypingPublishesOnlyWhenTheTitleChanges() async {
        let fake = FakeNotes()
        fake.set("a", "Title\nbody")
        let store = NotesStore(source: fake)
        await store.refresh()
        await store.openNote("a")
        var published = 0
        let sub = store.objectWillChange.sink { published += 1 }
        store.edit("Title\nbody typed")
        XCTAssertEqual(published, 0)
        XCTAssertEqual(store.open?.text, "Title\nbody typed")
        store.edit("Title2\nbody typed")
        XCTAssertEqual(published, 1)
        sub.cancel()
    }

    /// The rich editor's typing sets only lines; the text and title follow them when read.
    func testRichTypingTextFollowsTheLinesAndPublishesOnlyOnATitleChange() async {
        let fake = FakeNotes()
        fake.bodies["n"] = "<div><b>Bold</b></div><ul><li>item</li></ul>"
        let store = NotesStore(source: fake)
        await store.openNote("n")
        func lines(_ html: String) -> [NoteLine] { NoteDoc(html: html)!.contents }
        var published = 0
        let sub = store.objectWillChange.sink { published += 1 }
        store.edit(lines: lines("<div><b>Bold</b></div><ul><li>item 2</li></ul>"))
        XCTAssertEqual(published, 0)
        XCTAssertEqual(store.open?.text, "Bold\n\u{2022} item 2")
        XCTAssertEqual(store.open?.title, "Bold")
        store.edit(lines: lines("<div><b>Bolder</b></div><ul><li>item 2</li></ul>"))
        XCTAssertEqual(published, 1)
        XCTAssertEqual(store.open?.title, "Bolder")
        sub.cancel()
        // Plain text set after rich typing wins again.
        store.edit("Plain\n\u{2022} item 2")
        XCTAssertEqual(store.open?.text, "Plain\n\u{2022} item 2")
        await store.flush()
        XCTAssertEqual(fake.bodies["n"], "<div><b>Plain</b></div><ul><li>item 2</li></ul>")
        // Unchanged in Notes: the next sync writes nothing; changed there: taken.
        await store.sync()
        XCTAssertEqual(fake.writes, 1)
        fake.bodies["n"] = "<div><b>Theirs</b></div>"
        await store.sync()
        XCTAssertEqual(store.open?.text, "Theirs")
    }

    /// A conflict shows what differs, like `git diff`: `+` yours, `−` Notes'.
    func testConflictDiffMarksEachSideAndFoldsUnchangedLines() {
        typealias R = NoteDiff.Row
        let notes = "Title\na\nb\nc\nd\ne\nf\ntheirs\nend"
        let mine = "Title\na\nb\nc\nd\ne\nf\nmine\nend"
        XCTAssertEqual(
            NoteDiff.rows(mine: mine, notes: notes),
            [
                R(kind: .skipped, text: "5"), R(kind: .same, text: "e"), R(kind: .same, text: "f"),
                R(kind: .notes, text: "theirs"), R(kind: .mine, text: "mine"), R(kind: .same, text: "end"),
            ])
        XCTAssertEqual(
            NoteDiff.rows(mine: "x\nnew", notes: "x"),
            [R(kind: .same, text: "x"), R(kind: .mine, text: "new")])
        XCTAssertEqual(NoteDiff.rows(mine: "", notes: "gone"), [R(kind: .notes, text: "gone"), R(kind: .mine, text: "")])
        // Side by side: a change's lines pair up, the shorter side padded.
        let pairs = NoteDiff.sideBySide(NoteDiff.rows(mine: "a\nx\ny\nb", notes: "a\nold\nb"))
        XCTAssertEqual(pairs.map { $0.left?.text }, ["a", "old", nil, "b"])
        XCTAssertEqual(pairs.map { $0.right?.text }, ["a", "x", "y", "b"])
    }
}
