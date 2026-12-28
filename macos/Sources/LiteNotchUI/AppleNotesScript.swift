import Foundation

/// Reads and writes Apple Notes through `osascript` (JavaScript for
/// Automation). The scripts are fixed text; note ids and bodies go in as
/// arguments, never into a script. macOS asks once whether LiteNotch may
/// control Notes. A deleted note keeps its id in Recently Deleted, so a
/// note there counts as gone. Scripting has no flag for that folder, so it is
/// known by its name.
public final class OsaNotesSource: NotesSource {
    public init() {}

    // shortcut: localized names, replace with a language-independent check once verified on a real Mac.
    static let recentlyDeleted = [
        "Recently Deleted", "ที่ลบล่าสุด", "最近削除した項目", "Zuletzt gelöscht", "Suppressions récentes",
        "Eliminados recientemente", "最近删除", "최근 삭제된 항목",
    ]

    /// `recentlyDeleted` as a JavaScript array, kept ASCII (`\u` escapes) so
    /// `osascript`, run with no locale, cannot misread it.
    static let deletedNames =
        "["
        + recentlyDeleted.map { name in
            "'" + name.utf16.map { $0 < 128 ? String(UnicodeScalar(UInt8($0))) : String(format: "\\u%04x", $0) }.joined() + "'"
        }.joined(separator: ", ") + "]"

    static let listScript = """
        function run() {
            const out = [];
            Application('Notes').folders().forEach(f => {
                if (\(deletedNames).includes(f.name().normalize("NFC"))) return;
                const ns = f.notes, ids = ns.id();
                if (!ids.length) return;
                const names = ns.name(), mods = ns.modificationDate(), locked = ns.passwordProtected();
                ids.forEach((id, i) => out.push({
                    id, name: names[i], modified: mods[i].getTime() / 1000, locked: locked[i] }));
            });
            return JSON.stringify(out);
        }
        """

    static let readScript = """
        function run(argv) {
            const n = Application('Notes').notes.byId(argv[0]);
            if (!n.exists() || \(deletedNames).includes(n.container().name().normalize("NFC"))) return 'missing';
            const locked = n.passwordProtected();
            return JSON.stringify({ id: argv[0], locked,
                text: locked ? '' : n.plaintext(), html: locked ? '' : n.body(),
                attachments: locked ? 0 : n.attachments.length });
        }
        """

    static let writeScript = """
        function run(argv) {
            const n = Application('Notes').notes.byId(argv[0]);
            if (!n.exists() || \(deletedNames).includes(n.container().name().normalize("NFC"))) return 'missing';
            n.body = argv[1];
            return 'ok';
        }
        """

    static let createScript = """
        function run(argv) {
            return Application('Notes').make({ new: 'note', withProperties: { body: argv[0] } }).id();
        }
        """

    static let deleteScript = """
        function run(argv) {
            const notes = Application('Notes');
            const n = notes.notes.byId(argv[0]);
            if (!n.exists() || \(deletedNames).includes(n.container().name().normalize("NFC"))) return 'missing';
            notes.delete(n);
            return 'ok';
        }
        """

    static let showScript = """
        function run(argv) {
            const notes = Application('Notes');
            const n = notes.notes.byId(argv[0]);
            if (n.exists()) { n.show(); notes.activate(); }
            return 'ok';
        }
        """

    /// One pass over every note's text; the query is an argument. Capped at 200 ids.
    static let searchScript = """
        function run(argv) {
            const fold = s => s.normalize('NFD').replace(/[\\u0300-\\u036f]/g, '').toLowerCase();
            const q = fold(argv[0]), out = [];
            Application('Notes').folders().forEach(f => {
                if (out.length >= 200 || \(deletedNames).includes(f.name().normalize("NFC"))) return;
                const ns = f.notes, ids = ns.id();
                if (!ids.length) return;
                const locked = ns.passwordProtected(), texts = ns.plaintext();
                ids.forEach((id, i) => {
                    if (out.length < 200 && !locked[i] && fold(texts[i] || '').includes(q)) out.push(id);
                });
            });
            return JSON.stringify(out);
        }
        """

    /// Runs a script off the main thread; its printed result, trimmed.
    static func run(_ script: String, _ args: [String] = [], timeout: TimeInterval = 60) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-l", "JavaScript", "-e", script] + args
                p.environment = [:]
                let out = Pipe()
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch { return done.resume(throwing: NotesError("Could not start osascript.")) }
                // The first run waits for the user's answer to macOS' question.
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
                // A note's whole HTML comes through here; let its buffers go at once.
                let text = autoreleasepool {
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if p.terminationStatus != 0 {
                    done.resume(throwing: NotesError("Notes did not answer. Allow LiteNotch under Privacy & Security \u{203A} Automation."))
                } else if text == "missing" {
                    done.resume(throwing: NotesError(OsaNotesMissing.message))
                } else {
                    done.resume(returning: text)
                }
            }
        }
    }

    static func decode<T: Decodable>(_ text: String) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: Data(text.utf8)) } catch {
            throw NotesError("Notes gave an answer LiteNotch cannot read.")
        }
    }

    public func list() async throws -> [NoteSummary] {
        let notes: [NoteSummary] = try Self.decode(try await Self.run(Self.listScript))
        return notes.sorted { $0.modified > $1.modified }
    }

    public func read(id: String) async throws -> NoteBody { try Self.decode(try await Self.run(Self.readScript, [id])) }

    public func write(id: String, html: String) async throws { _ = try await Self.run(Self.writeScript, [id, html]) }

    public func create(html: String) async throws -> String { try await Self.run(Self.createScript, [html]) }

    public func delete(id: String) async throws { _ = try await Self.run(Self.deleteScript, [id]) }

    public func search(_ query: String) async throws -> [String] {
        try Self.decode(try await Self.run(Self.searchScript, [query], timeout: 20))
    }

    public func show(id: String) { Task { _ = try? await Self.run(Self.showScript, [id]) } }
}
