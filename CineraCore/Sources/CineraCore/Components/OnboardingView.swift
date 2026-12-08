import SwiftUI

/// First-run setup: iCloud sync, a server, Spotlight, spoilers and
/// (optionally) accessibility. Shown on a fresh setup, or when iCloud sync
/// is off and there's no server yet; finished once per device.
public enum Onboarding {
    static let doneKey = "cinera.onboardingDone"

    /// Whether to show the setup screens now.
    @MainActor public static var isNeeded: Bool {
        let d = UserDefaults.standard
        #if DEBUG
        if d.bool(forKey: "shotOnboarding") { return true }
        #endif
        if d.bool(forKey: doneKey) { return false }
        // Already set up on this device (from before onboarding existed),
        // or a server arrived through iCloud: nothing to set up.
        if Session.shared.isAuthenticated && CloudServerSync.isEnabled {
            d.set(true, forKey: doneKey)
            return false
        }
        return true
    }

    @MainActor public static func finish() {
        UserDefaults.standard.set(true, forKey: doneKey)
    }
}

public struct OnboardingView<Connect: View>: View {
    /// The app's sign-in screen, shown for the server step (with a server
    /// found on the network already filled in, if one was picked).
    let connect: (String?) -> Connect
    let done: () -> Void

    /// Connecting a server comes first.
    enum Step: Int, CaseIterable { case server, icloud, spotlight, spoilers, accessibility, finish }
    @State private var step: Step = Step(rawValue: UserDefaults.standard.integer(forKey: "shotOnboardingStep")) ?? .server
    @State private var connecting = false
    @State private var preset: String?
    @State private var found: [DiscoveredServer] = []
    @State private var searching = false
    @AppStorage(CloudServerSync.enabledKey) private var cloudServers = true
    @AppStorage(CloudSettings.enabledKey) private var cloudSettings = true
    @State private var spotlight = SpotlightIndex.isEnabled
    private var display: DisplayPreferences { DisplayPreferences.shared }

    public init(@ViewBuilder connect: @escaping (String?) -> Connect, done: @escaping () -> Void) {
        self.connect = connect
        self.done = done
    }

    public var body: some View {
        ZStack {
            CineraBackground()
            VStack(spacing: 0) {
                progress.padding(.top, 24)
                Spacer(minLength: 20)
                page
                    .toggleStyle(.switch)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 28)
                    .id(step)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
                Spacer(minLength: 20)
                buttons
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 32)
            }
        }
        .animation(.spring(duration: 0.4), value: step)
        #if os(iOS)
        .fullScreenCover(isPresented: $connecting) { connectSheet }
        #else
        .sheet(isPresented: $connecting) { connectSheet.frame(width: 900, height: 560) }
        #endif
        .onChange(of: Session.shared.isAuthenticated) { _, signedIn in
            if signedIn && step == .server { connecting = false; next() }
        }
    }

    private var connectSheet: some View {
        connect(preset)
            .overlay(alignment: .topLeading) {
                Button("Cancel") { connecting = false }
                    .padding(20)
            }
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .server:
            VStack(spacing: 18) {
                VStack(spacing: 14) {
                    AppGlyph(size: 84)
                    Text("Welcome to Cinera").font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
                }
                if Session.shared.isAuthenticated {
                    Label("Signed in to \(Session.shared.serverName ?? "your server") as \(Session.shared.userName ?? "you").",
                          systemImage: "checkmark.circle.fill")
                        .font(.title3).foregroundStyle(.secondary)
                } else {
                    Text("Cinera plays your films and shows from your Jellyfin server. Find it on your network, or enter its address.")
                        .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    discovered
                    Button { preset = nil; connecting = true } label: {
                        Text(found.isEmpty ? "Connect to a Server" : "Enter a Server Address").font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
        case .icloud:
            VStack(alignment: .leading, spacing: 18) {
                hero("icloud.fill", "Sync with iCloud",
                     "Set up once, and your other iPhone, iPad and Mac pick it up.")
                toggleRow("Servers and sign-ins", "New devices sign in for you.", $cloudServers)
                toggleRow("Settings", "Home layout, playback, spoilers and accessibility follow you.", $cloudSettings)
            }
        case .spotlight:
            VStack(alignment: .leading, spacing: 18) {
                hero("magnifyingglass", "Find Titles in Spotlight",
                     "Search for a film or show from anywhere on your device and jump straight to it.")
                toggleRow("Show Cinera titles in Spotlight", "Titles you browse are added. Turn off any time in Settings.", $spotlight)
                    .onChange(of: spotlight) { _, on in SpotlightIndex.isEnabled = on }
            }
        case .spoilers:
            VStack(alignment: .leading, spacing: 18) {
                hero("eye.slash.fill", "Hide Spoilers",
                     "Blur the picture and description of episodes you haven't watched yet, everywhere in the app.")
                toggleRow("Hide spoilers", "You can change this in Settings > Libraries.",
                          Binding(get: { display.hideSpoilers }, set: { display.hideSpoilers = $0 }))
                spoilerPreview
            }
        case .accessibility:
            VStack(alignment: .leading, spacing: 14) {
                hero("accessibility", "Accessibility", "Optional: skip this if you don't need it.")
                toggleRow("Reduce motion", "No auto-advancing banners, zooms or bounces.",
                          Binding(get: { display.reduceMotion }, set: { display.reduceMotion = $0 }))
                toggleRow("Increase contrast", "Stronger shading behind text on artwork.",
                          Binding(get: { display.increaseContrast }, set: { display.increaseContrast = $0 }))
                toggleRow("Prefer subtitles for the deaf and hard of hearing", "Chosen when a title has them.",
                          Binding(get: { display.preferSDH }, set: { display.preferSDH = $0 }))
                toggleRow("Prefer audio description", "Chosen when a title has an audio description track.",
                          Binding(get: { display.preferAudioDescription }, set: { display.preferAudioDescription = $0 }))
            }
        case .finish:
            hero("sparkles", "You're All Set", "Enjoy watching. Everything here can be changed later in Settings.")
        }
    }

    /// Jellyfin servers found on this network: tap one to sign in to it.
    @ViewBuilder
    private var discovered: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("On your network").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if searching { ProgressView().controlSize(.small) }
                Spacer()
                if !searching {
                    Button { Task { await scan() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Search again")
                }
            }
            if found.isEmpty && !searching {
                Text("No servers found. Enter your server's address instead.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(found) { srv in
                Button {
                    preset = srv.address
                    connecting = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack").font(.title3).foregroundStyle(Color.cineraAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(srv.name).font(.headline)
                            Text(srv.address).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .task { if found.isEmpty { await scan() } }
    }

    private func scan() async {
        searching = true
        found = await ServerDiscovery.discover()
        searching = false
    }

    /// A watched episode beside an unwatched one, with the blur as it
    /// would look. Still from "Caminandes: Llama Drama" (Blender
    /// Foundation, CC BY).
    private var spoilerPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                ForEach(0..<2) { i in
                    let hidden = i == 1 && display.hideSpoilers
                    VStack(alignment: .leading, spacing: 4) {
                        Color.clear
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .overlay {
                                Image("SpoilerSample", bundle: .main)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .blur(radius: hidden ? 14 : 0)
                            }
                            .overlay {
                                if hidden { Image(systemName: "eye.slash").font(.title2).foregroundStyle(.white) }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if i == 0 {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.onCineraAccent, Color.cineraAccent)
                                        .padding(6)
                                }
                            }
                        Text(i == 0 ? "Watched" : "Not watched yet").font(.caption.weight(.semibold))
                        Text(hidden ? "Description hidden until watched" : "The llama finds something on the road\u{2026}")
                            .font(.caption2).foregroundStyle(.secondary)
                            .blur(radius: hidden ? 3 : 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("Caminandes: Llama Drama \u{00A9} Blender Foundation, CC BY")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .animation(.easeInOut(duration: 0.25), value: display.hideSpoilers)
        .accessibilityHidden(true)
    }

    /// Title and explanation on the left, switch on the right.
    private func toggleRow(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 16) {
            option(title, detail)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .accessibilityElement(children: .combine)
    }

    private func hero(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(Color.cineraAccent)
                .frame(height: 64)
            Text(title).font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
    }

    private func option(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    // MARK: Navigation

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.self) { s in
                Capsule().fill(s.rawValue <= step.rawValue ? Color.cineraAccent : Color.secondary.opacity(0.3))
                    .frame(width: s == step ? 22 : 8, height: 8)
            }
        }
        .animation(.spring(duration: 0.3), value: step)
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if step != .server && step != .finish {
                Button("Back") { back() }.buttonStyle(.bordered).controlSize(.large)
            }
            Spacer()
            if step == .accessibility {
                Button("Skip") { next() }.buttonStyle(.bordered).controlSize(.large)
            }
            if step == .server && !Session.shared.isAuthenticated {
                Button("Later") { next() }.buttonStyle(.bordered).controlSize(.large)
            } else {
                Button(step == .finish ? "Start Watching" : "Continue") {
                    if step == .finish { Onboarding.finish(); done() } else { next() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func next() {
        guard let n = Step(rawValue: step.rawValue + 1) else { return }
        step = n
    }

    private func back() {
        guard let p = Step(rawValue: step.rawValue - 1) else { return }
        step = p
    }
}
