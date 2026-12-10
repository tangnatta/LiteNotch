import XCTest

@testable import LiteNotchUI

/// Notes.app as a dictionary of HTML bodies; `plaintext` is the HTML with tags dropped, one line per div.
final class FakeNotes: NotesSource {
    var bodies: [String: String] = [:]
    var writes = 0
    var created: [String] = []

    static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "</div>", with: "\n").replacingOccurrences(of: "<br>", with: "")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .newlines)
    }

    func set(_ id: String, _ text: String) { bodies[id] = NotesText.html(text, heading: false) }

    func list() async throws -> [NoteSummary] {
        bodies.keys.sorted().map {
            NoteSummary(id: $0, name: String(Self.plain(bodies[$0]!).prefix(while: { $0 != "\n" })), modified: 0, locked: false)
        }
    }
    func read(id: String) async throws -> NoteBody {
        guard let h = bodies[id] else { throw NotesError(OsaNotesMissing.message) }
        return NoteBody(id: id, text: Self.plain(h), html: h, attachments: 0, locked: false)
    }
    func write(id: String, html: String) async throws {
        guard bodies[id] != nil else { throw NotesError(OsaNotesMissing.message) }
        writes += 1
        bodies[id] = html
    }
    func create(html: String) async throws -> String {
        let id = "new\(created.count)"
        created.append(id)
        bodies[id] = html
        return id
    }
    func show(id: String) {}
}

@MainActor
final class NotesTests: XCTestCase {
    func testDecide() {
        XCTAssertEqual(NotesSync.decide(base: "a", local: "a", remote: "a"), .nothing)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "a"), .write)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "a", remote: "c"), .take)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "c"), .conflict)
        XCTAssertEqual(NotesSync.decide(base: "a", local: "b", remote: "b"), .nothing, "the same edit on both sides")
    }

    func testOnlyPlainNotesAreEditable() {
        func note(_ html: String, attachments: Int = 0, locked: Bool = false) -> NoteBody {
            NoteBody(id: "x", text: "", html: html, attachments: attachments, locked: locked)
        }
        XCTAssertTrue(NotesText.editable(note("<div><h1>Title</h1></div><div>a &amp; b</div><div><br></div>")))
        XCTAssertTrue(NotesText.editable(note("<div>plain</div>")))
        XCTAssertFalse(NotesText.editable(note("<div><b>bold</b></div>")))
        XCTAssertFalse(NotesText.editable(note("<ul><li>x</li></ul>")))
        XCTAssertFalse(NotesText.editable(note("<div style=\"x\">a</div>")), "attributes are formatting")
        XCTAssertFalse(NotesText.editable(note("<div>a</div><div><h1>b</h1></div>")), "a heading not on the first line")
        XCTAssertFalse(NotesText.editable(note("<div>a</div>", attachments: 1)))
        XCTAssertFalse(NotesText.editable(note("", locked: true)))
        XCTAssertFalse(NotesText.editable(note("<div")), "an unclosed tag")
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

    func testANoteWithFormattingIsReadOnly() async {
        let fake = FakeNotes()
        fake.bodies["n"] = "<div><b>Bold</b></div>"
        let store = NotesStore(source: fake)
        await store.openNote("n")
        store.edit("changed")
        await store.flush()
        XCTAssertEqual(store.open?.text, "Bold")
        XCTAssertEqual(fake.writes, 0)
    }

    func testNewNote() async {
        let fake = FakeNotes()
        let store = NotesStore(source: fake)
        await store.newNote()
        XCTAssertEqual(store.open?.id, "new0")
        XCTAssertEqual(store.open?.text, "New note")
        XCTAssertEqual(store.notes.count, 1)
    }
}
