import Foundation
import Observation
import CryptoKit
import LocalAuthentication
import SwiftUI

/// Optional PINs on users: switching to a user with a PIN asks for it (or
/// Face ID / Touch ID on this device). Stored as salted hashes in iCloud
/// key-value storage, so a PIN set on one device applies on all of them.
@MainActor
@Observable
public final class ProfileLock {
    public static let shared = ProfileLock()

    /// Account id → hashed PIN.
    public private(set) var pins: [String: String]
    private static let kvsKey = "cinera.profilePins"
    private static let localKey = "cinera.profilePins.local"
    /// This device: allow Face ID / Touch ID instead of typing the PIN.
    public static let biometricsKey = "cinera.profilePins.biometrics"

    private var kvs: NSUbiquitousKeyValueStore { .default }

    private init() {
        pins = (NSUbiquitousKeyValueStore.default.dictionary(forKey: Self.kvsKey) as? [String: String])
            ?? (UserDefaults.standard.dictionary(forKey: Self.localKey) as? [String: String]) ?? [:]
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { _ in
            MainActor.assumeIsolated {
                if let p = NSUbiquitousKeyValueStore.default.dictionary(forKey: Self.kvsKey) as? [String: String] {
                    ProfileLock.shared.pins = p
                    UserDefaults.standard.set(p, forKey: Self.localKey)
                }
            }
        }
    }

    public func hasPin(_ a: Account) -> Bool { pins[a.id] != nil }

    /// Sets (or with nil, removes) a user's PIN everywhere.
    public func setPin(_ pin: String?, for a: Account) {
        if let pin, !pin.isEmpty { pins[a.id] = Self.hash(pin, a) } else { pins[a.id] = nil }
        kvs.set(pins, forKey: Self.kvsKey)
        kvs.synchronize()
        UserDefaults.standard.set(pins, forKey: Self.localKey)
    }

    public func check(_ pin: String, for a: Account) -> Bool {
        guard let stored = pins[a.id] else { return true }
        return stored == Self.hash(pin, a)
    }

    private static func hash(_ pin: String, _ a: Account) -> String {
        SHA256.hash(data: Data("cinera.profile.\(a.id).\(pin)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Face ID / Touch ID

    public var useBiometrics: Bool {
        get { UserDefaults.standard.object(forKey: Self.biometricsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.biometricsKey) }
    }

    /// "Face ID", "Touch ID", "Optic ID", or nil when unavailable.
    public var biometryName: String? {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch c.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return nil
        }
    }

    public func unlockWithBiometrics(_ a: Account) async -> Bool {
        guard useBiometrics, biometryName != nil else { return false }
        let c = LAContext()
        c.localizedFallbackTitle = "Enter PIN"
        return (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                             localizedReason: "Switch to \(a.userName)")) ?? false
    }
}

/// Asks for a user's PIN (or Face ID / Touch ID) before switching to them.
public struct ProfilePinPrompt: View {
    let account: Account
    let unlocked: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var wrong = false
    @FocusState private var focused: Bool
    private var lock: ProfileLock { ProfileLock.shared }

    public init(account: Account, unlocked: @escaping () -> Void) {
        self.account = account
        self.unlocked = unlocked
    }

    public var body: some View {
        VStack(spacing: 18) {
            UserAvatar(account, size: 72)
            Text("Enter \(account.userName)'s PIN").font(.title3.weight(.semibold))
            SecureField("PIN", text: $pin)
                .textContentType(.oneTimeCode)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .multilineTextAlignment(.center)
                .font(.title2.monospacedDigit())
                .frame(maxWidth: 200)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(tryPin)
                .onChange(of: pin) { _, p in
                    wrong = false
                    if p.count >= 4, lock.check(p, for: account) { succeed() }
                }
            if wrong { Text("That PIN isn't right.").font(.callout).foregroundStyle(.red) }
            HStack(spacing: 12) {
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                if let name = lock.biometryName, lock.useBiometrics {
                    Button { Task { await biometrics() } } label: { Label("Use \(name)", systemImage: name == "Face ID" ? "faceid" : "touchid") }
                        .buttonStyle(.bordered)
                }
                Button("Unlock", action: tryPin).buttonStyle(.borderedProminent).disabled(pin.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(28)
        #if os(macOS)
        .frame(width: 380)
        #endif
        .task {
            if lock.useBiometrics, lock.biometryName != nil { await biometrics() } else { focused = true }
        }
    }

    private func tryPin() {
        if lock.check(pin, for: account) { succeed() } else { wrong = true; pin = "" }
    }

    private func biometrics() async {
        if await lock.unlockWithBiometrics(account) { succeed() } else { focused = true }
    }

    private func succeed() {
        dismiss()
        unlocked()
    }
}

/// Sets, changes or removes a user's PIN.
public struct ProfilePinSettings: View {
    let account: Account
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var message: String?
    private var lock: ProfileLock { ProfileLock.shared }

    public init(account: Account) { self.account = account }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    if lock.hasPin(account) {
                        SecureField("Current PIN", text: $current).pinField()
                    }
                    SecureField("New PIN (4–8 digits)", text: $new).pinField()
                    SecureField("New PIN again", text: $confirm).pinField()
                } footer: {
                    Text("Switching to \(account.userName) asks for this PIN on all your devices (it syncs with iCloud). Face ID or Touch ID can be used instead on devices that have it.")
                }
                if lock.hasPin(account) {
                    Section {
                        Button("Remove PIN", role: .destructive) {
                            guard lock.check(current, for: account) else { message = "Enter the current PIN to remove it."; return }
                            lock.setPin(nil, for: account)
                            dismiss()
                        }
                    }
                }
                if let name = lock.biometryName {
                    Section {
                        Toggle("Allow \(name) on This Device", isOn: Binding(get: { lock.useBiometrics }, set: { lock.useBiometrics = $0 }))
                    }
                }
                if let message { Section { Text(message).foregroundStyle(.red) } }
            }
            .formStyle(.grouped)
            .navigationTitle("PIN for \(account.userName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(new.isEmpty) }
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 380)
        #endif
    }

    private func save() {
        if lock.hasPin(account), !lock.check(current, for: account) { message = "The current PIN isn't right."; return }
        guard new.count >= 4, new.count <= 8, new.allSatisfy(\.isNumber) else { message = "Use 4 to 8 digits."; return }
        guard new == confirm else { message = "The two PINs don't match."; return }
        lock.setPin(new, for: account)
        dismiss()
    }
}

private extension View {
    func pinField() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad).textContentType(.oneTimeCode)
        #else
        self
        #endif
    }
}
