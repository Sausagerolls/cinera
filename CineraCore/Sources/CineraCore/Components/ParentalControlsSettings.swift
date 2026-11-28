import SwiftUI

/// Settings for parental controls (shared by iOS and Mac).
public struct ParentalControlsSettings: View {
    @State private var settingPin = false
    @State private var pin1 = ""
    @State private var pin2 = ""
    @State private var mismatch = false
    public init() {}

    public var body: some View {
        let p = ParentalControls.shared
        Section {
            Toggle("Parental Controls", isOn: Binding(get: { p.isEnabled }, set: { on in
                if on { settingPin = true } else { p.turnOff() }
            }))
            if p.isEnabled {
                Picker("Allowed Ratings", selection: Binding(get: { p.maxAge ?? -1 }, set: { p.maxAge = $0 < 0 ? nil : $0 })) {
                    ForEach(ParentalControls.ageChoices, id: \.label) { c in Text(c.label).tag(c.age ?? -1) }
                }
                Toggle("Hide Unrated Titles", isOn: Binding(get: { p.hideUnrated }, set: { p.hideUnrated = $0 }))
                Button("Lock Now") { p.lock() }
            }
        } header: {
            Text("Parental Controls")
        } footer: {
            Text("With a passcode set, titles above the allowed rating are hidden, and settings, accounts and sign-out need the passcode. It unlocks until Cinera goes into the background. For separate limits per person, give each family member their own Jellyfin user and set their limits on the server; Cinera always follows those.")
        }
        .alert("Set a Passcode", isPresented: $settingPin) {
            SecureField("Passcode", text: $pin1)
            SecureField("Enter It Again", text: $pin2)
            Button("Turn On") {
                if !pin1.isEmpty && pin1 == pin2 { p.turnOn(pin: pin1); p.unlock(pin1) } else { mismatch = true }
                pin1 = ""; pin2 = ""
            }
            Button("Cancel", role: .cancel) { pin1 = ""; pin2 = "" }
        } message: { Text("You'll need it to change settings or accounts while parental controls are on.") }
        .alert("The passcodes didn't match", isPresented: $mismatch) { Button("OK") {} }
    }
}
