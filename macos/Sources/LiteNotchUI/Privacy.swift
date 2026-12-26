import AppKit
import ApplicationServices
import SwiftUI

/// What macOS says about one permission, read without ever asking.
public enum PermissionState: Equatable {
    case allowed, refused, notAsked
    /// macOS cannot tell now (an app that is not running) or nothing was read.
    case unknown

    var label: String {
        switch self {
        case .allowed: return "Allowed"
        case .refused: return "Not allowed"
        case .notAsked: return "Not asked yet"
        case .unknown: return "Asks when first used"
        }
    }
}

/// The permissions that are read from the system, not the core. Filled by
/// `PrivacyText.readSystem` off the main thread when Settings › Privacy
/// opens; tests and snapshots leave it empty.
public struct PermissionSnapshot: Equatable {
    public var accessibility: Bool?
    /// By bundle id: Terminal, iTerm2, Notes.
    public var automation: [String: PermissionState] = [:]

    public init(accessibility: Bool? = nil, automation: [String: PermissionState] = [:]) {
        self.accessibility = accessibility
        self.automation = automation
    }
}

/// One row of Settings › Privacy's permission list.
struct PermissionRow: Equatable {
    var title: String
    var symbol: String
    var state: String
    var granted: Bool
    /// What it lets LiteNotch do.
    var what: String
    var usedBy: String
    /// Privacy & Security pane to open; nil for none.
    var pane: String?
}

/// One option that is on and talks to another machine.
struct OnlineRow: Equatable {
    var host: String
    var what: String
    /// Only to a process on this Mac.
    var local = false
    /// The switch that turns it off right here, or else the section that does.
    var toggle: WritableKeyPath<Settings, Bool>?
    var section: SettingsSection?
}

public enum PrivacyText {
    static let terminals: [(id: String, name: String)] = [
        ("com.apple.Terminal", "Terminal"), ("com.googlecode.iterm2", "iTerm2"), ("com.apple.Notes", "Notes"),
    ]

    /// Never puts up a permission question (`AXIsProcessTrusted` and
    /// `AEDeterminePermissionToAutomateTarget` with asking off). Slow: not
    /// for the main thread.
    public static func readSystem() -> PermissionSnapshot {
        var s = PermissionSnapshot(accessibility: AXIsProcessTrusted())
        for t in terminals { s.automation[t.id] = automation(t.id) }
        return s
    }

    private static func automation(_ bundleId: String) -> PermissionState {
        var target = AEDesc()
        let made = Array(bundleId.utf8).withUnsafeBytes {
            AECreateDesc(typeApplicationBundleID, $0.baseAddress, $0.count, &target)
        }
        guard made == noErr else { return .unknown }
        defer { AEDisposeDesc(&target) }
        return state(AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false))
    }

    /// The answer's meaning (`procNotFound`: the app is not running, so macOS cannot say).
    static func state(_ status: OSStatus) -> PermissionState {
        switch status {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .refused
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknown
        }
    }

    static func permissions(
        _ snap: PermissionSnapshot, calendar: CalendarAccess, login: LoginItemStatus, settings: Settings
    ) -> [PermissionRow] {
        let ax: (String, Bool) =
            switch snap.accessibility {
            case true?: ("Allowed", true)
            case false?: ("Not allowed", false)
            case nil: ("Unknown", false)
            }
        let cal: (String, Bool) =
            switch calendar {
            case .granted: ("Allowed", true)
            case .denied: ("Not allowed", false)
            case .unknown: (settings.calendar.enabled ? "Asking\u{2026}" : "Not asked yet", false)
            }
        let apps = terminals.map { "\($0.name): \((snap.automation[$0.id] ?? .unknown).label.lowercased())" }
        let anyApp = terminals.contains { snap.automation[$0.id] == .allowed }
        let codeKey = settings.agent.oauthUsage
        let desktopKey = settings.agent.webAccounts.contains { $0.id == ClaudeAppSignIn.accountId }
        let keychainUsers = [codeKey ? "Claude Code" : nil, desktopKey ? "Claude Desktop" : nil].compactMap { $0 }
        return [
            PermissionRow(
                title: "Accessibility", symbol: "accessibility", state: ax.0, granted: ax.1,
                what: "Reads other apps\u{2019} banners and pastes from the clipboard shortcut.",
                usedBy: "Notifications from other apps, clipboard shortcut", pane: "Privacy_Accessibility"),
            PermissionRow(
                title: "Calendars", symbol: "calendar", state: cal.0, granted: cal.1,
                what: "Reads events for reminders and the Calendar tab; writes only from its own buttons.",
                usedBy: "Calendar, quiet during meetings", pane: "Privacy_Calendars"),
            PermissionRow(
                title: "Automation", symbol: "applescript", state: apps.joined(separator: ", "), granted: anyApp,
                what: "Raises an agent\u{2019}s terminal tab; reads and writes Apple Notes.",
                usedBy: "Agent sessions, Notes tab", pane: "Privacy_Automation"),
            PermissionRow(
                title: "Keychain", symbol: "key",
                state: keychainUsers.isEmpty ? "Not used" : "Read for " + keychainUsers.joined(separator: " and "),
                granted: !keychainUsers.isEmpty,
                what:
                    "Reads an agent\u{2019}s sign-in with /usr/bin/security to show its limits. macOS asks each time unless you chose Always Allow.",
                usedBy: "Claude Code and Claude Desktop limits (Settings \u{203A} Agents)", pane: nil),
            PermissionRow(
                title: LoginItemStatus.title, symbol: "power",
                state: login.isOn ? "On" : login == .needsApproval ? "Needs approval" : "Off",
                granted: login.isOn, what: "Starts LiteNotch when you log in.", usedBy: "Settings \u{203A} General",
                pane: nil),
        ]
    }

    /// Every option that is on and sends something off this Mac (CLAUDE.md
    /// "Outgoing requests"), plus Antigravity's, which stays on it.
    static func online(_ s: Settings) -> [OnlineRow] {
        var rows: [OnlineRow] = []
        if s.general.checkUpdates {
            rows.append(.init(host: "GitHub", what: "Checks for a new version once a day.", toggle: \.general.checkUpdates))
        }
        if s.media.lyrics {
            rows.append(.init(host: "lrclib.net", what: "The song\u{2019}s title, artist, album and length.", toggle: \.media.lyrics))
        }
        if s.agent.webAccounts.contains(where: { $0.id == ClaudeAppSignIn.accountId }) {
            rows.append(.init(host: "claude.ai", what: "Claude Desktop\u{2019}s usage limits.", section: .agents))
        }
        if s.agent.oauthUsage {
            rows.append(.init(host: "api.anthropic.com", what: "Claude Code\u{2019}s usage limits.", section: .agents))
        }
        if s.mac.enabled {
            rows.append(.init(host: "Apple software update", what: "The Utilities tab\u{2019}s macOS update check.", section: .utilities))
            if s.mac.brew {
                rows.append(
                    .init(host: "formulae.brew.sh", what: "Only if Homebrew\u{2019}s own cache is missing.", toggle: \.mac.brew))
            }
        }
        if s.agent.antigravityUsage {
            rows.append(
                .init(
                    host: "Antigravity on this Mac", what: "Its limits, from its own server on 127.0.0.1. Nothing leaves the Mac.",
                    local: true, section: .agents))
        }
        return rows
    }
}

/// A permission: icon, name and state, what it does and for which features,
/// and the button that opens its page in System Settings.
struct PermissionRowView: View {
    let row: PermissionRow

    var body: some View {
        HStack(alignment: .top, spacing: NSpace.m) {
            Image(systemName: row.symbol).glyph(NGlyph.small).foregroundStyle(NT.text2)
                .frame(width: NControl.small, height: NControl.small)
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                HStack(spacing: NSpace.s) {
                    Text(verbatim: row.title).nfont(.body).foregroundStyle(NT.text1)
                    Spacer(minLength: NSpace.xs)
                    if let pane = row.pane {
                        TextPill(title: "Open", tint: NT.text1, height: NControl.small) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .help("Opens Privacy & Security in System Settings")
                    }
                }
                Text(verbatim: row.state).nfont(.captionStrong).foregroundStyle(row.granted ? NT.allow : NT.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: "\(row.what) Used by: \(row.usedBy).").nfont(.caption).foregroundStyle(NB.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
