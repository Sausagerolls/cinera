import Foundation
import Security

/// Sharing downloads from the Mac app to the iPhone/iPad app (Pro), the same
/// way Bolera shares music.
///
/// The Mac serves its downloaded films and episodes over HTTP on the local
/// network and advertises them with Bonjour. The iPhone finds it, lists those
/// titles and streams them, with no Jellyfin server needed, so it keeps
/// working in Offline Mode.
///
/// Pairing is automatic: the Mac puts a random key in iCloud key-value
/// storage, which only the user's own devices can read. Every request must
/// carry it.
public enum MediaShare {
    public static let serviceType = "_cinera-share._tcp"
    static let apiPrefix = "/v1"
    static let keyHeader = "X-Cinera-Key"
    static let kvsKey = "cinera.share.key"
    /// Mac only: whether to share. On by default for Pro users.
    public static let enabledKey = "cinera.share.enabled"

    private static var kvs: NSUbiquitousKeyValueStore { .default }

    /// iPhone/iPad: the key to send. iCloud's (same Apple Account), else a
    /// pairing code typed in (family members on other Apple Accounts).
    public static var key: String? {
        let k = kvs.string(forKey: kvsKey)
        if let k, !k.isEmpty, UserDefaults.standard.string(forKey: enteredCodeKey) == nil { return k }
        return UserDefaults.standard.string(forKey: enteredCodeKey) ?? ((k?.isEmpty == false) ? k : nil)
    }

    // MARK: Pairing code (devices on other Apple Accounts)

    private static let pairingCodeKey = "cinera.share.pairingCode"
    private static let enteredCodeKey = "cinera.share.enteredCode"

    /// Mac only: the short code family members' devices enter to connect.
    public static func pairingCode() -> String {
        if let c = UserDefaults.standard.string(forKey: pairingCodeKey), c.count == 8 { return c }
        return newPairingCode()
    }

    /// Mac only: makes a new code; devices paired with the old one must
    /// enter the new one.
    @discardableResult
    public static func newPairingCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")   // no 0/O, 1/I
        var bytes = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let c = String(bytes.map { alphabet[Int($0) % alphabet.count] })
        UserDefaults.standard.set(c, forKey: pairingCodeKey)
        return c
    }

    /// "ABCD-EFGH" for display.
    public static func formatted(_ code: String) -> String {
        code.count == 8 ? String(code.prefix(4)) + "-" + String(code.suffix(4)) : code
    }

    /// iPhone/iPad: stores a code typed in (spaces, dashes and case ignored).
    public static func enterPairingCode(_ input: String) {
        let c = input.uppercased().filter { $0.isLetter || $0.isNumber }
        if c.isEmpty { UserDefaults.standard.removeObject(forKey: enteredCodeKey) }
        else { UserDefaults.standard.set(c, forKey: enteredCodeKey) }
    }

    public static var hasEnteredCode: Bool { UserDefaults.standard.string(forKey: enteredCodeKey) != nil }

    /// Mac only: whether a request's key is the pairing code.
    static func matchesPairingCode(_ given: String) -> Bool {
        guard let c = UserDefaults.standard.string(forKey: pairingCodeKey), c.count == 8 else { return false }
        return keysMatch(given.uppercased(), c)
    }

    /// Mac only: returns the key, creating one if none exists yet. A local
    /// copy keeps the server's key stable if iCloud is unavailable.
    public static func ensureKey() -> String {
        if let k = key {
            UserDefaults.standard.set(k, forKey: localKey)
            return k
        }
        if let k = UserDefaults.standard.string(forKey: localKey), !k.isEmpty {
            kvs.set(k, forKey: kvsKey)
            return k
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let k = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        kvs.set(k, forKey: kvsKey)
        kvs.synchronize()
        UserDefaults.standard.set(k, forKey: localKey)
        return k
    }

    private static let localKey = "cinera.share.localKey"

    /// Mac only: replaces the key, cutting off every device until iCloud
    /// delivers the new one.
    public static func resetKey() {
        kvs.removeObject(forKey: kvsKey)
        UserDefaults.standard.removeObject(forKey: localKey)
        _ = ensureKey()
    }

    /// Compares without stopping at the first difference.
    static func keysMatch(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    /// One downloaded title on the Mac.
    public struct Title: Codable, Sendable, Identifiable {
        public var id: String { item.id }
        public let item: BaseItem
        public let fileExtension: String
        public let subtitles: [LocalSubtitle]
        /// ImageType raw values the Mac has artwork for.
        public let artwork: [String]
    }

    /// What `GET /v1/library` returns.
    public struct Library: Codable, Sendable {
        public let name: String
        public let titles: [Title]
        /// Series metadata, for browsing shows.
        public let containers: [BaseItem]
    }
}
