import SwiftUI

/// Which kinds the list shows. The window's own choice, never saved.
enum ClipFilter: CaseIterable {
    case all, text, files, image

    var title: String {
        switch self {
        case .all: return "All"
        case .text: return "Text"
        case .files: return "Files"
        case .image: return "Image"
        }
    }

    // shortcut: filters the view's newest 60 clips; filter in the core if an older one must be findable.
    func apply(_ items: [ClipView]) -> [ClipView] {
        switch self {
        case .all: return items
        case .text: return items.filter { $0.kind == .text }
        case .files: return items.filter { $0.kind == .files }
        case .image: return items.filter { $0.kind == .image }
        }
    }
}

struct ClipboardTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    /// Set by the ⇧⌘V window (`ClipboardPopupController`): called after a
    /// copy so it can close and paste. It also turns on the search field's
    /// focus at once and ↑ ↓ Return over the rows.
    var afterCopy: (() -> Void)? = nil

    @Environment(\.clock) private var clock
    @State private var query = ""
    @State private var queryWork: DispatchWorkItem?
    /// The search Return was pressed on before its results came.
    @State private var pendingPick: String?
    @State private var copiedId: Int?
    /// The row whose copy area the pointer is on.
    @State private var hoverCopyId: Int?
    /// Rows that pushed the pointing hand and have not popped it.
    @State private var handRows: Set<Int> = []
    /// The row ↑ ↓ point at; only with `afterCopy`.
    @State private var selection = 0
    @FocusState private var focused: Bool

    private var items: [ClipView] { vm.clipboard.items }
    private var shown: [ClipView] { model.clipFilter.apply(items) }
    private var hasUnpinned: Bool { items.contains { !$0.pinned } || !vm.colors.isEmpty }

    var body: some View {
        if let id = model.clipPreview, let item = items.first(where: { $0.id == id }),
            let source = Thumbnails.source(of: item)
        {
            ClipPreview(item: item, source: source, copy: { copy(item) }, close: { model.clipPreview = nil })
        } else {
            ScrollViewReader { list($0) }
        }
    }

    private func list(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: NSpace.m) {
            HStack(spacing: NSpace.m) {
                searchField
                // The narrower shortcut window gives the filter its own row.
                if afterCopy == nil { filterPill }
                IconButton(
                    symbol: "eyedropper", label: "Pick a colour from the screen", size: NGlyph.regular, frame: 30,
                    help: "Pick a colour from anywhere on the screen and copy it as #RRGGBB"
                ) { model.pickColor() }
                ConfirmPill(
                    title: "Clear history", question: ConfirmGate.question(count: clearCount),
                    help: "Remove everything except pinned items, and the picked colours", enabled: hasUnpinned && model.clipFilter == .all,
                    height: 30
                ) {
                    model.send(.clipClear)
                }
            }
            if afterCopy != nil { filterPill.frame(maxWidth: .infinity, alignment: .leading) }
            swatches
            if afterCopy == nil, let w = model.app?.screenshots {
                ScreenshotShelf(watcher: w).onAppear { w.refresh() }
            }
            if shown.isEmpty {
                empty
            } else {
                NotchScroll {
                    let now = clock.ms()
                    ForEach(Array(shown.enumerated()), id: \.element.id) { idx, item in
                        row(item, now: now)
                        if idx < shown.count - 1 { Hairline().padding(.horizontal, NSpace.s) }
                    }
                    .padding(.horizontal, NSpace.s)
                }
                // Rows reach 6 pt past the column so their hover fill has
                // room while the text stays aligned with the search field.
                .padding(.horizontal, -6)
            }
        }
        .onAppear {
            query = vm.clipboard.query
            if afterCopy != nil { focused = true }
        }
        .onChange(of: vm.clipboard.query) { _, q in
            selection = 0
            guard q == pendingPick else { return }
            pendingPick = nil
            if let item = shown.first { copy(item) }
        }
        .onChange(of: model.clipFilter) { _, _ in selection = 0 }
        .onChange(of: model.searchRequest) { _, r in
            guard let r else { return }
            query += r.text
            focused = true
        }
        .onKeyPress(.downArrow) { step(1, proxy) }
        .onKeyPress(.upArrow) { step(-1, proxy) }
        .onChange(of: focused) { _, f in model.requestKeyboard(f) }
        .onDisappear {
            queryWork?.cancel()  // or it undoes the popup's `close()` clearing the search
            model.requestKeyboard(false)
        }
    }

    private var searchField: some View {
        SearchField(
            prompt: "Search clipboard", text: $query, focused: $focused,
            onTap: { model.requestKeyboard(true) },
            onSubmit: {
                if afterCopy != nil, query != vm.clipboard.query {
                    // The list is still the old search's: ask now, pick when it comes.
                    queryWork?.cancel()
                    pendingPick = query
                    model.send(.clipQuery(query))
                } else if afterCopy != nil, let item = ClipPick.picked(shown, selection) {
                    copy(item)
                } else {
                    focused = false
                }
            }
        )
        .onChange(of: query) { _, q in debounce(q) }
    }

    private var filterPill: some View {
        SegmentedPill(
            options: ClipFilter.allCases.map { (value: $0, title: $0.title) },
            selection: $model.clipFilter, label: "Kind", height: 30)
    }

    /// Colours picked from the screen; a click copies one again.
    @ViewBuilder private var swatches: some View {
        let colors = vm.colors.compactMap(ColorMath.normalize).prefix(8)
        if !colors.isEmpty {
            HStack(spacing: NSpace.s) {
                Image(systemName: "eyedropper").glyph(NGlyph.small)
                    .foregroundStyle(NT.text3)
                    .help("Colours you picked from the screen")
                ForEach(Array(colors.enumerated()), id: \.offset) { _, hex in
                    Button {
                        model.send(.colorPicked(hex: hex))
                    } label: {
                        Circle().fill(NT.color(hex))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(NT.hairline, lineWidth: 1))
                            .frame(width: NControl.regular, height: NControl.regular)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(hex)")
                    .accessibilityLabel(Text(verbatim: "Copy \(hex)"))
                }
                Spacer(minLength: 4)
                if let first = colors.first {
                    VText(first).nfont(.caption).monospaced().foregroundStyle(NT.text3)
                }
            }
            .padding(.horizontal, NSpace.xs)
            .frame(height: NControl.regular)
        }
    }

    private func copyPlain(_ item: ClipView) {
        model.send(.clipCopyPlain(id: item.id))
        flashCopied(item)
        afterCopy?()
    }

    private func copy(_ item: ClipView) {
        model.send(.clipCopy(id: item.id))
        flashCopied(item)
        afterCopy?()
    }

    private func step(_ by: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard afterCopy != nil else { return .ignored }
        selection = ClipPick.move(selection, by: by, count: shown.count)
        if let item = ClipPick.picked(shown, selection) { proxy.scrollTo(item.id, anchor: nil) }
        return .handled
    }

    private func leave(_ id: Int) {
        if hoverCopyId == id { hoverCopyId = nil }
        if handRows.remove(id) != nil { NSCursor.pop() }
    }

    private func flashCopied(_ item: ClipView) {
        copiedId = item.id
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { if copiedId == id { copiedId = nil } }
    }

    private func debounce(_ q: String) {
        queryWork?.cancel()
        if q != pendingPick { pendingPick = nil }
        let work = DispatchWorkItem { model.send(.clipQuery(q)) }
        queryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    @ViewBuilder private var empty: some View {
        if !items.isEmpty {
            EmptyState(
                symbol: "line.3.horizontal.decrease", title: "No matches",
                hint: "Nothing of this kind here. Choose All to see the rest.")
        } else if vm.clipboard.query.isEmpty {
            EmptyState(
                symbol: "doc.on.clipboard", title: "Nothing copied yet",
                hint: "Copy something and it appears here.")
        } else {
            EmptyState(
                symbol: "magnifyingglass", title: "No matches",
                hint: "Try fewer words, or clear the search.")
        }
    }

    /// Items Clear would remove, when the list shows all of them.
    private var clearCount: Int? {
        guard vm.clipboard.query.isEmpty, model.clipFilter == .all, items.count == vm.clipboard.total else { return nil }
        return items.filter { !$0.pinned }.count
    }

    private func icon(_ k: ClipKind) -> String {
        switch k {
        case .text, .unknown: return "text.alignleft"
        case .files: return "folder"
        case .image: return "photo"
        }
    }

    private func row(_ item: ClipView, now: Int) -> some View {
        HStack(alignment: .center, spacing: NSpace.xxs) {
            let source = Thumbnails.source(of: item)
            Button {
                copy(item)
            } label: {
                HStack(spacing: NSpace.m) {
                    if let source {
                        ClipThumb(source: source)
                    } else {
                        Image(systemName: icon(item.kind))
                            .glyph(NGlyph.small, .medium).foregroundStyle(NT.text2)
                            .frame(width: 24, height: 24)
                            .tileBackground(squircle(NB.radiusButton))
                            // Same column as the thumbnails.
                            .frame(width: 34, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        VText(item.preview).nfont(.body).foregroundStyle(NT.text1)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        if copiedId == item.id {
                            HStack(spacing: NSpace.xs) {
                                Image(systemName: "checkmark").glyph(NGlyph.tiny, .bold)
                                Text(verbatim: "Copied")
                            }
                            .nfont(.captionStrong).foregroundStyle(NT.accentText)
                        } else if let app = item.sourceApp, !app.isEmpty {
                            VText(app).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // The time gives way to a "Copy" cue under the pointer; the
                    // time stays in the layout (hidden) so the text does not reflow.
                    let hovering = hoverCopyId == item.id && copiedId != item.id
                    Text(verbatim: Format.relative(from: item.createdMs, nowMs: now))
                        .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1).fixedSize()
                        .opacity(hovering ? 0 : 1)
                        .overlay(alignment: .trailing) {
                            if hovering {
                                HStack(spacing: NSpace.xs) {
                                    Image(systemName: "doc.on.doc").glyph(NGlyph.tiny, .semibold)
                                    Text(verbatim: "Copy")
                                }
                                .nfont(.captionStrong).foregroundStyle(NT.accentText)
                                .fixedSize()
                            }
                        }
                        .padding(.trailing, NSpace.xs)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside {
                    hoverCopyId = item.id
                    if handRows.insert(item.id).inserted { NSCursor.pointingHand.push() }
                } else {
                    leave(item.id)
                }
            }
            // A row deleted or filtered away under the pointer gets no hover exit.
            .onDisappear { leave(item.id) }
            .help("Click to copy")
            .accessibilityLabel(Text(verbatim: "Copy: \(item.preview)"))
            let actions = ClipActions.of(item, hasPreview: source != nil)
            if actions.contains(.copyPlain) {
                IconButton(
                    symbol: "textformat", label: "Copy as plain text", size: NGlyph.small,
                    tint: item.rich ? NT.text2 : NT.text3, help: "Copy without formatting"
                ) {
                    copyPlain(item)
                }
            }
            if actions.contains(.preview) {
                IconButton(symbol: "eye", label: "Preview", size: NGlyph.small, tint: NT.text3) {
                    model.requestKeyboard(false)
                    model.clipPreview = item.id
                }
            }
            IconButton(
                symbol: item.pinned ? "pin.fill" : "pin", label: item.pinned ? "Unpin" : "Pin",
                size: NGlyph.small, tint: item.pinned ? NT.accentText : NT.text3,
                help: item.pinned ? "Unpin" : "Pin: keep it when the history is cleared"
            ) {
                model.send(.clipPin(id: item.id, pinned: !item.pinned))
            }
            IconButton(
                symbol: "xmark", label: "Delete", size: NGlyph.small, tint: NT.text3,
                help: "Remove from history"
            ) {
                model.send(.clipRemove(id: item.id))
            }
        }
        .padding(.vertical, NSpace.xs)
        .background(
            afterCopy != nil && shown.firstIndex(where: { $0.id == item.id }) == selection ? NB.control : .clear,
            in: squircle(NB.radiusButton)
        )
        .rowHover()
        .keySelected(model.listSelection == String(item.id), armed: model.deleteArmed == String(item.id))
        .id(item.id)
    }
}

/// The buttons a clipboard row offers besides copying, pin and delete.
public enum ClipActions: Equatable {
    case copyPlain, preview

    /// Every text clip can be copied as plain text, formatted or not; a
    /// clip with a thumbnail (image or files) can be previewed.
    public static func of(_ item: ClipView, hasPreview: Bool) -> [ClipActions] {
        var out: [ClipActions] = []
        if item.kind == .text { out.append(.copyPlain) }
        if hasPreview { out.append(.preview) }
        return out
    }
}
