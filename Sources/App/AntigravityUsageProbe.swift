import Darwin
import Foundation
import VibeScrollCore

/// Reads Antigravity's quota from Antigravity itself.
///
/// Antigravity's editor asks its own language server — a process it runs on
/// this machine — how much of each model's quota is left. This asks the same
/// server the same question. What that involves, stated plainly because it
/// is the user's call:
///
/// - It reads the per-run token Antigravity writes for its editor in
///   `~/.gemini/antigravity/daemon/`, and sends it back to that server.
/// - The request goes to `127.0.0.1` and nowhere else. The server's
///   certificate is self-signed, and is accepted for loopback only.
/// - The endpoint is internal to Antigravity, so an update can change or
///   remove it; the probe then simply shows nothing.
///
/// Reading the quota changes nothing. The one thing ever written is a
/// conversation's name, when the user renames it in the notch. The response also carries the account's name and email, which
/// are never read. With Antigravity closed there is no server and no reading,
/// and the badge leaves the notch rather than showing a stale figure.
@MainActor
final class AntigravityUsageProbe: ObservableObject {
    static let shared = AntigravityUsageProbe()

    @Published private(set) var snapshot: QuotaSnapshot?
    /// Why the last poll found nothing, for the Settings caption only.
    @Published private(set) var lastError: String?

    /// A made-up reading for `vibescroll notch`.
    func showSample(_ sample: QuotaSnapshot?) { snapshot = sample }

    /// Local and cheap, but the server may ask Google in turn: two minutes.
    private static let pollInterval: TimeInterval = 120
    private var timer: Timer?

    /// Off by default, like the Claude probe: it reads another app's token.
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: enabledKey) {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            enabled ? start() : stop()
        }
    }
    private static let enabledKey = "vibescroll.antigravityQuotaEnabled"

    func start() {
        guard enabled, timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { _ in
            Task { @MainActor in AntigravityUsageProbe.shared.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        snapshot = nil
        lastError = nil
    }

    func poll() {
        guard enabled else { return }
        Task { [weak self] in
            let result = await Self.fetch()
            await MainActor.run {
                guard let self, self.enabled else { return }
                switch result {
                case .success(let snapshot):
                    self.snapshot = snapshot
                    self.lastError = nil
                case .failure(let error):
                    // Gone rather than stale: a closed Antigravity has no
                    // quota worth showing beside the camera.
                    self.snapshot = nil
                    self.lastError = error.message
                }
            }
        }
    }

    // MARK: - Fetching

    struct ProbeError: Error {
        let message: String
    }

    private nonisolated static func fetch() async -> Result<QuotaSnapshot, ProbeError> {
        guard let hub = liveHub() else {
            return .failure(ProbeError(message: String(localized: "Antigravity is not running.")))
        }
        do {
            let (data, response) = try await session.data(for: hub.statusRequest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let snapshot = AntigravityUsageParser.parse(json, now: Date())
            else {
                return .failure(ProbeError(message: String(localized: "Antigravity did not report a quota.")))
            }
            return .success(snapshot)
        } catch {
            return .failure(ProbeError(message: String(localized: "Antigravity did not report a quota.")))
        }
    }

    /// Names a conversation in Antigravity. Only ever on the user's own
    /// rename, so it does not wait on the quota setting. False when
    /// Antigravity is closed or turned it down.
    nonisolated static func rename(conversationID: String, to title: String) async -> Bool {
        guard let hub = liveHub(),
              let (_, response) = try? await session.data(
                for: hub.renameRequest(conversationID: conversationID, title: title))
        else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// The discovery file of a server that is still running, newest first.
    /// A crashed Antigravity can leave its file behind.
    private nonisolated static func liveHub() -> AntigravityHub? {
        let directory = URL(fileURLWithPath: AntigravityHub.daemonDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let modified = { (url: URL) in
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files
            .filter { AntigravityHub.isDiscoveryFile($0.lastPathComponent) }
            .sorted { modified($0) > modified($1) }
            .lazy
            .compactMap { (try? Data(contentsOf: $0)).flatMap(AntigravityHub.parse) }
            .first { kill($0.pid, 0) == 0 || errno == EPERM }
    }

    /// No cookies, no cache, and a delegate that accepts the server's
    /// self-signed certificate — for 127.0.0.1 and nothing else.
    private nonisolated static let session = URLSession(
        configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 5
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            return configuration
        }(),
        delegate: LoopbackTrust(), delegateQueue: nil)
}

/// Trusts a self-signed certificate on loopback, and nowhere else.
private final class LoopbackTrust: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == "127.0.0.1",
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

/// Every quota reading the app has, in the order the notch shows them.
enum QuotaReadings {
    @MainActor static var snapshots: [QuotaSnapshot] {
        [UsageProbe.shared.snapshot, AntigravityUsageProbe.shared.snapshot].compactMap { $0 }
    }
}
