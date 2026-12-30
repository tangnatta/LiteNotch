import CoreImage
import SwiftUI

/// Whatever macOS reports as now playing, with large artwork and controls.
struct MusicTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let m = vm.media {
            // Cover and Lyrics are sub-pages: a vertical swipe, ⌥↑ ⌥↓, the
            // dots or the switch change them (`PanelState.stepSubPage`).
            ZStack {
                if model.lyricsOpen {
                    LyricsPage(vm: vm, media: m, model: model)
                } else {
                    playing(m)
                }
            }
            .id(model.lyricsOpen)
            .paneSlide(model, reduceMotion: reduceMotion)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .modifier(
                PaneRail(shown: model.lyricsOpen ? MusicPane.lyrics : .cover, name: MusicPane.title, model: model) { to in
                    model.showPane(forward: to == .lyrics) { model.setLyrics(to == .lyrics) }
                })
        } else {
            empty
        }
    }

    private func playing(_ m: MediaView) -> some View {
        beside(m.artworkPath) {
            GoldenSplit(axis: .vertical, big: .first) {
                words(m)
                if m.controllable {
                    MediaControls(media: m, size: 42, spacing: NSpace.l, send: model.send)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// The artwork, a square as large as the page's small part, and `content` as tall beside it.
    private func beside<V: View>(_ path: String?, dimmed: Bool = false, @ViewBuilder _ content: @escaping () -> V) -> some View {
        GeometryReader { g in
            let side = min(GoldenSplit.parts(g.size.width).small, g.size.height)
            HStack(spacing: NPanel.leadCardGap) {
                ArtworkView(path: path, size: side, radius: NB.radiusTile, dimmed: dimmed)
                content().frame(maxWidth: .infinity, maxHeight: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Everything but the controls: titles at the top, progress at the bottom.
    private func words(_ m: MediaView) -> some View {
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var empty: some View {
        let off = !vm.settings.media.enabled
        return beside(nil, dimmed: true) {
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
            selection: Binding(get: { model.lyricsOpen }, set: { on in model.showPane(forward: on) { model.setLyrics(on) } }),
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

    /// Waiting on lrclib.net (or for the first answer): the pane shows the `Spinner`.
    static func isLoading(_ state: LyricsView.State?) -> Bool { state == nil || state == .loading }

    /// The index of the line being sung at `posMs`: the last one started.
    static func current(_ lines: [LyricsView.Line], posMs: Int) -> Int? {
        lines.lastIndex { ($0.atMs ?? .max) <= posMs }
    }

    /// Synced lines with a ♪ line (empty text) at 0 ms in front when the first
    /// line starts later, so the intro shows the lyrics are there, just not yet.
    /// Intro only: gaps between lines are left alone (LRC files mark long ones
    /// with an empty line already, which draws the same ♪).
    static func withIntro(_ lines: [LyricsView.Line]) -> [LyricsView.Line] {
        guard let first = lines.first?.atMs, first > 0 else { return lines }
        return [LyricsView.Line(atMs: 0, text: "")] + lines
    }

    /// A ♪ line after the last one, so the outro shows the lyrics are done,
    /// not stuck. Word timings: 1 s after the last word's end (its start plus
    /// `lastWordMs`); otherwise a guess, `outroGuessMs` after the last line
    /// starts. Only with `outroMinMs` of the song left, and not when the
    /// lyrics already end on an empty line.
    static let outroGuessMs = 8000
    static let outroMinMs = 5000
    static func withOutro(_ lines: [LyricsView.Line], durationMs: Int?) -> [LyricsView.Line] {
        guard let last = lines.last, let start = last.atMs, !last.text.isEmpty, let durationMs else { return lines }
        let at = last.words.last.map { $0.atMs + lastWordMs + 1000 } ?? start + outroGuessMs
        guard durationMs - at >= outroMinMs else { return lines }
        return lines + [LyricsView.Line(atMs: at, text: "")]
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
        GoldenSplit {
            song.frame(maxHeight: .infinity)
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
            ArtworkView(path: media.artworkPath, size: 104, radius: NT.radiusContainer)
                .padding(.bottom, NSpace.s)
            VText(media.title.isEmpty ? "Unknown title" : media.title)
                .nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
            VText(MediaText.secondLine(media)).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
            Spacer(minLength: NSpace.s)
            MediaProgress(media: media, seek: { model.send(.mediaSeek(secs: $0)) })
            MediaControls(media: media, size: 30, spacing: NSpace.m, send: model.send)
                .padding(.top, NSpace.xs)
        }
    }

    @ViewBuilder private var words: some View {
        let l = vm.lyrics
        if let l, l.state == .synced, !l.lines.isEmpty {
            let lines = LyricsText.withOutro(LyricsText.withIntro(l.lines), durationMs: media.durationMs)
            TimelineView(ChangeSchedule(timesMs: snapshot ? [] : LyricsText.changeTimes(lines, media: media))) { ctx in
                SyncedLyrics(
                    lines: lines, media: media, seek: { model.send(.mediaSeek(secs: Double($0) / 1000)) },
                    current: LyricsText.current(lines, posMs: LyricsText.position(media, nowMs: clock.ms(ctx.date))))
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
                if LyricsText.isLoading(l?.state) { Spinner() }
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

/// The lines, the current one large and white, kept in view. Drawn by Core
/// Animation (`LyricsStackNSView`): a SwiftUI scroll and scale per line
/// rendered every frame of the glide (8 % CPU in the `lyrics` bench).
struct SyncedLyrics: View {
    let lines: [LyricsView.Line]
    let media: MediaView
    var seek: (Int) -> Void = { _ in }
    let current: Int?
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var motion = ReduceMotion.shared

    /// `.lyricDim` over `.lyric`, the size the other lines are drawn at.
    static let dimScale = NType.lyricDim.size / NType.lyric.size

    var body: some View {
        if snapshot {
            // `ImageRenderer` draws no NSView: the lines around the current one.
            let from = max(0, (current ?? 0) - 2)
            VStack(alignment: .leading, spacing: NSpace.s) {
                ForEach(from..<min(lines.count, from + 8), id: \.self) { i in
                    VText(lines[i].text.isEmpty ? "\u{266A}" : lines[i].text)
                        .nfont(.lyric)
                        .foregroundStyle(i == current ? NT.text1 : NT.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .scaleEffect(i == current ? 1 : Self.dimScale, anchor: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .mask(
                LinearGradient(
                    stops: LyricsStackNSView.fadeStops.map { .init(color: .black.opacity($0.alpha), location: $0.at) },
                    startPoint: .top, endPoint: .bottom))
        } else {
            let dark = scheme == .dark
            LyricsStack(
                seek: seek,
                spec: LyricsStackNSView.Spec(
                    lines: lines, current: current, media: media, nowMs: clock.ms(), reduced: motion.on,
                    on: NSColor(NT.text1).resolved(dark: dark), off: NSColor(NT.text3).resolved(dark: dark),
                    fill: NSColor(NT.accentText).resolved(dark: dark)))
        }
    }
}

private struct LyricsStack: NSViewRepresentable {
    let seek: (Int) -> Void
    let spec: LyricsStackNSView.Spec

    func makeNSView(context: Context) -> LyricsStackNSView { LyricsStackNSView(frame: .zero) }
    func updateNSView(_ view: LyricsStackNSView, context: Context) {
        view.seek = seek
        view.configure(spec)
    }
}

/// The user's own scroll holds the lines where they put them: following the
/// song resumes `holdSecs` after the last scroll, or at once on a tap.
/// Before (Dec 2026) the next line took them back while the user read.
struct LyricsFollow {
    static let holdSecs: Double = 3
    private(set) var lastScroll: Double?
    mutating func scrolled(at t: Double) { lastScroll = t }
    mutating func resume() { lastScroll = nil }
    func follows(at t: Double) -> Bool { lastScroll.map { t - $0 >= Self.holdSecs } ?? true }
}

/// One `CATextLayer` per line near the view (a song has 100+), inside one
/// layer that a line change moves with a single implicit animation, the
/// lines scaling and recolouring in the same transaction. SwiftUI only
/// hands over a new current line. The user's own scroll moves it too, until
/// the next line comes. Reduce Motion: it jumps and the colours cross-fade.
final class LyricsStackNSView: NSView {
    struct Spec {
        var lines: [LyricsView.Line]
        var current: Int?
        var media: MediaView
        var nowMs: Int
        var reduced: Bool
        var on: CGColor
        var off: CGColor
        var fill: CGColor
    }

    private let content = CALayer()
    private let words = WordFillLayer()
    private var shown: [Int: CATextLayer] = [:]
    /// Each line's top and height at the current width, before scaling.
    private(set) var tops: [CGFloat] = []
    private(set) var heights: [CGFloat] = []
    private var width: CGFloat = -1
    private var spec: Spec?
    /// How far the lines are scrolled; follows the current line until the user scrolls.
    private(set) var offset: CGFloat = 0
    private(set) var hold = LyricsFollow()
    private var previous: Int?
    /// The clock the hold is measured on; tests put in their own.
    var now: () -> Double = { CACurrentMediaTime() }
    /// Seeks to a tapped line's start, in ms.
    var seek: (Int) -> Void = { _ in }
    private var resumeLater: DispatchWorkItem?
    /// The fade and blur at the top and bottom, as Apple Music's: the outer
    /// 22 % only, so the current line (30 % down) and most others stay sharp.
    static let edge: CGFloat = 0.22
    static let fadeStops: [(at: CGFloat, alpha: CGFloat)] = [(0, 0.15), (edge, 1), (1 - edge, 1), (1, 0.15)]
    private let fade = CAGradientLayer()
    private let blur = CALayer()

    static let font = WordFillLayer.font
    static let pad = NSpace.xxl
    static let gap = NSpace.s

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.bounds = .zero
        layer?.addSublayer(content)
        // Static layers: the compositor redoes them only when the lines move.
        fade.colors = Self.fadeStops.map { CGColor(gray: 0, alpha: $0.alpha) }
        fade.locations = Self.fadeStops.map { NSNumber(value: Double($0.at)) }
        layer?.mask = fade
        // One band for both: the blur's mask is the fade's own stops turned
        // over, in the same frame, so a line blurs exactly where it fades.
        blur.backgroundFilters = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.2]).map { [$0] }
        let m = CAGradientLayer()
        m.colors = Self.fadeStops.map { CGColor(gray: 0, alpha: (1 - $0.alpha) / (1 - Self.fadeStops[0].alpha)) }
        m.locations = fade.locations
        blur.mask = m
        layer?.addSublayer(blur)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ s: Spec) {
        let old = spec
        spec = s
        if old?.lines != s.lines || old?.on != s.on || old?.off != s.off {
            shown.values.forEach { $0.removeFromSuperlayer() }
            shown = [:]
            width = -1
        }
        let moved = old != nil && old?.current != s.current
        if old == nil { hold.resume() }
        setAccessibilityValue(s.current.map { s.lines[$0].text } ?? "")
        place(animated: moved)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        blur.frame = bounds
        blur.mask?.frame = bounds
        CATransaction.commit()
        place(animated: false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A tap on a line seeks there and follows the song again.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = line(atFromTop: bounds.height - p.y), let s = spec, let at = s.lines[i].atMs { seek(at) }
        resume(animated: true)
    }

    /// The line under a point `y` from the view's top, gap below it included.
    func line(atFromTop y: CGFloat) -> Int? {
        let at = y + offset
        return tops.indices.first { tops[$0] <= at && at < tops[$0] + heights[$0] + Self.gap }
    }

    private func resume(animated: Bool) {
        resumeLater?.cancel()
        hold.resume()
        place(animated: animated)
    }

    var maxOffset: CGFloat {
        guard let last = tops.last, let h = heights.last else { return 0 }
        return max(0, last + h + Self.pad - bounds.height)
    }

    /// Room to scroll each way, for the swipe that would change sub-page.
    var room: SwipeTracker.Room { .init(back: offset > 1, forward: offset < maxOffset - 1) }

    /// The offset that puts the current line 30 % down, as `scrollTo` with anchor y 0.3 did.
    func target(_ current: Int?) -> CGFloat {
        let i = min(current ?? 0, tops.count - 1)
        guard i >= 0 else { return 0 }
        let want = tops[i] + heights[i] * 0.3 - bounds.height * 0.3
        return min(max(want, 0), maxOffset)
    }

    override func scrollWheel(with event: NSEvent) {
        offset(by: -(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10))
    }

    /// The user's scroll: held until `LyricsFollow.holdSecs` pass without one.
    func offset(by d: CGFloat) {
        guard maxOffset > 0 else { return }
        hold.scrolled(at: now())
        offset = min(max(offset + d, 0), maxOffset)
        place(animated: false)
        resumeLater?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.resumeIfDue() }
        resumeLater = w
        DispatchQueue.main.asyncAfter(deadline: .now() + LyricsFollow.holdSecs, execute: w)
    }

    /// Back to the current line once the hold is over (one wake-up per scroll pause).
    func resumeIfDue() {
        guard hold.lastScroll != nil, hold.follows(at: now()) else { return }
        resume(animated: true)
    }

    private func measure(_ s: Spec) {
        width = bounds.width
        var y = Self.pad
        tops = []
        heights = []
        for line in s.lines {
            let h = Self.height(line.text, width: width)
            tops.append(y)
            heights.append(h)
            y += h + Self.gap
        }
    }

    static func height(_ text: String, width: CGFloat) -> CGFloat {
        let r = NSAttributedString(string: text.isEmpty ? "\u{266A}" : text, attributes: [.font: font])
            .boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(r.height) + 2
    }

    private func place(animated: Bool) {
        guard let s = spec, bounds.width > 0, bounds.height > 0 else { return }
        if bounds.width != width {
            shown.values.forEach { $0.removeFromSuperlayer() }
            shown = [:]
            measure(s)
        }
        let before = offset
        let follows = hold.follows(at: now())
        if follows { offset = target(s.current) }
        // While the user reads by hand every line is sharp: no edge blur.
        blur.isHidden = !follows
        // The lines near what is seen before and after the move, and no more.
        let lo = min(before, offset) - bounds.height, hi = max(before, offset) + 2 * bounds.height
        let near = Set(tops.indices.filter { tops[$0] + heights[$0] > lo && tops[$0] < hi })
        let scale = window?.backingScaleFactor ?? 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, l) in shown where !near.contains(i) {
            l.removeFromSuperlayer()
            shown[i] = nil
        }
        for i in near where shown[i] == nil {
            let l = CATextLayer()
            l.string = s.lines[i].text.isEmpty ? "\u{266A}" : s.lines[i].text
            l.font = Self.font
            l.fontSize = Self.font.pointSize
            l.isWrapped = true
            l.contentsScale = scale
            l.anchorPoint = CGPoint(x: 0, y: 0.5)
            l.bounds = CGRect(x: 0, y: 0, width: width, height: heights[i])
            // Upward y: the content layer's origin is the top of the first line's padding.
            l.position = CGPoint(x: 0, y: -(tops[i] + heights[i] / 2))
            style(l, on: i == s.current, s)
            content.addSublayer(l)
            shown[i] = l
        }
        CATransaction.commit()

        // Explicit animations: only the container and the two lines that
        // change state move, everything else is set still.
        let glide: CFTimeInterval? = animated && !s.reduced ? NMotion.lyricSecs : nil
        let fade: CFTimeInterval? = animated ? (s.reduced ? NMotion.fadeSecs : NMotion.lyricSecs) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        Self.set(content, "position", CGPoint(x: 0, y: bounds.height + offset), over: glide)
        for (i, l) in shown {
            let on = i == s.current, changed = i == previous || i == s.current
            Self.set(l, "transform", on ? CATransform3DIdentity : Self.dim, over: changed ? glide : nil)
            Self.set(l, "foregroundColor", Self.color(i, s), over: changed ? fade : nil)
        }
        CATransaction.commit()
        previous = s.current
        fillWords(s)
    }

    /// Sets `key`, gliding from where it is on screen over `secs` when given.
    private static func set(_ l: CALayer, _ key: String, _ value: Any, over secs: CFTimeInterval?) {
        let from = l.presentation()?.value(forKeyPath: key) ?? l.value(forKeyPath: key)
        l.setValue(value, forKeyPath: key)
        guard let secs else { return }
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = value
        a.duration = secs
        a.timingFunction = NMotion.lyricCurve
        l.add(a, forKey: key)
    }

    private static let dim = CATransform3DMakeScale(SyncedLyrics.dimScale, SyncedLyrics.dimScale, 1)

    private func style(_ l: CATextLayer, on: Bool, _ s: Spec) {
        l.transform = on ? CATransform3DIdentity : Self.dim
        l.foregroundColor = on ? s.on : s.off
    }

    /// A current line with word stamps is drawn whole by `WordFillLayer`
    /// (grey and the sung copy from one TextKit layout), so its own text goes clear.
    private static func color(_ i: Int, _ s: Spec) -> CGColor {
        // A ♪ line (the intro's too) is lit like any current line, so the glide
        // to the first line looks the same as from a gap's ♪ (grey looked off).
        guard i == s.current else { return s.off }
        return s.lines[i].words.isEmpty ? s.on : .clear
    }

    /// The current line's word-by-word fill, over its text, when it has word stamps.
    private func fillWords(_ s: Spec) {
        guard let i = s.current, !s.lines[i].words.isEmpty, let l = shown[i] else {
            words.removeFromSuperlayer()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if words.superlayer !== l { l.addSublayer(words) }
        words.frame = l.bounds
        words.contentsScale = l.contentsScale
        CATransaction.commit()
        words.configure(
            text: s.lines[i].text, words: s.lines[i].words.map(\.text),
            spans: LyricsText.wordSpans(s.lines[i].words, nextAtMs: i + 1 < s.lines.count ? s.lines[i + 1].atMs : nil),
            media: s.media, nowMs: s.nowMs, stepped: s.reduced, base: s.off, fill: s.fill)
    }
}

/// The line being sung: grey like the other lines, each word turning to the
/// accent, a little heavier, as it is sung. Both copies come from one TextKit
/// layout, so they line up. The sweep is one Core Animation animation per word
/// (a bar under a mask), started again only when the position or play state
/// changes; paused it stands still. Reduce Motion: each word fades in
/// (`NMotion.fadeSecs`) at its start.
final class WordFillLayer: CALayer {
    let baseLayer = CALayer()
    let fillLayer = CALayer()
    let maskLayer = CALayer()
    private var anchor: [AnyHashable]?

    static let font = NSFont.systemFont(ofSize: NType.lyric.size, weight: .semibold)

    override init() {
        super.init()
        fillLayer.mask = maskLayer
        addSublayer(baseLayer)
        addSublayer(fillLayer)
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { nil }

    /// The text laid out at `width`, as AppKit wraps it.
    /// The storage is returned too: a layout manager holds its storage weakly,
    /// and once it was freed the line drew nothing (seen in the bench, Dec 2026).
    static func layout(_ text: String, width: CGFloat) -> (manager: NSLayoutManager, height: CGFloat, storage: NSTextStorage) {
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return (manager, ceil(manager.usedRect(for: container).height), storage)
    }

    func configure(
        text: String, words: [String], spans: [(start: Int, end: Int)], media: MediaView, nowMs: Int,
        stepped: Bool, base: CGColor, fill: CGColor
    ) {
        let key: [AnyHashable] = [
            text, bounds.width, bounds.height, media.positionMs, media.positionAtMs, media.playing, stepped, fill, base,
        ]
        if key == anchor || bounds.width <= 0 { return }
        anchor = key
        let (manager, _, storage) = Self.layout(text, width: bounds.width)
        let size = bounds.size
        let image = { (color: CGColor, stroke: CGFloat) in
            NSImage(size: size, flipped: true) { _ in
                let all = NSRange(location: 0, length: storage.length)
                storage.addAttribute(.foregroundColor, value: NSColor(cgColor: color) ?? .white, range: all)
                // Weight by stroke, not a bolder font: a stroke leaves the advances alone, a heavier font would not line up.
                storage.addAttribute(.strokeWidth, value: stroke, range: all)
                manager.drawGlyphs(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs), at: .zero)
                return true
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [baseLayer, fillLayer, maskLayer] { l.frame = bounds }
        // Drawn now into a bitmap, not left to a lazy NSImage handler.
        let scale = max(contentsScale, 1)
        func bitmap(_ c: CGColor, _ stroke: CGFloat) -> CGImage? {
            var r = CGRect(origin: .zero, size: size)
            return image(c, stroke).cgImage(forProposedRect: &r, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
        }
        baseLayer.contents = bitmap(base, 0)
        fillLayer.contents = bitmap(fill, NType.lyricSungStroke)
        maskLayer.sublayers = nil
        let pos = LyricsText.position(media, nowMs: nowMs)
        let fills = LyricsText.wordFill(spans, posMs: pos)
        let now = maskLayer.convertTime(CACurrentMediaTime(), from: nil)
        var at = 0
        for (i, word) in words.enumerated() {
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
                // TextKit's rects run downward; this layer's y runs up.
                bar.position = CGPoint(x: rect.minX, y: size.height - rect.midY)
                let started = fills[i] > 0
                if stepped {
                    bar.opacity = started ? 1 : 0
                } else {
                    bar.transform = CATransform3DMakeScale(CGFloat(max(fills[i], 0.0001)), 1, 1)
                }
                if media.playing, fills[i] < 1, !(stepped && started) {
                    let span = spans[i]
                    let anim = CABasicAnimation(keyPath: stepped ? "opacity" : "transform.scale.x")
                    anim.fromValue = stepped ? 0 : 0.0001
                    anim.toValue = 1
                    anim.beginTime = now + Double(span.start - pos) / 1000
                    anim.duration = stepped ? NMotion.fadeSecs : Double(max(1, span.end - span.start)) / 1000
                    anim.fillMode = .both
                    anim.isRemovedOnCompletion = false
                    bar.add(anim, forKey: "fill")
                }
                self.maskLayer.addSublayer(bar)
            }
        }
        CATransaction.commit()
    }
}
