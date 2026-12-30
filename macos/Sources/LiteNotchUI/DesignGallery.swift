import AppKit
import SwiftUI

// The design system as a picture for contributors (`LiteNotchSnapshot
// --design <out-dir>` writes docs/design-system-dark.png and -light.png;
// DESIGN.md shows them). Everything here is drawn from Theme.swift's own
// tokens and components, so the picture cannot drift from the code.

struct DesignGallery: View {
    private static let colors: [(String, Color)] = [
        ("text1", NT.text1), ("text2", NT.text2), ("text3", NT.text3), ("accent", NT.accent),
        ("accentText", NT.accentText), ("allow", NT.allow), ("deny", NT.deny), ("warning", NT.warning),
        ("grow", NT.grow), ("fill", NT.fill), ("fillHi", NT.fillHi), ("hairline", NT.hairline),
    ]
    private static let spaces: [(String, CGFloat)] = [
        ("xxs", NSpace.xxs), ("xs", NSpace.xs), ("s", NSpace.s), ("m", NSpace.m), ("l", NSpace.l), ("xl", NSpace.xl),
        ("xxl", NSpace.xxl),
    ]
    private static let types: [(String, NType)] = [
        ("caption", .caption), ("captionStrong", .captionStrong), ("body", .body), ("bodyMedium", .bodyMedium),
        ("emphasis", .emphasis), ("title", .title), ("heading", .heading), ("display", .display), ("badge", .badge),
        ("wing", .wing),
    ]

    @State private var on = true
    @State private var pick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xxl) {
            Text(verbatim: "LiteNotch design system").nfont(.heading).foregroundStyle(NT.text1)
            HStack(alignment: .top, spacing: NSpace.xxl) {
                section("Type · NType") {
                    ForEach(Self.types, id: \.0) { name, t in
                        HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                            Text(verbatim: name).nfont(.caption).foregroundStyle(NT.text3).frame(width: 96, alignment: .leading)
                            Text(verbatim: "Focus 25:00 · \(t.size.formatted()) pt").nfont(t).foregroundStyle(NT.text1)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: NSpace.xxl) {
                    section("Colour · NT") {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: NSpace.m), count: 4), spacing: NSpace.m) {
                            ForEach(Self.colors, id: \.0) { name, c in
                                VStack(spacing: NSpace.xxs) {
                                    RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous).fill(c)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: NT.radiusControl, style: .continuous)
                                                .stroke(NT.hairline)
                                        )
                                        .frame(height: 28)
                                    Text(verbatim: name).nfont(.caption).foregroundStyle(NT.text2)
                                }
                            }
                        }
                    }
                    section("Spacing · NSpace") {
                        HStack(alignment: .bottom, spacing: NSpace.l) {
                            ForEach(Self.spaces, id: \.0) { name, v in
                                VStack(spacing: NSpace.xxs) {
                                    Rectangle().fill(NT.accent).frame(width: v, height: v)
                                    Text(verbatim: "\(name) \(Int(v))").nfont(.caption).foregroundStyle(NT.text2)
                                }
                            }
                        }
                    }
                }
            }
            section("Components") {
                HStack(spacing: NSpace.l) {
                    TextPill(title: "TextPill") {}
                    TextPill(title: "Primary", tint: NT.onAccent, background: NT.accent, weight: .semibold) {}
                    ConfirmPill(title: "ConfirmPill", question: "Sure?") {}
                    SegmentedPill(options: [(0, "Segmented"), (1, "Pill")], selection: $pick, label: "Example")
                    NotchToggle(isOn: $on, label: "NotchToggle")
                }
                HStack(alignment: .top, spacing: NSpace.l) {
                    Card {
                        VStack(alignment: .leading, spacing: NSpace.s) {
                            SectionLabel(text: "Card + SectionLabel")
                            ProgressBar(value: 0.42)
                            ProgressBar(value: 0.9, tint: NT.accent, marker: 0.6)
                            Hairline()
                            Text(verbatim: "ProgressBar, marker, Hairline").nfont(.caption).foregroundStyle(NT.text3)
                        }
                    }
                    .frame(width: GoldenSplit.parts(598).small)
                    EmptyState(symbol: "tray", title: "EmptyState", hint: "A hint in caption, text3.")
                        .frame(width: 220)
                }
            }
            Text(verbatim: "Never set a font, colour, spacing or radius by hand: add a token to Theme.swift and DESIGN.md.")
                .nfont(.caption).foregroundStyle(NT.text3)
        }
        .padding(NSpace.xxl)
        .frame(width: 980, alignment: .leading)
        .background(NT.panel)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            SectionLabel(text: title)
            content()
        }
    }
}

public enum DesignGalleryRenderer {
    /// Writes the gallery in the dark and the light scheme.
    @MainActor
    public static func renderAll(outDir: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        return try [(ColorScheme.dark, "dark"), (.light, "light")].map { scheme, name in
            let r = ImageRenderer(content: DesignGallery().environment(\.colorScheme, scheme))
            r.scale = 2
            guard let tiff = r.nsImage?.tiffRepresentation,
                let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            let url = outDir.appendingPathComponent("design-system-\(name).png")
            try png.write(to: url)
            return url
        }
    }
}
