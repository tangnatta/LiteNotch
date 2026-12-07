import Foundation
import Security

/// Claude.ai accounts' usage limits, read with the session key the user
/// pasted in Settings › Agents (opt-in; nothing happens without a key).
///
/// The key lives only in the Keychain and in this file's requests: it is
/// never sent to the core, saved in the settings or shown. Requests go to
/// claude.ai only, over HTTPS, without cookies of their own, and are made
/// when the user comes to Claude Desktop, adds an account or asks
/// for a refresh; never on a timer. The core gets the answer's body and
/// does all the reading (`usage::parse_claude_web`). The interface is
/// claude.ai's own and undocumented, so it may stop working.
public enum ClaudeWeb {
    public static let host = "claude.ai"
    static let maxBody = 64 * 1024

    /// The key as pasted, either bare or as `sessionKey=…`; nil unless it
    /// looks like one (a cookie value, nothing that could add a header).
    public static func cleanKey(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("sessionKey=") { s.removeFirst("sessionKey=".count) }
        if let semi = s.firstIndex(of: ";") { s = String(s[..<semi]) }
        let ok = s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
        return ok && (20...512).contains(s.count) ? s : nil
    }

    /// An organization id from claude.ai, accepted only in its plain form
    /// so it can go into a URL path.
    static func orgIds(_ data: Data) -> [String] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { $0["uuid"] as? String }.filter(plainId)
    }

    /// Letters, digits and `-` only, 1 to 64 characters: safe in a URL path.
    static func plainId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    /// `var` only so tests can answer for claude.ai (`ClaudeWebFetchTests`).
    nonisolated(unsafe) static var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 20
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static func get(_ path: String, key: String) async -> (Int, Data)? {
        guard let url = URL(string: "https://\(host)\(path)") else { return nil }
        var r = URLRequest(url: url)
        r.setValue("sessionKey=\(key)", forHTTPHeaderField: "Cookie")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: r),
            let http = response as? HTTPURLResponse,
            http.url?.host == host, http.url?.scheme == "https",
            data.count <= maxBody
        else { return nil }
        return (http.statusCode, data)
    }

    /// The usage answer's body for the account behind `key`, or why there
    /// is none. `org`: the organization to ask first (the one Claude Desktop
    /// uses), when known.
    public static func fetch(key: String, org: String? = nil) async -> (body: String?, error: String?) {
        if let org, let (s, body) = await get("/api/organizations/\(org)/usage", key: key), s == 200,
            let text = String(data: body, encoding: .utf8), text.contains("five_hour") || text.contains("limits")
        {
            return (text, nil)
        }
        guard let (status, data) = await get("/api/organizations", key: key) else {
            return (nil, "Could not reach claude.ai")
        }
        if status == 401 || status == 403 { return (nil, "Session key expired or not accepted") }
        guard status == 200 else { return (nil, "claude.ai answered \(status)") }
        // An account can belong to several organizations; the one with a
        // subscription is the one whose usage answer has the windows.
        for org in orgIds(data).prefix(4) {
            if let (s, body) = await get("/api/organizations/\(org)/usage", key: key), s == 200,
                let text = String(data: body, encoding: .utf8), text.contains("five_hour")
            {
                return (text, nil)
            }
        }
        return (nil, "No usage limits on this account")
    }
}

/// Refuses every redirect. The requests carry a session key or a token in
/// their headers; following a redirect could send it to another host before
/// the answer's host is checked. A redirect is returned as the answer
/// instead, and its status is reported as an error.
/// Unit-tested only: neither server has been seen to redirect.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Claude Code's own login, used read-only to ask Anthropic's usage
/// endpoint for the terminal account's limits (opt-in, Settings › Agents).
/// The status line gives them only while a session is busy, and drops the
/// 5-hour window once it resets; this fills the gaps.
///
/// The token is read with Apple's `security` tool from Claude Code's
/// Keychain item (so macOS asks about `security`, once, not about each
/// LiteNotch build), kept in memory for one request, never sent to the
/// core, and never renewed: renewing it would sign Claude Code out. An
/// expired token waits for Claude Code to renew it. Requests go to
/// api.anthropic.com only. The endpoint is undocumented.
public enum ClaudeCodeLogin {
    public static let host = "api.anthropic.com"
    static let service = "Claude Code-credentials"

    /// The access token in Claude Code's saved login, or why there is none.
    static func parse(_ data: Data, nowMs: Int) -> (token: String?, error: String?, expired: Bool) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let login = obj["claudeAiOauth"] as? [String: Any],
            let token = login["accessToken"] as? String
        else { return (nil, "Claude Code\u{2019}s login is not in a known form", false) }
        if let expires = (login["expiresAt"] as? NSNumber)?.int64Value, expires <= Int64(nowMs) {
            return (nil, "Claude Code\u{2019}s login expired; it renews on its next request", true)
        }
        if let scopes = login["scopes"] as? [String], !scopes.contains("user:profile") {
            return (nil, "This Claude Code login cannot read usage", false)
        }
        let plain = token.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == ".")
        }
        guard plain, (20...4096).contains(token.count) else {
            return (nil, "Claude Code\u{2019}s login is not in a known form", false)
        }
        return (token, nil, false)
    }

    static func readToken() -> (token: String?, error: String?, expired: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service, "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (nil, "Could not read Claude Code\u{2019}s login", false) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        // Also what a Deny gives. macOS does not remember a Deny for the
        // `security` tool, so the caller stops asking (`noLogin`).
        guard p.terminationStatus == 0 else {
            return (nil, "LiteNotch was not allowed to read Claude Code\u{2019}s login", false)
        }
        return parse(data, nowMs: Int(Date().timeIntervalSince1970 * 1000))
    }

    /// The usage answer's body, or why there is none; `retryAfter` when
    /// asked to wait (429); `noLogin` when the login could not be read from
    /// the Keychain (denied, missing, unknown form), so that automatic
    /// readings stop asking macOS again.
    public static func fetch() async -> OAuthResult {
        let read = await Task.detached { readToken() }.value
        guard let token = read.token else {
            return OAuthResult(body: nil, error: read.error, retryAfter: nil, noLogin: !read.expired)
        }
        guard let url = URL(string: "https://\(host)/api/oauth/usage") else { return OAuthResult(body: nil, error: "Bad address") }
        var r = URLRequest(url: url)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await ClaudeWeb.session.data(for: r),
            let http = response as? HTTPURLResponse, http.url?.host == host, http.url?.scheme == "https"
        else { return OAuthResult(body: nil, error: "Could not reach Anthropic") }
        switch http.statusCode {
        case 200 where data.count <= ClaudeWeb.maxBody:
            return OAuthResult(body: String(data: data, encoding: .utf8), error: nil)
        case 429:
            let wait = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0
            return OAuthResult(body: nil, error: "Anthropic asked to wait; trying again later", retryAfter: wait)
        case 401, 403:
            return OAuthResult(body: nil, error: "Claude Code\u{2019}s login was not accepted")
        default:
            return OAuthResult(body: nil, error: "Anthropic answered \(http.statusCode)")
        }
    }
}

/// One reading of Claude Code's usage (`ClaudeCodeLogin.fetch`).
public struct OAuthResult {
    public var body: String?
    public var error: String?
    public var retryAfter: TimeInterval? = nil
    public var noLogin = false
}

/// Reads accounts when asked, at most once a minute each unless forced.
public final class ClaudeWebRefresher {
    private weak var model: AppModel?
    private var last: [String: Date] = [:]
    private var running: Set<String> = []
    /// Accounts whose sign-in could not be read (a Deny, or not signed in):
    /// automatic readings skip them, since macOS would ask again every time
    /// and does not remember a Deny for `security`. A forced reading
    /// (Connect, Refresh) tries again.
    private var paused: Set<String> = []
    /// Swapped in tests.
    var fetch: (String, String?) async -> (body: String?, error: String?) = ClaudeWeb.fetch(key:org:)
    /// The session key (and organization) for an account: Claude Desktop's
    /// own sign-in, read fresh each time. Only that account can be added.
    var loadKey: (String) -> (key: String?, org: String?, error: String?) = { id in
        if id == ClaudeAppSignIn.accountId { return ClaudeAppSignIn.read() }
        return (nil, nil, "Only Claude Desktop\u{2019}s sign-in can be read")
    }

    init(model: AppModel) { self.model = model }

    /// Main thread.
    public func refresh(_ ids: [String], force: Bool = false) {
        for id in ids where !running.contains(id) {
            if force { paused.remove(id) } else if paused.contains(id) { continue }
            if !force, let t = last[id], Date().timeIntervalSince(t) < 60 { continue }
            running.insert(id)
            last[id] = Date()
            Task { @MainActor [weak self, fetch, loadKey] in
                // Off the main thread: `security` may wait for the user.
                let login = await Task.detached { loadKey(id) }.value
                guard let key = login.key else {
                    self?.running.remove(id)
                    self?.paused.insert(id)
                    self?.model?.send(.claudeWebUsage(account: id, body: nil, error: login.error ?? "No session key saved"))
                    return
                }
                let r = await fetch(key, login.org)
                self?.running.remove(id)
                self?.model?.send(.claudeWebUsage(account: id, body: r.body, error: r.error))
            }
        }
    }

    // MARK: Claude Code's login

    private var oauthLast: Date?
    private var oauthBlockedUntil: Date?
    private var oauthBackoff: TimeInterval = 300
    private var oauthRunning = false
    /// Claude Code's login could not be read: automatic readings stop until
    /// a forced one (Connect, Show limits), as for `paused` above.
    private var oauthPaused = false
    /// Swapped in tests.
    var fetchOAuth: () async -> OAuthResult = ClaudeCodeLogin.fetch

    /// At most once every 3 minutes; after a 429 not before the wait is
    /// over (at least 5 minutes, doubling to 30), even when forced. The
    /// backoff is unit-tested only: no real 429 has been seen yet.
    public func refreshOAuth(force: Bool = false, now: Date = Date()) {
        guard !oauthRunning else { return }
        if force { oauthPaused = false } else if oauthPaused { return }
        if let until = oauthBlockedUntil, now < until { return }
        if !force, let t = oauthLast, now.timeIntervalSince(t) < 180 { return }
        oauthRunning = true
        oauthLast = now
        Task { @MainActor [weak self, fetchOAuth] in
            let r = await fetchOAuth()
            guard let self else { return }
            self.oauthRunning = false
            if r.noLogin { self.oauthPaused = true }
            if let wait = r.retryAfter {
                // `Retry-After` capped at 30 minutes: a huge one would stop readings until a restart.
                self.oauthBlockedUntil = now.addingTimeInterval(max(min(wait, 1800), self.oauthBackoff))
                self.oauthBackoff = min(self.oauthBackoff * 2, 1800)
            } else if r.body != nil {
                self.oauthBackoff = 300
            }
            self.model?.send(.claudeOauthUsage(body: r.body, error: r.error))
        }
    }

    /// An app came to the front. The Claude desktop app: read its
    /// Claude.ai account. A terminal running a Claude Code session, with
    /// the login reading on: read it unless the status line has both
    /// windows, current, from the last 3 minutes.
    public func appCameForward(_ bundleId: String?) {
        guard let bundleId, let vm = model?.view else { return }
        if bundleId == "com.anthropic.claudefordesktop" {
            refreshActive()
            return
        }
        let agent = vm.settings.agent
        let latest = vm.agents.sessions.filter { $0.app == bundleId && $0.status != .ended }
            .max { $0.lastEventMs < $1.lastEventMs }
        let claude = latest.map { !$0.id.contains(":") } ?? Self.terminalApps.contains(bundleId)
        guard agent.oauthUsage, agent.usageGauges, claude else { return }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        let current = [vm.usage.fiveHour, vm.usage.sevenDay].allSatisfy { ($0?.resetsAtMs ?? 0) > now }
        if !(current && now - vm.usage.updatedMs < 180_000) { refreshOAuth() }
    }

    /// Mirrors `state::TERMINAL_APPS` (checked by `ParityTests`).
    public static let terminalApps: [String] = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.github.wez.wezterm",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.jetbrains.intellij",
    ]

    /// The account Claude Desktop uses.
    public func refreshActive() {
        guard let id = model?.view?.settings.agent.webActive else { return }
        refresh([id])
    }
}
