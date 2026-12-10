import SwiftUI

// The Notes tab: every Apple Note (template 2), and one open in a plain-text
// editor (template 4's back header). Shown only while Settings › General ›
// Notes tab is on. The sync rules live in `NotesStore` (AppleNotes.swift).

struct NotesTab: View {
    @ObservedObject var model: PanelState

    var body: some View {
        if model.view?.settings.notes.enabled != true {
            EmptyState(symbol: "note.text", title: "Notes is off", hint: "Turn it on to read and edit your Apple Notes here.") {
                TextPill(title: "Turn on", tint: NT.onAccent, background: NT.accent, weight: .semibold) {
                    guard var s = model.view?.settings else { return }
                    s.notes.enabled = true
                    model.send(.setSettings(s))
                }
            }
        } else if let store = model.app?.notes {
            NotesPane(store: store, model: model)
        } else {
            EmptyState(symbol: "note.text", title: "Notes is not available", hint: "")
        }
    }
}

struct NotesPane: View {
    @ObservedObject var store: NotesStore
    @ObservedObject var model: PanelState

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            if let open = store.open { editor(open) } else { list }
        }
        .onAppear { store.active = true }
        .onDisappear {
            store.active = false
            model.requestKeyboard(false)
            Task { await store.flush() }
        }
    }

    // MARK: List

    @ViewBuilder private var list: some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: store.loading && store.notes.isEmpty ? "Reading Notes\u{2026}" : "\(store.notes.count) notes")
                .nfont(.body).foregroundStyle(NT.text3)
            Spacer(minLength: NSpace.xs)
            TextPill(title: "New note", height: NControl.regular) { Task { await store.newNote() } }
        }
        .frame(height: NControl.regular)
        if let error = store.error { WarningText(text: error) }
        if store.notes.isEmpty && !store.loading {
            EmptyState(symbol: "note.text", title: "No notes", hint: "Notes you write in the Notes app appear here.")
        } else {
            NotchScroll {
                LazyVStack(spacing: 0) {
                    ForEach(store.notes) { n in
                        Button {
                            Task { await store.openNote(n.id) }
                        } label: {
                            row(n)
                        }
                        .buttonStyle(.plain)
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
            Text(Date(timeIntervalSince1970: n.modified), style: .date).nfont(.caption).foregroundStyle(NT.text3)
        }
        .padding(.vertical, NSpace.s)
        .contentShape(Rectangle())
        .rowHover()
    }

    // MARK: Editor

    @ViewBuilder private func editor(_ open: NotesStore.Open) -> some View {
        HStack(spacing: NSpace.m) {
            BackButton { Task { await store.close() } }
            VText(open.text.components(separatedBy: "\n").first ?? "").nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.xs)
            TextPill(title: "Open in Notes", height: NControl.regular) { store.source.show(id: open.id) }
        }
        .frame(height: NControl.regular)
        notice(open)
        if open.editable && store.conflict == nil {
            TextEditor(text: Binding(get: { store.open?.text ?? "" }, set: { store.edit($0) }))
                .font(NType.body.font)
                .foregroundStyle(NT.text1)
                .scrollContentBackground(.hidden)
                .simultaneousGesture(TapGesture().onEnded { model.requestKeyboard(true) })
        } else {
            NotchScroll {
                VText(store.conflict ?? open.text).nfont(.body).foregroundStyle(NT.text2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    /// The one line above the text that says why it cannot simply be typed in.
    @ViewBuilder private func notice(_ open: NotesStore.Open) -> some View {
        if store.missing {
            banner("Deleted in Notes. Your text is still here.") {
                TextPill(title: "Save as new note", height: NControl.small) { Task { await store.resolve(.mine) } }
            }
        } else if store.conflict != nil {
            banner("Changed in Notes too. Below is Notes\u{2019} version.") {
                TextPill(title: "Keep mine", height: NControl.small) { Task { await store.resolve(.mine) } }
                TextPill(title: "Keep Notes\u{2019}", height: NControl.small) { Task { await store.resolve(.theirs) } }
                TextPill(title: "Keep both", tint: NT.onAccent, background: NT.accent, height: NControl.small, weight: .semibold) {
                    Task { await store.resolve(.both) }
                }
                .help("Saves your text as a new note and shows Notes\u{2019} version here")
            }
        } else if !open.editable {
            banner("Formatting, a picture or a lock: edit this note in Notes.") { EmptyView() }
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
        .background(NT.fill, in: RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
    }
}
