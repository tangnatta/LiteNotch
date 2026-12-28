import AppKit
import SwiftUI

/// The MacBook desktops of the social preview, drawn by macOS itself: the app's live
/// view, with real Liquid Glass, in a window past the edge of every display,
/// which the window server still composites and this process may capture.
/// One shows the panel open, hanging from the notch; the other the notch closed,
/// which the card shows enlarged beside it.
enum CardShots {
    static let size = CGSize(width: 800, height: 500)

    struct Desktop: View {
        let wall: NSImage
        let notchSize: CGSize
        /// Off under the open panel, which covers most of the menu bar and left half-words.
        let menus: Bool
        let notch: AnyView
        var body: some View {
            ZStack(alignment: .top) {
                Image(nsImage: wall).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: CardShots.size.width, height: CardShots.size.height, alignment: .top).clipped()
                if menus {
                    HStack(spacing: 20) {
                        Image(systemName: "apple.logo").font(.system(size: 14))
                        ForEach(["Finder", "File", "Edit"], id: \.self) {
                            Text(verbatim: $0).fontWeight($0 == "Finder" ? .bold : .regular)
                        }
                        Spacer()
                        Text(verbatim: "Thu 24 Dec  9:41")
                    }
                    .font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 18).frame(height: notchSize.height)
                }
                notch
                // The camera housing, as on the real MacBook: over everything.
                UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9, style: .continuous)
                    .fill(Color.black).frame(width: notchSize.width, height: notchSize.height)
            }
            .frame(width: CardShots.size.width, height: CardShots.size.height, alignment: .top)
        }
    }

    @MainActor static func render(wall: String, media: ViewModel, out: String, now: Int) throws {
        guard let wall = NSImage(contentsOfFile: wall), GlassSupport.available else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "needs the wallpaper and macOS 26"])
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        for (name, open) in [("open", true), ("closed", false)] {
            var vm = media
            vm.settings.appearance.material = .glass
            vm.settings.appearance.notchStyle = .attached
            vm.settings.appearance.theme = .dark
            let model = AppModel(bridge: MockBridge())
            model.setForSnapshot(vm, expanded: open, tab: .home)
            let desktop = Desktop(
                wall: wall, notchSize: model.primary.notch, menus: !open,
                notch: AnyView(VideoAssets.root(model, vm, now: now, h: 320, snapshot: true)))
            // The panel's glass reads the window's appearance, not SwiftUI's colorScheme.
            let win = WindowShot.window(desktop, size: size, theme: vm.settings.appearance.theme)
            let x = (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 4000
            win.setFrameOrigin(CGPoint(x: x, y: 0)); win.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            // Gone from the SDK headers, still the one call that captures our own window at once.
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                let shot = unsafeBitCast(sym, to: Capture.self)(.null, 1 << 3, UInt32(win.windowNumber), 1 | 1 << 3)?.takeRetainedValue(),
                shot.width == Int(size.width) * 2,
                let png = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:])
            else {
                throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "macOS gave no 2x picture of the window"])
            }
            try png.write(to: URL(fileURLWithPath: "\(out)/card-\(name).png"))
            win.orderOut(nil)
        }
    }
}
