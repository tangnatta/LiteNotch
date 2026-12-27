import AppKit
import SwiftUI

/// The two desktops of the social preview, drawn by macOS itself: the app's live
/// view, with real Liquid Glass, in a window past the edge of every display,
/// which the window server still composites and this process may capture.
enum CardShots {
    struct Desktop: View {
        let wall: NSImage
        let menuHeight: CGFloat
        let menus: [String]
        let size: CGSize
        let notch: AnyView
        var body: some View {
            ZStack(alignment: .top) {
                Image(nsImage: wall).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height, alignment: .top).clipped()
                HStack(spacing: 20) {
                    Image(systemName: "apple.logo").font(.system(size: 14))
                    ForEach(menus, id: \.self) { Text(verbatim: $0).fontWeight($0 == menus[0] ? .bold : .regular) }
                    Spacer()
                    Text(verbatim: "Thu 24 Dec  9:41")
                }
                .font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 18).frame(height: menuHeight)
                notch
            }
            .frame(width: size.width, height: size.height, alignment: .top)
        }
    }

    @MainActor static func render(wall: String, media: ViewModel, out: String, now: Int) throws {
        guard let wall = NSImage(contentsOfFile: wall), GlassSupport.available else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "needs the wallpaper and macOS 26"])
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        for (name, size, open) in [("mac", CGSize(width: 688, height: 447), false), ("monitor", CGSize(width: 800, height: 450), true)] {
            var vm = media
            vm.settings.appearance.material = .glass
            vm.settings.appearance.notchStyle = open ? .island : .attached
            let model = AppModel(bridge: MockBridge())
            if open {
                model.primary.notch = NotchGeometry.fallbackSize; model.primary.hasNotch = false; model.primary.menuBarHeight = 24
            }
            model.setForSnapshot(vm, expanded: open, tab: .home)
            let desktop = Desktop(
                wall: wall, menuHeight: open ? 24 : 32,
                menus: ["Finder", "File", "Edit"] + (open ? ["View", "Go", "Window", "Help"] : []),
                size: size, notch: AnyView(VideoAssets.root(model, vm, now: now, h: 320, snapshot: true)))
            let x = (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 4000
            let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            win.appearance = NSAppearance(named: .darkAqua); win.ignoresMouseEvents = true
            win.contentView = NSHostingView(rootView: desktop)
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
