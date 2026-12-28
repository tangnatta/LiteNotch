import XCTest

@testable import LiteNotchUI

private final class FakeCamera: CameraSystem {
    var running = false
    var changed: (() -> Void)?
    func inUse() -> Bool { running }
    func watch(_ changed: @escaping () -> Void) { self.changed = changed }
    func unwatch() { changed = nil }
}

final class CameraUseTests: XCTestCase {
    func testTheCameraIsReportedOnceEachTimeItChanges() throws {
        let fake = FakeCamera()
        var said: [Bool] = []
        let use = CameraUse(system: fake) { said.append($0) }
        use.start()
        fake.changed?()
        fake.running = true
        fake.changed?()
        fake.changed?()
        fake.running = false
        fake.changed?()
        XCTAssertEqual(said, [false, true, false])
        use.stop()
        XCTAssertNil(fake.changed)
        let json = ShellCommand.cameraInUse(true).encode()
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(o["cmd"] as? String, "camera_in_use")
        XCTAssertEqual(o["on"] as? Bool, true)
    }

    func testTheRealCameraSystemAnswersAndStops() {
        let system = CoreMediaIOSystem()
        system.watch {}
        _ = system.inUse()
        system.unwatch()
    }
}
