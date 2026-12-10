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
}

public protocol NotesSource: AnyObject {
    func list() async throws -> [NoteSummary]
    func read(id: String) async throws -> NoteBody
    /// Replaces the note's body; Notes takes the first line as its name.
    func write(id: String, html: String) async throws
    /// Makes a note in the default folder and returns its id.
    func create(html: String) async throws -> String
    func show(id: String)
}

public struct NotesError: Error, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

public enum NotesText {
    /// Whether writing plain text back loses nothing: only lines (`div`,
    /// `br`) and a heading on the first line. Anything else (lists,
    /// checklists, bold, tables, links, pictures) is edited in Notes.
    public static func editable(_ note: NoteBody) -> Bool {
        guard !note.locked, note.attachments == 0 else { return false }
        let allowed: Set<String> = ["div", "br", "h1"]
        var h1 = 0
        var i = note.html.startIndex
        while let open = note.html[i...].firstIndex(of: "<") {
            guard let close = note.html[open...].firstIndex(of: ">") else { return false }
            let tag = note.html[note.html.index(after: open)..<close]
                .drop(while: { $0 == "/" })
                .prefix(while: { $0.isLetter || $0.isNumber })
                .lowercased()
            // A tag with attributes (style, href) is formatting too.
            let bare = note.html[note.html.index(after: open)..<close].allSatisfy { $0.isLetter || $0.isNumber || $0 == "/" }
            guard allowed.contains(tag), bare else { return false }
            if tag == "h1", note.html[note.html.index(after: open)] != "/" { h1 += 1 }
            i = note.html.index(after: close)
        }
        let leadingHeading = note.html.hasPrefix("<div><h1>")
        return h1 == 0 || (h1 == 1 && leadingHeading)
    }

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
}

/// What a sync does, given the text at the last sync (`base`), the editor's
/// (`local`) and Notes' (`remote`).
public enum NotesSync: Equatable {
    case nothing, write, take, conflict

    public static func decide(base: String, local: String, remote: String) -> NotesSync {
        if local == remote { return .nothing }
        if remote == base { return .write }
        if local == base { return .take }
        return .conflict
    }
}

@MainActor
public final class NotesStore: ObservableObject {
    public struct Open: Equatable {
        public var id: String
        public var text: String
        /// Notes' text at the last sync.
        public var base: String
        public var editable: Bool
        public var heading: Bool
    }

    @Published public private(set) var notes: [NoteSummary] = []
    @Published public private(set) var open: Open?
    /// Notes' text when it and the editor both changed since the last sync.
    @Published public private(set) var conflict: String?
    /// The open note is gone from Notes; the editor still has its text.
    @Published public private(set) var missing = false
    @Published public private(set) var error: String?
    @Published public private(set) var loading = false

    let source: NotesSource
    /// Whether the tab is showing; Notes is only asked while it is.
    public var active = false {
        didSet { if active && !oldValue { Task { await refresh() } } }
    }
    private var saveTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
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

    /// Reads the list and, when a note is open, syncs it.
    public func refresh() async {
        loading = true
        if let list = await attempt({ try await source.list() }) { notes = list }
        loading = false
        await sync()
    }

    public func openNote(_ id: String) async {
        await flush()
        guard let body = await attempt({ try await source.read(id: id) }) else { return }
        open = Open(
            id: id, text: body.text, base: body.text, editable: NotesText.editable(body),
            heading: body.html.hasPrefix("<div><h1>"))
        conflict = nil
        missing = false
    }

    public func close() async {
        await flush()
        open = nil
        conflict = nil
        missing = false
    }

    public func newNote() async {
        await flush()
        guard let id = await attempt({ try await source.create(html: NotesText.html("New note", heading: true)) })
        else { return }
        await openNote(id)
        if let list = await attempt({ try await source.list() }) { notes = list }
    }

    public func edit(_ text: String) {
        guard var o = open, o.editable, conflict == nil, !missing, text != o.text else { return }
        o.text = text
        open = o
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
        guard open?.id == o.id else { return }
        // Typing that arrived while Notes was asked is the editor's text now.
        let local = open?.text ?? o.text
        switch NotesSync.decide(base: o.base, local: local, remote: remote.text) {
        case .nothing:
            open?.base = local
        case .take:
            open?.text = remote.text
            open?.base = remote.text
            open?.editable = NotesText.editable(remote)
        case .conflict:
            conflict = remote.text
        case .write:
            // shortcut: a change in Notes between this read and the write is lost; Notes offers no compare-and-set.
            if await attempt({ try await source.write(id: o.id, html: NotesText.html(local, heading: o.heading)) }) != nil {
                if open?.id == o.id { open?.base = local }
            }
        }
    }

    public enum Keep { case mine, theirs, both }

    public func resolve(_ keep: Keep) async {
        guard let o = open else { return }
        let theirs = conflict
        switch keep {
        case .mine:
            let html = NotesText.html(o.text, heading: o.heading)
            if missing {
                guard let id = await attempt({ try await source.create(html: html) }) else { return }
                open?.id = id
            } else {
                guard await attempt({ try await source.write(id: o.id, html: html) }) != nil else { return }
            }
            open?.base = o.text
        case .theirs:
            guard let theirs else { return }
            open?.text = theirs
            open?.base = theirs
        case .both:
            guard let theirs,
                await attempt({ try await self.source.create(html: NotesText.html(o.text, heading: o.heading)) }) != nil
            else { return }
            open?.text = theirs
            open?.base = theirs
        }
        conflict = nil
        missing = false
        if let list = await attempt({ try await source.list() }) { notes = list }
    }
}

/// How `OsaNotesSource` says a note no longer exists.
public enum OsaNotesMissing {
    public static let message = "This note is no longer in Notes."
}
