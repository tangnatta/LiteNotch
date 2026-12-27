import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Borderless, non-activating panel that floats above the menu bar.
final class NotchPanel: NSPanel {
    /// Only true while the clipboard search field wants keystrokes.
    var allowsKey = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = Self.behavior
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        titleVisibility = .hidden
    }

    /// `.transient`: macOS hides it in Mission Control (it covered the Spaces
    /// bar; `.stationary` kept it on top there). Dropping `.fullScreenAuxiliary`
    /// does not keep a non-activating panel out of full-screen apps; "Shrink
    /// in full screen" finds them with `FullScreenSpaces` instead.
    static let behavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle,
    ]

    override var canBecomeKey: Bool { allowsKey }

    /// A press on a text field or text view while the panel has no keyboard.
    var onTextPress: () -> Void = {}

    /// Fields asked for the keyboard on a tap, i.e. on mouse up, so the
    /// press of a drag-select reached a window that could not become key,
    /// no field editor started and nothing was selected. Now the keyboard is
    /// taken on the press itself, before AppKit hands it to the field.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !allowsKey, let content = contentView,
            Self.takesTyping(content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow))
        {
            allowsKey = true
            onTextPress()
        }
        if event.type == .keyDown {
            let key = navKey(event)
            if Self.takenFirst(key) { return handle(key, event) }
        }
        super.sendEvent(event)
    }

    /// Something that edits text: AppKit's text views and editable fields.
    static func takesTyping(_ view: NSView?) -> Bool {
        if let v = view as? NSTextView {
            // A search field's editor outlives its field when the page changes.
            if v.isFieldEditor, let field = v.delegate as? NSView, field.window == nil { return false }
            return v.isEditable
        }
        if let f = view as? NSTextField { return f.isEditable }
        return false
    }

    /// Escape that no field took for itself (`onExitCommand`).
    var onEscape: () -> Void = {}
    /// ⌘1…⌘9.
    var onDigit: (Int) -> Void = { _ in }

    /// ← and →, when no field took them: -1 or 1.
    var onArrow: (Int) -> Void = { _ in }

    /// By key, not character: a Thai layout types no digits there.
    static let digitKeys = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8,
        kVK_ANSI_9,
    ]

    override func cancelOperation(_ sender: Any?) {
        if allowsKey { onEscape() }
    }

    /// ↑ and ↓ outside a field: -1 or 1 along the key view loop.
    func focusStep(_ d: Int) {
        if d < 0 { selectPreviousKeyView(nil) } else { selectNextKeyView(nil) }
    }

    /// What a key does in the open panel. Pure, so it is unit-tested.
    enum NavKey: Equatable {
        case escape
        /// ← → : the previous or next tab, or request while an approval shows.
        case arrow(Int)
        /// ↑ ↓ : the previous or next control.
        case focus(Int)
        /// ⌥↑ ⌥↓ : the previous or next sub-page (`PanelState.stepSubPage`).
        case page(Int)
        /// Return: presses the focused control, as Space does.
        case press
        /// AppKit's own handling (Tab, Space, typing).
        case pass
    }

    static func navKey(
        keyCode: Int, flags: NSEvent.ModifierFlags, keyboard: Bool, inText: Bool, approval: Bool,
        keys: KeyboardConfig = .default
    ) -> NavKey {
        if keyCode == kVK_Escape { return .escape }
        let mods = flags.intersection([.command, .shift, .option, .control])
        guard keyboard, !inText else { return .pass }
        // The user's keys (Settings › Keyboard) come before the fixed ones.
        let bound: [(String, NavKey)] = [
            (keys.prevTab, .arrow(-1)), (keys.nextTab, .arrow(1)),
            (keys.prevPage, .page(-1)), (keys.nextPage, .page(1)),
        ]
        for (text, key) in bound where NavBinding(text)?.matches(keyCode: keyCode, flags: mods) == true {
            if case .page = key, approval { return .pass }
            return key
        }
        guard mods.isEmpty else { return .pass }
        switch keyCode {
        // No key answers an approval.
        case kVK_UpArrow where !approval: return .focus(-1)
        case kVK_DownArrow where !approval: return .focus(1)
        case kVK_Return where !approval, kVK_ANSI_KeypadEnter where !approval: return .press
        default: return .pass
        }
    }

    /// Tab and page keys are taken before any view sees them: a scroll view
    /// or list holding the keyboard (the Calendar tab's) ate ← → for itself.
    static func takenFirst(_ key: NavKey) -> Bool {
        switch key {
        case .arrow, .page: return true
        default: return false
        }
    }

    /// Keys no control took go to the page first (`PageKeys`): ↑ ↓ walk its
    /// list before the key view loop, Return opens its row before pressing.
    static func reachesPage(_ key: NavKey) -> Bool {
        switch key {
        // ← → too: only the Equalizer uses them; elsewhere they change tab as before.
        case .focus, .press, .pass, .arrow: return true
        default: return false
        }
    }

    /// A key for the page; true when it used it. Set by the controller.
    var onPageKey: (PageKey) -> Bool = { _ in false }

    /// The user's keys; set by the controller.
    var keys: () -> KeyboardConfig = { .default }

    /// ⌥↑ ⌥↓; set by the controller.
    var onPage: (Int) -> Void = { _ in }

    /// True while an approval is showing; set by the controller.
    var approvalShown: () -> Bool = { false }

    /// With no field focused AppKit sends Escape here, never to `cancelOperation`.
    override func keyDown(with event: NSEvent) { handle(navKey(event), event) }

    /// Routes the keys to `state`, as the app does (tests use it too).
    func attach(_ state: PanelState) {
        onEscape = { [weak state] in state?.escapePressed() }
        onDigit = { [weak state] n in state?.pickTab(number: n) }
        onArrow = { [weak state] d in state?.arrowPressed(d) }
        onPage = { [weak state] d in state?.pagePressed(d) }
        onPageKey = { [weak state] k in state?.pageKey(k) ?? false }
        keys = { [weak state] in state?.view?.settings.keyboard ?? .default }
        approvalShown = { [weak state] in !(state?.view?.agents.pending.isEmpty ?? true) }
        onTextPress = { [weak state] in state?.requestKeyboard(true) }
        // The leaving page's search field is still in the window while it
        // slides out; without this its editor took the next page's keys.
        state.endTyping = { [weak self] in
            if self?.firstResponder is NSText { self?.makeFirstResponder(nil) }
        }
    }

    /// Only a field that edits text keeps the keys; a selectable label does not.
    private func navKey(_ event: NSEvent) -> NavKey {
        Self.navKey(
            keyCode: Int(event.keyCode), flags: event.modifierFlags, keyboard: allowsKey,
            inText: Self.takesTyping(firstResponder as? NSView), approval: approvalShown(), keys: keys())
    }

    private func handle(_ key: NavKey, _ event: NSEvent) {
        if Self.reachesPage(key), allowsKey, !approvalShown(), !Self.takesTyping(firstResponder as? NSView),
            let k = PageKeys.key(
                keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers, flags: event.modifierFlags),
            onPageKey(k)
        {
            return
        }
        switch key {
        case .escape: cancelOperation(nil)
        case .arrow(let d): onArrow(d)
        case .focus(let d): focusStep(d)
        case .page(let d): onPage(d)
        case .press:
            // A focused control takes Space; Return becomes one.
            let space = NSEvent.keyEvent(
                with: .keyDown, location: event.locationInWindow, modifierFlags: [], timestamp: event.timestamp,
                windowNumber: event.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                isARepeat: false, keyCode: UInt16(kVK_Space))
            super.keyDown(with: space ?? event)
        case .pass: super.keyDown(with: event)
        }
    }

    /// ⌘A ⌘C ⌘V ⌘X ⌘Z ⇧⌘Z, by key like the digits. Normally the Edit
    /// menu sends these; an accessory app has no main menu, so text fields
    /// in the panel ignored them (reported Dec 2026).
    static func editAction(keyCode: Int, flags: NSEvent.ModifierFlags) -> Selector? {
        let f = flags.intersection([.command, .shift, .option, .control])
        switch (keyCode, f) {
        case (kVK_ANSI_A, .command): return #selector(NSResponder.selectAll(_:))
        case (kVK_ANSI_C, .command): return #selector(NSText.copy(_:))
        case (kVK_ANSI_V, .command): return #selector(NSText.paste(_:))
        case (kVK_ANSI_X, .command): return #selector(NSText.cut(_:))
        case (kVK_ANSI_Z, .command): return Selector(("undo:"))
        case (kVK_ANSI_Z, [.command, .shift]): return Selector(("redo:"))
        default: return nil
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        if let action = Self.editAction(keyCode: Int(event.keyCode), flags: event.modifierFlags),
            let responder = firstResponder, responder.tryToPerform(action, with: self)
        {
            return true
        }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Not mid-composition (Thai, Japanese input): the tab change would drop it.
        guard allowsKey, flags == .command, (firstResponder as? NSTextView)?.hasMarkedText() != true,
            let i = Self.digitKeys.firstIndex(of: Int(event.keyCode))
        else { return false }
        onDigit(i + 1)
        return true
    }

    /// True while the panel is open or showing a toast (`NotchPanelController`).
    var looksActive = false {
        didSet {
            guard looksActive != oldValue else { return }
            // AppKit asks the hook below when it redraws; nothing else
            // tells it the answer changed.
            contentView?.needsDisplay = true
            contentView?.viewDidChangeEffectiveAppearance()
        }
    }

    /// Private AppKit hook (undocumented): Liquid Glass draws its active
    /// look (full blur) only in a window with the active appearance,
    /// normally the key window, and grey frost otherwise. The panel is
    /// rarely key (making it key while open took the keyboard from the
    /// app the user was typing in), so it claims the active appearance
    /// while open or showing a toast; the closed notch stays inactive.
    /// Checked on macOS 27.2: the same pixels as a key window. If a macOS
    /// update renames it, nothing breaks; the glass is grey again.
    @objc func _hasActiveAppearance() -> Bool { looksActive || isKeyWindow }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { looksActive }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that lets clicks fall through everywhere except the notch
/// shape, so the large transparent window never blocks apps underneath.
final class NotchHostingView: NSHostingView<NotchRootView> {
    var shapeSize: () -> CGSize = { .zero }
    var shapeShift: () -> CGFloat = { 0 }
    /// Takes a point from the top-left of the shape's area.
    var shapeContains: (CGPoint) -> Bool = { _ in true }

    required init(rootView: NotchRootView) {
        super.init(rootView: rootView)
        // The window is fixed-size; SwiftUI content must not resize it.
        sizingOptions = []
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder: NSCoder) { fatalError("unavailable") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        let rect = NotchGeometry.shapeRect(in: bounds.size, shape: shapeSize(), flipped: isFlipped)
            .offsetBy(dx: shapeShift(), dy: 0)
        guard rect.contains(local) else { return nil }
        let p = CGPoint(x: local.x - rect.minX, y: isFlipped ? local.y - rect.minY : rect.maxY - local.y)
        guard shapeContains(p) else { return nil }
        // Inside the shape something always takes the event. SwiftUI answers
        // nil over its empty areas, and a scroll there went to the app behind.
        return super.hitTest(point) ?? self
    }

    // MARK: Files dragged onto the notch (the Shelf)

    /// The panel this view draws; set by the controller.
    weak var state: PanelState?

    /// Files over the shape (closed notch or open panel) go to the Shelf;
    /// anything else (text, a web link, Home's own tile drags) is SwiftUI's.
    private func fileDrag(_ info: NSDraggingInfo) -> NSDragOperation? {
        let urls = FileShelf.fileURLs(from: info.draggingPasteboard)
        guard !urls.isEmpty else { return nil }
        let inSuper = superview?.convert(info.draggingLocation, from: nil) ?? info.draggingLocation
        guard hitTest(inSuper) != nil, state?.fileDragEntered() == true else { return [] }
        return .copy
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        fileDrag(info) ?? super.draggingEntered(info)
    }

    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        fileDrag(info) ?? super.draggingUpdated(info)
    }

    override func draggingExited(_ info: NSDraggingInfo?) {
        if let info, !FileShelf.fileURLs(from: info.draggingPasteboard).isEmpty {
            state?.fileDragExited()
            return
        }
        super.draggingExited(info)
    }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let urls = FileShelf.fileURLs(from: info.draggingPasteboard)
        guard !urls.isEmpty else { return super.performDragOperation(info) }
        return (state?.filesDropped(urls) ?? 0) > 0
    }
}

/// One notch: its window and its presentation state.
private final class PanelEntry {
    let window: NotchPanel
    let state: PanelState
    var cancellables: Set<AnyCancellable> = []
    var swipe = SwipeTracker()
    /// Whether the current swipe began on the panel's shape.
    var swipeInside = false
    /// Room the list under the fingers had to scroll when they came down.
    var swipeRoom = SwipeTracker.Room()

    init(window: NotchPanel, state: PanelState) {
        self.window = window
        self.state = state
    }
}

/// Owns the panels: one on the built-in (or main) display, or one per
/// display when "Show on every display" is on. Keeps them on the right
/// screens and in line with the setting.
public final class NotchPanelController {
    private let model: AppModel
    private var entries: [CGDirectDisplayID: PanelEntry] = [:]
    private var observers: [NSObjectProtocol] = []
    private var spaceObserver: NSObjectProtocol?
    private var frontObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var outsideClicks: Any?
    private var insideClicks: Any?
    private var scrolls: Any?
    private var shown = false

    public init(model: AppModel) {
        self.model = model
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let frontObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontObserver) }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        if let insideClicks { NSEvent.removeMonitor(insideClicks) }
        if let scrolls { NSEvent.removeMonitor(scrolls) }
    }

    /// Creates the panels, positions them and orders them front.
    public func show() {
        shown = true
        if observers.isEmpty { observe() }
        if outsideClicks == nil {
            // Fires only for clicks delivered to other apps, i.e. outside every notch.
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.entries.values.forEach { $0.state.clickedOutside() }
            }
        }
        if insideClicks == nil {
            // A click on one notch closes the others.
            insideClicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.entries.values.forEach {
                    if $0.window !== event.window { $0.state.clickedOutside() } else { $0.state.clickedInside() }
                }
                return event
            }
        }
        if scrolls == nil {
            // Two-finger swipes turn pages (`SwipeTracker`); the event goes
            // on unchanged, so lists still scroll.
            scrolls = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.scrolled(event)
                return event
            }
        }
        rebuild()
    }

    private func scrolled(_ event: NSEvent) {
        guard let e = entries.values.first(where: { $0.window === event.window }),
            e.state.expanded,
            let host = e.window.contentView
        else { return }
        let phase = SwipeTracker.phase(of: event)
        guard phase != .ignored else { return }
        let local = host.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: local.x, y: host.isFlipped ? local.y : host.bounds.height - local.y)
        if phase == .began {
            let inSuper = host.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            let hit = host.hitTest(inSuper)
            e.swipeInside = hit != nil
            // The lyrics' lines are layers that scroll themselves.
            e.swipeRoom = (hit as? LyricsStackNSView)?.room ?? Self.room(hit?.enclosingScrollView)
        }
        let step = e.swipe.feed(
            dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, phase: phase, at: point)
        if let step, e.swipeInside { e.state.swiped(step, from: e.swipe.start, room: e.swipeRoom) }
    }

    /// How far a scroll view could still go up and down (1 pt slack).
    private static func room(_ sv: NSScrollView?) -> SwipeTracker.Room {
        guard let sv, let doc = sv.documentView else { return .init() }
        let seen = sv.contentView.documentVisibleRect, all = doc.bounds
        let top = sv.contentView.isFlipped ? seen.minY - all.minY : all.maxY - seen.maxY
        let bottom = sv.contentView.isFlipped ? all.maxY - seen.maxY : seen.minY - all.minY
        return .init(back: top > 1, forward: bottom > 1)
    }

    public func hide() {
        shown = false
        entries.values.forEach { $0.window.orderOut(nil) }
    }

    private func observe() {
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in self?.rebuild() })
        // Entering or leaving a full-screen app is a Space change. Only the
        // shrink is updated: re-placing the panels there could read a menu
        // bar of 0 in a full-screen Space.
        frontObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // The window list is reordered just after the activation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.updateFrontDisplay() }
        }
        // And when the gauges appear, which can follow a reading, not a switch.
        model.$view
            .map { $0?.compactElsewhere != nil }
            .removeDuplicates()
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateFrontDisplay() }
            .store(in: &cancellables)
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateFullScreen() }
        model.$view
            .map { $0?.settings.general.allScreens ?? false }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
        model.$view
            .map { $0?.settings.general.shrinkFullScreen ?? false }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateFullScreen() }
            .store(in: &cancellables)
    }

    /// Built-in display with a notch if there is one, else the main screen.
    static func chooseScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// The screens that get a notch, the primary one first.
    static func screens(allScreens: Bool) -> [NSScreen] {
        guard let first = chooseScreen() else { return [] }
        guard allScreens else { return [first] }
        return [first] + NSScreen.screens.filter { $0 != first }
    }

    /// The display's UUID as `CGSCopyManagedDisplaySpaces` names it.
    private static func displayUUID(_ id: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    private static func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// Brings the panels in line with the screens and the setting.
    public func rebuild() {
        guard shown else { return }
        model.panelUnderPointer = { [weak self] in
            let at = NSEvent.mouseLocation
            guard let s = NSScreen.screens.first(where: { NSMouseInRect(at, $0.frame, false) }),
                let id = Self.displayID(s)
            else { return nil }
            return self?.entries[id]?.state
        }
        let all = model.view?.settings.general.allScreens ?? false
        let screens = Self.screens(allScreens: all).compactMap { s in Self.displayID(s).map { (s, $0) } }
        let primaryID = screens.first?.1
        var keep: Set<CGDirectDisplayID> = []
        for (screen, id) in screens {
            keep.insert(id)
            let entry: PanelEntry
            if let e = entries[id], (e.state === model.primary) == (id == primaryID) {
                entry = e
            } else {
                if let old = entries[id] { remove(old) }
                // The primary state moves with the primary screen.
                if id == primaryID, let holder = entries.first(where: { $0.value.state === model.primary }) {
                    remove(holder.value)
                    entries[holder.key] = nil
                }
                entry = make(state: id == primaryID ? model.primary : model.addPanel())
                entries[id] = entry
            }
            place(entry, on: screen)
            entry.window.orderFrontRegardless()
        }
        for (id, e) in entries where !keep.contains(id) {
            remove(e)
            entries[id] = nil
        }
        updateFullScreen()
        updateFrontDisplay()
    }

    /// Marks the panel of the display holding the front app's window, so
    /// only it shows that app's usage gauges. Read on app switches and
    /// rebuilds; a window dragged to another display is noticed at the next.
    private func updateFrontDisplay() {
        let front = FrontDisplay.current()
        for (id, e) in entries {
            let shows = front.map { $0 == id } ?? (e.state === model.primary)
            if e.state.showsFrontApp != shows { e.state.showsFrontApp = shows }
        }
    }

    /// Shrinks the notch on each display (with a notch too) whose current Space is
    /// a full-screen app, while "Shrink in full screen" is on. The private
    /// Spaces list is read only then.
    private func updateFullScreen() {
        let on = model.view?.settings.general.shrinkFullScreen ?? false
        let fullScreen = on ? FullScreenSpaces.current() : []
        for (id, e) in entries {
            // With a notch too: there the shrunk shape is the bare notch.
            let shrink = FullScreenSpaces.covers(fullScreen, displayUUID: Self.displayUUID(id))
            if e.state.fullScreen != shrink { e.state.fullScreen = shrink }
        }
    }

    private func make(state: PanelState) -> PanelEntry {
        let window = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300))
        let host = NotchHostingView(rootView: NotchRootView(model: state))
        host.shapeSize = { [weak state] in state?.targetSize ?? .zero }
        host.shapeShift = { [weak state] in state?.targetShift ?? 0 }
        host.shapeContains = { [weak state] p in state?.shapeContains(p) ?? false }
        host.autoresizingMask = [.width, .height]
        host.state = state
        // Added to SwiftUI's own types (Home's tile drags), not in place of them.
        host.registerForDraggedTypes(host.registeredDraggedTypes + [.fileURL])
        window.contentView = host
        window.attach(state)
        let entry = PanelEntry(window: window, state: state)
        // Active glass while open or showing a toast, never closed.
        // `receive(on:)` hops to the next turn, so `mode` is read after
        // the change `objectWillChange` announced.
        state.objectWillChange
            .receive(on: DispatchQueue.main)
            .map { [weak state] in state.map { $0.mode != .closed } ?? false }
            .removeDuplicates()
            .sink { [weak window] on in window?.looksActive = on }
            .store(in: &entry.cancellables)
        // The window's appearance follows the theme: Liquid Glass reads the
        // window's NSAppearance, not SwiftUI's colorScheme, so a Light theme
        // on a Dark system still drew dark glass. System leaves it to macOS.
        model.$view
            .map { $0?.settings.appearance.theme ?? .system }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak window] theme in
                switch theme {
                case .dark: window?.appearance = NSAppearance(named: .darkAqua)
                case .light: window?.appearance = NSAppearance(named: .aqua)
                case .system, .unknown: window?.appearance = nil
                }
            }
            .store(in: &entry.cancellables)
        state.$keyboardRequested
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak entry] on in entry.map { Self.setKeyboard(on, $0.window) } }
            .store(in: &entry.cancellables)
        return entry
    }

    private func remove(_ e: PanelEntry) {
        e.cancellables.removeAll()
        e.state.close()
        e.window.orderOut(nil)
        e.window.contentView = nil
        model.removePanel(e.state)
    }

    private static func setKeyboard(_ on: Bool, _ panel: NotchPanel) {
        panel.allowsKey = on
        if on {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.makeFirstResponder(nil)
            // Re-ordering a window that can no longer be key hands the
            // keyboard back to the app the user was in.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private func place(_ e: PanelEntry, on screen: NSScreen) {
        let notch = NotchGeometry.notchRect(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            leftAux: screen.auxiliaryTopLeftArea,
            rightAux: screen.auxiliaryTopRightArea)
        if e.state.notch != notch.size { e.state.notch = notch.size }
        let hasNotch = screen.safeAreaInsets.top > 0
        if e.state.hasNotch != hasNotch { e.state.hasNotch = hasNotch }
        // Zero on a screen whose menu bar hides itself.
        let menuBar = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        if e.state.menuBarHeight != menuBar { e.state.menuBarHeight = menuBar }
        e.window.setFrame(NotchGeometry.panelFrame(screenFrame: screen.frame, notch: notch), display: true)
    }
}
