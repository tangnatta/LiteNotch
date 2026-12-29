import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// ↑ ↓ on pages with a sidebar, Tab reaching sidebars and cards, and the
/// Calendar's rows as drawn (reported Dec 2026: ↑ ↓ did nothing in Settings,
/// Wellness and Agents › Usage; in Calendar they lit a long event on each of
/// its days and never scrolled; Tab skipped every sidebar).
@MainActor
final class SidebarKeyTests: XCTestCase {
    private var keep: [AppModel] = []

    private func panel(_ name: String, _ change: (inout ViewModel) -> Void = { _ in }) throws -> PanelState {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture(name)
        change(&vm)
        model.apply(vm)
        keep.append(model)
        model.primary.open()
        return model.primary
    }

    func testSettingsArrowsWalkTheSectionsAndStopAtTheEnds() throws {
        let p = try panel("idle")
        p.selectTab(.settings)
        XCTAssertEqual(PageKeys.action(.down, p.pageContext), .pane(1))
        XCTAssertFalse(p.pageKey(.up), "nothing above General")
        XCTAssertEqual(p.settingsSection, .general)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.settingsSection, .look)
        p.settingsFocus = "x"
        XCTAssertTrue(p.pageKey(.up))
        // A change of direction slides a run-loop turn later (`PanelState.showPane`).
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.settingsSection, .general)
        XCTAssertNil(p.settingsFocus, "a search hit's highlight goes with its section")
        p.settingsSection = SettingsSection.allCases.last!
        XCTAssertFalse(p.pageKey(.down), "nothing below the last")
        XCTAssertTrue(PageKeys.help(p.pageContext).contains { $0.what == "Other sections" })
    }

    func testWellnessArrowsOpenAllNumbersThenWalkTheTopics() throws {
        let p = try panel("wellness")
        p.selectTab(.wellness)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertTrue(p.wellnessNumbers)
        p.wellnessTopics = [.screen, .breaks, .run]
        p.wellnessTopic = .screen
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.wellnessTopic, .breaks)
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.wellnessTopic, .run)
        XCTAssertFalse(p.pageKey(.down), "nothing below the last topic")
        p.wellnessTopic = .screen
        XCTAssertTrue(p.pageKey(.up), "up from the first is Overview")
        XCTAssertFalse(p.wellnessNumbers)
        XCTAssertFalse(p.pageKey(.up), "nothing above Overview")
    }

    func testAgentsArrowsGoFromTheSessionsToUsageAndBack() throws {
        let p = try panel("agent-activity")
        p.selectTab(.agents)
        let ids = p.listIDs()
        XCTAssertFalse(ids.isEmpty)
        for _ in ids { XCTAssertTrue(p.pageKey(.down)) }
        XCTAssertEqual(p.selection, ids.last)
        XCTAssertTrue(p.pageKey(.down), "past the last session: Usage")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.agentsPane, .usage)
        XCTAssertFalse(p.pageKey(.down), "nothing below Usage")
        XCTAssertTrue(p.pageKey(.up))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(p.agentsPane, .sessions)
        XCTAssertNil(PageKeys.action(.down, PageKeys.Context(tab: .home)), "Home keeps the key view loop")
    }

    func testCalendarRowsAreTheDrawnRowsOneIdPerDay() throws {
        let day = CalendarText.dayStart(Int(Date().timeIntervalSince1970 * 1000))
        let h = 3_600_000
        let long = CalendarEvent(id: "exam", title: "Exam", startMs: day + 24 * h + 9 * h, endMs: day + 48 * h + 17 * h)
        let later = CalendarEvent(id: "talk", title: "Talk", startMs: day + 72 * h + 9 * h, endMs: day + 72 * h + 10 * h)
        let p = try panel("calendar") {
            $0.calendar.events = [long, later]
            $0.calendar.range = nil
        }
        p.selectTab(.calendar)
        let ids = p.listIDs()
        XCTAssertEqual(ids.count, 3, "the exam on both its days, then the talk")
        XCTAssertEqual(Set(ids).count, 3, "one id per drawn row, so one row lights")
        XCTAssertEqual(ids.compactMap { CalendarText.row($0)?.key }, [long.key, long.key, later.key])
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.selection, ids[0])
        XCTAssertTrue(p.pageKey(.down))
        XCTAssertEqual(p.selection, ids[1], "the exam's second day is its own stop")
        XCTAssertTrue(p.pageKey(.enter))
        XCTAssertEqual(p.calendarPage, .event(long.key), "opens the event, not the row id")
        XCTAssertNil(CalendarText.row("garbage"))
        XCTAssertNil(CalendarText.row("x/y"))
    }

    /// The real window: Tab reaches the Settings sidebar and the cards of
    /// Wellness' overview (before, focus stayed on the panel itself).
    func testTabReachesSidebarsAndCards() throws {
        // Wellness on, so its overview has cards (off, the tab is one Turn on
        // pill, which Tab did not reach on CI's macOS).
        let wellness = try fixture("wellness").wellness
        let p = try panel("utilities") { $0.wellness = wellness }
        let window = NotchPanel(contentRect: NSRect(x: 200, y: 200, width: 760, height: 320))
        window.allowsKey = true
        window.attach(p)
        window.contentView = NSHostingView(rootView: NotchRootView(model: p))
        window.makeKeyAndOrderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        func spin(_ t: Double) { RunLoop.current.run(until: Date().addingTimeInterval(t)) }
        spin(0.1)
        if !window.isKeyWindow {
            // Another app holding the keyboard (a full-screen app, a locked screen) keeps the window from becoming key.
            let why = "the test window never became key"
            if ProcessInfo.processInfo.environment["CI"] != nil { return XCTFail(why) }
            throw XCTSkip(why)
        }
        // The pointer is over the panel, as for anyone tabbing in it. Without
        // it, Settings' search field (Tab's first stop there) let go of the
        // keyboard on leaving the tab and hover-close shut the panel 0.4 s
        // later (`collapseDelay`), racing this test's 0.4 s of spinning: on
        // CI's slower runner Wellness was usually closed by the time Tab came.
        p.hoverChanged(true)
        for tab in [Tab.settings, .wellness] {
            p.selectTab(tab)
            spin(0.3)
            XCTAssertEqual(p.mode, .expanded, "\(tab): the panel closed")
            window.sendEvent(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
                    keyCode: UInt16(kVK_Tab))!)
            spin(0.1)
            let fr = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            XCTAssertFalse(window.firstResponder === window, "\(tab): Tab reached no control (first responder \(fr))")
        }
    }
}
