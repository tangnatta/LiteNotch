import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A shortcut as the core keeps it (`shift+cmd+v`): modifiers out of ctrl,
/// opt, shift, cmd in that order, then one letter or digit.
struct ShortcutKey: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    private static let codes: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
        "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    ]
    /// Name, Carbon flag, symbol, AppKit flag; in the core's order.
    private static let mods: [(String, Int, String, NSEvent.ModifierFlags)] = [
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

    static let size = CGSize(width: 420, height: 380)

    var body: some View {
        VStack(spacing: NSpace.m) {
            if let vm = model.view {
                ClipboardTab(vm: vm, model: panel, afterCopy: copied)
            }
            if !canPaste { PasteHint(open: model.onOpenAccessibilitySettings) }
        }
        .padding(NSpace.l)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(NT.panel, in: RoundedRectangle(cornerRadius: NT.radiusContainer, style: .continuous))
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
