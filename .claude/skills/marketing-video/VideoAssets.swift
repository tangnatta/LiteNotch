import AppKit
import SwiftUI

final class VideoNotes: NotesSource {
    let html: String
    init() {
        var b = NoteStyle(); b.bold = true
        var t = NoteStyle(); (t.size, t.bold) = (1, true)
        html = NoteDoc.empty.html(lines: [
            NoteLine(runs: [NoteRun("Launch week", t)]),
            NoteLine(runs: [NoteRun("Ship the beta, then "), NoteRun("tell people", b), NoteRun(".")]),
            NoteLine(list: .number, depth: 1, runs: [NoteRun("Record the demo")]),
            NoteLine(list: .number, depth: 1, runs: [NoteRun("Write release notes")]),
            NoteLine(list: .bullet, depth: 1, runs: [NoteRun("Ask three friends to try it")]),
            NoteLine(list: .bullet, depth: 1, runs: [NoteRun("Go for a walk")]),
        ])
    }
    func list() async throws -> [NoteSummary] { [NoteSummary(id: "a", name: "Launch week", modified: 1_794_400_000, locked: false)] }
    func read(id: String) async throws -> NoteBody { NoteBody(id: id, text: NoteDoc(html: html)?.text ?? "", html: html, attachments: 0, locked: false) }
    func write(id: String, html: String) async throws {}
    func create(html: String) async throws -> String { "a" }
    func delete(id: String) async throws {}
    func show(id: String) {}
    func search(_ query: String) async throws -> [String] { [] }
}

public enum VideoAssets {
    /// The video's wallpaper behind the notch's 680 x 320 pt (the top centre of the
    /// 1512 pt screen), so Liquid Glass has the film's own desktop to refract.
    /// Read by `SnapshotRenderer.write` through app.patch.
    nonisolated(unsafe) static var wall: NSImage? = ProcessInfo.processInfo.environment["VIDEO_WALL"]
        .flatMap { NSImage(contentsOfFile: $0) }
        .flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        .flatMap { $0.cropping(to: CGRect(x: ($0.width - 1360) / 2, y: 0, width: 1360, height: 640)) }
        .map { NSImage(cgImage: $0, size: CGSize(width: 680, height: 320)) }
    /// Live sequences: two seconds at half the video's 60 fps, played in a loop.
    static let fps = 30.0, frames = 60

    @MainActor static func root(_ model: AppModel, _ vm: ViewModel, now: Int, h: CGFloat, snapshot: Bool) -> some View {
        NotchRootView(model: model.primary)
            .environment(\.colorScheme, vm.settings.appearance.theme == .light ? .light : .dark)
            .environment(\.isSnapshot, snapshot)
            .environment(\.clock, NotchClock(frozenMs: now))
            .frame(width: 680, height: h, alignment: .top)
    }

    @MainActor public static func render(fixtures: String, out: String, art: String) throws {
        let base = SnapshotRenderer.snapshotNowMs
        func plain(_ n: String) throws -> ViewModel {
            try ViewModel.decode(Data(contentsOf: URL(fileURLWithPath: "\(fixtures)/\(n).json")))
        }
        func load(_ n: String) throws -> ViewModel {
            var v = try plain(n)
            v.media?.title = "Slow Orbit"; v.media?.artist = "Paper Harbour"; v.media?.album = "Night Ferry"
            v.media?.app = "Music"; v.media?.artworkPath = art
            v.settings.calendar.enabled = true
            return v
        }
        if let wall = ProcessInfo.processInfo.environment["CARD_WALL"] {
            return try CardShots.render(wall: wall, media: load("media"), out: out, now: base)
        }
        guard GlassSupport.available, wall != nil else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "needs macOS 26 and VIDEO_WALL"])
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        // Layers without glass: ImageRenderer at 4x, as before.
        func add(_ name: String, _ vm: ViewModel, open: Bool = true, tab: Tab = .home, notchless: Bool = false,
                 utility: UtilityPane? = nil, shelf: FileShelfStore? = nil) throws {
            let model = AppModel(bridge: MockBridge())
            if notchless {
                model.primary.notch = NotchGeometry.fallbackSize; model.primary.hasNotch = false; model.primary.menuBarHeight = 24
            }
            model.setForSnapshot(vm, expanded: open, tab: tab)
            // Stand-ins only: no reading of this Mac's disk, ports, devices or apps.
            if let utility { SnapshotRenderer.standInUtilities(model); model.primary.utilityPane = utility }
            if let shelf { model.shelf = shelf }
            let r = ImageRenderer(content: root(model, vm, now: base, h: open || !vm.agents.pending.isEmpty ? 320 : 60, snapshot: true))
            r.scale = 4
            guard let cg = r.cgImage, let d = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
            try d.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        func island(_ v: ViewModel, light: Bool = false) -> ViewModel {
            var v = v; v.settings.appearance.notchStyle = .island; if light { v.settings.appearance.theme = .light }; return v
        }
        // Glass, and the film's own stand-in track (the fixtures' song is a real one).
        func glassy(_ v: ViewModel) -> ViewModel {
            var v = v; v.settings.appearance.material = .glass
            if v.media != nil {
                v.media?.title = "Slow Orbit"; v.media?.artist = "Paper Harbour"; v.media?.album = "Night Ferry"
                v.media?.app = "Music"; v.media?.artworkPath = art
            }
            if v.compact.title == "Weightless" { v.compact.title = "Slow Orbit"; v.compact.value = "Paper Harbour" }
            return v
        }
        let media = try load("media"), ask = try load("approval")
        try add("closed-idle", try load("idle"), open: false)
        try add("closed-g5w", try load("usage-gauges"), open: false)
        try add("closed-ggc", try load("usage-gauges-groups"), open: false)
        try add("home", media)
        let utilities = try load("utilities")
        var a = ask
        try add("ask-claude", a)
        a.agents.pending[0].sessionId = "codex:c1"; a.agents.pending[0].project = "web"
        a.agents.pending[0].detail = "npm run build && npm test"; a.agents.pending[0].summary = a.agents.pending[0].detail
        try add("ask-codex", a)
        a.agents.pending[0].sessionId = "antigravity:g1"; a.agents.pending[0].project = "api-server"
        a.agents.pending[0].detail = "docker compose up -d postgres"; a.agents.pending[0].summary = a.agents.pending[0].detail
        try add("ask-anti", a)
        try add("i-home", island(media), notchless: true)
        try add("i-home-light", island(media, light: true), notchless: true)
        try add("home-light", { var v = media; v.settings.appearance.theme = .light; return v }())

        // Live windows, captured by the window server: glass, and Core Animation over time.
        let model = { (vm: ViewModel, open: Bool, tab: Tab, notchless: Bool) -> AppModel in
            let m = AppModel(bridge: MockBridge())
            if notchless { m.primary.notch = NotchGeometry.fallbackSize; m.primary.hasNotch = false; m.primary.menuBarHeight = 24 }
            m.setForSnapshot(vm, expanded: open, tab: tab)
            return m
        }
        try shoot("glass-i-home", model(glassy(island(media)), true, .home, true), glassy(island(media)), now: base, h: 320, frames: 1, out: out)
        try shoot("closed-media", model(media, false, .home, false), media, now: base, h: 60, frames: frames, out: out)
        try shoot("i-closed", model(island(media), false, .home, true), island(media), now: base, h: 60, frames: frames, out: out)
        let body = try load("body")
        var at = body
        let shift = base - ((body.body?.water?.lastMs ?? 0) + 5 * 60_000)
        func moved(_ g: GaugeView?) -> GaugeView? { g.map { var g = $0; g.emptyAtMs = g.emptyAtMs.map { $0 + shift }; g.lastMs = g.lastMs.map { $0 + shift }; return g } }
        at.body?.water = moved(body.body?.water); at.body?.stretch = moved(body.body?.stretch)
        try shoot("body", model(glassy(at), true, .home, false), glassy(at), now: base, h: 320, frames: frames, out: out)

        // The feature chapters: the README previews' own shots (`PreviewRenderer.scenes`),
        // each in Liquid Glass over the film's wallpaper, one frame per second of the clock.
        let wanted: Set = ["overview", "day", "timer", "notch-priority", "peeks", "inbox", "clipboard", "agents",
                           "questions", "calendar", "utilities", "shelf", "appearance", "music"]
        for scene in try PreviewRenderer.scenes(plain) where wanted.contains(scene.name) {
            var frame = 0
            for shot in scene.shots {
                for i in 0..<shot.secs {
                    frame += 1
                    QuestionForm.previewDraft = shot.draft
                    defer { QuestionForm.previewDraft = nil }
                    try still("p-\(scene.name)-\(frame)", glassy(shot.vm), expanded: shot.expanded, tab: shot.tab,
                              section: shot.section, pane: shot.pane, timerPane: shot.timerPane, clipPreview: shot.clipPreview,
                              calendarPage: shot.calendarPage, topic: shot.topic, notchless: shot.notchless,
                              utilityPane: shot.utilityPane, shelf: shot.shelf, now: shot.at.map { $0 + i * 1000 } ?? base + frame * 1000,
                              scroll: shot.scroll * i, out: out)
                }
            }
        }
        // What the previews do not show.
        var lyrics = try plain("lyrics")
        if var l = lyrics.lyrics {
            // Word by word (enhanced LRC): each line's words spread over its first 80 %.
            for i in l.lines.indices {
                let at = l.lines[i].atMs ?? 0, next = i + 1 < l.lines.count ? (l.lines[i + 1].atMs ?? at + 4000) : at + 4000
                let words = l.lines[i].text.split(separator: " ").map(String.init)
                l.lines[i].words = words.enumerated().map { k, w in
                    LyricsView.Word(atMs: at + (next - at) * 8 * k / (10 * max(words.count, 1)), text: w + (k + 1 < words.count ? " " : ""))
                }
            }
            lyrics.lyrics = l
        }
        for i in 0..<3 { try still("v-lyrics-\(i + 1)", glassy(lyrics), tab: .music, now: base + i * 1500, out: out) }
        var held = try plain("pomodoro")
        held.inbox.banner = NotificationItem(
            id: 98, source: "litenotch", title: "While you were focusing", body: "3 notifications waiting in the inbox.",
            priority: .normal, group: "held", ttlSecs: nil, createdMs: base, read: false, open: .tab(.inbox, pane: nil), action: nil)
        try still("v-held-1", glassy(held), expanded: false, out: out)
        let history = try plain("agent-history")
        try still("v-history-1", glassy(history), tab: .agents, sessionPage: "s2", out: out)
        try still("v-eq-1", glassy(utilities), tab: .mac, utilityPane: .eq, out: out)
        try still("v-caffeine-1", glassy(try plain("caffeine")), out: out)

        // The ⇧⌘V window, solid, as the popup draws itself.
        do {
            let m = AppModel(bridge: MockBridge())
            m.setForSnapshot(media, expanded: true, tab: .clipboard)
            let v = ClipboardPopupView(model: m, panel: PanelState(app: m), copied: {}, close: {})
                .environment(\.clock, NotchClock(frozenMs: base))
            try capture("v-popup-1", v, size: ClipboardPopupView.size, theme: .dark, frames: 1, out: out)
        }

        // Notes: the editor is an AppKit view, so draw it from an off-screen host.
        let nm = AppModel(bridge: MockBridge())
        let store = NotesStore(source: VideoNotes())
        nm.notes = store
        var notesOn = media
        notesOn.settings.notes.enabled = true
        nm.setForSnapshot(notesOn, expanded: true, tab: .notes)
        Task { @MainActor in await store.refresh(); await store.openNote("a") }
        try capture("v-notes-1", root(nm, notesOn, now: base, h: 320, snapshot: false), size: CGSize(width: 680, height: 320),
                    theme: .dark, frames: 1, out: out, settle: 4)
    }

    /// One shot of the previews' kind, written by `SnapshotRenderer.write` as live glass.
    @MainActor static func still(_ name: String, _ vm: ViewModel, expanded: Bool = true, tab: Tab = .home,
                                 section: SettingsSection = .general, pane: AgentsPane = .sessions, timerPane: TimerPane = .focus,
                                 clipPreview: Int? = nil, calendarPage: CalendarPage = .list, topic: WellnessTopic? = nil,
                                 notchless: Bool = false, utilityPane: UtilityPane = .overview, shelf: FileShelfStore? = nil,
                                 sessionPage: String? = nil, now: Int = SnapshotRenderer.snapshotNowMs, scroll: Int = 0, out: String) throws {
        let url = URL(fileURLWithPath: "\(out)/\(name).png")
        for _ in 0..<3 {
            if try SnapshotRenderer.write(
                vm, expanded: expanded, tab: tab, section: section, pane: pane, timerPane: timerPane, clipPreview: clipPreview,
                calendarPage: calendarPage, topic: topic, notchless: notchless, sessionPage: sessionPage, utilityPane: utilityPane,
                shelf: shelf, nowMs: now, marqueeShift: scroll, liveGlass: true, size: CGSize(width: 680, height: 320), to: url) != nil
            { return }
        }
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
    }

    /// The app's live view over the wallpaper (glass) or clear, `frames` pictures over time.
    @MainActor static func shoot(_ name: String, _ model: AppModel, _ vm: ViewModel, now: Int, h: CGFloat, frames: Int, out: String) throws {
        let glass = vm.settings.appearance.material == .glass
        let v = ZStack(alignment: .top) {
            if glass, let wall { Image(nsImage: wall).resizable().frame(width: 680, height: 320) }
            root(model, vm, now: now, h: h, snapshot: false)
        }
        .frame(width: 680, height: h, alignment: .top).clipped()
        try capture(name, v, size: CGSize(width: 680, height: h), theme: vm.settings.appearance.theme, frames: frames, out: out)
    }

    /// A window past the edge of every display (`WindowShot`), never on screen, captured by the window server.
    @MainActor static func capture<V: View>(_ name: String, _ view: V, size: CGSize, theme: ThemeChoice, frames: Int, out: String,
                                            settle: Double = 1.5) throws {
        let win = WindowShot.window(view, size: size, theme: theme)
        win.isOpaque = false; win.backgroundColor = .clear; win.hasShadow = false
        win.setFrameOrigin(CGPoint(x: (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 4000, y: 0))
        win.orderFrontRegardless()
        defer { win.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { throw CocoaError(.featureUnsupported) }
        let w = Int(size.width * win.backingScaleFactor), h = Int(size.height * win.backingScaleFactor)
        let start = Date()
        for i in 0..<frames {
            RunLoop.main.run(until: start.addingTimeInterval(Double(i) / fps))
            var shot: CGImage?
            for _ in 0..<30 where shot == nil {
                shot = unsafeBitCast(sym, to: Capture.self)(.null, 1 << 3, UInt32(win.windowNumber), 1 | 1 << 3)?.takeRetainedValue()
                if shot?.width != w || shot?.height != h {
                    if let s = shot { print("\(name): \(s.width)x\(s.height), want \(w)x\(h)") }
                    shot = nil; win.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                }
            }
            guard let shot, let png = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]) else {
                throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "no picture of \(name)"])
            }
            try png.write(to: URL(fileURLWithPath: "\(out)/\(name)\(frames > 1 ? "-f\(i)" : "").png"))
        }
    }
}
