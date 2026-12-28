import SwiftUI
import XCTest

@testable import LiteNotchUI

final class ClearCountsTests: XCTestCase {
    /// One click threw the counts away with no way back.
    @MainActor func testTheFirstClickSendsNothingAndTheSecondClears() throws {
        var sent: [ShellCommand] = []
        // Left-aligned in a wide window: the pill grows when it asks, and (10, 10) stays on it.
        let host = NSHostingView(
            rootView: ClearCountsPill { sent.append($0) }.frame(width: 200, height: NControl.small, alignment: .leading))
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 200, height: NControl.small), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        func click() throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(
                    try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: type, location: NSPoint(x: 10, y: NControl.small / 2), modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            spin()
        }
        spin()
        try click()
        XCTAssertEqual(sent.count, 0, "the first click only asks")
        try click()
        XCTAssertEqual(sent.count, 1)
    }
}
