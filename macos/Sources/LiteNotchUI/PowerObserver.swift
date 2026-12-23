import Foundation
import IOKit.ps

/// Tells the core the battery's charge and whether the charger is in, on
/// the system's power-source notice only (no polling). Macs without a
/// battery send nothing.
public final class PowerObserver {
    private weak var model: AppModel?
    private var source: CFRunLoopSource?
    private var last: Reading?

    public struct Reading: Equatable {
        public var percent: Int
        public var plugged: Bool
    }

    public init(model: AppModel) { self.model = model }

    /// The internal battery's reading from IOKit's power-source list.
    public static func reading(_ sources: [[String: Any]]) -> Reading? {
        guard
            let battery = sources.first(where: {
                $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType && $0[kIOPSIsPresentKey] as? Bool != false
            }),
            let now = battery[kIOPSCurrentCapacityKey] as? Int, let max = battery[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return nil }
        let plugged = battery[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        return Reading(percent: min(100, Swift.max(0, now * 100 / max)), plugged: plugged)
    }

    public func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard
            let s = IOPSNotificationCreateRunLoopSource(
                { ctx in
                    guard let ctx else { return }
                    Unmanaged<PowerObserver>.fromOpaque(ctx).takeUnretainedValue().read()
                }, context)?.takeRetainedValue()
        else { return }
        source = s
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode)
        read()
    }

    public func stop() {
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .defaultMode) }
        source = nil
    }

    private func read() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        guard let r = Self.reading(sources), r != last else { return }
        last = r
        model?.send(.powerStatus(percent: r.percent, plugged: r.plugged))
    }
}
