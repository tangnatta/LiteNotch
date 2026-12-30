import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Reported: the bottom rows of a Settings pane could not be scrolled into
/// view. The list of sections had grown taller than the panel, which pushed
/// the whole tab, scroll view included, past the bottom edge.
///
/// Every tab must fit the space the open panel gives it, in height and width;
/// whatever is longer has to scroll inside that space. (Too wide, once: a
/// label beside a pill pushed the whole Settings tab out on both sides.)
@MainActor
final class OverflowTests: XCTestCase {
    /// The space a tab gets inside the open panel (see `ExpandedView`).
    private var room: CGSize {
        // The island's extra top room is added to its panel, not taken from the tab.
        let header = max(
            NotchGeometry.fallbackSize.height, NotchGeometry.islandHeaderHeight - NotchGeometry.islandHeaderTop)
        return CGSize(
            width: NotchGeometry.expandedSize.width - 2 * (NotchGeometry.expandedEar + 14),
            height: NotchGeometry.expandedSize.height - header - 8 - 20)
    }

    /// The height the view insists on when offered `room`.
    private func height<V: View>(_ view: V) -> CGFloat {
        let host = NSHostingController(rootView: view.frame(width: room.width))
        return host.sizeThatFits(in: room).height
    }

    /// Neither taller nor wider than `room`. The width is asked without a
    /// frame, which would report its own width however wide the content is.
    private func assertFits<V: View>(
        _ view: V, _ message: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        // The panel's own width, and Island's without a camera.
        for page in [room.width, NotchGeometry.islandWidth - 2 * (NotchGeometry.expandedEar + 14)] {
            let space = CGSize(width: page, height: room.height)
            let message = "\(message), \(page) pt"
            // Freed at once: a long test otherwise fills SwiftUI's graph and aborts.
            autoreleasepool {
                let height = NSHostingController(rootView: view.frame(width: page)).sizeThatFits(in: space).height
                XCTAssertLessThanOrEqual(height, space.height, message, file: file, line: line)
                let width = NSHostingController(rootView: view).sizeThatFits(in: space).width
                XCTAssertLessThanOrEqual(width, page + 0.5, "too wide: " + message, file: file, line: line)
            }
        }
    }

    private func panel(_ name: String, _ change: (inout ViewModel) -> Void = { _ in }) throws -> (ViewModel, PanelState) {
        let model = AppModel(bridge: MockBridge())
        var vm = try fixture(name)
        change(&vm)
        model.apply(vm)
        keep.append(model)
        return (vm, model.primary)
    }
    private var keep: [AppModel] = []

    /// Every switch that reveals more rows is on, so every control in
    /// Settings gets drawn here at least once. A control hidden behind a
    /// switch that is off in the fixtures is never built by any test: the
    /// Day icon picker once hung the app (an init that called itself)
    /// and nothing noticed, because Day progress was off.
    static func everythingOn(_ vm: inout ViewModel, icons: DayIcons) {
        vm.settings.calendar.enabled = true
        vm.settings.notes.enabled = true
        vm.settings.mac.enabled = true
        // A full library of long names.
        vm.settings.eq = EqConfig(
            all: "p0",
            presets: (0..<SettingsLimits.eqMaxPresets).map {
                EqUserPreset(
                    id: "p\($0)", name: "\($0) " + String(repeating: "W", count: SettingsLimits.eqNameMax - 4),
                    bands: EqPreset.loudness.gains)
            })
        vm.settings.shelf.enabled = true
        vm.settings.mac.brew = true
        vm.settings.mac.batteryHealth = true
        vm.settings.mac.buildFolders = true
        vm.settings.mac.buildRoot = "/Users/me/code"
        vm.settings.general.panelShortcut = true
        vm.settings.clipboard.shortcut = true
        vm.settings.clipboard.screenshots = true
        vm.settings.notch.micInUse = true
        vm.settings.notch.cameraInUse = true
        vm.settings.peek.battery = true
        vm.settings.peek.soundOutput = true
        vm.settings.peek.thermal = true
        vm.settings.peek.levelHud = true
        vm.settings.peek.quietInMeetings = true
        vm.settings.wellness.enabled = true
        vm.settings.peek.eyeBreakMins = 20
        vm.wellnessKept = 90
        vm.settings.notify.system = true
        vm.settings.caffeine.lidClosed = true
        vm.settings.day.enabled = true
        vm.settings.day.motion = true
        vm.settings.day.icons = icons
        vm.settings.agent.currency = .thb
        vm.settings.agent.approvalRing = true
        vm.settings.notch.waitingCount = true
        vm.settings.body.wander = true
        // Every row of Settings › Privacy's "Talks to the internet".
        vm.settings.general.checkUpdates = true
        vm.settings.media.lyrics = true
        vm.settings.agent.oauthUsage = true
        vm.settings.agent.antigravityUsage = true
        vm.settings.agent.webAccounts = [WebAccount(id: ClaudeAppSignIn.accountId, label: "Claude")]
    }

    func testEverySettingsSectionFitsThePanel() throws {
        for name in ["idle", "media", "pair", "body", "body-wander"] {
            for section in SettingsSection.allCases {
                // Without a notch Look has rows of its own (Closed notch, Shrink in full screen).
                for (icons, notch) in DayIcons.allCases.flatMap({ i in [true, false].map { (i, $0) } }) {
                    let (vm, p) = try panel(name) { Self.everythingOn(&$0, icons: icons) }
                    p.settingsSection = section
                    p.hasNotch = notch
                    p.app?.accessibilityNeeded = true
                    p.app?.calendarAccess = .denied
                    assertFits(
                        SettingsTab(vm: vm, model: p),
                        "Settings › \(section.title) with the \(name) fixture, \(icons) icons, notch \(notch)")
                }
            }
        }
    }

    func testKeepAwakeWithLidModeAndAnEndTimeFitsThePanel() throws {
        for notch in [true, false] {
            let (vm, p) = try panel("caffeine") {
                Self.everythingOn(&$0, icons: .sun)
                $0.caffeine.mode = .display
                $0.caffeine.lid = .on
                $0.caffeine.untilMs = Int(Date().timeIntervalSince1970 * 1000) + 23 * 3_600_000
            }
            p.settingsSection = .keepAwake
            p.hasNotch = notch
            assertFits(SettingsTab(vm: vm, model: p), "Settings › Keep awake, lid on with an end time, notch \(notch)")
        }
    }

    func testTheNotesTabFitsThePanel() async throws {
        let (_, p) = try panel("idle") { $0.settings.notes.enabled = true }
        let fake = FakeNotes()
        for i in 0..<40 { fake.set("n\(i)", "Note \(i)\n" + String(repeating: "line\n", count: 60)) }
        let store = NotesStore(source: fake)
        p.app?.notes = store
        await store.refresh()
        assertFits(NotesTab(model: p), "Notes list")
        await store.openNote("n0")
        assertFits(NotesTab(model: p), "Notes editor")
        store.edit("Mine")
        fake.set("n0", "Theirs")
        await store.flush()
        XCTAssertNotNil(store.conflict)
        assertFits(NotesTab(model: p), "Notes conflict")
    }

    func testATruncatedApprovalFitsThePanel() throws {
        var r = try XCTUnwrap(try fixture("approval").agents.pending.first)
        r.truncated = true
        r.detail = String(repeating: "x\n", count: 80)
        for id in ["s", "antigravity:s"] {
            r.sessionId = id
            assertFits(ApprovalView(request: r, send: { _ in }), "truncated approval, \(id)")
        }
    }

    /// The kind filter must not push the row past either window's width.
    func testTheClipboardRowFitsBothWindows() throws {
        let (vm, p) = try panel("idle")
        let popup = CGSize(
            width: ClipboardPopupView.size.width - 2 * NSpace.l, height: ClipboardPopupView.size.height - 2 * NSpace.l)
        for (name, size, view) in [
            ("tab", room, ClipboardTab(vm: vm, model: p)),
            ("window", popup, ClipboardTab(vm: vm, model: p, afterCopy: {})),
        ] {
            let fit = NSHostingController(rootView: view).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(fit.width, size.width, name)
            XCTAssertLessThanOrEqual(fit.height, size.height, name)
        }
        // Without Accessibility the window also carries the caption below the tab.
        let hint = NSHostingController(rootView: PasteHint(open: {})).sizeThatFits(in: popup)
        XCTAssertLessThanOrEqual(hint.width, popup.width)
        let above = CGSize(width: popup.width, height: popup.height - hint.height - NSpace.m)
        let tab = NSHostingController(rootView: ClipboardTab(vm: vm, model: p, afterCopy: {}))
        XCTAssertLessThanOrEqual(tab.sizeThatFits(in: above).height, above.height)
    }

    func testARunningCountdownFitsThePanel() throws {
        var (vm, p) = try panel("idle")
        vm.timer.runState = .running
        vm.timer.endsAtMs = 1_000_000
        p.timerPane = .countdown
        assertFits(TimerTab(vm: vm, model: p), "Timer, running countdown")
    }

    /// Every tile kind at every size, each preset, edit mode and the
    /// catalogue get built (a view that never finishes would hang here).
    func testEveryHomeTileAndTheEditorFitThePanel() throws {
        for name in ["media", "body", "day"] {
            let (vm0, p) = try panel(name)
            var vm = vm0
            Self.everythingOn(&vm, icons: .sun)
            var lists = HomeConfig.presets.map(\.tiles) + [HomeConfig.default.tiles]
            lists.append([HomeTile([.timer, .agents, .notification, .usage, .awake], .small, auto: true)])
            for k in TileKind.allCases { for size in HomeConfig.sizes(k) { lists.append([HomeTile(k, size)]) } }
            for tiles in lists {
                vm.settings.home.tiles = tiles
                for (editing, catalogue) in [(false, false), (true, false), (true, true)] {
                    p.homeEditing = editing
                    p.homeCatalogue = catalogue
                    assertFits(HomeTab(vm: vm, model: p), "Home \(tiles), editing \(editing), catalogue \(catalogue), \(name)")
                }
                p.homeCatalogue = false
                p.homeStackEdit = tiles[0].kind
                assertFits(HomeTab(vm: vm, model: p), "Edit Stack of \(tiles), \(name)")
                p.homeStackEdit = nil
            }
            p.endHomeEdit()
        }
    }

    func testEveryOtherTabFitsThePanel() throws {
        for name in ["idle", "media", "pomodoro", "pair", "banner", "caffeine", "calendar", "day", "body", "body-water", "body-wander"] {
            let (vm, p) = try panel(name)
            assertFits(HomeTab(vm: vm, model: p), "Home, \(name)")
            assertFits(MusicTab(vm: vm, model: p), "Music, \(name)")
            assertFits(ClipboardTab(vm: vm, model: p), "Clipboard, \(name)")
            assertFits(InboxTab(vm: vm, model: p), "Inbox, \(name)")
            for pane in TimerPane.allCases {
                p.timerPane = pane
                assertFits(TimerTab(vm: vm, model: p), "Timer › \(pane), \(name)")
            }
            for pane in AgentsPane.allCases {
                p.agentsPane = pane
                assertFits(AgentsTab(vm: vm, model: p), "Agents › \(pane), \(name)")
            }
            p.agentsPane = .usage
            for period in UsagePeriod.allCases {
                p.usagePeriod = period
                assertFits(AgentsTab(vm: vm, model: p), "Usage › \(period), \(name)")
                for group in UsageGroup.allCases where period != .now {
                    let pane = UsagePane(usage: vm.usage, period: period, thbPerUsd: 33, group: .constant(group))
                    // Below the tab's 24 pt header row and its 8 pt gap.
                    let below = CGSize(width: room.width, height: room.height - 32)
                    let h = NSHostingController(rootView: pane.frame(width: room.width)).sizeThatFits(in: below).height
                    XCTAssertLessThanOrEqual(h, below.height, "Usage › \(period) › \(group), \(name)")
                    let w = NSHostingController(rootView: pane).sizeThatFits(in: below).width
                    XCTAssertLessThanOrEqual(w, below.width + 0.5, "too wide: Usage › \(period) › \(group), \(name)")
                }
            }
        }
    }

    func testEverySessionPageFitsThePanel() throws {
        let (vm, p) = try panel("agent-activity") {
            // As long as the core lets through: a cut reply, every step.
            $0.agents.activity?["s1"]?.reply = String(repeating: "word ", count: 800)
            $0.agents.activity?["s1"]?.replyCut = true
        }
        p.agentsPane = .sessions
        assertFits(AgentsTab(vm: vm, model: p), "Sessions with activity")
        for s in vm.agents.sessions {
            p.sessionPage = s.id
            assertFits(AgentsTab(vm: vm, model: p), "Session page \(s.id)")
        }
    }

    func testTheHistoryPageFitsThePanel() throws {
        let (vm, p) = try panel("agent-history") {
            // As much as the core lets through: 200 messages, long ones.
            let long = String(repeating: "word ", count: 1600)
            $0.agents.activity?["s2"]?.history = (0..<200).map {
                HistoryTurn(role: [.user, .agent, .tool][$0 % 3], text: $0 % 3 == 2 ? "Bash \u{00B7} " + long : long)
            }
        }
        p.agentsPane = .sessions
        p.sessionPage = "s2"
        assertFits(AgentsTab(vm: vm, model: p), "Session page with its history")
    }

    func testTheWellnessPagesFitThePanel() throws {
        let (vm, p) = try panel("wellness-wander")
        assertFits(WellnessTab(vm: vm, model: p), "Overview")
        // Today's numbers are never cut, so ones that are too long show up as too wide.
        for times in [10.0, 100] {
            var big = vm
            big.wellness?.series = (vm.wellness?.series ?? []).map {
                WellnessSeries(metric: $0.metric, values: $0.values.map { $0.map { $0 * times } })
            }
            assertFits(WellnessTab(vm: big, model: p), "Overview, numbers x \(times)")
            // Few topics take other places on the page.
            for kept in 1...4 {
                var few = big
                few.wellness?.series.removeSubrange(kept...)
                assertFits(WellnessTab(vm: few, model: p), "Overview, \(kept) series x \(times)")
            }
        }
        for t in WellnessTopic.allCases {
            p.showWellness(numbers: true, topic: t)
            assertFits(WellnessTab(vm: vm, model: p), "All numbers, \(t)")
        }
    }

    /// Every Utilities pane and Homebrew's page, with every switch on (Homebrew, battery, build folders).
    func testEveryUtilitiesPaneFitsThePanel() throws {
        let (_, p) = try panel("utilities") { OverflowTests.everythingOn(&$0, icons: .sun) }
        p.app?.mac = .sample()
        p.app?.audio = AudioDevices(system: StandInAudio(), report: { _ in })
        p.app?.mixer = VolumeMixer(system: StandInMixer(), defaults: MixerTests.defaults())
        p.app?.equalizer = Equalizer(system: StandInEqualizer())
        XCTAssertEqual(p.utilityPanes, UtilityPane.allCases)
        for pane in UtilityPane.allCases {
            p.utilityPane = pane
            assertFits(MacTab(model: p), "Utilities › \(pane)")
        }
        // The Equalizer on a long-named preset, on a built-in being edited, and with Delete armed; the mixer with every app on one.
        p.utilityPane = .eq
        p.eqSelect("p99")
        assertFits(MacTab(model: p), "Utilities › Equalizer, a long name")
        p.eqDelete()
        assertFits(MacTab(model: p), "Utilities › Equalizer, Delete armed")
        p.eqSelect("bass_boost")
        p.eqSetBand(0, 12)
        assertFits(MacTab(model: p), "Utilities › Equalizer, Save as new preset")
        p.eqSelect("p0")
        p.app?.mixer?.read()
        for app in p.app?.mixer?.apps ?? [] { p.app?.mixer?.setEQ(app.id, "p99") }
        p.utilityPane = .mixer
        assertFits(MacTab(model: p), "Utilities › Volume mixer, apps on a long-named preset")
        p.macPage = .brew
        assertFits(MacTab(model: p), "Utilities › Homebrew")
        // Nothing read yet, and every reading failed.
        p.macPage = .main
        let probe = FakeMacProbe()
        probe.portsAnswer = .failed
        p.app?.mac = MacStore(probe: probe)
        for pane in UtilityPane.allCases {
            p.utilityPane = pane
            assertFits(MacTab(model: p), "Utilities › \(pane), nothing read")
        }
    }

    /// The Shelf off, empty, a few files (one missing, one picked) and full, in both styles.
    func testEveryShelfStateFitsThePanel() throws {
        for island in [false, true] {
            let (_, p) = try panel("idle") { $0.settings.appearance.notchStyle = island ? .island : .attached }
            assertFits(ShelfTab(model: p), "Shelf off, island \(island)")
            let (_, on) = try panel("idle") {
                $0.settings.shelf.enabled = true
                $0.settings.appearance.notchStyle = island ? .island : .attached
            }
            for (label, store) in [
                ("empty", FileShelfStore(file: nil)), ("some", .sample(count: 4, pick: 1)), ("full", .sample(count: FileShelf.cap)),
            ] {
                on.app?.shelf = store
                store.notice = "Shelf is full: \(FileShelf.cap) files at most."
                assertFits(ShelfTab(model: on), "Shelf \(label), island \(island)")
            }
        }
    }

    func testEveryCalendarPageFitsThePanel() throws {
        for name in ["calendar", "calendar-detail", "idle"] {
            let (vm, p) = try panel(name) { $0.settings.calendar.enabled = true }
            let key = vm.calendar.events.first?.key ?? "0-none"
            for page in [CalendarPage.list, .event(key), .edit(key), .new] {
                p.calendarPage = page
                assertFits(CalendarTab(vm: vm, model: p), "Calendar › \(page), \(name)")
            }
            p.app?.calendarAccess = .denied
            assertFits(CalendarTab(vm: vm, model: p), "Calendar, no permission")
        }
        // A detail with as much as the core lets through.
        let (vm, p) = try panel("calendar-detail") {
            $0.calendar.detail?.notes = Array(repeating: String(repeating: "word ", count: 40), count: 40)
                .joined(separator: "\n")
            let someone = $0.calendar.detail!.attendees[0]
            $0.calendar.detail?.attendees = Array(repeating: someone, count: 30)
            $0.calendar.detail?.attendeesMore = 12
            $0.calendar.detail?.title = String(repeating: "Long title ", count: 12)
            $0.calendar.detail?.url = "https://" + String(repeating: "a", count: 290)
        }
        p.calendarPage = .event(vm.calendar.detail!.key)
        assertFits(CalendarTab(vm: vm, model: p), "Calendar, the longest detail")
    }

    /// Every page on and the most switches beside a 185 pt camera notch.
    /// The bar's smallest width holds the spacer that keeps the icons off
    /// the camera. Six pages fit; the rest go under the grid button.
    func testTheTabBarWithEveryTabOnBesideACameraNotch() throws {
        for island in [false, true] {
            let (_, p) = try panel("idle") {
                Self.everythingOn(&$0, icons: .sun)
                $0.settings.appearance.notchStyle = island ? .island : .attached
                $0.settings.tabBar.toggles = [.keepAwake, .focus]
            }
            p.hasNotch = true
            p.notch = CGSize(width: 185, height: 32)
            let fits = TabBar.fits(hasNotch: true, island: island)
            XCTAssertEqual(TabBar.left(p.view?.settings, fits: fits).count, island ? TabBarConfig.allPages.count : 6)
            p.togglePin()
            p.moreOpen = true
            let bar = TabBar(model: p, ear: NotchGeometry.expandedEar).frame(height: 32)
            let smallest = NSHostingController(rootView: bar).sizeThatFits(in: CGSize(width: 0, height: 32)).width
            // Room for a third switch, which the core allows.
            let third = NB.barButton + NSpace.xs
            print(
                "tab bar, every tab, \(island ? "island" : "attached"): needs \(smallest) + \(third) of \(NotchGeometry.expandedSize.width) pt"
            )
            XCTAssertLessThanOrEqual(smallest + third, NotchGeometry.expandedSize.width)
        }
    }

    func testTheCheckNoticesAViewThatIsTooTall() {
        // Guards the test itself: a fixed column taller than the room must
        // be reported, and the same column in a scroll view must not.
        let tall = VStack(spacing: 0) { ForEach(0..<20, id: \.self) { _ in Color.clear.frame(height: 26) } }
        XCTAssertGreaterThan(height(tall), room.height)
        XCTAssertLessThanOrEqual(height(NotchScroll { tall }), room.height)
        let wide = Color.clear.frame(width: room.width + 1, height: 26)
        XCTAssertGreaterThan(NSHostingController(rootView: wide).sizeThatFits(in: room).width, room.width)
    }
}
