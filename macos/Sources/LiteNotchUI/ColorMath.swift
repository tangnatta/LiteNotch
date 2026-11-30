import AppKit
import SwiftUI

/// `#RRGGBB` parsing, formatting and contrast; pure so it can be unit tested.
public enum ColorMath {
    public struct RGB: Equatable {
        public var r: Double, g: Double, b: Double
        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }
    }

    /// `#rrggbb` or `rrggbb` (any case, surrounding spaces allowed); nil otherwise.
    public static func parse(_ s: String) -> RGB? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, t.allSatisfy(\.isHexDigit), let v = UInt32(t, radix: 16) else { return nil }
        return RGB(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    /// Upper-case `#RRGGBB`; components are clamped to 0...1.
    public static func hex(_ c: RGB) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.r), byte(c.g), byte(c.b))
    }

    /// Normalised `#RRGGBB`, or nil when `s` is not a colour.
    public static func normalize(_ s: String) -> String? { parse(s).map(hex) }

    /// sRGB `#RRGGBB` of any AppKit colour (the screen sampler returns the
    /// display's colour space); nil for pattern or catalog colours that
    /// cannot be converted.
    public static func hex(of color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        return hex(RGB(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent)))
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    public static func luminance(_ c: RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    /// WCAG contrast ratio between two colours, 1 to 21.
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `fg` drawn with `alpha` over an opaque `bg` (sRGB-space blending,
    /// which is what AppKit does).
    public static func over(_ fg: RGB, alpha: Double, _ bg: RGB) -> RGB {
        let a = min(max(alpha, 0), 1)
        return RGB(r: fg.r * a + bg.r * (1 - a), g: fg.g * a + bg.g * (1 - a), b: fg.b * a + bg.b * (1 - a))
    }

    /// True when text on this fill should be black. White wins whenever it
    /// reaches 3:1 (WCAG for bold UI text and glyphs, which is all that is
    /// ever drawn on the accent), as macOS does on its blue, pink and
    /// purple; only light fills (orange, yellow, green) get black. The
    /// older equal-contrast rule (luminance > 0.179) put black on every
    /// saturated colour.
    public static func prefersDarkText(on c: RGB) -> Bool {
        contrast(RGB(r: 1, g: 1, b: 1), c) < 3
    }

    // MARK: OKLCH

    /// OKLCH: perceptual lightness 0...1, chroma, hue in degrees. Changing
    /// only L keeps the hue the eye sees; scaling sRGB toward black does not
    /// (orange turned brown, yellow olive).
    public struct LCH: Equatable {
        public var l: Double, c: Double, h: Double
    }

    public static func oklch(_ rgb: RGB) -> LCH {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (lin(rgb.r), lin(rgb.g), lin(rgb.b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var h = atan2(B, A) * 180 / .pi
        if h < 0 { h += 360 }
        return LCH(l: L, c: (A * A + B * B).squareRoot(), h: h)
    }

    /// The sRGB colour, or nil when it falls outside the gamut.
    public static func rgb(_ c: LCH) -> RGB? {
        let A = c.c * cos(c.h * .pi / 180)
        let B = c.c * sin(c.h * .pi / 180)
        let l = pow(c.l + 0.3963377774 * A + 0.2158037573 * B, 3)
        let m = pow(c.l - 0.1055613458 * A - 0.0638541728 * B, 3)
        let s = pow(c.l - 0.0894841775 * A - 1.2914855480 * B, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        func enc(_ v: Double) -> Double? {
            guard v >= -1e-4, v <= 1 + 1e-4 else { return nil }
            let x = min(max(v, 0), 1)
            return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
        }
        guard let R = enc(r), let G = enc(g), let Bv = enc(b) else { return nil }
        return RGB(r: R, g: G, b: Bv)
    }

    /// `c` at lightness `l`, its chroma reduced until it fits sRGB.
    static func atLightness(_ c: LCH, _ l: Double) -> RGB {
        var chroma = c.c
        while chroma > 0 {
            if let v = rgb(LCH(l: l, c: chroma, h: c.h)) { return v }
            chroma -= 0.005
        }
        return rgb(LCH(l: l, c: 0, h: c.h)) ?? RGB(r: l, g: l, b: l)
    }

    /// `c` darkened in OKLCH (same hue, chroma kept where sRGB allows) until
    /// it has `ratio` contrast with `bg`; `c` itself when it already has.
    public static func darkened(_ c: RGB, toContrast ratio: Double, with bg: RGB) -> RGB {
        if contrast(c, bg) >= ratio { return c }
        let lch = oklch(c)
        var l = lch.l
        while l > 0 {
            l -= 0.01
            let v = atLightness(lch, l)
            if contrast(v, bg) >= ratio { return v }
        }
        return RGB(r: 0, g: 0, b: 0)
    }

    /// The light panel's colour, against which the light-scheme accent is fitted.
    public static let lightPanel = RGB(r: 0.965, g: 0.965, b: 0.965)

    /// Fill of a round button with a white glyph (play/pause): `c` darkened
    /// until white on it reaches 3:1, so the glyph is white on every accent
    /// like the arrows beside it. On the default orange a black glyph sat
    /// between white arrows.
    public static func buttonFill(_ c: RGB) -> RGB { darkened(c, toContrast: 3, with: RGB(r: 1, g: 1, b: 1)) }

    /// Fill on the light panel: a soft tint of `c` (OKLCH lightness 0.88,
    /// the hue kept, chroma capped so it stays a tint), with `lightOn`
    /// drawn on it. The opposite of the dark scheme's deep fill and white.
    public static func lightTint(_ c: RGB) -> RGB {
        let lch = oklch(c)
        return atLightness(LCH(l: 0.88, c: min(lch.c, 0.11), h: lch.h), 0.88)
    }

    /// Text and glyphs on `lightTint(c)`: `c` darkened to 4.5:1 on it.
    public static func lightOn(_ c: RGB) -> RGB { darkened(c, toContrast: 4.5, with: lightTint(c)) }

    /// Accent for text and icons on the light panel: 4.5:1 (WCAG AA).
    public static func lightInk(_ c: RGB) -> RGB { darkened(c, toContrast: 4.5, with: lightPanel) }
}

/// Accent swatches offered in Settings › General; the first is the default.
/// Few on purpose: the system accent, black/white and the hue strip cover
/// the rest.
public enum AccentPresets {
    public static let all = ["#FF9E0A", "#0A84FF", "#30D158", "#FF375F"]
}

/// What `appearance.accent` asks for; mirrors `normalize_accent` in the core.
public enum AccentChoice: Equatable {
    /// The accent chosen in System Settings › Appearance.
    case system
    /// White on a dark panel, black on a light one.
    case mono
    /// `#RRGGBB`.
    case color(String)

    public init(_ raw: String) {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "system": self = .system
        case "mono": self = .mono
        default: self = .color(ColorMath.normalize(raw) ?? AppearanceConfig.defaultAccent)
        }
    }

    /// The settings string.
    public var raw: String {
        switch self {
        case .system: return "system"
        case .mono: return "mono"
        case .color(let hex): return hex
        }
    }

    /// A colour that is none of the preset swatches.
    public var isCustom: Bool {
        if case .color(let hex) = self { return !AccentPresets.all.contains(hex) }
        return false
    }
}

extension ColorMath {
    /// Saturation of colours picked on the hue strip: vivid, but not so
    /// pure that text on them is hard to read.
    public static let stripSaturation = 0.85

    /// The colour at `hue` (0...1 around the wheel) on the hue strip.
    public static func fromHue(_ hue: Double) -> RGB {
        let h = (hue - floor(hue)) * 6
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (1, x, 0)
        case 1: (r, g, b) = (x, 1, 0)
        case 2: (r, g, b) = (0, 1, x)
        case 3: (r, g, b) = (0, x, 1)
        case 4: (r, g, b) = (x, 0, 1)
        default: (r, g, b) = (1, 0, x)
        }
        let m = 1 - stripSaturation
        return RGB(r: r * stripSaturation + m, g: g * stripSaturation + m, b: b * stripSaturation + m)
    }

    /// Where on the hue strip a colour sits, 0..<1; 0 for a grey.
    public static func hue(of c: RGB) -> Double {
        let hi = max(c.r, c.g, c.b)
        let lo = min(c.r, c.g, c.b)
        let d = hi - lo
        guard d > 1e-9 else { return 0 }
        var h: Double
        if hi == c.r {
            h = ((c.g - c.b) / d).truncatingRemainder(dividingBy: 6)
        } else if hi == c.g {
            h = (c.b - c.r) / d + 2
        } else {
            h = (c.r - c.g) / d + 4
        }
        h /= 6
        return h < 0 ? h + 1 : h
    }
}
