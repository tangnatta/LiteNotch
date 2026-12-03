import CLiteNotch
import XCTest

@testable import LiteNotchUI

/// Collects the view models the core delivers on its own thread.
private final class Views {
    private let lock = NSCondition()
    private var latest: ViewModel?
    private(set) var undecodable = 0

    func receive(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        if let vm = try? ViewModel.decode(data) { latest = vm } else { undecodable += 1 }
        lock.broadcast()
    }

    /// Waits until the newest view model satisfies `test`.
    func wait(_ test: (ViewModel) -> Bool, timeout: TimeInterval = 5) -> ViewModel? {
        let deadline = Date(timeIntervalSinceNow: timeout)
        lock.lock()
        defer { lock.unlock() }
        while true {
            if let vm = latest, test(vm) { return vm }
            if !lock.wait(until: deadline) { return nil }
        }
    }
}

private let callback: @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Void = { json, context in
    guard let json, let context else { return }
    Unmanaged<Views>.fromOpaque(context).takeUnretainedValue()
        .receive(Data(bytes: json, count: strlen(json)))
}

/// Starts the Rust runtime through `ln_start` / `ln_send` / `ln_stop`, as the
/// app does, with a temporary home and data directory, and decodes what it
/// sends back with the shell's own `ViewModel`.
final class FFITests: XCTestCase {
    func testCommandsGoThroughTheRealCore() throws {
        // Short: the socket path inside must fit a Unix socket address (104 bytes).
        let home = URL(fileURLWithPath: "/tmp/ln-ffi-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let config: [String: String] = [
            "home": home.path,
            "cli_path": "/usr/bin/true",
            "data_dir": home.appendingPathComponent("data").path,
        ]
        let json = try XCTUnwrap(
            String(data: JSONSerialization.data(withJSONObject: config), encoding: .utf8))

        let views = Views()
        let context = Unmanaged.passRetained(views)
        defer { context.release() }
        XCTAssertTrue(json.withCString { ln_start($0, callback, context.toOpaque()) })
        XCTAssertFalse(json.withCString { ln_start($0, callback, context.toOpaque()) }, "already started")
        var stopped = false
        defer { if !stopped { ln_stop() } }
        func send(_ command: ShellCommand) -> Bool { command.encode().withCString { ln_send($0) } }

        let first = try XCTUnwrap(views.wait { _ in true }, "no view model after ln_start")
        XCTAssertEqual(first.timer.runState, .stopped)

        XCTAssertTrue(send(.timerSet(secs: 120)))
        XCTAssertTrue(send(.timerToggle))
        let timer = try XCTUnwrap(views.wait { $0.timer.runState == .running })
        XCTAssertEqual(timer.timer.durationSecs, 120)
        XCTAssertNotNil(timer.timer.endsAtMs)

        XCTAssertTrue(send(.pomodoroToggle))
        let focus = try XCTUnwrap(views.wait { $0.pomodoro.runState == .running })
        XCTAssertEqual(focus.pomodoro.phase, .focus)

        var settings = focus.settings
        settings.sound.name = settings.sound.name == "Ping" ? "Pop" : "Ping"
        XCTAssertTrue(send(.setSettings(settings)))
        XCTAssertNotNil(views.wait { $0.settings.sound.name == settings.sound.name }, "settings not applied")

        XCTAssertFalse("{\"cmd\":\"no_such_command\"}".withCString { ln_send($0) })
        XCTAssertFalse("not json".withCString { ln_send($0) })
        XCTAssertEqual(views.undecodable, 0, "the shell could not decode a view model from the core")

        ln_stop()
        stopped = true
        XCTAssertFalse(send(.timerReset), "ln_send after ln_stop")
        // Stopped means stopped: it can start again.
        XCTAssertTrue(json.withCString { ln_start($0, callback, context.toOpaque()) })
        ln_stop()
    }
}
