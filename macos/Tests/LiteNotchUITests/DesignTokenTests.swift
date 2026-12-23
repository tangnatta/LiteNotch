import SwiftUI
import XCTest

@testable import LiteNotchUI

/// DESIGN.md's rule zero, checked: no font, colour, spacing or radius set
/// by hand outside Theme.swift. What was there in Dec 2026 is counted per
/// file and may only go down (the closed notch's measured gaps, the day
/// sky's gradient, the tomato drawing); anything new fails with the line.
final class DesignTokenTests: XCTestCase {
    static let pattern =
        #"\.font\(\.system\(size:|Color\(red:|Color\(white:|\.padding\([1-9]|spacing: [1-9]|cornerRadius: [1-9]"#
    /// Files that define the tokens or only draw the gallery of them.
    static let exempt: Set<String> = ["Theme.swift", "DesignGallery.swift"]
    static let baseline: [String: Int] = [
        "AgentSettings.swift": 2, "AgentsTab.swift": 1, "ApprovalView.swift": 1, "Artwork.swift": 2, "Body.swift": 1,
        "DaySky.swift": 4, "Meeting.swift": 1, "NotchRootView.swift": 11, "PreviewRenderer.swift": 3,
        "SettingsTab.swift": 5, "SnapshotRenderer.swift": 1, "Thumbnails.swift": 1, "Tomato.swift": 2,
        "UsageGauge.swift": 3,
    ]

    func testNoNewHandSetFontsColoursSpacingOrRadii() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/LiteNotchUI").standardized
        let regex = try NSRegularExpression(pattern: Self.pattern)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(files.count, 20)
        for file in files where !Self.exempt.contains(file) {
            let lines = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
            let hits = lines.enumerated().filter { _, l in
                regex.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
            }
            let allowed = Self.baseline[file] ?? 0
            XCTAssertLessThanOrEqual(
                hits.count, allowed,
                "\(file) sets a font, colour, spacing or radius by hand; use a token from Theme.swift (DESIGN.md):\n"
                    + hits.map { "  \($0.offset + 1): \($0.element.trimmingCharacters(in: .whitespaces))" }
                    .joined(separator: "\n"))
        }
    }

    @MainActor func testTheGalleryDrawsInBothSchemes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-\(UUID().uuidString)")
        let urls = try DesignGalleryRenderer.renderAll(outDir: dir)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["design-system-dark.png", "design-system-light.png"])
        for u in urls { XCTAssertGreaterThan((try? Data(contentsOf: u).count) ?? 0, 10_000) }
    }
}
