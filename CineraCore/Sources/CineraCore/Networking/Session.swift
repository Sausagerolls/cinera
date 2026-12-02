import Foundation
import Security
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Identifies this app install to Jellyfin.
public enum AppIdentity {
    public static let clientName = "Cinera"

    public static let deviceId: String = {
        let key = "cinera.deviceId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let new = UUID().uuidString
        UserDefaults.standard.set(new, forKey: key)
        return new
    }()

    public static let version: String =
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

    public static let displayVersion: String = {
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        return b.map { "\(version) (\($0))" } ?? version
    }()

    @MainActor public static var deviceName: String {
        #if DEBUG
        // Test copies on public demo servers shouldn't send the real device name.
        if UserDefaults.standard.string(forKey: "shotServer") != nil { return "Cinera Test" }
        #endif
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? "Mac"
        #endif
    }

    /// Value for the `Authorization: MediaBrowser …` header.
    public static func authHeader(token: String?, deviceName: String) -> String {
        var parts = [
            "Client=\"\(clientName)\"",
            "Device=\"\(headerSafe(deviceName))\"",
            "DeviceId=\"\(deviceId)\"",
            "Version=\"\(version)\""
        ]
        if let token { parts.append("Token=\"\(token)\"") }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    /// HTTP headers must be ASCII. Device names often aren't ("Jake’s iPhone"),
    /// and servers reject such requests with 400. Fold to plain ASCII.
    static func headerSafe(_ s: String) -> String {
        let folded = s.replacingOccurrences(of: "’", with: "'")
            .applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? s
        let ascii = folded.unicodeScalars.filter { $0.isASCII && $0 != "\"" && $0.value >= 32 }
        let out = String(String.UnicodeScalarView(ascii)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "Device" : out
    }
}

/// A signed-in Jellyfin user on one server.
public struct Account: Codable, Sendable, Identifiable, Hashable {
    public var serverURL: String
    public var serverName: String?
    public var serverId: String?
    public var userId: String
    public var userName: String
    public var token: String
    public var primaryImageTag: String?

    public var id: String { serverURL + "|" + userId }

    /// Server profile picture.
    public var avatarURL: URL? {
        guard let tag = primaryImageTag, var c = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { return nil }
        c.path = (c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path) + "/Users/\(userId)/Images/Primary"
        c.queryItems = [URLQueryItem(name: "tag", value: tag), URLQueryItem(name: "fillWidth", value: "200"),
                        URLQueryItem(name: "quality", value: "90")]
        return c.url
    }
    public var url: URL? { URL(string: serverURL) }
    public var displayServer: String { serverName ?? url?.host ?? serverURL }
}

/// The signed-in server + user, and every other saved account.
/// Credentials live in the Keychain; the account list is mirrored to iCloud
/// Keychain so new devices can sign in automatically.
@MainActor
@Observable
public final class Session {
    public static let shared = Session()

    public private(set) var accounts: [Account] = []
    public private(set) var current: Account?
    public private(set) var sessionExpired = false
    /// Account whose token the server revoked, for re-sign-in.
    public private(set) var expiredAccount: Account?

    public var serverURL: URL? { current?.url ?? expiredAccount?.url }
    public var serverName: String? { current?.serverName ?? expiredAccount?.serverName }
    public var serverId: String? { current?.serverId }
    public var userId: String? { current?.userId }
    public var userName: String? { current?.userName ?? expiredAccount?.userName }
    public var accessToken: String? { current?.token }

    public var isAuthenticated: Bool { current != nil }

    /// Signed out but watching what's downloaded (no server needed).
    public private(set) var browsingDownloads = UserDefaults.standard.bool(forKey: "cinera.browsingDownloads")
    /// The library (signed in, or downloads only) rather than the sign-in screen.
    public var showsLibrary: Bool { isAuthenticated || browsingDownloads }

    /// Watch downloads without signing in: the app runs offline.
    public func browseDownloads() {
        if !browsingDownloads {
            UserDefaults.standard.set(Connectivity.shared.offlineMode, forKey: "cinera.offlineModeBefore")
        }
        browsingDownloads = true
        UserDefaults.standard.set(true, forKey: "cinera.browsingDownloads")
        Connectivity.shared.offlineMode = true
    }

    /// Back to the sign-in screen (or straight into the library once signed in).
    public func stopBrowsingDownloads() {
        guard browsingDownloads else { return }
        browsingDownloads = false
        UserDefaults.standard.set(false, forKey: "cinera.browsingDownloads")
        Connectivity.shared.offlineMode = UserDefaults.standard.bool(forKey: "cinera.offlineModeBefore")
    }

    public var client: JellyfinClient? {
        guard let c = current, let url = c.url else { return nil }
        return JellyfinClient(baseURL: url, token: c.token, userId: c.userId, deviceName: AppIdentity.deviceName)
    }

    private static let activeKey = "cinera.activeAccount"

    private init() {
        if let s = Keychain.get("accounts"), let list = try? JSONDecoder().decode([Account].self, from: Data(s.utf8)) {
            accounts = list
        } else if let s = Keychain.get("server"), let token = Keychain.get("token"), let uid = Keychain.get("userId") {
            // Migrate the single-account format.
            accounts = [Account(serverURL: s, serverName: UserDefaults.standard.string(forKey: "cinera.serverName"),
                                serverId: nil, userId: uid, userName: Keychain.get("userName") ?? "", token: token,
                                primaryImageTag: nil)]
            persist()
            for k in ["server", "token", "userId", "userName"] { Keychain.delete(k) }
        }
        let active = UserDefaults.standard.string(forKey: Self.activeKey)
        current = accounts.first { $0.id == active } ?? accounts.first
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(accounts) {
            Keychain.set(String(decoding: data, as: UTF8.self), for: "accounts")
        }
        UserDefaults.standard.set(current?.id, forKey: Self.activeKey)
        if CloudServerSync.isEnabled { CloudServerSync.save(accounts) }
    }

    // MARK: Server lookup

    /// Normalises user input ("192.168.1.5:8096", "jelly.example.com",
    /// a pasted browser link) into a server base URL.
    nonisolated public static func normalise(_ input: String, scheme: String = "http") -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = scheme + "://" + s }
        guard var comps = URLComponents(string: s), comps.host != nil else { return nil }
        comps.fragment = nil
        comps.query = nil
        var path = comps.path
        if let r = path.range(of: "/web", options: .caseInsensitive), path[r.upperBound...].isEmpty || path[r.upperBound...].hasPrefix("/") {
            path = String(path[..<r.lowerBound])
        }
        while path.hasSuffix("/") { path.removeLast() }
        comps.path = path
        return comps.url
    }

    /// True for LAN-style hosts where plain http is normal.
    nonisolated static func isLocalHost(_ host: String) -> Bool {
        if host.hasSuffix(".local") || host == "localhost" || !host.contains(".") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1])) || (parts[0] == 100 && (64...127).contains(parts[1]))
    }

    /// Finds the server and the base URL it really answers on (after redirects).
    public func probe(_ input: String) async throws -> (URL, PublicSystemInfo) {
        guard let first = Self.normalise(input) else { throw JellyfinError.invalidURL }
        var candidates = [first]
        if !input.contains("://"), let host = first.host, let https = Self.normalise(input, scheme: "https") {
            candidates = Self.isLocalHost(host) ? [first, https] : [https, first]
        }
        var lastError: Error = JellyfinError.invalidURL
        for url in candidates {
            let anon = JellyfinClient(baseURL: url, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
            do { return try await anon.discoverBase() } catch { lastError = error }
        }
        throw lastError
    }

    // MARK: Sign in

    public func signIn(server: URL, serverName: String?, username: String, password: String) async throws {
        let anon = JellyfinClient(baseURL: server, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
        let result = try await anon.authenticate(username: username, password: password)
        store(server: server, serverName: serverName, result: result)
    }

    public func signIn(server: URL, serverName: String?, quickConnectSecret: String) async throws {
        let anon = JellyfinClient(baseURL: server, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
        let result = try await anon.authenticateQuickConnect(secret: quickConnectSecret)
        store(server: server, serverName: serverName, result: result)
    }

    private func store(server: URL, serverName: String?, result: AuthenticationResult) {
        let account = Account(serverURL: server.absoluteString, serverName: serverName, serverId: result.serverId,
                              userId: result.user.id, userName: result.user.name, token: result.accessToken,
                              primaryImageTag: result.user.primaryImageTag)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        activate(account)
    }

    // MARK: Accounts

    /// Makes an account the active one.
    public func activate(_ account: Account) {
        stopBrowsingDownloads()
        ServerConnection.shared.stop()
        current = account
        sessionExpired = false
        expiredAccount = nil
        persist()
        LibraryStore.shared.reset()
        LiveTVStore.shared.reset()
        ServerAdmin.shared.reset()
        Connectivity.shared.recheck()
    }

    public func switchTo(_ account: Account) {
        guard account.id != current?.id else { return }
        activate(account)
    }

    /// Removes an account from this device. Switches to another if it was active.
    public func remove(_ account: Account) {
        let client = JellyfinClient(baseURL: account.url ?? URL(string: "http://localhost")!, token: account.token,
                                    userId: account.userId, deviceName: AppIdentity.deviceName)
        Task { try? await client.logout() }
        accounts.removeAll { $0.id == account.id }
        if current?.id == account.id {
            ServerConnection.shared.stop()
            current = accounts.first
            LibraryStore.shared.reset()
        }
        persist()
    }

    /// Picks up profile picture or name changes made on the server.
    public func refreshProfile() async {
        guard let client, let me = try? await client.currentUser(), var c = current else { return }
        guard c.primaryImageTag != me.primaryImageTag || c.userName != me.name else { return }
        c.primaryImageTag = me.primaryImageTag
        c.userName = me.name
        if let i = accounts.firstIndex(where: { $0.id == c.id }) { accounts[i] = c }
        current = c
        persist()
    }

    /// Signs out of the active account.
    public func signOut() {
        if let c = current { remove(c) }
    }

    /// More users on a server you already use are free; a second *server* is Pro.
    public func needsPro(toAdd server: URL) -> Bool {
        guard !ProStore.shared.isPro, !accounts.isEmpty else { return false }
        return !accounts.contains { $0.url?.host == server.host && $0.url?.port == server.port }
    }

    public var serverCount: Int { Set(accounts.compactMap { $0.url?.host }).count }

    // MARK: Restore (iCloud / Bolera)

    /// Accounts remembered in iCloud Keychain that this device doesn't have yet.
    public var cloudAccounts: [Account] {
        guard CloudServerSync.isEnabled else { return [] }
        let mine = Set(accounts.map(\.id))
        return CloudServerSync.load().filter { !mine.contains($0.id) }
    }

    /// A Bolera sign-in on this device for a server Cinera doesn't know yet.
    public var boleraAccount: Account? {
        guard let b = BoleraBridge.read(), !accounts.contains(where: { $0.id == b.id }) else { return nil }
        return b
    }

    /// Signs this device in with a known account (from iCloud or Bolera).
    /// Prefers a fresh token of its own (Quick Connect, approved with the
    /// known token) so each device appears separately on the server; falls
    /// back to reusing the known token.
    public func restore(_ known: Account) async throws {
        guard let url = known.url else { throw JellyfinError.invalidURL }
        let anon = JellyfinClient(baseURL: url, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
        let trusted = JellyfinClient(baseURL: url, token: known.token, userId: known.userId, deviceName: AppIdentity.deviceName)
        if (try? await anon.quickConnectEnabled()) == true,
           let qc = try? await anon.quickConnectInitiate(),
           (try? await trusted.quickConnectAuthorize(code: qc.code)) != nil,
           let result = try? await anon.authenticateQuickConnect(secret: qc.secret) {
            store(server: url, serverName: known.serverName, result: result)
            return
        }
        let me = try await trusted.currentUser()
        store(server: url, serverName: known.serverName,
              result: AuthenticationResult(user: me, accessToken: known.token, serverId: known.serverId))
    }

    /// Removes remembered accounts from iCloud (all devices).
    public func forgetCloudServer() { CloudServerSync.clear() }

    /// Server revoked the token. Keeps downloads and settings; only the token goes.
    public func handleSessionExpired() {
        guard let c = current else { return }
        expiredAccount = c
        accounts.removeAll { $0.id == c.id }
        current = nil
        sessionExpired = true
        persist()
    }
}

/// Remembers accounts in iCloud Keychain so a new iPhone, iPad or Mac on the
/// same Apple ID is set up automatically.
public enum CloudServerSync {
    private static let key = "cloud.accounts"
    public static let enabledKey = "cinera.icloudServerSync"

    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func save(_ accounts: [Account]) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        Keychain.set(String(decoding: data, as: UTF8.self), for: key, synchronizable: true)
    }

    static func load() -> [Account] {
        guard let s = Keychain.get(key, synchronizable: true) else { return [] }
        return (try? JSONDecoder().decode([Account].self, from: Data(s.utf8))) ?? []
    }

    static func clear() { Keychain.delete(key, synchronizable: true) }
}

/// Reads the sign-in of Giant Mushroom's music app, Bolera, when it's on
/// this device, so the same server can be added in one tap.
enum BoleraBridge {
    static let service = "com.bolera.credentials"
    static let accessGroup = "J4UJD4Z33J.com.giantmushroom.bolera"

    nonisolated(unsafe) private static var cached: Account??

    /// Read once per launch. Mac: never — Bolera for Mac keeps its login in
    /// the legacy keychain, which can only be read through a password prompt.
    static func read() -> Account? {
        #if os(macOS)
        return nil
        #else
        if let cached { return cached }
        let value = readUncached()
        cached = .some(value)
        return value
        #endif
    }

    private static func readUncached() -> Account? {
        guard let server = get("server"), let token = get("token"), let uid = get("userId") else { return nil }
        let url = Session.normalise(server)?.absoluteString ?? server
        return Account(serverURL: url, serverName: nil, serverId: nil, userId: uid,
                       userName: get("userName") ?? "", token: token, primaryImageTag: nil)
    }

    private static func get(_ account: String) -> String? {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        q[kSecAttrAccessGroup as String] = accessGroup
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

enum Keychain {
    private static let service = "com.giantmushroom.cinera.credentials"

    /// `synchronizable` items travel through iCloud Keychain to the user's
    /// other devices (same team + bundle id, so iOS and Mac share them).
    private static func base(_ key: String, synchronizable: Bool = false) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecUseDataProtectionKeychain as String: true]
        if synchronizable && !legacyMode { q[kSecAttrSynchronizable as String] = true }
        if legacyMode { q[kSecUseDataProtectionKeychain as String] = nil }
        return q
    }

    static func set(_ value: String, for key: String, synchronizable: Bool = false) {
        SecItemDelete(base(key, synchronizable: synchronizable) as CFDictionary)
        var insert = base(key, synchronizable: synchronizable)
        insert[kSecValueData as String] = Data(value.utf8)
        // Background downloads may finish while the device is locked.
        // Synchronizable items can't use a ThisDeviceOnly class.
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecMissingEntitlement {
            // Unsigned/dev builds lack the keychain entitlement: fall back to
            // the legacy file keychain (no iCloud sync) so sign-in still persists.
            legacyMode = true
            var legacy = insert
            legacy[kSecUseDataProtectionKeychain as String] = nil
            legacy[kSecAttrSynchronizable as String] = nil
            SecItemDelete(legacy as CFDictionary)
            SecItemAdd(legacy as CFDictionary, nil)
        }
    }

    nonisolated(unsafe) private static var legacyMode = false

    static func get(_ key: String, synchronizable: Bool = false) -> String? {
        var q = base(key, synchronizable: synchronizable)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String, synchronizable: Bool = false) {
        SecItemDelete(base(key, synchronizable: synchronizable) as CFDictionary)
    }
}
