import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Utilities › Listening ports: the `lsof -F pcn` parser, the store's
/// reading rule, and the Overview card in every state.
@MainActor
final class PortsTests: XCTestCase {
    func testNormalOutputIsReadSortedByPort() {
        let out = "p923\ncrapportd\nf12\nn*:49163\np985\ncControlCenter\nf9\nn*:7000\nf11\nn127.0.0.1:5000\n"
        let l = PortsText.parse(out)
        XCTAssertEqual(l.map(\.port), [5000, 7000, 49163])
        XCTAssertEqual(l.map(\.name), ["ControlCenter", "ControlCenter", "rapportd"])
        XCTAssertEqual(l.map(\.pid), [985, 985, 923])
        XCTAssertEqual(l.map(\.local), [true, false, false])
    }

    func testIPv6AndTheSamePortOnBothAreOne() {
        let out = "p10\ncnode\nf1\nn127.0.0.1:3000\nf2\nn[::1]:3000\nf3\nn[::1]:9229\np11\ncpython\nn*:8000\nn[::]:8000\n"
        let l = PortsText.parse(out)
        XCTAssertEqual(l.map(\.id), ["10:3000", "11:8000", "10:9229"])
        XCTAssertEqual(l.map(\.local), [true, false, true])
        // One side open makes the port open.
        XCTAssertEqual(PortsText.parse("p1\ncx\nn127.0.0.1:80\nn*:80\n").first?.local, false)
        // Two processes on one port (SO_REUSEPORT) stay two rows.
        XCTAssertEqual(PortsText.parse("p1\nca\nn*:80\np2\ncb\nn*:80\n").count, 2)
    }

    func testNoOutputAndGarbageGiveNothing() {
        XCTAssertEqual(PortsText.parse(""), [])
        XCTAssertEqual(PortsText.parse("\n\n"), [])
        XCTAssertEqual(PortsText.parse("lsof: WARNING: can't stat()\nhello\n:::\n"), [])
        XCTAssertEqual(PortsText.parse("n*:80\n"), [], "an address before any pid")
        XCTAssertEqual(PortsText.parse("pabc\ncx\nn*:80\n"), [], "a pid that is not a number")
        XCTAssertEqual(PortsText.parse("p-4\ncx\nn*:80\n"), [], "a negative pid")
        XCTAssertEqual(PortsText.parse("p0\ncx\nn*:80\n"), [], "pid 0")
        XCTAssertEqual(PortsText.parse("p1\ncx\nn*:0\nn*:70000\nn*:\nn:80\nn*:http\n"), [], "ports out of range or not numbers")
        XCTAssertEqual(PortsText.parse("p1\nn*:22\n").first?.name, "pid 1", "no command line")
    }

    func testOddProcessNamesAreMadeVisibleAndCapped() {
        let l = PortsText.parse("p5\ncev\u{202E}il\u{7}x\nn*:1\np6\nc" + String(repeating: "a", count: 500) + "\nn*:2\n")
        XCTAssertFalse(l[0].name.unicodeScalars.contains { $0 == "\u{202E}" || $0 == "\u{7}" })
        XCTAssertEqual(l[1].name.count, PortsText.nameMax)
        XCTAssertEqual(PortsText.parse("p7\nc日本 サーバ\nn*:3\n").first?.name, "日本 サーバ")
    }

    func testAHugeListIsCapped() {
        let out = (1...500).map { "p\($0)\ncx\nn*:\($0)" }.joined(separator: "\n")
        XCTAssertEqual(PortsText.parse(out).count, PortsText.rowsMax)
    }

    func testSummaryInEveryState() {
        XCTAssertEqual(PortsText.summary(.unknown), "Reading\u{2026}")
        XCTAssertEqual(PortsText.summary(.failed), "Could not read")
        XCTAssertEqual(PortsText.summary(.listed([])), "None open")
        XCTAssertEqual(PortsText.summary(.listed([ListeningPort(pid: 1, name: "a", port: 1, local: true)])), "1 open")
    }

    /// Read when shown, not again within `minSecs`, again with force or later; a failure is kept.
    func testTheStoreReadsOnDemandAndNotTooOften() async {
        let probe = FakeMacProbe()
        let store = MacStore(probe: probe)
        XCTAssertEqual(store.ports, .unknown)
        let t = Date()
        probe.portsAnswer = .listed([ListeningPort(pid: 1, name: "node", port: 3000, local: true)])
        await store.readPorts(now: t)
        XCTAssertEqual(probe.portsCalls, 1)
        XCTAssertEqual(PortsText.summary(store.ports), "1 open")
        await store.readPorts(now: t.addingTimeInterval(1))
        XCTAssertEqual(probe.portsCalls, 1, "too soon")
        probe.portsAnswer = .failed
        await store.readPorts(force: true, now: t.addingTimeInterval(1))
        XCTAssertEqual(store.ports, .failed)
        await store.readPorts(now: t.addingTimeInterval(1 + PortsText.minSecs))
        XCTAssertEqual(probe.portsCalls, 3)
        XCTAssertFalse(store.readingPorts)
    }

    /// The real command on this Mac: it runs, ends in time, and lists something or nothing.
    func testTheRealCommandAnswers() async {
        let s = await SystemMacProbe().listeningPorts()
        XCTAssertNotEqual(s, .failed)
        XCTAssertNotEqual(s, .unknown)
    }

    /// Every card's figure and line, from nothing read to huge numbers.
    func testOverviewCardsInEveryState() async {
        let probe = FakeMacProbe()
        let empty = MacStore(probe: probe)
        let pane = MacPane(store: empty, buildRoot: "", page: .constant(.main))
        XCTAssertEqual(pane.summary(.disk).0, "\u{2013}")
        XCTAssertEqual(pane.summary(.updates).1, "Checking")
        XCTAssertEqual(pane.summary(.clean).1, "Nothing to clean")
        XCTAssertEqual(pane.summary(.downloads).0, "0")
        XCTAssertEqual(pane.summary(.builds).1, "No folder chosen")
        XCTAssertEqual(pane.summary(.ports).1, "Reading")
        XCTAssertEqual(pane.summary(.audio).0, "\u{2013}", "no sound devices")
        probe.portsAnswer = .failed
        probe.updateAnswer = .failed
        await empty.readPorts()
        await empty.checkUpdates()
        XCTAssertEqual(pane.summary(.ports).1, "Could not read")
        XCTAssertEqual(pane.summary(.updates).1, "Could not check")

        let full = MacStore.sample()
        let p = MacPane(store: full, buildRoot: "/Users/me/code", page: .constant(.main))
        XCTAssertEqual(p.summary(.ports).0, "3")
        XCTAssertEqual(p.summary(.ports).1, "1 on the network")
        XCTAssertEqual(p.summary(.updates).0, "3")
        XCTAssertEqual(p.summary(.updates).1, "macOS Tahoe 26.3")
        XCTAssertEqual(p.summary(.builds).1, "in 2 folders")
        XCTAssertEqual(p.summary(.clean).1, "in 11 places", "four spots and seven apps")
        XCTAssertEqual(p.summary(.downloads).0, "2")
        XCTAssertTrue(p.summary(.disk).1.hasPrefix("free of"))
        XCTAssertEqual(MacText.bytes(9_000_000_000_000_000_000).isEmpty, false, "huge sizes still format")
    }
}
