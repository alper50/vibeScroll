import Foundation

/// Where Antigravity's own language server is listening, read from the
/// discovery file it writes for its editor.
///
/// Antigravity runs a language server on loopback and records its ports and a
/// per-run CSRF token in `~/.gemini/antigravity/daemon/hub_<port>.json`. That
/// server is what Antigravity's own model picker asks for the quota it shows,
/// so it is where the quota is read from — nothing leaves the machine.
public struct AntigravityHub: Equatable, Sendable {
    public let pid: Int32
    public let httpsPort: Int
    public let csrfToken: String

    public init(pid: Int32, httpsPort: Int, csrfToken: String) {
        self.pid = pid
        self.httpsPort = httpsPort
        self.csrfToken = csrfToken
    }

    /// The folder the discovery files are in.
    public static var daemonDirectory: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".gemini/antigravity/daemon")
    }

    /// Whether a file in `daemonDirectory` is a discovery file.
    public static func isDiscoveryFile(_ name: String) -> Bool {
        name.hasPrefix("hub_") && name.hasSuffix(".json")
    }

    /// A discovery file, or `nil` for anything missing a field it needs.
    public static func parse(_ data: Data) -> AntigravityHub? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = json["pid"] as? Int, pid > 0,
              let port = json["httpsPort"] as? Int, (1...65535).contains(port),
              let token = json["csrfToken"] as? String, !token.isEmpty
        else { return nil }
        return AntigravityHub(pid: Int32(pid), httpsPort: port, csrfToken: token)
    }

    /// The quota request: the signed-in user's status, which carries each
    /// model's quota. Loopback only, whatever the file says.
    public var statusRequest: URLRequest {
        request("GetUserStatus",
                body: Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity"}}"#.utf8))
    }

    /// Names a conversation, the way Antigravity's own list does. Merged into
    /// what is stored about it, so its other details stay as they are.
    public func renameRequest(conversationID: String, title: String) -> URLRequest {
        let body: [String: Any] = ["cascadeId": conversationID,
                                   "annotations": ["title": title],
                                   "mergeAnnotations": true]
        return request("UpdateConversationAnnotations",
                       body: (try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)) ?? Data())
    }

    private func request(_ method: String, body: Data) -> URLRequest {
        var request = URLRequest(url: URL(string:
            "https://127.0.0.1:\(httpsPort)/exa.language_server_pb.LanguageServerService/\(method)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.httpBody = body
        return request
    }
}

/// Reads Antigravity's quota out of its user status.
///
/// Antigravity reports quota per model, but models share pools: every Gemini
/// model carries the same remaining fraction and reset time, and the Claude
/// models it offers carry another. So models are grouped by that pair, and
/// each group becomes one window named after the family most of its models
/// belong to — "Gemini", "Claude".
///
/// Only `cascadeModelConfigData` is read. The same response carries the
/// account's name and email; they are never looked at.
public enum AntigravityUsageParser {

    public static func parse(_ json: [String: Any], now: Date) -> QuotaSnapshot? {
        guard let status = json["userStatus"] as? [String: Any],
              let data = status["cascadeModelConfigData"] as? [String: Any],
              let models = data["clientModelConfigs"] as? [[String: Any]]
        else { return nil }

        struct Pool {
            let remaining: Double
            let resetTime: String
            var families: [String] = []
        }
        var pools: [Pool] = []
        for model in models {
            guard let quota = model["quotaInfo"] as? [String: Any] else { continue }
            // A spent pool reports no fraction at all: the wire format leaves
            // zero values out. A quota with nothing in it is a quota at zero.
            let remaining = min(max(number(quota["remainingFraction"]) ?? 0, 0), 1)
            let reset = quota["resetTime"] as? String ?? ""
            let family = Self.family(of: model["label"] as? String)
            if let index = pools.firstIndex(where: { $0.remaining == remaining && $0.resetTime == reset }) {
                pools[index].families.append(family)
            } else {
                pools.append(Pool(remaining: remaining, resetTime: reset, families: [family]))
            }
        }

        var seen: [String: Int] = [:]
        let windows = pools.map { pool -> QuotaWindow in
            var kind = mostCommon(pool.families)
            seen[kind, default: 0] += 1
            if let n = seen[kind], n > 1 { kind += "_\(n)" }
            return QuotaWindow(kind: kind,
                               percentUsed: Int(((1 - pool.remaining) * 100).rounded()),
                               // Antigravity does not grade its quota, and no
                               // threshold is invented here.
                               severity: .unknown,
                               resetsAt: ClaudeUsageParser.date(from: pool.resetTime),
                               isActive: true)
        }
        guard !windows.isEmpty else { return nil }
        return QuotaSnapshot(provider: "antigravity", displayName: "Antigravity",
                             windows: windows, checkedAt: now)
    }

    /// "Gemini 4 Neon (High)" → "gemini".
    static func family(of label: String?) -> String {
        let word = label?.split(separator: " ").first.map(String.init) ?? ""
        return word.isEmpty ? "models" : word.lowercased()
    }

    private static func mostCommon(_ families: [String]) -> String {
        var counts: [String: Int] = [:]
        for family in families { counts[family, default: 0] += 1 }
        // Ties go to whichever came first, so the name does not flicker.
        return families.max { counts[$0]! < counts[$1]! || (counts[$0]! == counts[$1]!
            && families.firstIndex(of: $0)! > families.firstIndex(of: $1)!) } ?? "models"
    }

    private static func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }
}
