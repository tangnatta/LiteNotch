import XCTest

@testable import LiteNotchUI

final class ThermalTests: XCTestCase {
    func testEveryStateHasTheCoresName() throws {
        let states: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        XCTAssertEqual(states.map(ThermalObserver.level), ["nominal", "fair", "serious", "critical"])
        let json = ShellCommand.thermal(level: "serious").encode()
        let d = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(d["cmd"] as? String, "thermal")
        XCTAssertEqual(d["level"] as? String, "serious")
        XCTAssertTrue(PeekKind.thermal.isNudge)
    }

    @MainActor func testStartReportsAndStops() {
        let model = AppModel(bridge: MockBridge())
        let observer = ThermalObserver(model: model)
        observer.start()
        observer.start()
        observer.stop()
    }
}
