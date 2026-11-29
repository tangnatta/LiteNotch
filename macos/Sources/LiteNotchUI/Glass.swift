import SwiftUI

/// Liquid Glass (macOS 26) for the open panel, and for the closed notch and
/// the toast where those follow the theme.
///
/// Two gates: the build must use the macOS 26 SDK (Swift 6.2 or later, which
/// ships with it), and the system must be macOS 26 or later. A build made
/// with an older SDK never draws glass and Settings says why; the setting is
/// kept, so the same saved file shows glass once a newer build runs.
///
/// The closed notch and the toast use it only on a display without a notch
/// and with "Closed notch: Match theme" (`closedDrawsGlass`). With a camera
/// housing they stay black to blend with it (glass there would show a black
/// cut-out in a translucent band, and its edge highlight would outline the
/// housing).
public enum GlassSupport {
    /// The build has the API.
    public static var compiled: Bool {
        #if compiler(>=6.2)
            return true
        #else
            return false
        #endif
    }

    /// The build has the API and the system can draw it.
    public static var available: Bool {
        #if compiler(>=6.2)
            if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    /// Why the Glass choice is off, or nil when it can be used.
    public static var unavailableReason: String? {
        if available { return nil }
        if !compiled { return "This build was made without the macOS 26 SDK." }
        return "Needs macOS 26 or later."
    }
}

/// The open panel's background: the theme's solid colour, or Liquid Glass
/// (Frosted, untinted).
struct PanelFill<S: Shape>: View {
    let shape: S
    let glass: Bool

    var body: some View {
        #if compiler(>=6.2)
            if glass, #available(macOS 26, *) {
                // A static material: the window server samples and refracts
                // what is behind it, and SwiftUI does not re-render when that
                // changes. Glass over moving content (video) still costs GPU
                // compositing; not measured yet.
                // Frosted (`regular`) and untinted: the system adapts it to what is
                // behind, and applies the user's own system-wide glass setting.
                // The window server hands events over fully transparent pixels to
                // the window behind, and the glass leaves the window's own pixels
                // at alpha 0, so a scroll on an empty part of the panel scrolled
                // the app underneath. A fill too faint to see keeps them.
                //
                // A layer of the theme's own colour over the glass (the glass
                // itself stays untinted): without it the light theme over a
                // dark desktop was a mid-grey slab, white text over a bright
                // one had no contrast floor, and the blurred windows behind
                // showed through in patches. It also keeps those pixels.
                shape.fill(NT.glassScrim)
                    .glassEffect(.regular, in: shape)
            } else {
                shape.fill(NT.panel)
            }
        #else
            shape.fill(NT.panel)
        #endif
    }
}
