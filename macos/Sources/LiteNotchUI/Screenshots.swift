import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// The screenshot shelf (persona review, Dec 2026: three of five wanted it;
// one asked for a way that needs no dragging, so it also copies on a
// click). While `clipboard.screenshots` is on, the folder screenshots go to
// is watched by the kernel (a vnode source, no polling); the newest file
// from the last 10 minutes sits at the top of the Clipboard tab.

public enum ScreenshotText {
    /// Shown this long after it was taken.
    public static let keepSecs: TimeInterval = 600

    /// Where macOS saves screenshots: its own setting, else the Desktop.
    public static func folder(
        setting: String? = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        guard let s = setting, !s.isEmpty else { return home.appendingPathComponent("Desktop") }
        return URL(fileURLWithPath: (s as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Anyone can drop a file in the folder under a screenshot's name or
    /// mark, so a picture above this size is left alone.
    public static let maxImageBytes = 50_000_000
    /// The picture formats `screencapture` writes, and their type.
    static let imageTypes: [String: UTType] = ["png": .png, "jpg": .jpeg, "jpeg": .jpeg, "heic": .heic, "tiff": .tiff]

    /// A picture small enough to read; a link counts as what it points to.
    /// Recordings are never decoded, so have no cap.
    static func isSmallEnough(_ url: URL) -> Bool {
        let size = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize
        return url.pathExtension.lowercased() == "mov" || (size ?? 0) <= maxImageBytes
    }

    /// A screenshot or screen recording by its name (any language puts a
    /// date in it; English and the old name are checked, then the type).
    public static func isScreenshot(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { return false }
        let ext = url.pathExtension.lowercased()
        guard imageTypes[ext] != nil || ext == "mov", isSmallEnough(url) else { return false }
        return name.hasPrefix("Screenshot") || name.hasPrefix("Screen Shot") || name.hasPrefix("Screen Recording")
            || isMarked(url)
    }

    /// macOS marks its own captures, in every language, with these attributes.
    static let marks = ["com.apple.metadata:kMDItemIsScreenCapture", "com.apple.metadata:kMDItemIsScreenRecording"]

    static func isMarked(_ url: URL) -> Bool {
        marks.contains { getxattr(url.path, $0, nil, 0, 0, XATTR_NOFOLLOW) >= 0 }
    }

    /// The newest screenshot in `files` taken within `keepSecs` of `now`.
    public static func newest(_ files: [(url: URL, created: Date)], now: Date) -> URL? {
        files.filter { isScreenshot($0.url) && now.timeIntervalSince($0.created) < keepSecs }
            .max { $0.created < $1.created }?.url
    }
}

@MainActor
public final class ScreenshotWatcher: ObservableObject {
    @Published public private(set) var latest: URL?
    /// A small picture of `latest`, made once when it changes (never in a `body`).
    @Published public private(set) var thumbnail: NSImage?
    private var source: DispatchSourceFileSystemObject?
    private var folder: URL?

    public nonisolated(unsafe) private(set) var isOn = false

    public init() {}

    /// Starts or stops with the setting; reading the folder only while on.
    public func set(on: Bool, folder: URL = ScreenshotText.folder()) {
        isOn = on
        guard on else {
            source?.cancel()
            source = nil
            latest = nil
            thumbnail = nil
            return
        }
        guard source == nil || self.folder != folder else { return }
        source?.cancel()
        self.folder = folder
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
        scan()
    }

    public func scan(now: Date = Date()) {
        guard let folder else { return }
        let keys: [URLResourceKey] = [.creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        let files = urls.compactMap { u in
            (try? u.resourceValues(forKeys: Set(keys)).creationDate).map { (url: u, created: $0) }
        }
        let next = ScreenshotText.newest(files, now: now)
        if next != latest {
            latest = next
            thumbnail = next.flatMap { Self.thumbnail(of: $0) }
        }
    }

    /// The tab appeared: the 10 minutes may have passed and the folder setting
    /// may have changed since the last notice.
    public func refresh() {
        guard isOn else { return }
        set(on: true)
        scan()
    }

    /// A downsampled picture (80 px), not the whole Retina file.
    static func thumbnail(of url: URL) -> NSImage? {
        // ImageIO goes by content, not name: decode only the screenshot formats.
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            let type = CGImageSourceGetType(src),
            ScreenshotText.imageTypes.values.contains(where: { $0.identifier == type as String }),
            let cg = CGImageSourceCreateThumbnailAtIndex(
                src, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 80,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }

    /// Puts the file (and, for a picture, its bytes, not decoded here) on the pasteboard.
    public static func copy(_ url: URL, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if let type = ScreenshotText.imageTypes[url.pathExtension.lowercased()], ScreenshotText.isSmallEnough(url),
            let data = try? Data(contentsOf: url)
        {
            item.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
        }
        pasteboard.writeObjects([item])
    }
}

/// The newest screenshot: a thumbnail to drag out, Copy and Show.
struct ScreenshotShelf: View {
    @ObservedObject var watcher: ScreenshotWatcher
    @State private var copied = false

    var body: some View {
        if let url = watcher.latest {
            HStack(spacing: NSpace.m) {
                Group {
                    if let image = watcher.thumbnail {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "video").glyph(NGlyph.regular, .regular).foregroundStyle(NT.text2)
                    }
                }
                .frame(width: NGlyph.large * 2, height: NGlyph.large * 1.25)
                .clipShape(RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous))
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .help("Drag it into another app")
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "Latest screenshot").nfont(.bodyMedium).foregroundStyle(NT.text1)
                    VText(url.lastPathComponent).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: NSpace.m)
                TextPill(title: copied ? "Copied" : "Copy", height: NControl.small) {
                    ScreenshotWatcher.copy(url)
                    copied = true
                }
                TextPill(title: "Show", height: NControl.small) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            .onChange(of: url) { copied = false }
            .accessibilityElement(children: .contain)
        }
    }
}
