import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// The chosen shortcut (⇧⌘V by default) while `clipboard.shortcut` is on: the clipboard history in a window
/// at the pointer, like Windows' Win+V. The key is a Carbon hot key, which
/// needs no permission. The window never activates LiteNotch, so the app in
/// front stays in front; picking an item copies it and, when LiteNotch has
/// the Accessibility permission, presses ⌘V in that app. Without it the
/// item is only copied.
public final class ClipboardPopupController {
    private weak var model: AppModel?
    private var cancellables: Set<AnyCancellable> = []
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private var resign: NSObjectProtocol?

    public init(model: AppModel) { self.model = model }

    deinit { stop() }

    public func start() {
        guard cancellables.isEmpty, let model else { return }
        model.$view
            .map { v -> String? in
                guard let c = v?.settings.clipboard, c.shortcut else { return nil }
                return c.shortcutKey
            }
            .removeDuplicates()
            .sink { [weak self] key in
                self?.unregister()
                if let key, let parsed = ShortcutKey(key) { self?.register(parsed) }
            }
            .store(in: &cancellables)
    }

    public func stop() {
        cancellables.removeAll()
        unregister()
    }

    private func register(_ key: ShortcutKey) {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let ctx, HotKeyID.of(event) == HotKeyID.clipboard else { return OSStatus(eventNotHandledErr) }
                let me = Unmanaged<ClipboardPopupController>.fromOpaque(ctx).takeUnretainedValue()
                DispatchQueue.main.async { me.toggle() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // "LNCV": LiteNotch clipboard view.
        let id = EventHotKeyID(signature: HotKeyID.signature, id: HotKeyID.clipboard)
        RegisterEventHotKey(
            key.keyCode, key.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    private func unregister() {
        close()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    private func toggle() {
        if panel != nil { close() } else { show() }
    }

    private func show() {
        guard let model else { return }
        let size = ClipboardPopupView.size
        let p = KeyPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.appearance = NSApp.effectiveAppearance
        p.contentView = NSHostingView(
            rootView: ClipboardPopupView(
                model: model, panel: PanelState(app: model), copied: { [weak self] in self?.copied() },
                close: { [weak self] in self?.close() }))
        p.setFrameOrigin(Self.origin(for: size, at: NSEvent.mouseLocation))
        p.makeKeyAndOrderFront(nil)
        resign = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: p, queue: .main
        ) { [weak self] _ in self?.close() }
        panel = p
    }

    private func close() {
        if let resign { NotificationCenter.default.removeObserver(resign) }
        resign = nil
        // The search is the tab's own (`clip_query`); do not leave it filtered.
        if panel != nil { model?.send(.clipQuery("")) }
        panel?.orderOut(nil)
        panel = nil
    }

    /// The tab has sent the copy already.
    private func copied() {
        close()
        guard AXIsProcessTrusted() else { return }
        // The core writes the pasteboard on its own thread; give it a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Self.pressPaste() }
    }

    private static func pressPaste() {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Top-left corner at the pointer, kept on the pointer's screen.
    static func origin(for size: CGSize, at mouse: NSPoint) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let f = screen?.visibleFrame ?? NSRect(origin: .zero, size: size)
        let x = min(max(mouse.x, f.minX), f.maxX - size.width)
        let y = min(max(mouse.y - size.height, f.minY), f.maxY - size.height)
        return NSPoint(x: x, y: y)
    }
}

/// A borderless panel that can still take the keyboard.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
