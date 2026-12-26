import SwiftUI

/// Whatever macOS reports as now playing, with large artwork and controls.
struct MusicTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState

    var body: some View {
        if let m = vm.media {
            if model.lyricsOpen {
                LyricsPage(vm: vm, media: m, model: model)
            } else {
                playing(m)
            }
        } else {
            empty
        }
    }

    private func playing(_ m: MediaView) -> some View {
        HStack(alignment: .center, spacing: NSpace.xl) {
            ArtworkView(path: m.artworkPath, size: 150, radius: NB.radiusTile)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                    VText(m.title.isEmpty ? "Unknown title" : m.title)
                        .nfont(.heading).foregroundStyle(NT.text1)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    LyricsSwitch(model: model)
                }
                // Artist on the left, the player on the right; the album
                // gets its own quieter line.
                HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                    VText(MediaText.secondLine(m)).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
                    Spacer(minLength: 4)
                    // Not when the player is already the line on the left.
                    if !m.app.isEmpty && !(m.artist.isEmpty && m.album.isEmpty) {
                        VText(m.app).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1).fixedSize()
                    }
                }
                .padding(.top, NSpace.xxs)
                if !m.artist.isEmpty && !m.album.isEmpty {
                    VText(m.album).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                        .padding(.top, NSpace.xxs)
                }
                if !m.controllable {
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        MediaStateLine(media: m)
                        Text(verbatim: MediaText.notControllable).nfont(.caption).foregroundStyle(NT.text3)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, NSpace.xs)
                }
                Spacer(minLength: 8)
                MediaProgress(media: m, seek: m.controllable ? { model.send(.mediaSeek(secs: $0)) } : nil)
                if m.controllable {
                    MediaControls(media: m, size: 42, spacing: NSpace.l, send: model.send)
                        .frame(maxWidth: .infinity)
                        .padding(.top, NSpace.s)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 150)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        let off = !vm.settings.media.enabled
        return HStack(alignment: .center, spacing: NSpace.xl) {
            ArtworkView(path: nil, size: 150, radius: 14, dimmed: true)
            VStack(alignment: .leading, spacing: NSpace.s) {
                Text(verbatim: off ? "Now playing is off" : "Nothing playing")
                    .nfont(.heading).foregroundStyle(NT.text2)
                Text(
                    verbatim: off
                        ? "Turn it on to see and control what\u{2019}s playing."
                        : "Play something in Music, Spotify or a browser and it shows up here."
                )
                .nfont(.body).foregroundStyle(NT.text3)
                .fixedSize(horizontal: false, vertical: true)
                if off {
                    TextPill(title: "Turn on", tint: NT.onAccent, background: NT.accent, weight: .semibold) {
                        var s = vm.settings
                        s.media.enabled = true
                        model.send(.setSettings(s))
                    }
                    .padding(.top, NSpace.xs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum MediaText {
    static let notControllable = "This app doesn\u{2019}t accept controls from LiteNotch."

    /// The line under the title: the artist, else the album, else the player.
    static func secondLine(_ m: MediaView) -> String {
        if !m.artist.isEmpty { return m.artist }
        return m.album.isEmpty ? m.app : m.album
    }
}

/// Cover or Lyrics, at the top right of the Music page.
struct LyricsSwitch: View {
    @ObservedObject var model: PanelState

    var body: some View {
        TextSwitch(
            options: [(false, "Cover"), (true, "Lyrics")],
            selection: Binding(get: { model.lyricsOpen }, set: { model.setLyrics($0) }),
            label: "Lyrics")
    }
}

enum LyricsText {
    static let privacy = "Turning lyrics on sends the song\u{2019}s title, artist, album and length to lrclib.net."

    /// Heading and line for a state with no lines to show.
    static func message(_ state: LyricsView.State?) -> (String, String) {
        switch state {
        case .off: return ("Lyrics are off", privacy)
        case .noTrack: return ("Nothing to look up", "Lyrics need a song with a title and an artist.")
        case .notFound: return ("No lyrics found", "lrclib.net has none for this song.")
        case .failed: return ("Couldn\u{2019}t get lyrics", "lrclib.net could not be reached.")
        case .instrumental: return ("Instrumental", "This song has no words.")
        default: return ("Looking up lyrics\u{2026}", "Asking lrclib.net.")
        }
    }

    /// The index of the line being sung at `posMs`: the last one started.
    static func current(_ lines: [LyricsView.Line], posMs: Int) -> Int? {
        lines.lastIndex { ($0.atMs ?? .max) <= posMs }
    }

    /// The song's position at wall time `nowMs`.
    static func position(_ m: MediaView, nowMs: Int) -> Int {
        let p = m.positionMs ?? 0
        return m.playing ? p + max(0, nowMs - m.positionAtMs) : p
    }

    /// Each word's span in song time, start to end: to the next word's start,
    /// the last one to the next line's (at most `lastWordMs` after its start).
    static let lastWordMs = 1500
    static func wordSpans(_ words: [LyricsView.Word], nextAtMs: Int?) -> [(start: Int, end: Int)] {
        words.indices.map { i in
            let s = words[i].atMs
            let next = i + 1 < words.count ? words[i + 1].atMs : min(nextAtMs ?? .max, s + lastWordMs)
            return (s, max(s, next))
        }
    }

    /// How much of each word is filled at `posMs`, 0 to 1.
    static func wordFill(_ spans: [(start: Int, end: Int)], posMs: Int) -> [Double] {
        spans.map { sp in
            if posMs >= sp.end { return 1 }
            if posMs <= sp.start { return 0 }
            return Double(posMs - sp.start) / Double(sp.end - sp.start)
        }
    }

    /// Wall times at which the next lines start, while playing; none paused.
    static func changeTimes(_ lines: [LyricsView.Line], media m: MediaView) -> [Int] {
        guard m.playing, let p = m.positionMs else { return [] }
        return lines.compactMap { $0.atMs }.filter { $0 > p }.map { m.positionAtMs + $0 - p }
    }
}

/// The lyrics view: the song on the left, its words on the right.
struct LyricsPage: View {
    let vm: ViewModel
    let media: MediaView
    @ObservedObject var model: PanelState
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock

    var body: some View {
        HStack(alignment: .top, spacing: NSpace.xl) {
            song.frame(width: 180).frame(maxHeight: .infinity)
            // The switch stays at the top right, where the cover view has it.
            VStack(alignment: .trailing, spacing: NSpace.s) {
                LyricsSwitch(model: model)
                words.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var song: some View {
        VStack(alignment: .center, spacing: NSpace.xxs) {
            art.padding(.bottom, NSpace.xs)
            VText(media.title.isEmpty ? "Unknown title" : media.title)
                .nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
            VText(MediaText.secondLine(media)).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
            Spacer(minLength: 0)
            // The ring around the artwork is the progress bar; the times stay.
            MediaProgress(media: media, showBar: false)
            MediaControls(media: media, size: 30, spacing: NSpace.m, send: model.send)
                .padding(.top, NSpace.xs)
        }
    }

    /// The artwork inside the song's progress, like Home's card and the
    /// closed notch (`ProgressRing`: Core Animation, still while paused).
    @ViewBuilder private var art: some View {
        let ring: CGFloat = 120
        let line: CGFloat = 2
        let inset = line + 1
        let radius = NT.radiusContainer
        if media.durationMs != nil, media.positionMs != nil {
            ZStack {
                ProgressRing(media: media, radius: radius + inset, line: line).frame(width: ring, height: ring)
                ArtworkView(path: media.artworkPath, size: ring - 2 * inset, radius: radius)
            }
            .frame(width: ring, height: ring)
        } else {
            ArtworkView(path: media.artworkPath, size: ring - 2 * inset, radius: radius).frame(width: ring, height: ring)
        }
    }

    @ViewBuilder private var words: some View {
        let l = vm.lyrics
        if let l, l.state == .synced, !l.lines.isEmpty {
            TimelineView(ChangeSchedule(timesMs: snapshot ? [] : LyricsText.changeTimes(l.lines, media: media))) { ctx in
                SyncedLyrics(
                    lines: l.lines, media: media,
                    current: LyricsText.current(l.lines, posMs: LyricsText.position(media, nowMs: clock.ms(ctx.date))))
            }
        } else if let l, l.state == .plain {
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.s) {
                    ForEach(Array(l.lines.enumerated()), id: \.offset) { _, line in
                        VText(line.text).nfont(.lyricDim).foregroundStyle(NT.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let (title, line) = LyricsText.message(l?.state)
            VStack(alignment: .leading, spacing: NSpace.s) {
                Text(verbatim: title).nfont(.heading).foregroundStyle(NT.text2)
                Text(verbatim: line).nfont(.body).foregroundStyle(NT.text3)
                    .fixedSize(horizontal: false, vertical: true)
                if l?.state == .off {
                    TextPill(title: "Turn on", tint: NT.onAccent, background: NT.accent, weight: .semibold) {
                        var s = vm.settings
                        s.media.lyrics = true
                        model.send(.setSettings(s))
                    }
                } else if l?.state == .failed {
                    TextPill(title: "Try again") { model.send(.lyricsRetry) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// The lines, the current one large and white, scrolled so it stays in view.
private struct SyncedLyrics: View {
    let lines: [LyricsView.Line]
    let media: MediaView
    let current: Int?
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var motion = ReduceMotion.shared

    var body: some View {
        if snapshot {
            // `ImageRenderer` draws no scroll view: the lines around the current one.
            let from = max(0, (current ?? 0) - 2)
            VStack(alignment: .leading, spacing: NSpace.s) {
                ForEach(from..<min(lines.count, from + 8), id: \.self) { line($0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        } else {
            scrolling
        }
    }

    @ViewBuilder private func line(_ i: Int) -> some View {
        if i == current, !snapshot, !lines[i].words.isEmpty {
            WordFill(
                text: lines[i].text,
                spans: LyricsText.wordSpans(lines[i].words, nextAtMs: i + 1 < lines.count ? lines[i + 1].atMs : nil),
                words: lines[i].words.map(\.text), media: media, nowMs: clock.ms(), stepped: motion.on,
                base: NSColor(NT.text1).resolved(dark: scheme == .dark),
                fill: NSColor(NT.accentText).resolved(dark: scheme == .dark))
        } else {
            plainLine(i)
        }
    }

    private func plainLine(_ i: Int) -> some View {
        VText(lines[i].text.isEmpty ? "\u{266A}" : lines[i].text)
            .nfont(i == current ? .lyric : .lyricDim)
            .foregroundStyle(i == current ? NT.text1 : NT.text3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var scrolling: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Lazy: a song has 100+ lines and each line change scrolls with animation.
                LazyVStack(alignment: .leading, spacing: NSpace.s) {
                    ForEach(lines.indices, id: \.self) { line($0).id($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, NSpace.xxl)
            }
            .onAppear { proxy.scrollTo(current ?? 0, anchor: UnitPoint(x: 0, y: 0.3)) }
            .onChange(of: current) { _, c in
                withAnimation(NMotion.base) {
                    proxy.scrollTo(c ?? 0, anchor: UnitPoint(x: 0, y: 0.3))
                }
            }
        }
    }
}

/// The line being sung, filled word by word in the accent colour. The fill is
/// one Core Animation animation per word (a bar under a mask), started again
/// only when the position or play state changes; paused it stands still.
/// Reduce Motion: each word fills at once when it starts.
private struct WordFill: NSViewRepresentable {
    let text: String
    let spans: [(start: Int, end: Int)]
    let words: [String]
    let media: MediaView
    let nowMs: Int
    let stepped: Bool
    let base: CGColor
    let fill: CGColor

    func makeNSView(context: Context) -> WordFillNSView { WordFillNSView(frame: .zero) }

    func updateNSView(_ view: WordFillNSView, context: Context) {
        view.configure(self)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WordFillNSView, context: Context) -> CGSize? {
        let w = proposal.width ?? 300
        return CGSize(width: w, height: WordFillNSView.layout(text, width: w).height)
    }
}

final class WordFillNSView: NSView {
    private let baseLayer = CALayer()
    private let fillLayer = CALayer()
    private let mask = CALayer()
    private var anchor: [AnyHashable]?
    private var spec: (text: String, words: [String], spans: [(start: Int, end: Int)], base: CGColor, fill: CGColor)?
    private var media: MediaView?
    private var nowMs = 0
    private var stepped = false

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fillLayer.mask = mask
        layer?.addSublayer(baseLayer)
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) { nil }

    static let font = NSFont.systemFont(ofSize: NType.lyric.size, weight: .semibold)

    /// The text laid out at `width`, as AppKit wraps it.
    static func layout(_ text: String, width: CGFloat) -> (manager: NSLayoutManager, height: CGFloat) {
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return (manager, ceil(manager.usedRect(for: container).height))
    }

    fileprivate func configure(_ v: WordFill) {
        spec = (v.text, v.words, v.spans, v.base, v.fill)
        media = v.media
        nowMs = v.nowMs
        stepped = v.stepped
        rebuild()
    }

    override func layout() {
        super.layout()
        rebuild()
    }

    private func rebuild() {
        guard let spec, let media, bounds.width > 0 else { return }
        let key: [AnyHashable] = [
            spec.text, bounds.width, bounds.height, media.positionMs, media.positionAtMs, media.playing, stepped,
            spec.fill, spec.base,
        ]
        if key == anchor { return }
        anchor = key
        let (manager, _) = Self.layout(spec.text, width: bounds.width)
        let size = bounds.size
        let image = { (color: CGColor) in
            NSImage(size: size, flipped: true) { _ in
                if let storage = manager.textStorage {
                    storage.addAttribute(
                        .foregroundColor, value: NSColor(cgColor: color) ?? .white,
                        range: NSRange(location: 0, length: storage.length))
                }
                manager.drawGlyphs(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs), at: .zero)
                return true
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseLayer.frame = bounds
        baseLayer.contents = image(spec.base)
        fillLayer.frame = bounds
        fillLayer.contents = image(spec.fill)
        mask.frame = bounds
        mask.sublayers = nil
        let pos = LyricsText.position(media, nowMs: nowMs)
        let fills = LyricsText.wordFill(spec.spans, posMs: pos)
        let now = mask.convertTime(CACurrentMediaTime(), from: nil)
        var at = 0
        for (i, word) in spec.words.enumerated() {
            let chars = NSRange(location: at, length: (word as NSString).length)
            at += chars.length
            let glyphs = manager.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
            guard let container = manager.textContainers.first else { continue }
            manager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
            ) { rect, _ in
                let bar = CALayer()
                bar.backgroundColor = CGColor(gray: 0, alpha: 1)
                bar.anchorPoint = CGPoint(x: 0, y: 0.5)
                bar.bounds = CGRect(origin: .zero, size: rect.size)
                bar.position = CGPoint(x: rect.minX, y: rect.midY)
                let f = self.stepped ? (fills[i] > 0 ? 1 : 0) : fills[i]
                bar.transform = CATransform3DMakeScale(CGFloat(max(f, 0.0001)), 1, 1)
                if media.playing, fills[i] < 1, !(self.stepped && fills[i] > 0) {
                    let span = spec.spans[i]
                    let anim = CABasicAnimation(keyPath: "transform.scale.x")
                    anim.fromValue = 0.0001
                    anim.toValue = 1
                    anim.beginTime = now + Double((self.stepped ? max(span.start, pos) : span.start) - pos) / 1000
                    anim.duration = self.stepped ? 0.001 : Double(max(1, span.end - span.start)) / 1000
                    anim.fillMode = .both
                    anim.isRemovedOnCompletion = false
                    bar.add(anim, forKey: "fill")
                }
                self.mask.addSublayer(bar)
            }
        }
        CATransaction.commit()
    }
}
