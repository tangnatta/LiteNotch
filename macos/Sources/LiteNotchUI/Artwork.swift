import AppKit
import SwiftUI

/// The current track's artwork, downsampled off the main thread. One entry
/// is enough: only one thing plays at a time, and the path changes whenever
/// the art does.
enum ArtworkCache {
    /// Longest side kept in memory; the largest place it is drawn is 150 pt.
    static let pixels = 300

    @MainActor private static var path: String?
    @MainActor private static var image: NSImage?

    @MainActor static func cached(_ path: String?) -> NSImage? {
        guard let path, path == self.path else { return nil }
        return image
    }

    /// Decodes `path` at `pixels` on a background thread. Files over
    /// `Thumbnails.maxSourceSide` pixels on a side are refused unread.
    static func load(_ path: String?) async -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        if let hit = await cached(path) { return hit }
        let cg = await Task.detached(priority: .utility) {
            Thumbnails.downsample(path, px: pixels, maxSourceSide: Thumbnails.maxSourceSide)
        }.value
        let img = cg.map { NSImage(cgImage: $0, size: .zero) }
        await MainActor.run {
            self.path = path
            image = img
        }
        return img
    }

    /// Snapshots only: the same decode, on the calling thread.
    @MainActor static func loadNow(_ path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        return Thumbnails.downsample(path, px: pixels, maxSourceSide: Thumbnails.maxSourceSide)
            .map { NSImage(cgImage: $0, size: .zero) }
    }
}

/// Album art, or a quiet gradient with a note when there is none.
struct ArtworkView: View {
    let path: String?
    let size: CGFloat
    let radius: CGFloat
    var dimmed = false
    @Environment(\.isSnapshot) private var snapshot
    @State private var loaded: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let image = snapshot ? ArtworkCache.loadNow(path) : (loaded ?? ArtworkCache.cached(path))
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [
                            NT.text1.opacity(dimmed ? 0.10 : 0.20),
                            NT.text1.opacity(dimmed ? 0.04 : 0.07),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.40, weight: .semibold))
                        .foregroundStyle(dimmed ? NT.text3 : NT.text2)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(NT.hairline, lineWidth: size >= 40 ? 1 : 0.5))
        .task(id: path) {
            guard !snapshot else { return }
            loaded = await ArtworkCache.load(path)
        }
        .accessibilityHidden(true)
    }
}

/// Track progress, extrapolated once a second while playing. The view model
/// only carries the position at one instant.
struct MediaProgress: View {
    let media: MediaView
    var showTimes = true
    var showBar = true
    var height: CGFloat = 4
    /// Set where a click or the end of a drag on the bar may move the track.
    var seek: ((Double) -> Void)? = nil

    var body: some View {
        if media.durationMs != nil, media.positionMs != nil {
            if media.playing {
                EverySecond { now in bar(now: now) }
            } else {
                bar(now: media.positionAtMs)
            }
        }
    }

    private func bar(now: Int) -> some View {
        let pos = Format.mediaPosition(media, nowMs: now) ?? 0
        let dur = media.durationMs ?? 0
        return VStack(spacing: 4) {
            if showBar {
                ProgressBar(value: dur > 0 ? Double(pos) / Double(dur) : 0, height: height)
                    .overlay {
                        if let seek, dur > 0 { SeekArea(posMs: pos, durationMs: dur, seek: seek) }
                    }
            }
            if showTimes {
                HStack {
                    Text(verbatim: Format.clock(ms: pos))
                    Spacer()
                    Text(verbatim: Format.clock(ms: dur))
                }
                .nfont(.caption).monospacedDigit().foregroundStyle(NT.text3)
            }
        }
    }
}

/// The invisible, taller hit area over the progress bar. One command per
/// click or drag, sent when the button lifts.
private struct SeekArea: View {
    let posMs: Int
    let durationMs: Int
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onEnded {
                        seek(Format.seekSecs(x: $0.location.x, width: g.size.width, durationMs: durationMs))
                    })
        }
        .frame(height: 14)
        .help("Click or drag to move in the track")
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Position"))
        .accessibilityValue(Text(verbatim: "\(Format.clock(ms: posMs)) of \(Format.clock(ms: durationMs))"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 10_000 : -10_000
            seek(Double(min(max(posMs + step, 0), durationMs)) / 1000)
        }
    }
}

/// Playing or paused, and where, for a player that takes no controls.
struct MediaStateLine: View {
    let media: MediaView

    var body: some View {
        HStack(spacing: NSpace.s) {
            Image(systemName: media.playing ? "play.fill" : "pause.fill")
                .glyph(NGlyph.tiny, .bold).foregroundStyle(NT.text3)
            VText(media.playing ? "Playing in \(media.app)" : "Paused in \(media.app)")
                .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        }
    }
}

/// Previous / play-pause / next.
struct MediaControls: View {
    let media: MediaView
    /// Diameter of the play button; the side buttons scale with it.
    var size: CGFloat = 30
    var spacing: CGFloat = 4
    let send: (ShellCommand) -> Void

    var body: some View {
        HStack(spacing: spacing) {
            IconButton(
                symbol: "backward.fill", label: "Previous", size: size * 0.42, tint: NT.text1,
                frame: size
            ) { send(.media(.previous)) }
            Button {
                send(.media(.playPause))
            } label: {
                Image(systemName: media.playing ? "pause.fill" : "play.fill")
                    .glyph(size * 0.42, .bold).foregroundStyle(NT.panel)
                    .frame(width: size, height: size)
                    .background(NT.text1, in: Circle())
                    .contentShape(Circle())
                    .controlHover(Circle())
            }
            .buttonStyle(.plain)
            .help(media.playing ? "Pause" : "Play")
            .accessibilityLabel(Text(verbatim: media.playing ? "Pause" : "Play"))
            IconButton(
                symbol: "forward.fill", label: "Next", size: size * 0.42, tint: NT.text1,
                frame: size
            ) { send(.media(.next)) }
        }
    }
}

// MARK: - Progress ring

/// The closed notch's artwork. With the progress ring on and a track length
/// known, the artwork sits inside a ring that fills as the song plays. The
/// ring takes its space from the artwork, not from the layout: the whole
/// thing is `size` wide, so nothing around it moves.
struct ClosedArtwork: View {
    let path: String?
    let size: CGFloat
    /// Island: round. Attached: a rounded square.
    let round: Bool
    var media: MediaView?

    /// Ring line and the gap between it and the artwork.
    static let line: CGFloat = 1.5
    static let gap: CGFloat = 1
    static var inset: CGFloat { line + gap }

    var body: some View {
        if let media, media.durationMs != nil, media.positionMs != nil {
            let art = size - 2 * Self.inset
            let artRadius = round ? art / 2 : art / 4
            ZStack {
                ProgressRing(media: media, radius: artRadius + Self.inset, line: Self.line)
                    .frame(width: size, height: size)
                ArtworkView(path: path, size: art, radius: artRadius)
            }
            .frame(width: size, height: size)
        } else {
            ArtworkView(path: path, size: size, radius: round ? size / 2 : size / 4)
        }
    }
}

/// A rounded square (a circle when `radius` is half the side) drawn from the
/// top, clockwise, so `trim` fills it the way a progress ring does.
struct RingShape: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, min(rect.width, rect.height) / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        p.addArc(
            tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        p.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        p.addArc(
            tangent1End: CGPoint(x: rect.minX, y: rect.minY),
            tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

/// How far through the track, 0...1, at `nowMs`.
func mediaFraction(_ media: MediaView, nowMs: Int) -> Double {
    guard let dur = media.durationMs, dur > 0,
        let pos = Format.mediaPosition(media, nowMs: nowMs)
    else { return 0 }
    return min(1, max(0, Double(pos) / Double(dur)))
}

/// The ring itself. Like the equaliser bars it moves by a Core Animation
/// the window server runs (one animation from where the song is to its end),
/// never a SwiftUI animation or a timer: those would re-render the notch.
struct ProgressRing: View {
    let media: MediaView
    /// Outer corner radius of the ring.
    let radius: CGFloat
    let line: CGFloat
    @ObservedObject private var motion = ReduceMotion.shared
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if snapshot {
            still(clock.ms())
        } else if motion.on {
            // Reduce Motion: a still ring, redrawn now and then to stay true.
            EverySecond(interval: 5) { still($0) }
        } else {
            ProgressRingLayer(
                media: media, nowMs: clock.ms(), radius: radius, line: line,
                fill: NSColor(NT.accentText).resolved(dark: scheme == .dark),
                track: NSColor(NT.text1).resolved(dark: scheme == .dark).copy(alpha: 0.2) ?? .clear)
        }
    }

    private func still(_ now: Int) -> some View {
        ZStack {
            RingShape(radius: radius - line / 2).stroke(NT.text1.opacity(NT.ringTrack), lineWidth: line)
            RingShape(radius: radius - line / 2)
                .trim(from: 0, to: mediaFraction(media, nowMs: now))
                .stroke(NT.accentText, lineWidth: line)
        }
        .padding(line / 2)
    }
}

private struct ProgressRingLayer: NSViewRepresentable {
    let media: MediaView
    let nowMs: Int
    let radius: CGFloat
    let line: CGFloat
    let fill: CGColor
    let track: CGColor

    func makeNSView(context: Context) -> ProgressRingNSView { ProgressRingNSView(frame: .zero) }

    func updateNSView(_ view: ProgressRingNSView, context: Context) {
        view.configure(media: media, nowMs: nowMs, radius: radius, line: line, fill: fill, track: track)
    }
}

final class ProgressRingNSView: NSView {
    private let trackLayer = CAShapeLayer()
    let fillLayer = CAShapeLayer()
    private var radius: CGFloat = 0
    private var line: CGFloat = 0
    /// What the running animation was made from. SwiftUI calls `configure`
    /// on every redraw of the notch; only a new position, play state or
    /// track length starts the animation again.
    private var anchor: [Int]?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [trackLayer, fillLayer] {
            l.fillColor = nil
            l.lineCap = .butt
            layer?.addSublayer(l)
        }
        fillLayer.strokeEnd = 0
    }

    required init?(coder: NSCoder) { nil }

    /// Clicks go through to the notch, which opens on a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(media: MediaView, nowMs: Int, radius: CGFloat, line: CGFloat, fill: CGColor, track: CGColor) {
        let start = mediaFraction(media, nowMs: nowMs)
        let left = Double(media.durationMs ?? 0) * (1 - start) / 1000
        configure(
            key: [media.positionMs ?? -1, media.positionAtMs, media.durationMs ?? -1, media.playing ? 1 : 0],
            from: start, to: 1, seconds: media.playing ? left : 0,
            radius: radius, line: line, fill: fill, track: track)
    }

    /// The countdown drawn last: its level then, and when it ends.
    private var drained: (level: Double, atMs: Int, endsAtMs: Int)?

    /// Drains to empty at `endsAtMs`. A later expiry slows the drain from
    /// where it is; the ring never refills.
    func countDown(
        endsAtMs: Int, totalSecs: Int, nowMs: Int, radius: CGFloat, line: CGFloat, fill: CGColor, track: CGColor
    ) {
        let key = [endsAtMs, totalSecs]
        var from = countdownFraction(endsAtMs: endsAtMs, totalSecs: totalSecs, nowMs: nowMs)
        if key != anchor {
            if let d = drained {
                let left = Double(max(0, d.endsAtMs - nowMs)) / Double(max(1, d.endsAtMs - d.atMs))
                from = min(from, d.level * left)
            }
            drained = (from, nowMs, endsAtMs)
        }
        configure(
            key: key, from: from, to: 0, seconds: Double(endsAtMs - nowMs) / 1000,
            radius: radius, line: line, fill: fill, track: track)
    }

    /// Fills (or drains) the ring from `from` to `to` over `seconds`, once
    /// per `key`; under 0.05 s it stands still at `from`.
    func configure(
        key: [Int], from start: Double, to end: Double, seconds: Double,
        radius: CGFloat, line: CGFloat, fill: CGColor, track: CGColor
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        fillLayer.strokeColor = fill
        trackLayer.strokeColor = track
        if radius != self.radius || line != self.line {
            self.radius = radius
            self.line = line
            needsLayout = true
        }
        guard key != anchor else { return }
        anchor = key

        fillLayer.removeAnimation(forKey: "progress")
        if seconds > 0.05 {
            fillLayer.strokeEnd = end
            let a = CABasicAnimation(keyPath: "strokeEnd")
            a.fromValue = start
            a.toValue = end
            a.duration = seconds
            a.timingFunction = CAMediaTimingFunction(name: .linear)
            fillLayer.add(a, forKey: "progress")
        } else {
            fillLayer.strokeEnd = start
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The line is centred on the path, so the path sits half a line in.
        let rect = bounds.insetBy(dx: line / 2, dy: line / 2)
        let shape = RingShape(radius: radius - line / 2).path(in: rect)
        // The layer's y axis points up; the shape was drawn with it down.
        var flip = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -bounds.height)
        let cg = shape.cgPath.copy(using: &flip)
        for l in [trackLayer, fillLayer] {
            l.frame = bounds
            l.lineWidth = line
            l.path = cg
        }
        CATransaction.commit()
    }
}

// MARK: - Approval countdown ring

/// The approval's dot, with `agent.approval_ring` wearing a ring that drains
/// to the request's expiry. With the ring the dot takes the ring's frame.
struct ApprovalDot: View {
    let size: CGFloat
    let color: Color
    /// Nil draws the dot alone.
    var countdown: (endsAtMs: Int, totalSecs: Int)?

    static let ring: CGFloat = 15
    static let line: CGFloat = 1.5

    var body: some View {
        let frame = countdown == nil ? size : Self.ring
        Circle().fill(color).frame(width: size, height: size)
            .frame(width: frame, height: frame)
            .overlay {
                if let countdown {
                    CountdownRing(endsAtMs: countdown.endsAtMs, totalSecs: countdown.totalSecs, color: color)
                        .frame(width: Self.ring, height: Self.ring)
                }
            }
    }
}

/// The part of the wait still left, 0...1.
func countdownFraction(endsAtMs: Int, totalSecs: Int, nowMs: Int) -> Double {
    guard totalSecs > 0 else { return 0 }
    return min(1, max(0, Double(endsAtMs - nowMs) / Double(totalSecs * 1000)))
}

/// Core Animation like `ProgressRing`, started again only when the expiry
/// changes.
private struct CountdownRing: View {
    let endsAtMs: Int
    let totalSecs: Int
    let color: Color
    @Environment(\.isSnapshot) private var snapshot
    @Environment(\.clock) private var clock
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let now = clock.ms()
        if snapshot {
            ZStack {
                Circle().stroke(NT.text1.opacity(NT.ringTrack), lineWidth: ApprovalDot.line)
                Circle().trim(from: 0, to: countdownFraction(endsAtMs: endsAtMs, totalSecs: totalSecs, nowMs: now))
                    .stroke(color, lineWidth: ApprovalDot.line)
                    .rotationEffect(.degrees(-90))
            }
            .padding(ApprovalDot.line / 2)
        } else {
            CountdownRingLayer(
                endsAtMs: endsAtMs, totalSecs: totalSecs, nowMs: now,
                fill: NSColor(color).resolved(dark: scheme == .dark),
                track: NSColor(NT.text1).resolved(dark: scheme == .dark).copy(alpha: 0.2) ?? .clear)
        }
    }
}

private struct CountdownRingLayer: NSViewRepresentable {
    let endsAtMs: Int
    let totalSecs: Int
    let nowMs: Int
    let fill: CGColor
    let track: CGColor

    func makeNSView(context: Context) -> ProgressRingNSView { ProgressRingNSView(frame: .zero) }

    func updateNSView(_ view: ProgressRingNSView, context: Context) {
        view.countDown(
            endsAtMs: endsAtMs, totalSecs: totalSecs, nowMs: nowMs,
            radius: ApprovalDot.ring / 2, line: ApprovalDot.line, fill: fill, track: track)
    }
}
