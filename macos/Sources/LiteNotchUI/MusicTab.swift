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
            ArtworkView(path: media.artworkPath, size: 72, radius: NT.radiusContainer)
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
            TimelineView(ChangeSchedule(timesMs: snapshot ? [] : LyricsText.changeTimes(l.lines, media: media))) { ctx in
                SyncedLyrics(
                    lines: l.lines,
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
    let current: Int?
    @Environment(\.isSnapshot) private var snapshot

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

    private func line(_ i: Int) -> some View {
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
