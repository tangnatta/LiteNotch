import Foundation

/// Tells the core macOS's thermal state: once at start (the baseline), then
/// on the system's change notice only (no polling).
public final class ThermalObserver {
    private weak var model: AppModel?
    private var token: NSObjectProtocol?
    private var last: String?

    public init(model: AppModel) { self.model = model }

    static func level(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "nominal"
        }
    }

    public func start() {
        guard token == nil else { return }
        // Read first: the notice is only posted to a process that has asked.
        report(ProcessInfo.processInfo.thermalState)
        token = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.report(ProcessInfo.processInfo.thermalState) }
    }

    public func stop() {
        if let t = token { NotificationCenter.default.removeObserver(t) }
        token = nil
    }

    func report(_ state: ProcessInfo.ThermalState) {
        let level = Self.level(state)
        guard level != last else { return }
        last = level
        model?.send(.thermal(level: level))
    }
}
