import AppKit
import Carbon.HIToolbox
import Combine

/// Which LiteNotch hot key a Carbon event is for: both are registered on
/// the app's target, so each handler answers only its own.
enum HotKeyID {
    /// "LNCV": LiteNotch clipboard view (the first one; kept for both).
    static let signature = OSType(0x4C4E_4356)
    static let clipboard: UInt32 = 1
    static let panel: UInt32 = 2

    static func of(_ event: EventRef?) -> UInt32? {
        guard let event else { return nil }
        var id = EventHotKeyID()
        let ok = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id)
        return ok == noErr && id.signature == signature ? id.id : nil
    }
}

/// `general.panel_shortcut`: the chosen keys (⌃⌥N by default) open the
/// panel on the built-in (or main) display, or close it. No permission.
public final class PanelHotKeyController {
    private weak var model: AppModel?
    private var cancellables: Set<AnyCancellable> = []
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    public init(model: AppModel) { self.model = model }

    deinit { stop() }

    public func start() {
        guard cancellables.isEmpty, let model else { return }
        model.$view
            .map { v -> String? in
                guard let g = v?.settings.general, g.panelShortcut else { return nil }
                return g.panelShortcutKey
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

    /// The first panel is the built-in (or main) display's, where the notch
    /// shows by default; with `all_screens` the others stay as they are.
    static func toggle(_ panels: [PanelState]) {
        guard let p = panels.first else { return }
        if p.expanded { p.close() } else { p.open() }
    }

    func toggle() { if let model { Self.toggle(model.panels) } }

    private func register(_ key: ShortcutKey) {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let ctx, HotKeyID.of(event) == HotKeyID.panel else { return OSStatus(eventNotHandledErr) }
                let me = Unmanaged<PanelHotKeyController>.fromOpaque(ctx).takeUnretainedValue()
                DispatchQueue.main.async { me.toggle() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let id = EventHotKeyID(signature: HotKeyID.signature, id: HotKeyID.panel)
        RegisterEventHotKey(key.keyCode, key.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}
