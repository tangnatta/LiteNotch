import AppKit
import Combine
import Foundation

// The waiting dot says a Claude Code session wants the user. It should go
// once they have gone to that session, however they got there: a click in
// the notch (see `PanelState.openSession` and `openNotification`), or by
// bringing the session's terminal forward themselves, which is noticed here.
// Event-driven: it looks only when an app comes to the front, or when a
// session starts waiting while its terminal already is in front.

public enum AgentAttention {
    /// The session an agent notification is about; nil for other sources.
    public static func session(of n: NotificationItem) -> String? {
        guard n.source == "agent", let group = n.group, group.hasPrefix("agent-") else { return nil }
        let id = String(group.dropFirst("agent-".count))
        return id.isEmpty ? nil : id
    }

    /// Sessions that keep the dot on: waiting for a reply, or with a notice
    /// not read yet.
    public static func waiting(in vm: ViewModel) -> [AgentSession] {
        let unread = Set(vm.inbox.history.filter { !$0.read }.compactMap(session(of:)))
        return vm.agents.sessions.filter { $0.status == .waitingInput || unread.contains($0.id) }
    }

    /// Which of `sessions` (all in the app now in front) the user is looking
    /// at. With the front tab's device known, only the session on it, plus
    /// any whose device is unknown. Without it (another terminal, or no
    /// permission to ask), all of them: the app is in front, and that is
    /// the most that can be told.
    public static func attended(_ sessions: [AgentSession], frontTTY: String?) -> [AgentSession] {
        guard let frontTTY else { return sessions }
        return sessions.filter { $0.tty == nil || $0.tty == frontTTY }
    }

    /// Whether to ask `bundleId` which tab is in front for the usage
    /// gauges: only a terminal that can be asked, and only while one of its
    /// live sessions has a known device, so nothing is asked for nothing.
    public static func wantsFrontTab(_ bundleId: String?, in vm: ViewModel?) -> Bool {
        guard let bundleId, TerminalWindow.frontScript(bundleId: bundleId) != nil, let vm else { return false }
        return vm.agents.sessions.contains { $0.app == bundleId && $0.status != .ended && $0.tty != nil }
    }
}

/// VS Code has no tab or device to ask, but its window title names the
/// workspace folder (`● file.rs — LiteNotch — Visual Studio Code` by
/// default, other separators with a custom `window.title`).
public enum EditorWindow {
    public static let apps: Set<String> = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]

    /// The folder `title` names among `projects` (the live sessions' folder
    /// names), else `""`: a window known to be none of theirs.
    public static func folder(in title: String, projects: [String]) -> String {
        // Remote and workspace suffixes (`api [SSH: box]`, `api (Workspace)`) are not part of the name.
        var t = title.replacingOccurrences(of: #"\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: " (Workspace)", with: "")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "●• ").union(.whitespaces))
        let seps = [" — ", " – ", " - ", " | ", " · "]
        let padded = " — " + t + " — "
        // A whole segment between separators; longest first, so `my - app` is not taken for `app`.
        return projects.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.first { p in
            seps.contains { a in seps.contains { b in padded.contains(a + p + b) } }
        } ?? ""
    }

    /// The focused window's title of the front `bundleId`, only when
    /// Accessibility is already allowed (never asks).
    static func frontTitle(bundleId: String) -> String? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
            app.bundleIdentifier == bundleId
        else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &window) == .success,
            let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success
        else { return nil }
        return title as? String
    }
}

/// Clears the dot for sessions whose terminal window the user brings forward.
public final class AgentAttentionObserver {
    private weak var model: AppModel?
    private let frontmost: () -> String?
    private let frontTTY: (String, @escaping (String?) -> Void) -> Void
    private let frontTitle: (String) -> String?
    private var cancellables: Set<AnyCancellable> = []
    private var observer: NSObjectProtocol?

    public convenience init(model: AppModel) {
        self.init(
            model: model,
            frontmost: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
            frontTTY: TerminalWindow.frontTTY(bundleId:done:),
            frontTitle: EditorWindow.frontTitle(bundleId:))
    }

    init(
        model: AppModel, frontmost: @escaping () -> String?,
        frontTTY: @escaping (String, @escaping (String?) -> Void) -> Void,
        frontTitle: @escaping (String) -> String? = { _ in nil }
    ) {
        self.model = model
        self.frontmost = frontmost
        self.frontTTY = frontTTY
        self.frontTitle = frontTitle
    }

    deinit { stop() }

    /// Main thread.
    public func start() {
        guard observer == nil, let model else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.model?.send(.frontApp(bundleId: app?.bundleIdentifier))
            self?.askFrontTab(app?.bundleIdentifier)
            self?.model?.claudeWeb.appCameForward(app?.bundleIdentifier)
            self?.model?.antigravity.appCameForward(app?.bundleIdentifier)
            self?.cameForward(app?.bundleIdentifier)
        }
        model.send(.frontApp(bundleId: frontmost()))
        // The first view model arrives a moment after start; read for the
        // app already in front then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.model?.claudeWeb.appCameForward(self.frontmost())
            // Whether Antigravity's commands wait in the notch depends on its preset.
            self.model?.antigravity.refresh()
        }
        // A session that starts waiting while the user is already in its
        // terminal: no app comes forward, so look now.
        model.$view
            .map { vm in vm.map { $0.waiting ? AgentAttention.waiting(in: $0).map(\.id) : [] } ?? [] }
            .removeDuplicates()
            .filter { !$0.isEmpty }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.cameForward(self?.frontmost()) }
            .store(in: &cancellables)
        // Sessions starting or ending in the terminal already in front: ask
        // its tab again, so the gauges appear or go without an app switch.
        model.$view
            .map { vm in vm?.agents.sessions.filter { $0.status != .ended }.map { "\($0.id) \($0.tty ?? "")" } ?? [] }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.askFrontTab(self?.frontmost()) }
            .store(in: &cancellables)
    }

    /// The usage gauges follow the front tab: tell the core its device.
    /// Without an answer the core keeps the app-level rule.
    func askFrontTab(_ bundleId: String?) {
        if let bundleId, EditorWindow.apps.contains(bundleId) { return askFrontWindow(bundleId) }
        guard let bundleId, AgentAttention.wantsFrontTab(bundleId, in: model?.view) else { return }
        frontTTY(bundleId) { [weak self] tty in
            guard let self, let tty, TerminalWindow.validTTY(tty), self.frontmost() == bundleId else { return }
            self.model?.send(.frontApp(bundleId: bundleId, tty: tty))
        }
    }

    /// VS Code: the folder its focused window names, matched against its
    /// live sessions. No title (no Accessibility) leaves the app-level rule.
    /// Switching windows while it stays in front is not noticed.
    func askFrontWindow(_ bundleId: String) {
        let projects =
            model?.view?.agents.sessions.filter { $0.app == bundleId && $0.status != .ended }.map(\.project) ?? []
        guard !projects.isEmpty, let title = frontTitle(bundleId) else { return }
        model?.send(.frontApp(bundleId: bundleId, window: EditorWindow.folder(in: title, projects: projects)))
    }

    public func stop() {
        cancellables.removeAll()
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    /// An app is in front: mark the waiting sessions the user can now see.
    func cameForward(_ bundleId: String?) {
        guard let bundleId, let model, let vm = model.view, vm.waiting else { return }
        let here = AgentAttention.waiting(in: vm).filter { $0.app == bundleId }
        guard !here.isEmpty else { return }
        let seen: ([AgentSession]) -> Void = { [weak model] sessions in
            sessions.forEach { model?.send(.agentSeen(sessionId: $0.id)) }
        }
        // Ask which tab is in front only where that can narrow it down.
        guard TerminalWindow.frontScript(bundleId: bundleId) != nil, here.contains(where: { $0.tty != nil }) else {
            return seen(here)
        }
        frontTTY(bundleId) { tty in seen(AgentAttention.attended(here, frontTTY: tty)) }
    }
}
