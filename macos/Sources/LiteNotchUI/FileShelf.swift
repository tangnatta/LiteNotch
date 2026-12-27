import AppKit
import SwiftUI

// The Shelf tab: files dropped on the notch, kept at hand to drag out again,
// AirDrop or share. Only references are kept (a bookmark and the last known
// path, in `<data dir>/shelf.json`); a file is never copied, moved or deleted.
// The core keeps only the on/off choice (`settings.shelf`).

/// One file on the shelf.
public struct ShelfItem: Codable, Equatable, Identifiable {
    public var id: String
    /// Where the file was last seen.
    public var path: String
    /// Follows the file when it is moved or renamed (nil if macOS made none).
    public var bookmark: Data?

    public init(id: String, path: String, bookmark: Data?) {
        self.id = id
        self.path = path
        self.bookmark = bookmark
    }

    public var name: String { (path as NSString).lastPathComponent }
}

/// The shelf's rules, pure so they are unit-tested.
public enum FileShelf {
    /// At most this many files; more in one drop are refused, not rotated out.
    public static let cap = 50

    /// The same file twice is one entry, through any symlink to it.
    static func key(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    /// Adds the local files among `urls` (newest first, a drop in its own
    /// order), skipping ones already there. Web links and the like are ignored.
    static func adding(
        _ urls: [URL], to items: [ShelfItem], cap: Int = cap,
        makeID: () -> String = { UUID().uuidString },
        bookmark: (URL) -> Data? = FileShelf.bookmark
    ) -> (items: [ShelfItem], added: Int, refused: Int) {
        var seen = Set(items.map { key(URL(fileURLWithPath: $0.path)) })
        var fresh: [ShelfItem] = []
        var refused = 0
        for url in urls where url.isFileURL {
            let k = key(url)
            guard !seen.contains(k) else { continue }
            guard items.count + fresh.count < cap else {
                refused += 1
                continue
            }
            seen.insert(k)
            let path = url.standardizedFileURL.path
            fresh.append(ShelfItem(id: makeID(), path: path, bookmark: bookmark(url)))
        }
        return (fresh + items, fresh.count, refused)
    }

    static func bookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Where the file is now, or nil when it is gone (deleted, or in the Trash).
    static func locate(_ item: ShelfItem, fm: FileManager = .default) -> URL? {
        var stale = false
        if let data = item.bookmark,
            let url = try? URL(
                resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                bookmarkDataIsStale: &stale),
            exists(url, fm)
        {
            return url
        }
        let url = URL(fileURLWithPath: item.path)
        return exists(url, fm) ? url : nil
    }

    private static func exists(_ url: URL, _ fm: FileManager) -> Bool {
        !url.pathComponents.contains(".Trash") && fm.fileExists(atPath: url.path)
    }

    /// The store file; a missing or unreadable one is an empty shelf.
    static func decode(_ data: Data?) -> [ShelfItem] {
        guard let data, let items = try? JSONDecoder().decode([ShelfItem].self, from: data) else { return [] }
        var seen = Set<String>()
        return Array(items.filter { !$0.path.isEmpty && seen.insert($0.id).inserted }.prefix(cap))
    }

    static func encode(_ items: [ShelfItem]) -> Data? { try? JSONEncoder().encode(items) }

    /// The local files on a drag's pasteboard; nil-free, in order.
    static func fileURLs(from pb: NSPasteboard) -> [URL] {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).filter(\.isFileURL)
    }

    /// The line under a file's name: its size, or what it is.
    static func detail(_ url: URL?) -> String {
        guard let url else { return "Missing" }
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        if v?.isPackage == true { return url.pathExtension == "app" ? "App" : "Package" }
        if v?.isDirectory == true { return "Folder" }
        return ByteCountFormatter.string(fromByteCount: Int64(v?.fileSize ?? 0), countStyle: .file)
    }

    /// A click on a tile: alone, ⌘ adds or takes away, ⇧ a range from the last one picked.
    static func select(
        _ id: String, in ids: [String], current: Set<String>, anchor: String?, command: Bool, shift: Bool
    ) -> Set<String> {
        if shift, let a = anchor, let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: id) {
            return current.union(ids[min(i, j)...max(i, j)])
        }
        if command { return current.symmetricDifference([id]) }
        return current == [id] ? [] : [id]
    }

    static func count(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }
}

/// The shelf's files and selection; saved after every change.
public final class FileShelfStore: ObservableObject {
    @Published public internal(set) var items: [ShelfItem] = []
    /// Ids whose file could not be found at the last look.
    @Published public private(set) var missing: Set<String> = []
    @Published public var selection: Set<String> = []
    /// "Shelf is full", shown after a drop went past the cap.
    @Published public internal(set) var notice: String?
    private var anchor: String?
    private let file: URL?

    /// `file` nil keeps nothing on disk (snapshots).
    public init(file: URL?) {
        self.file = file
        items = FileShelf.decode(file.flatMap { try? Data(contentsOf: $0) })
        refresh()
    }

    /// `<data dir>/shelf.json`.
    public static func file(dataDir: String?) -> URL {
        let dir =
            dataDir.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiteNotch")
        return dir.appendingPathComponent("shelf.json")
    }

    /// Returns how many were added.
    @discardableResult
    public func add(_ urls: [URL]) -> Int {
        let r = FileShelf.adding(urls, to: items)
        notice = r.refused > 0 ? "Shelf is full: \(FileShelf.cap) files at most." : nil
        guard r.added > 0 else { return 0 }
        items = r.items
        save()
        refresh()
        return r.added
    }

    /// Off the shelf only; the files stay where they are.
    public func remove(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        missing.subtract(ids)
        notice = nil
        save()
    }

    public func clear() { remove(Set(items.map(\.id))) }

    /// Looks for every file again; moved ones take their new path.
    public func refresh() {
        var gone = Set<String>()
        var changed = false
        for i in items.indices {
            if let url = FileShelf.locate(items[i]) {
                if url.standardizedFileURL.path != items[i].path {
                    items[i].path = url.standardizedFileURL.path
                    changed = true
                }
            } else {
                gone.insert(items[i].id)
            }
        }
        if missing != gone { missing = gone }
        if changed { save() }
    }

    public func url(_ id: String) -> URL? {
        guard !missing.contains(id), let item = items.first(where: { $0.id == id }) else { return nil }
        return URL(fileURLWithPath: item.path)
    }

    /// What AirDrop, Share and a drag take: the selection, or every file
    /// when none is picked; missing ones never.
    public var targets: [URL] {
        let picked = items.filter { selection.isEmpty || selection.contains($0.id) }
        return picked.compactMap { url($0.id) }
    }

    public func click(_ id: String, command: Bool = false, shift: Bool = false) {
        selection = FileShelf.select(
            id, in: items.map(\.id), current: selection, anchor: anchor, command: command, shift: shift)
        if !shift { anchor = id }
    }

    /// Files a drag starting on `id` carries: the selection if it holds it.
    public func dragged(from id: String) -> [URL] {
        selection.contains(id) ? targets : url(id).map { [$0] } ?? []
    }

    private func save() {
        guard let file, let data = FileShelf.encode(items) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

extension FileShelfStore {
    /// Stand-in files for snapshots: system files that are always there,
    /// the last one missing; `pick` of them selected. Nothing is saved.
    public static func sample(count: Int, pick: Int = 0) -> FileShelfStore {
        let real = [
            "/System/Library/Sounds/Glass.aiff", "/System/Applications/Calculator.app", "/System/Library/Fonts",
            "/System/Library/CoreServices/SystemVersion.plist",
        ]
        let urls = (0..<max(count - 1, 0)).map { URL(fileURLWithPath: real[$0 % real.count]) }
        let s = FileShelfStore(file: nil)
        // Kept even though they do not exist, so a full shelf can be drawn.
        s.items =
            urls.enumerated().map { ShelfItem(id: "s\($0.offset)", path: $0.element.path, bookmark: nil) }
            + (count > 0 ? [ShelfItem(id: "gone", path: "/Users/me/Desktop/Quarterly report final version 2.pdf", bookmark: nil)] : [])
        s.refresh()
        s.selection = Set(s.items.prefix(pick).map(\.id))
        return s
    }
}

// MARK: - Sharing and dragging out (AppKit; not run by tests)

enum ShelfShare {
    static func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: urls) else { return }
        NSApp.activate(ignoringOtherApps: true)
        s.perform(withItems: urls)
    }

    /// The system's share menu (Messages, Mail, …) under the pointer.
    static func picker(_ urls: [URL]) {
        guard !urls.isEmpty, let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        let at = view.convert(event.locationInWindow, from: nil)
        NSSharingServicePicker(items: urls).show(relativeTo: NSRect(origin: at, size: .zero), of: view, preferredEdge: .minY)
    }

    /// Starts an AppKit drag of the files from the event in progress, so
    /// several go at once (SwiftUI's `onDrag` carries one).
    static func drag(_ urls: [URL]) {
        guard !urls.isEmpty, let event = NSApp.currentEvent, let view = event.window?.contentView else { return }
        let at = view.convert(event.locationInWindow, from: nil)
        let items = urls.enumerated().map { i, url in
            let d = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let side = ShelfTab.iconSide
            d.setDraggingFrame(
                NSRect(x: at.x - side / 2 + CGFloat(i) * 4, y: at.y - side / 2 - CGFloat(i) * 4, width: side, height: side),
                contents: icon)
            return d
        }
        view.beginDraggingSession(with: items, event: event, source: ShelfDragSource.shared)
    }
}

final class ShelfDragSource: NSObject, NSDraggingSource {
    static let shared = ShelfDragSource()
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link, .generic, .move]
    }
}

// MARK: - The tab

struct ShelfTab: View {
    @ObservedObject var model: PanelState

    static let iconSide: CGFloat = 40
    static let tileWidth: CGFloat = 92

    var body: some View {
        if model.view?.settings.shelf.enabled != true {
            OffState(
                symbol: "tray", title: "Shelf is off",
                hint: "Turn it on, then drop files on the notch to keep them at hand."
            ) {
                guard var s = model.view?.settings else { return }
                s.shelf.enabled = true
                model.send(.setSettings(s))
            }
        } else if let store = model.app?.shelf {
            ShelfPane(store: store, keyRow: model.listSelection, armed: model.deleteArmed)
                .overlay { if model.fileDragging { ShelfDropZone() } }
        } else {
            EmptyState(symbol: "tray", title: "Not available", hint: "")
        }
    }
}

/// Where files land while they are dragged over the notch; still, no animation.
struct ShelfDropZone: View {
    var body: some View {
        squircle(NB.radiusTile)
            .strokeBorder(NT.accentText, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .background(squircle(NB.radiusTile).fill(NB.control))
            .overlay {
                Label("Drop to add to Shelf", systemImage: "tray.and.arrow.down")
                    .nfont(.body).foregroundStyle(NT.text1)
            }
            .allowsHitTesting(false)
    }
}

struct ShelfPane: View {
    @ObservedObject var store: FileShelfStore
    /// The tile ↑ ↓ are on, and whether ⌫ waits for its second press.
    var keyRow: String? = nil
    var armed: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            toolbar
            if store.items.isEmpty {
                EmptyState(
                    symbol: "tray.and.arrow.down", title: "Drop files on the notch",
                    hint: "They stay here, in place, until you take them off.")
            } else {
                NotchScroll {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: ShelfTab.tileWidth), spacing: NSpace.s)], spacing: NSpace.s) {
                        ForEach(store.items) { tile($0) }
                    }
                }
            }
        }
        .onAppear { store.refresh() }
    }

    private var toolbar: some View {
        let targets = store.targets
        let count = store.selection.isEmpty ? FileShelf.count(store.items.count) : "\(store.selection.count) selected"
        return HStack(spacing: NSpace.xs) {
            VText(store.notice ?? count).nfont(.caption).foregroundStyle(store.notice == nil ? NT.text2 : NT.warning)
                .lineLimit(1)
            Spacer(minLength: 0)
            IconButton(symbol: "dot.radiowaves.left.and.right", label: "AirDrop") { ShelfShare.airDrop(targets) }
                .dimmedWhenDisabled(targets.isEmpty)
            IconButton(symbol: "square.and.arrow.up", label: "Share") { ShelfShare.picker(targets) }
                .dimmedWhenDisabled(targets.isEmpty)
            IconButton(symbol: "folder", label: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(targets) }
                .dimmedWhenDisabled(targets.isEmpty)
            IconButton(symbol: "minus.circle", label: "Remove from shelf") { store.remove(store.selection) }
                .dimmedWhenDisabled(store.selection.isEmpty)
            ConfirmPill(
                title: "Clear", question: "Clear all?", help: "Take every file off the shelf (the files stay)",
                enabled: !store.items.isEmpty
            ) {
                store.clear()
            }
        }
        .frame(height: NControl.regular)
    }

    private func tile(_ item: ShelfItem) -> some View {
        let url = store.url(item.id)
        let picked = store.selection.contains(item.id)
        return VStack(spacing: NSpace.xxs) {
            Group {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                } else {
                    Image(systemName: "questionmark.folder").glyph(NGlyph.large, .regular).foregroundStyle(NT.text3)
                }
            }
            .frame(width: ShelfTab.iconSide, height: ShelfTab.iconSide)
            VText(item.name).nfont(.caption).foregroundStyle(url == nil ? NT.text3 : NT.text1)
                .lineLimit(1).truncationMode(.middle)
            Text(verbatim: FileShelf.detail(url)).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
        }
        .padding(NSpace.s)
        .frame(width: ShelfTab.tileWidth)
        .background(picked ? NB.control : NB.tile, in: squircle(NB.radiusCell))
        // Picked shows by shape too, not only by the lighter fill.
        .overlay(squircle(NB.radiusCell).strokeBorder(picked ? NT.accentText : Color.clear, lineWidth: NB.focusRing))
        .contentShape(Rectangle())
        .keySelected(keyRow == item.id, armed: armed == item.id, inset: 0)
        .onTapGesture {
            let f = NSEvent.modifierFlags
            store.click(item.id, command: f.contains(.command), shift: f.contains(.shift))
        }
        .gesture(DragGesture(minimumDistance: NSpace.xs).onChanged { _ in startDrag(item.id) }.onEnded { _ in dragging = false })
        .contextMenu {
            if let url {
                Button("Open") { NSWorkspace.shared.open(url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("Remove from Shelf") { store.remove([item.id]) }
        }
        .help(item.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    @State private var dragging = false

    private func startDrag(_ id: String) {
        guard !dragging else { return }
        dragging = true
        ShelfShare.drag(store.dragged(from: id))
    }
}
