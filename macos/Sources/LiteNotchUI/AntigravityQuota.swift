import Foundation

/// Antigravity's limits, asked of its own `language_server` on this Mac.
/// Each running server leaves `~/.gemini/antigravity/daemon/hub_<port>.json`
/// with its pid, local port and an access token; old files stay behind, so
/// only one whose process is alive counts. The request goes to 127.0.0.1
/// only and the token is never stored or sent on. Undocumented, so it may
/// break with an Antigravity update; then no limits show.
enum AntigravityQuota {
    static let service = "/exa.language_server_pb.LanguageServerService/"
    static let path = service + "RetrieveUserQuotaSummary"
    /// The permission preset (`{"globalPreset":"AGENT_PERMISSION_PRESET_TURBO"}`).
    static let permissionsPath = service + "GetPermissionSettings"

    struct Daemon: Equatable {
        var port: Int
        var token: String
    }

    static var daemonDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/daemon")
    }

    /// The live server's port and token, from the files in `dir`.
    static func liveDaemon(
        in dir: URL, alive: (Int32) -> Bool = { kill($0, 0) == 0 }
    ) -> Daemon? {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.lastPathComponent.hasPrefix("hub_") && url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), data.count < 4096,
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let pid = obj["pid"] as? Int, pid > 0, alive(Int32(pid)),
                let port = obj["httpPort"] as? Int, (1...65535).contains(port),
                let token = obj["csrfToken"] as? String, !token.isEmpty, token.count < 256
            else { continue }
            return Daemon(port: port, token: token)
        }
        return nil
    }

    static func request(_ d: Daemon, path: String = path) -> URLRequest? {
        guard let url = URL(string: "http://127.0.0.1:\(d.port)\(path)") else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 5)
        r.httpMethod = "POST"
        r.httpBody = Data("{}".utf8)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        r.setValue(d.token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        return r
    }

    /// The quota answer's body and the permission preset, each nil when it
    /// could not be read (Antigravity not running, an error).
    static func fetch() async -> Reading {
        guard let d = liveDaemon(in: daemonDir) else { return Reading() }
        async let quota = get(d, path)
        async let permissions = get(d, permissionsPath)
        return Reading(quota: await quota, preset: preset(await permissions))
    }

    struct Reading: Equatable {
        var quota: String?
        var preset: String?
    }

    /// `globalPreset` from the permission answer.
    static func preset(_ body: String?) -> String? {
        guard let data = body?.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj["globalPreset"] as? String
    }

    private static func get(_ d: Daemon, _ path: String) async -> String? {
        guard let req = request(d, path: path) else { return nil }
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        let session = URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, resp) = try? await session.data(for: req),
            (resp as? HTTPURLResponse)?.statusCode == 200, data.count <= 64 * 1024
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// When Antigravity's limits and permission preset are read (the preset
/// decides whether its commands wait in the notch): when it comes to the front, on
/// Connect and when Agents › Usage opens; at most once a minute unless
/// forced, never on a timer.
public final class AntigravityQuotaReader {
    private weak var model: AppModel?
    private var last: Date?
    private var running = false
    /// Swapped in tests.
    var fetch: () async -> AntigravityQuota.Reading = AntigravityQuota.fetch

    static let bundleId = "com.google.antigravity"

    init(model: AppModel) { self.model = model }

    public func refresh(force: Bool = false, now: Date = Date()) {
        guard !running, model?.view?.settings.agent.antigravityUsage == true else { return }
        if !force, let last, now.timeIntervalSince(last) < 60 { return }
        running = true
        last = now
        Task { @MainActor [weak self, fetch] in
            let r = await fetch()
            guard let self else { return }
            self.running = false
            if let preset = r.preset { self.model?.send(.antigravityPermissions(preset: preset)) }
            if let body = r.quota { self.model?.send(.antigravityQuota(body: body)) }
        }
    }

    public func appCameForward(_ bundleId: String?) {
        if bundleId == Self.bundleId { refresh() }
    }
}
