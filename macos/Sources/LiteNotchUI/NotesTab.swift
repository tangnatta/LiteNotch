import SwiftUI

// The Notes tab: every Apple Note (template 2), and one open in a plain-text
// editor (template 4's back header). Shown only while Settings › General ›
// Notes tab is on. The sync rules live in `NotesStore` (AppleNotes.swift).

struct NotesTab: View {
    @ObservedObject var model: PanelState

    var body: some View {
        if model.view?.settings.notes.enabled != true {
            OffState(symbol: "note.text", title: "Notes is off", hint: "Turn it on to read and edit your Apple Notes here.") {
                guard var s = model.view?.settings else { return }
                s.notes.enabled = true
                model.send(.setSettings(s))
            }
        } else if let store = model.app?.notes {
            NotesPane(store: store, model: model)
        } else {
            EmptyState(symbol: "note.text", title: "Notes is not available", hint: "")
        }
    }
}

struct NotesPane: View {
    @Environment(\.clock) private var clock
    @ObservedObject var store: NotesStore
    @ObservedObject var model: PanelState
    @StateObject private var rich = RichNoteController()
    @State private var search = ""
    @FocusState private var searching: Bool
    /// Notes found by their text for `search`; nil while that search runs.
    @State private var content: Set<String>? = []

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            if let open = store.open { editor(open) } else { list }
        }
        .onAppear { store.active = true }
        .onDisappear {
            store.active = false
            search = ""
            model.requestKeyboard(false)
            Task { await store.flush() }
        }
    }

    // MARK: List

    @ViewBuilder private var list: some View {
        HStack(spacing: NSpace.m) {
            SearchField(
                prompt: "Search notes", text: $search, focused: $searching, height: NControl.regular,
                onTap: { model.requestKeyboard(true) }, onSubmit: { searching = false }
            )
            .onExitCommand {
                search = ""
                searching = false
            }
            .onChange(of: searching) { _, f in model.requestKeyboard(f) }
            .onChange(of: model.searchRequest) { _, r in
                guard let r else { return }
                search += r.text
                searching = true
            }
            .onDisappear { if searching { model.requestKeyboard(false) } }
            // Cancelled by the next keystroke, so Notes is asked once typing pauses.
            .task(id: search) {
                content = search.trimmingCharacters(in: .whitespaces).count >= 2 ? nil : []
                if let ids = await NotesText.searchContent(store.source, search) { content = ids }
            }
            if store.loading || content == nil { Spinner(size: .mini) }
            Text(
                verbatim: store.loading && store.notes.isEmpty
                    ? "Reading Notes\u{2026}" : content == nil ? "Searching\u{2026}" : NotesText.count(store.notes.count)
            )
            .nfont(.body).foregroundStyle(NT.text3).fixedSize()
            TextPill(title: "New note", height: NControl.regular) { Task { await store.newNote() } }
        }
        .frame(height: NControl.regular)
        if let error = store.error {
            HStack(spacing: NSpace.m) {
                WarningText(text: error)
                Spacer(minLength: NSpace.xs)
                TextPill(title: "Try again", height: NControl.small, loading: store.loading) { Task { await store.refresh() } }
            }
        }
        let found = NotesText.matching(store.notes, search, content: content ?? [])
        if store.isEmpty {
            EmptyState(symbol: "note.text", title: "No notes", hint: "Notes you write in the Notes app appear here.")
        } else if found.isEmpty && !store.notes.isEmpty && content != nil {
            EmptyState(symbol: "magnifyingglass", title: "No notes match")
        } else {
            NotchScroll {
                LazyVStack(spacing: 0) {
                    ForEach(found) { n in
                        Button {
                            Task { await store.openNote(n.id) }
                        } label: {
                            row(n)
                        }
                        .buttonStyle(.plain)
                        .keySelected(model.listSelection == n.id, inset: 0)
                        if n.id != found.last?.id { Hairline() }
                    }
                }
                .padding(.horizontal, NSpace.s)
            }
            .padding(.horizontal, -6)
        }
    }

    private func row(_ n: NoteSummary) -> some View {
        HStack(spacing: NSpace.m) {
            Image(systemName: n.locked ? "lock.fill" : "note.text").glyph(NGlyph.small).foregroundStyle(NT.text3)
                .frame(width: 20)
            VText(n.name.isEmpty ? "New note" : n.name).nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.xs)
            Text(verbatim: NotesText.rowDate(Date(timeIntervalSince1970: n.modified), now: Date(ms: clock.ms())))
                .nfont(.caption).foregroundStyle(NT.text3)
            Chevron()
        }
        .padding(.vertical, NSpace.s)
        .contentShape(Rectangle())
        .rowHover()
    }

    // MARK: Editor

    @ViewBuilder private func editor(_ open: NotesStore.Open) -> some View {
        HStack(spacing: NSpace.s) {
            BackButton { Task { await store.close() } }
            VText(open.title).nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.xs)
            if store.saving { Spinner(size: .mini) }
            if store.saving || store.saved {
                Text(verbatim: store.saving ? "Saving\u{2026}" : "Saved").nfont(.caption).foregroundStyle(NT.text3).fixedSize()
            }
            IconButton(
                symbol: "doc.on.clipboard", label: "Copy as Markdown", size: NGlyph.small,
                help: "Copy as Markdown, for Notion or Obsidian"
            ) {
                if let md = store.markdown { model.app?.copyText(md) }
            }
            ConfirmPill(
                title: "Delete", question: "Delete note?", help: "Moves it to Recently Deleted in Notes",
                enabled: true, height: NControl.small, action: { Task { await store.deleteOpen() } })
            TextPill(title: "Open in Notes", height: NControl.regular) { store.source.show(id: open.id) }
        }
        .frame(height: NControl.regular)
        notice(open)
        if store.conflict == nil, open.editable || open.doc != nil {
            if open.editable && !store.missing { toolbar }
            RichNoteEditor(
                lines: open.lines, revision: open.revision, editable: open.editable && !store.missing, controller: rich,
                onChange: { store.edit(lines: $0) }, onClick: { if open.editable { model.requestKeyboard(true) } })
        } else {
            NotchScroll {
                if let theirs = store.conflict {
                    NoteDiffView(mine: open.text, notes: theirs)
                } else {
                    VText(open.text).nfont(.body).foregroundStyle(NT.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
    }

    /// Notes' Aa menu, as far as a write to Notes keeps it (no highlight,
    /// block quote, checklist or subheading: Notes drops them).
    private var toolbar: some View {
        HStack(spacing: NSpace.xxs) {
            Menu {
                Button("Title") { rich.paragraph(.title) }
                Button("Heading") { rich.paragraph(.heading) }
                Button("Body") { rich.paragraph(.body) }
                Button("Monostyled") { rich.paragraph(.mono) }
            } label: {
                Image(systemName: "textformat").glyph(NGlyph.small)
                    .foregroundStyle(rich.current.size > 0 || rich.current.mono ? NT.accentText : NT.text2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Title (⇧⌘T), heading (⇧⌘H), body (⇧⌘B) or monostyled (⇧⌘M)")
            .accessibilityLabel(Text(verbatim: "Text style"))
            IconButton(
                symbol: "bold", label: "Bold", size: NGlyph.small, tint: rich.current.bold ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Bold (⌘B)",
                selected: rich.current.bold
            ) { rich.toggle(\.bold) }
            IconButton(
                symbol: "italic", label: "Italic", size: NGlyph.small, tint: rich.current.italic ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Italic (⌘I)",
                selected: rich.current.italic
            ) { rich.toggle(\.italic) }
            IconButton(
                symbol: "underline", label: "Underline", size: NGlyph.small, tint: rich.current.underline ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Underline (⌘U)",
                selected: rich.current.underline
            ) {
                rich.toggle(\.underline)
            }
            IconButton(
                symbol: "strikethrough", label: "Strikethrough", size: NGlyph.small, tint: rich.current.strike ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Strikethrough (⇧⌘X)",
                selected: rich.current.strike
            ) {
                rich.toggle(\.strike)
            }
            IconButton(
                symbol: "list.bullet", label: "Bulleted list", size: NGlyph.small,
                tint: rich.currentList == .bullet ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Bulleted list (⇧⌘7)",
                selected: rich.currentList == .bullet
            ) {
                rich.list(.bullet)
            }
            IconButton(
                symbol: "list.dash", label: "Dashed list", size: NGlyph.small, tint: rich.currentList == .dash ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Dashed list (⇧⌘8)",
                selected: rich.currentList == .dash
            ) {
                rich.list(.dash)
            }
            IconButton(
                symbol: "list.number", label: "Numbered list", size: NGlyph.small,
                tint: rich.currentList == .number ? NT.accentText : NT.text2,
                frame: NControl.regular, help: "Numbered list (⇧⌘9)",
                selected: rich.currentList == .number
            ) {
                rich.list(.number)
            }
            Menu {
                Button("Insert table") { rich.insertTable() }
                Button("Add row") { rich.table(.addRow) }
                Button("Add column") { rich.table(.addColumn) }
                Button("Remove row") { rich.table(.removeRow) }
                Button("Remove column") { rich.table(.removeColumn) }
                Button("Remove table") { rich.table(.remove) }
            } label: {
                Image(systemName: "tablecells").glyph(NGlyph.small).foregroundStyle(NT.text2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Insert a table, or change the one with the caret")
            .accessibilityLabel(Text(verbatim: "Table"))
            Spacer(minLength: 0)
        }
        .frame(height: NControl.regular)
    }

    /// The one line above the text that says why it cannot simply be typed in.
    @ViewBuilder private func notice(_ open: NotesStore.Open) -> some View {
        if store.missing {
            banner("Deleted in Notes. Your text is still here.") {
                TextPill(title: "Save as new note", height: NControl.small) { Task { await store.resolve(.mine) } }
            }
        } else if store.conflict != nil {
            banner("Changed here and in Notes. Pick a version.") {
                TextPill(title: "Keep mine", height: NControl.small) { Task { await store.resolve(.mine) } }
                TextPill(title: "Keep Notes\u{2019}", height: NControl.small) { Task { await store.resolve(.theirs) } }
                TextPill(title: "Keep both", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                    Task { await store.resolve(.both) }
                }
                .help("Saves your text as a new note and shows Notes\u{2019} version here")
            }
        } else if !open.editable {
            banner(NotesText.readOnlyReason(open)) { EmptyView() }
        } else if let error = store.error {
            WarningText(text: error)
        }
    }

    private func banner<B: View>(_ text: String, @ViewBuilder buttons: () -> B) -> some View {
        HStack(spacing: NSpace.s) {
            Text(verbatim: text).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: NSpace.xs)
            buttons()
        }
        .padding(.horizontal, NSpace.m)
        .frame(height: 30)
        .tileBackground(squircle(NB.radiusButton))
    }
}

/// A conflict side by side: Notes' version left, yours right; a line only
/// on one side is marked (`\u{2212}` / `+`), the other side left blank.
struct NoteDiffView: View {
    let mine: String
    let notes: String

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.m) {
                header("Notes\u{2019}")
                header("Yours")
            }
            ForEach(Array(NoteDiff.sideBySide(NoteDiff.rows(mine: mine, notes: notes)).enumerated()), id: \.offset) { _, pair in
                if pair.left?.kind == .skipped, let n = pair.left?.text {
                    Text(verbatim: "\u{22EF} \(n) unchanged").nfont(.caption).foregroundStyle(NT.text3)
                } else {
                    HStack(alignment: .top, spacing: NSpace.m) {
                        cell(pair.left)
                        cell(pair.right)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func header(_ title: String) -> some View {
        Text(verbatim: title).nfont(.captionStrong).foregroundStyle(NT.text2)
            .padding(.horizontal, NSpace.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func cell(_ row: NoteDiff.Row?) -> some View {
        let kind = row?.kind ?? .same
        let (sign, color): (String, Color) =
            kind == .mine ? ("+", NT.cheer) : kind == .notes ? ("\u{2212}", NT.deny) : (" ", NT.text3)
        HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
            Text(verbatim: row == nil ? " " : sign).nfont(.bodyMedium).foregroundStyle(color)
            VText(row.map { $0.text.isEmpty ? " " : $0.text } ?? " ").nfont(.body)
                .foregroundStyle(kind == .same ? NT.text3 : NT.text1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, NSpace.xs)
        .background(
            row == nil || kind == .same ? Color.clear : NB.tile,
            in: squircle(NB.radiusButton))
    }
}
