import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A shortcut as the core keeps it (`shift+cmd+v`): modifiers out of ctrl,
/// opt, shift, cmd in that order, then one letter or digit.
struct ShortcutKey: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    static let codes: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    ]
    /// Name, Carbon flag, symbol, AppKit flag; in the core's order.
    static let mods: [(String, Int, String, NSEvent.ModifierFlags)] = [
        ("ctrl", controlKey, "\u{2303}", .control), ("opt", optionKey, "\u{2325}", .option),
        ("shift", shiftKey, "\u{21E7}", .shift), ("cmd", cmdKey, "\u{2318}", .command),
    ]

    init?(_ text: String) {
        let parts = text.split(separator: "+").map(String.init)
        guard let last = parts.last, last.count == 1, let ch = last.first, let code = Self.codes[ch] else { return nil }
        var flags = 0
        var shown = ""
        for (name, flag, symbol, _) in Self.mods where parts.dropLast().contains(name) {
            flags |= flag
            shown += symbol
        }
        guard flags & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        keyCode = UInt32(code)
        carbonModifiers = UInt32(flags)
        display = shown + last.uppercased()
    }

    /// What a key press in the recorder means, in the core's form, or nil
    /// when it cannot be a shortcut (no ⌃ ⌥ ⌘, or not a letter or digit).
    static func text(modifiers: NSEvent.ModifierFlags, characters: String?) -> String? {
        guard let c = characters?.lowercased(), c.count == 1, let ch = c.first, codes[ch] != nil else { return nil }
        let names = mods.filter { modifiers.contains($0.3) }.map(\.0)
        let text = (names + [c]).joined(separator: "+")
        return ShortcutKey(text) == nil ? nil : text
    }
}

/// A key in the open panel (`settings.keyboard`, the core's
/// `normalize_nav_key`): any modifiers, then an arrow, a letter or a digit.
struct NavBinding: Equatable {
    var keyCode: Int
    var flags: NSEvent.ModifierFlags
    var display: String

    private static let arrows: [(String, Int, String)] = [
        ("left", kVK_LeftArrow, "\u{2190}"), ("right", kVK_RightArrow, "\u{2192}"),
        ("up", kVK_UpArrow, "\u{2191}"), ("down", kVK_DownArrow, "\u{2193}"),
    ]

    init?(_ text: String) {
        let parts = text.split(separator: "+").map(String.init)
        guard let last = parts.last else { return nil }
        if let a = Self.arrows.first(where: { $0.0 == last }) {
            keyCode = a.1
            display = a.2
        } else if last.count == 1, let ch = last.first, let code = ShortcutKey.codes[ch] {
            keyCode = code
            display = last.uppercased()
        } else {
            return nil
        }
        let mods = ShortcutKey.mods.filter { parts.dropLast().contains($0.0) }
        guard mods.count == parts.count - 1 else { return nil }
        flags = NSEvent.ModifierFlags(mods.map(\.3))
        display = mods.map(\.2).joined() + display
    }

    /// A press in the recorder in the core's form; nil for any other key.
    static func text(keyCode: Int, modifiers: NSEvent.ModifierFlags, characters: String?) -> String? {
        let key =
            arrows.first { $0.1 == keyCode }?.0
            ?? characters?.lowercased().first.flatMap { ShortcutKey.codes[$0] != nil ? String($0) : nil }
        guard let key else { return nil }
        let names = ShortcutKey.mods.filter { modifiers.contains($0.3) }.map(\.0)
        return (names + [key]).joined(separator: "+")
    }

    func matches(keyCode: Int, flags: NSEvent.ModifierFlags) -> Bool {
        keyCode == self.keyCode && flags.intersection([.command, .shift, .option, .control]) == self.flags
    }
}

/// The arrow-key rules of the ⇧⌘V clipboard window, kept apart so tests can run them.
enum ClipPick {
    /// The selection after an arrow key, kept inside the list.
    static func move(_ selection: Int, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(selection + step, 0), count - 1)
    }

    /// Return on the list: the item to paste, if any.
    static func picked(_ items: [ClipView], _ selection: Int) -> ClipView? {
        items.indices.contains(selection) ? items[selection] : nil
    }
}

/// The ⇧⌘V window: the Clipboard tab itself (search, colours, pin, plain
/// text, preview, delete, clear), so nothing is built twice. A copy closes
/// it and pastes; Escape closes it.
struct ClipboardPopupView: View {
    @ObservedObject var model: AppModel
    /// Its own panel state, so the notch's tab and preview are left alone.
    let panel: PanelState
    let copied: () -> Void
    /// False without the Accessibility permission: a pick only copies.
    var canPaste = true
    let close: () -> Void
    /// The system's scheme, for a theme that follows it.
    @Environment(\.colorScheme) private var systemScheme

    static let size = CGSize(width: 420, height: 380)

    private var appearance: AppearanceConfig { model.view?.settings.appearance ?? .default }

    var body: some View {
        VStack(spacing: NSpace.m) {
            if let vm = model.view {
                ClipboardTab(vm: vm, model: panel, afterCopy: copied)
            }
            if !canPaste { PasteHint(open: model.onOpenAccessibilitySettings) }
        }
        .padding(NSpace.l)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        // Drawn like the open panel: its theme, accent and Solid or Liquid Glass.
        .background(PanelFill(shape: squircle(NB.radiusTile), glass: appearance.drawsGlass(approvalPending: false)))
        .environment(\.colorScheme, appearance.theme.scheme(system: systemScheme))
        // Only the search takes the keys: with focus off it, ↓ moved it to the
        // eyedropper and Return opened the colour picker instead of pasting.
        .environment(\.panelKeysOff, true)
        .id(NT.accentHex)
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }
}

/// Why the ⇧⌘V window did not paste, and where to allow it.
struct PasteHint: View {
    let open: () -> Void

    var body: some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: "Copies only. Allow Accessibility to paste.")
                .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
            Spacer(minLength: 0)
            TextPill(title: "Open", height: NControl.small, action: open)
        }
    }
}
