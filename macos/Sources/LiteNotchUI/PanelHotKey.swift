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

/// One Carbon hot key that follows a setting, registered while the setting
/// names keys.
final class HotKey {
    private let id: UInt32
    private var cancellable: AnyCancellable?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pressed: () -> Void = {}

    init(id: UInt32) { self.id = id }

    deinit { stop() }

    /// `keys` is the shortcut's text, nil while off; `changed` runs as the
    /// old keys are dropped.
    func start(
        _ model: AppModel, keys: @escaping (Settings) -> String?, changed: @escaping () -> Void = {},
        pressed: @escaping () -> Void
    ) {
        guard cancellable == nil else { return }
        self.pressed = pressed
        cancellable = model.$view
            .map { v in v.flatMap { keys($0.settings) } }
            .removeDuplicates()
            .sink { [weak self] key in
                changed()
                self?.unregister()
                if let key, let parsed = ShortcutKey(key) { self?.register(parsed) }
            }
    }

    func stop() {
        cancellable = nil
        unregister()
    }

    private func register(_ key: ShortcutKey) {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let ctx else { return OSStatus(eventNotHandledErr) }
                let me = Unmanaged<HotKey>.fromOpaque(ctx).takeUnretainedValue()
                guard HotKeyID.of(event) == me.id else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { me.pressed() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let hotKeyID = EventHotKeyID(signature: HotKeyID.signature, id: id)
        RegisterEventHotKey(key.keyCode, key.carbonModifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

/// `general.panel_shortcut`: the chosen keys (⌃⌥N by default) open the
/// panel on the built-in (or main) display, or close it. No permission.
public final class PanelHotKeyController {
    private weak var model: AppModel?
    private let hotKey = HotKey(id: HotKeyID.panel)

    public init(model: AppModel) { self.model = model }

    public func start() {
        guard let model else { return }
        hotKey.start(model, keys: { $0.general.panelShortcut ? $0.general.panelShortcutKey : nil }) { [weak self] in
            self?.toggle()
        }
    }

    public func stop() { hotKey.stop() }

    /// An open panel closes; otherwise the one on the display under the
    /// pointer opens (`target`), else the built-in (or main) display's.
    static func toggle(_ panels: [PanelState], target: PanelState? = nil) {
        let open = panels.filter(\.expanded)
        if !open.isEmpty { return open.forEach { $0.close() } }
        (target ?? panels.first)?.openByKeys()
    }

    func toggle() { if let model { Self.toggle(model.panels, target: model.panelUnderPointer?()) } }
}
