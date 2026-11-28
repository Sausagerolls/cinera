import SwiftUI
import Observation
import CryptoKit

/// Parental controls for a device the family shares.
///
/// Limits set for each user on the Jellyfin server always apply. On top of
/// that, a passcode can lock this device: titles above an age rating are
/// hidden, and settings, accounts and sign-out need the passcode.
@MainActor
@Observable
public final class ParentalControls {
    public static let shared = ParentalControls()
    private let d = UserDefaults.standard

    /// Highest age allowed (nil = any).
    public var maxAge: Int? {
        didSet { d.set(maxAge ?? -1, forKey: "parental.maxAge"); publish(); LibraryStore.shared.invalidateHome() }
    }
    /// Hide titles with no age rating while locked.
    public var hideUnrated: Bool { didSet { d.set(hideUnrated, forKey: "parental.hideUnrated"); publish() } }
    public private(set) var isEnabled: Bool
    /// Unlocked with the passcode until the app goes to the background.
    public private(set) var isUnlocked = false

    /// Restrictions are in force right now.
    public var isLocked: Bool { isEnabled && !isUnlocked }

    /// Thread-safe copy for filtering lists off the main actor.
    nonisolated(unsafe) static var snapshot: (active: Bool, maxAge: Int?, hideUnrated: Bool) = (false, nil, false)
    private func publish() { Self.snapshot = (isLocked && maxAge != nil, maxAge, hideUnrated) }

    public static let ageChoices: [(age: Int?, label: String)] = [
        (nil, "Allow All"), (0, "U · G · TV-Y"), (7, "PG · TV-Y7 · TV-PG"),
        (12, "12 · PG-13 · TV-14"), (15, "15 · R"), (17, "18 · NC-17 · TV-MA"),
    ]

    private init() {
        let a = d.object(forKey: "parental.maxAge") as? Int ?? -1
        maxAge = a < 0 ? nil : a
        hideUnrated = d.bool(forKey: "parental.hideUnrated")
        isEnabled = d.string(forKey: "parental.pin") != nil
        publish()
    }

    private func hash(_ pin: String) -> String {
        SHA256.hash(data: Data(("cinera.parental." + pin).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func turnOn(pin: String) {
        d.set(hash(pin), forKey: "parental.pin")
        isEnabled = true
        isUnlocked = false
        publish()
        LibraryStore.shared.invalidateHome()
    }

    public func turnOff() {
        d.removeObject(forKey: "parental.pin")
        isEnabled = false
        isUnlocked = false
        publish()
        LibraryStore.shared.invalidateHome()
    }

    /// True if the passcode is right (and unlocks).
    @discardableResult
    public func unlock(_ pin: String) -> Bool {
        guard d.string(forKey: "parental.pin") == hash(pin) else { return false }
        isUnlocked = true
        publish()
        LibraryStore.shared.invalidateHome()
        return true
    }

    public func lock() {
        guard isEnabled, isUnlocked else { return }
        isUnlocked = false
        publish()
        LibraryStore.shared.invalidateHome()
    }

    /// Age a rating string stands for (UK, US film and TV, and others).
    nonisolated public static func age(of rating: String?) -> Int? {
        guard var r = rating?.uppercased().trimmingCharacters(in: .whitespaces), !r.isEmpty else { return nil }
        if let dash = r.firstIndex(of: "-"), r[..<dash].count == 2, !r.hasPrefix("TV"), !r.hasPrefix("PG"), !r.hasPrefix("NC") {
            r = String(r[r.index(after: dash)...])      // "GB-15" → "15"
        }
        switch r {
        case "G", "U", "TV-Y", "TV-G", "E", "ALL", "0", "AL", "APPROVED", "PASSED": return 0
        case "TV-Y7", "TV-Y7-FV", "PG", "TV-PG", "6", "7", "UC": return 7
        case "12", "12A", "PG-13", "TV-14", "13", "14", "11": return 12
        case "15", "16", "R", "M", "MA15+": return 15
        case "18", "NC-17", "TV-MA", "R18", "X", "XXX", "R18+", "NC17", "A": return 17
        default:
            if let n = Int(r.filter(\.isNumber)) { return n >= 18 ? 17 : n }
            return nil
        }
    }

    /// Whether a title may be shown while locked.
    nonisolated public static func allows(_ item: BaseItem, maxAge: Int?, hideUnrated: Bool) -> Bool {
        guard let maxAge else { return true }
        // Episodes, seasons and extras rarely carry ratings; their show is
        // filtered instead.
        if item.isEpisode || item.isSeason { return true }
        guard let a = age(of: item.officialRating) else { return !hideUnrated }
        return a <= maxAge
    }
}

public extension Array where Element == BaseItem {
    /// Hides titles above the allowed rating while parental controls are locked.
    var parentalFiltered: [BaseItem] {
        let p = ParentalControls.snapshot
        guard p.active else { return self }
        return filter { ParentalControls.allows($0, maxAge: p.maxAge, hideUnrated: p.hideUnrated) }
    }
}

/// Passcode entry used to unlock settings and accounts.
public struct ParentalUnlockView: View {
    let onUnlock: () -> Void
    @State private var pin = ""
    @State private var wrong = false
    public init(onUnlock: @escaping () -> Void = {}) { self.onUnlock = onUnlock }
    public var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.system(size: 36)).foregroundStyle(Color.cineraAccent)
            Text("Parental Controls Are On").font(.title3.bold())
            Text("Enter the passcode to change settings or accounts.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            SecureField("Passcode", text: $pin)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .onSubmit(tryUnlock)
            if wrong { Text("Wrong passcode").font(.caption).foregroundStyle(.red) }
            Button("Unlock", action: tryUnlock).buttonStyle(.borderedProminent).disabled(pin.isEmpty)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func tryUnlock() {
        if ParentalControls.shared.unlock(pin) { onUnlock() } else { wrong = true; pin = "" }
    }
}
