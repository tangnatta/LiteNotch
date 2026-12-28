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
    nonisolated(unsafe) static var clear = false
    nonisolated(unsafe) static var dry = false

    @MainActor static func root(_ model: AppModel, _ vm: ViewModel, now: Int, h: CGFloat, snapshot: Bool) -> some View {
        NotchRootView(model: model.primary)
            .environment(\.colorScheme, vm.settings.appearance.theme == .light ? .light : .dark)
            .environment(\.isSnapshot, snapshot)
            .environment(\.clock, NotchClock(frozenMs: now))
            .frame(width: 680, height: h, alignment: .top)
    }

    @MainActor public static func render(fixtures: String, out: String, art: String) throws {
        let base = SnapshotRenderer.snapshotNowMs
        func load(_ n: String) throws -> ViewModel {
            var v = try ViewModel.decode(Data(contentsOf: URL(fileURLWithPath: "\(fixtures)/\(n).json")))
            v.media?.title = "Slow Orbit"; v.media?.artist = "Paper Harbour"; v.media?.album = "Night Ferry"
            v.media?.app = "Music"; v.media?.artworkPath = art
            v.settings.notes.enabled = true
            v.settings.wellness.enabled = true
            v.settings.calendar.enabled = true
            return v
        }
        if let wall = ProcessInfo.processInfo.environment["CARD_WALL"] {
            return try CardShots.render(wall: wall, media: load("media"), out: out, now: base)
        }
        func add(_ name: String, _ vm: ViewModel, open: Bool = true, tab: Tab = .home, pane: AgentsPane = .sessions,
                 timer: TimerPane = .focus, topic: WellnessTopic? = nil, notchless: Bool = false, now: Int? = nil,
                 utility: UtilityPane? = nil, shelf: FileShelfStore? = nil) throws {
            let model = AppModel(bridge: MockBridge())
            if notchless {
                model.primary.notch = NotchGeometry.fallbackSize; model.primary.hasNotch = false; model.primary.menuBarHeight = 24
            }
            model.setForSnapshot(vm, expanded: open, tab: tab, pane: pane, timerPane: timer)
            if let topic { model.primary.wellnessTopic = topic; model.primary.wellnessNumbers = true }
            // Stand-ins only: no reading of this Mac's disk, ports, devices or apps.
            if let utility { SnapshotRenderer.standInUtilities(model); model.primary.utilityPane = utility }
            if let shelf { model.shelf = shelf }
            let r = ImageRenderer(content: root(model, vm, now: now ?? base, h: open || !vm.agents.pending.isEmpty ? 320 : 60, snapshot: true))
            r.scale = 4
            guard let cg = r.cgImage, let d = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
            try d.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        }
        func island(_ v: ViewModel, light: Bool = false) -> ViewModel {
            var v = v; v.settings.appearance.notchStyle = .island; if light { v.settings.appearance.theme = .light }; return v
        }
        let media = try load("media"), pomo = try load("pomodoro"), cal = try load("calendar"), body = try load("body")
        let ask = try load("approval"), well = try load("wellness"), wander = try load("wellness-wander")
        try add("closed-idle", try load("idle"), open: false)
        try add("closed-media", media, open: false)
        try add("closed-pomo", pomo, open: false)
        try add("closed-g5w", try load("usage-gauges"), open: false)
        try add("closed-ggc", try load("usage-gauges-groups"), open: false)
        try add("home", media)
        try add("sessions", media, tab: .agents)
        try add("usage", media, tab: .agents, pane: .usage)
        try add("wellness", well, tab: .wellness)
        try add("wander", wander, tab: .wellness, topic: .wander)
        // New in 0.3.0-beta: the equalizer's graph, the volume mixer, the Shelf.
        let utilities = try load("utilities")
        try add("eq", utilities, tab: .mac, utility: .eq)
        try add("mixer", utilities, tab: .mac, utility: .mixer)
        var shelfOn = media
        shelfOn.settings.shelf.enabled = true
        try add("shelf", shelfOn, tab: .shelf, shelf: .sample(count: 4, pick: 1))
        var a = ask
        try add("ask-claude", a, now: base)
        a.agents.pending[0].sessionId = "codex:c1"; a.agents.pending[0].project = "web"
        a.agents.pending[0].detail = "npm run build && npm test"; a.agents.pending[0].summary = a.agents.pending[0].detail
        try add("ask-codex", a)
        a.agents.pending[0].sessionId = "antigravity:g1"; a.agents.pending[0].project = "api-server"
        a.agents.pending[0].detail = "docker compose up -d postgres"; a.agents.pending[0].summary = a.agents.pending[0].detail
        try add("ask-anti", a)

        // Water and stretch, moved to "now" as SnapshotRenderer does.
        var at = body
        let shift = base - ((body.body?.water?.lastMs ?? 0) + 5 * 60_000)
        func moved(_ g: GaugeView?) -> GaugeView? { g.map { var g = $0; g.emptyAtMs = g.emptyAtMs.map { $0 + shift }; g.lastMs = g.lastMs.map { $0 + shift }; return g } }
        at.body?.water = moved(body.body?.water); at.body?.stretch = moved(body.body?.stretch)

        // Cards and the Island on a display without a notch.
        for glass in [false, true] {
            clear = glass
            let p = glass ? "glass-" : ""
            try add(p + "i-home", island(media), notchless: true)
            try add(p + "i-music", island(media), tab: .music, notchless: true)
            for s in 0..<8 { try add(p + "i-timer\(s)", island(pomo), tab: .timer, notchless: true, now: base + s * 1000) }
            try add(p + "i-calendar", island(cal), tab: .calendar, notchless: true)
            try add(p + "i-clipboard", island(media), tab: .clipboard, notchless: true)
            try add(p + "i-body", island(at), notchless: true)
            dry = true; try add(p + "i-bodydry", island(at), notchless: true); dry = false
        }
        try add("glass-i-home-light", island(media, light: true), notchless: true)
        clear = false
        try add("i-home-light", island(media, light: true), notchless: true)
        try add("i-closed", island(media), open: false, notchless: true)
        try add("home-light", { var v = media; v.settings.appearance.theme = .light; return v }())

        // Notes: the editor is an AppKit view, so draw it from an off-screen host.
        let model = AppModel(bridge: MockBridge())
        let store = NotesStore(source: VideoNotes())
        model.notes = store
        model.setForSnapshot(media, expanded: true, tab: .notes)
        var done = false
        Task { @MainActor in await store.refresh(); await store.openNote("a"); done = true }
        let host = NSHostingView(rootView: root(model, media, now: base, h: 320, snapshot: false))
        host.frame = CGRect(x: 0, y: 0, width: 680, height: 320)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.isOpaque = false; win.backgroundColor = .clear; win.contentView = host
        let end = Date().addingTimeInterval(4)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        print("note opened: \(done)")
        host.layoutSubtreeIfNeeded()
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2720, pixelsHigh: 1280, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            rep.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/notes.png"))
        }
    }
}
