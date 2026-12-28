import CoreMediaIO
import Foundation

/// What `CameraUse` asks CoreMediaIO.
public protocol CameraSystem: AnyObject {
    /// Some camera is running (any app).
    func inUse() -> Bool
    /// Calls `changed` on the main queue when a camera starts or stops, or
    /// one is plugged in or out.
    func watch(_ changed: @escaping () -> Void)
    func unwatch()
}

/// Tells the core whether a camera is running, on change only (no polling).
/// It never opens a camera, so it needs no permission.
public final class CameraUse {
    private let system: CameraSystem
    private let report: (Bool) -> Void
    private var last: Bool?
    private var started = false

    public init(system: CameraSystem, report: @escaping (Bool) -> Void) {
        self.system = system
        self.report = report
    }

    public func start() {
        guard !started else { return }
        started = true
        system.watch { [weak self] in self?.refresh() }
        refresh()
    }

    public func stop() {
        started = false
        system.unwatch()
    }

    private func refresh() {
        let on = system.inUse()
        guard started, on != last else { return }
        last = on
        report(on)
    }
}

/// CoreMediaIO itself.
public final class CoreMediaIOSystem: CameraSystem {
    private var list: CMIOObjectPropertyListenerBlock?
    /// One per device, on whether it is running; renewed when the list changes.
    private var running: [(CMIOObjectID, CMIOObjectPropertyListenerBlock)] = []

    public init() {}

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static let system = CMIOObjectID(kCMIOObjectSystemObject)

    private func devices() -> [CMIOObjectID] {
        var a = Self.address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(Self.system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(Self.system, &a, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    public func inUse() -> Bool {
        devices().contains { id in
            var a = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var value: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            return CMIOObjectGetPropertyData(id, &a, 0, nil, size, &used, &value) == noErr && value != 0
        }
    }

    private func watchRunning(_ changed: @escaping () -> Void) {
        unwatchRunning()
        for id in devices() {
            var a = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            let block: CMIOObjectPropertyListenerBlock = { _, _ in changed() }
            if CMIOObjectAddPropertyListenerBlock(id, &a, .main, block) == noErr { running.append((id, block)) }
        }
    }

    private func unwatchRunning() {
        for (id, block) in running {
            var a = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            CMIOObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
        running = []
    }

    public func watch(_ changed: @escaping () -> Void) {
        unwatch()
        watchRunning(changed)
        var a = Self.address(kCMIOHardwarePropertyDevices)
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.watchRunning(changed)
            changed()
        }
        if CMIOObjectAddPropertyListenerBlock(Self.system, &a, .main, block) == noErr { list = block }
    }

    public func unwatch() {
        unwatchRunning()
        if let block = list {
            var a = Self.address(kCMIOHardwarePropertyDevices)
            CMIOObjectRemovePropertyListenerBlock(Self.system, &a, .main, block)
        }
        list = nil
    }
}
