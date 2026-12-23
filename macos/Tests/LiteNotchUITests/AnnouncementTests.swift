import XCTest

@testable import LiteNotchUI

final class AnnouncementTests: XCTestCase {
    private func fixture(_ name: String) throws -> ViewModel {
        try ViewModel.decode(
            Data(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Fixtures/\(name).json")))
    }

    func testOnlyNamesNeverContentAndOncePerID() throws {
        let idle = try fixture("idle")
        let approval = try fixture("approval")
        let banner = try fixture("banner")
        var spoken: Int?

        let r = try XCTUnwrap(approval.agents.pending.first)
        let said = try XCTUnwrap(Announcement.text(before: idle, after: approval, spoken: &spoken))
        XCTAssertEqual(said, "\(ApprovalPresentation.agentName(r)) needs approval: \(r.toolName)")
        XCTAssertFalse(said.contains(r.detail))
        XCTAssertNil(Announcement.text(before: approval, after: approval, spoken: &spoken))

        let b = try XCTUnwrap(banner.inbox.banner)
        XCTAssertEqual(Announcement.text(before: idle, after: banner, spoken: &spoken), b.title)
        XCTAssertNil(Announcement.text(before: banner, after: banner, spoken: &spoken))
        XCTAssertNil(Announcement.text(before: banner, after: idle, spoken: &spoken))
        // Back from under an approval: already said.
        XCTAssertNil(Announcement.text(before: approval, after: banner, spoken: &spoken))
    }
}
