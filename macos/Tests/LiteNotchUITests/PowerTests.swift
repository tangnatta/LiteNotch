import IOKit.ps
import XCTest

@testable import LiteNotchUI

final class PowerTests: XCTestCase {
    private func battery(_ now: Int, _ max: Int, _ state: String) -> [String: Any] {
        [
            kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true, kIOPSCurrentCapacityKey: now,
            kIOPSMaxCapacityKey: max, kIOPSPowerSourceStateKey: state,
        ]
    }

    func testTheInternalBatteryIsRead() {
        XCTAssertEqual(
            PowerObserver.reading([battery(42, 100, kIOPSACPowerValue)]), .init(percent: 42, plugged: true))
        XCTAssertEqual(
            PowerObserver.reading([battery(1, 4, kIOPSBatteryPowerValue)]), .init(percent: 25, plugged: false))
        XCTAssertNil(PowerObserver.reading([]), "a Mac without a battery sends nothing")
        XCTAssertNil(PowerObserver.reading([battery(5, 0, kIOPSACPowerValue)]))
        var ups = battery(50, 100, kIOPSBatteryPowerValue)
        ups[kIOPSTypeKey] = kIOPSUPSType
        XCTAssertNil(PowerObserver.reading([ups]), "a UPS is not the Mac's battery")
    }

    func testTheCommandIsWhatTheCoreReads() throws {
        let json = ShellCommand.powerStatus(percent: 20, plugged: false).encode()
        let d = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(d["cmd"] as? String, "power_status")
        XCTAssertEqual(d["percent"] as? Int, 20)
        XCTAssertEqual(d["plugged"] as? Bool, false)
    }

    func testEachLineHasItsOwnBattery() {
        XCTAssertEqual(ClosedActivityView.batterySymbol("Charging"), "battery.100percent.bolt")
        XCTAssertEqual(ClosedActivityView.batterySymbol("10% left"), "battery.25percent")
        XCTAssertTrue(PeekKind.battery.isNudge)
    }
}
