import Foundation
import Observation

/// Trakt.tv scrobbling (Pro): what you watch in Cinera is added to your
/// Trakt history. Sign-in uses Trakt's device-code flow (enter a code on
/// trakt.tv/activate). Disabled when TraktSecrets holds placeholders.
@MainActor
@Observable
public final class TraktService {
    public static let shared = TraktService()

    public private(set) var userName: String?
    public private(set) var pendingCode: String?
    public private(set) var verificationURL: URL?
    public var lastError: String?
    public var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "trakt.enabled") } }

    public var isConfigured: Bool { !TraktSecrets.clientId.hasPrefix("YOUR_") }
    public var isSignedIn: Bool { Keychain.get("trakt.access") != nil }
    public var isActive: Bool { isConfigured && isSignedIn && enabled && ProStore.shared.isPro }

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    private let api = URL(string: "https://api.trakt.tv")!

    private init() {
        enabled = UserDefaults.standard.object(forKey: "trakt.enabled") as? Bool ?? true
        userName = UserDefaults.standard.string(forKey: "trakt.user")
    }

    // MARK: Auth

    private struct DeviceCode: Decodable {
        let device_code: String; let user_code: String; let verification_url: String
        let expires_in: Int; let interval: Int
    }
    private struct Token: Decodable {
        let access_token: String; let refresh_token: String; let expires_in: Int; let created_at: Int
    }

    public func beginSignIn() async {
        lastError = nil
        do {
            let code: DeviceCode = try await post("/oauth/device/code", ["client_id": TraktSecrets.clientId], auth: false)
            pendingCode = code.user_code
            verificationURL = URL(string: code.verification_url)
            pollTask?.cancel()
            pollTask = Task { await poll(code) }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func cancelSignIn() {
        pollTask?.cancel()
        pendingCode = nil
    }

    private func poll(_ code: DeviceCode) async {
        let deadline = Date().addingTimeInterval(Double(code.expires_in))
        while !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(for: .seconds(code.interval))
            var req = URLRequest(url: api.appendingPathComponent("/oauth/device/token"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "code": code.device_code, "client_id": TraktSecrets.clientId, "client_secret": TraktSecrets.clientSecret])
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let status = (resp as? HTTPURLResponse)?.statusCode else { continue }
            if status == 200, let t = try? JSONDecoder().decode(Token.self, from: data) {
                store(t)
                pendingCode = nil
                await loadUser()
                return
            }
            if status == 404 || status == 410 || status == 418 { break }   // invalid / expired / denied
        }
        if !Task.isCancelled { pendingCode = nil; lastError = "Trakt sign-in timed out. Try again." }
    }

    private func store(_ t: Token) {
        Keychain.set(t.access_token, for: "trakt.access")
        Keychain.set(t.refresh_token, for: "trakt.refresh")
        UserDefaults.standard.set(Double(t.created_at + t.expires_in), forKey: "trakt.expires")
    }

    private func refreshIfNeeded() async {
        let exp = UserDefaults.standard.double(forKey: "trakt.expires")
        guard exp > 0, Date().timeIntervalSince1970 > exp - 86_400, let refresh = Keychain.get("trakt.refresh") else { return }
        if let t: Token = try? await post("/oauth/token", [
            "refresh_token": refresh, "client_id": TraktSecrets.clientId, "client_secret": TraktSecrets.clientSecret,
            "redirect_uri": "urn:ietf:wg:oauth:2.0:oob", "grant_type": "refresh_token"], auth: false) {
            store(t)
        }
    }

    private func loadUser() async {
        struct Settings: Decodable { struct U: Decodable { let username: String }; let user: U }
        if let s: Settings = try? await get("/users/settings") {
            userName = s.user.username
            UserDefaults.standard.set(s.user.username, forKey: "trakt.user")
        }
    }

    public func signOut() {
        Keychain.delete("trakt.access")
        Keychain.delete("trakt.refresh")
        UserDefaults.standard.removeObject(forKey: "trakt.user")
        userName = nil
    }

    // MARK: Scrobble

    public enum Action: String { case start, pause, stop }

    /// Sends a scrobble for a film or episode. Trakt marks it watched when a
    /// stop arrives above 80%.
    public func scrobble(_ action: Action, item: BaseItem, progress: Double) {
        guard isActive, let body = Self.body(for: item, progress: progress) else { return }
        Task {
            await refreshIfNeeded()
            _ = try? await postRaw("/scrobble/\(action.rawValue)", body)
        }
    }

    static func body(for item: BaseItem, progress: Double) -> [String: Any]? {
        var ids: [String: Any] = [:]
        if let v = item.providerId("Tmdb"), let n = Int(v) { ids["tmdb"] = n }
        if let v = item.providerId("Imdb") { ids["imdb"] = v }
        if let v = item.providerId("Tvdb"), let n = Int(v) { ids["tvdb"] = n }
        guard !ids.isEmpty else { return nil }
        let key = item.isEpisode ? "episode" : "movie"
        return [key: ["ids": ids], "progress": min(max(progress, 0), 100)]
    }

    // MARK: HTTP

    private func request(_ path: String, method: String, auth: Bool) -> URLRequest {
        var req = URLRequest(url: api.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2", forHTTPHeaderField: "trakt-api-version")
        req.setValue(TraktSecrets.clientId, forHTTPHeaderField: "trakt-api-key")
        if auth, let t = Keychain.get("trakt.access") { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        return req
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: Any], auth: Bool = true) async throws -> T {
        let data = try await postRaw(path, body, auth: auth)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    private func postRaw(_ path: String, _ body: [String: Any], auth: Bool = true) async throws -> Data {
        var req = request(path, method: "POST", auth: auth)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw JellyfinError.message("Trakt returned an error.")
        }
        return data
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let (data, _) = try await URLSession.shared.data(for: request(path, method: "GET", auth: true))
        return try JSONDecoder().decode(T.self, from: data)
    }
}
