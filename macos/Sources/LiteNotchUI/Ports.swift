import Foundation

// Utilities › Listening ports: the TCP ports this user's processes listen
// on, from `lsof -F pcn`, read only while the page or its overview card is
// shown (`MacStore.readPorts`), never on a timer. Read-only: nothing here
// can stop a process.

/// One listening port of one process; v4 and v6 on the same port are one.
public struct ListeningPort: Equatable, Identifiable, Sendable {
    public var pid: Int32
    /// The process's name, as untrusted text made visible (`MacText.visible`).
    public var name: String
    public var port: Int
    /// Only this Mac can reach it (bound to 127.0.0.1 or ::1).
    public var local: Bool
    public var id: String { "\(pid):\(port)" }
}

public enum PortsState: Equatable, Sendable {
    case unknown
    case failed
    case listed([ListeningPort])
}

public enum PortsText {
    /// The fixed command: no shell, no `PATH`.
    static let lsof = "/usr/sbin/lsof"
    static let arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]
    /// The least time between two readings.
    public static let minSecs: TimeInterval = 3
    static let nameMax = 60
    static let rowsMax = 200

    /// `lsof -F pcn` output: `p<pid>`, `c<command>`, then `n<address>:<port>`
    /// per socket (`f` lines and anything else are skipped). Sorted by port,
    /// then name; a port on v4 and v6 is listed once, local only if both are.
    public static func parse(_ out: String) -> [ListeningPort] {
        var found: [String: ListeningPort] = [:]
        var pid: Int32?
        var name = ""
        for line in out.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p":
                pid = Int32(value).flatMap { $0 > 0 ? $0 : nil }
                name = ""
            case "c": name = String(MacText.visible(value).prefix(nameMax))
            case "n":
                guard let pid, let (host, port) = address(value) else { continue }
                let local = host == "127.0.0.1" || host == "[::1]" || host == "localhost"
                let p = ListeningPort(pid: pid, name: name.isEmpty ? "pid \(pid)" : name, port: port, local: local)
                if let old = found[p.id] { found[p.id]?.local = old.local && local } else { found[p.id] = p }
            default: continue
            }
        }
        return Array(
            found.values.sorted { ($0.port, $0.name, $0.pid) < ($1.port, $1.name, $1.pid) }.prefix(rowsMax))
    }

    /// `*:3000`, `127.0.0.1:5432`, `[::1]:8080` → host and port; nil otherwise.
    static func address(_ s: String) -> (String, Int)? {
        guard let colon = s.lastIndex(of: ":"), let port = Int(s[s.index(after: colon)...]), (1...65535).contains(port)
        else { return nil }
        let host = String(s[..<colon])
        return host.isEmpty ? nil : (host, port)
    }

    public static func summary(_ s: PortsState) -> String {
        switch s {
        case .unknown: return "Reading\u{2026}"
        case .failed: return "Could not read"
        case .listed(let p): return p.isEmpty ? "None open" : "\(p.count) open"
        }
    }
}
