import CoreGraphics
import Darwin
import Foundation

/// Which displays are showing a full-screen app's Space right now, so the
/// notch can step aside there ("Show over full-screen apps" off).
///
/// Private API: macOS has no public way to tell. `CGSCopyManagedDisplaySpaces`
/// is what boring.notch (MacroVisionKit) uses; read once per Space or screen
/// change, never polled. If Apple changes it the answer is "none", and the
/// notch simply stays. Listed in CLAUDE.md under Private and undocumented APIs.
enum FullScreenSpaces {
    /// "Display Identifier" of every display whose current Space is full
    /// screen. `Main` stands for all displays when "Displays have separate
    /// Spaces" is off.
    static func displays(in managed: [[String: Any]]) -> Set<String> {
        var out = Set<String>()
        for display in managed {
            guard let id = display["Display Identifier"] as? String,
                let current = (display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int,
                let space = (display["Spaces"] as? [[String: Any]])?
                    .first(where: { $0["ManagedSpaceID"] as? Int == current })
            else { continue }
            // A full-screen (or split view) Space carries a tile layout; type 4 is full screen.
            if space["TileLayoutManager"] != nil || space["type"] as? Int == 4 { out.insert(id) }
        }
        return out
    }

    /// Whether the display with this UUID shows a full-screen Space.
    static func covers(_ fullScreen: Set<String>, displayUUID: String?) -> Bool {
        fullScreen.contains("Main") || displayUUID.map { fullScreen.contains($0) } == true
    }

    static func current() -> Set<String> {
        guard let connection = Private.connection, let copySpaces = Private.copySpaces,
            let spaces = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return displays(in: spaces)
    }

    /// Looked up at run time, not linked: if a macOS update removes them the
    /// answer is "none" instead of the app failing to launch.
    private enum Private {
        typealias Connection = @convention(c) () -> Int32
        typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        static let connection: Connection? = symbol("CGSMainConnectionID")
        static let copySpaces: CopySpaces? = symbol("CGSCopyManagedDisplaySpaces")

        private static func symbol<T>(_ name: String) -> T? {
            // -2 is RTLD_DEFAULT: every image already loaded (CoreGraphics brings these).
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
        }
    }
}
