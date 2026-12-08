import SwiftUI
import CineraCore

/// Sign-in: restore from iCloud, or find a server then sign in with a
/// password or Quick Connect.
struct ConnectView: View {
    enum Step { case server, login }

    /// True when adding a second account from Settings (shown in a sheet).
    var adding = false
    /// A server already chosen (e.g. found during setup): go straight to sign-in.
    var preset: String? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .server
    @State private var serverText = ""
    @State private var server: URL?
    @State private var serverName: String?
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var quickConnectCode: String?
    @State private var quickConnectTask: Task<Void, Never>?
    @State private var known: [Account] = []
    @State private var showKnown = true
    @State private var found: [DiscoveredServer] = []
    @State private var searching = false
    @FocusState private var focus: Field?

    enum Field { case server, user, password }

    private var session: Session { Session.shared }

    var body: some View {
        ZStack {
            CineraBackground()
            ScrollView {
                VStack(spacing: 28) {
                    header
                        .padding(.top, 60)
                    if session.sessionExpired {
                        Label("Your session ended. Sign in again to continue.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    Group {
                        if !known.isEmpty && showKnown && step == .server {
                            knownCard
                        } else if step == .server {
                            serverCard
                        } else {
                            loginCard
                        }
                    }
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                    WatchDownloadsButton()
                }
                .padding(24)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(.spring(duration: 0.45), value: step)
        .animation(.spring(duration: 0.45), value: known)
        .toolbar {
            if adding {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onChange(of: session.accounts.count) { old, new in if adding && new > old { dismiss() } }
        .task {
            if let preset, server == nil {
                serverText = preset
                await connect()
            } else {
                await scan()
            }
        }
        .onAppear {
            known = session.cloudAccounts + [session.boleraAccount].compactMap { $0 }
            if session.sessionExpired, let a = session.expiredAccount, let url = a.url {
                server = url
                serverName = a.serverName
                serverText = url.absoluteString
                username = a.userName
                step = .login
            }
        }
        .onDisappear { quickConnectTask?.cancel() }
    }

    private var header: some View {
        VStack(spacing: 14) {
            AppGlyph(size: 88)
            Text("Cinera")
                .font(.system(size: 40, weight: .heavy, design: .rounded))
            Text("Your Jellyfin films and shows, beautifully.")
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Known accounts (iCloud / Bolera)

    private var knownCard: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.title2)
                    .foregroundStyle(Color.cineraAccent)
                    .frame(width: 44, height: 44)
                    .background(Color.cineraAccent.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome back").font(.headline)
                    Text("Pick up where you left off").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            ForEach(known) { a in
                Button { Task { await restore(a) } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: BoleraSource.isBolera(a) ? "music.note" : "icloud.fill")
                            .foregroundStyle(Color.cineraAccent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.userName).font(.headline)
                            Text(a.displayServer + (BoleraSource.isBolera(a) ? " · from Bolera" : ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if busy { ProgressView() } else { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                    }
                    .padding(14)
                    .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(busy)
            }
            Button("Use a Different Server") { showKnown = false }
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func restore(_ a: Account) async {
        busy = true
        error = nil
        do {
            try await session.restore(a)
        } catch {
            self.error = "Couldn't reach \(a.displayServer). \(error.localizedDescription)"
        }
        busy = false
    }

    private func scan() async {
        searching = true
        found = await ServerDiscovery.discover()
        searching = false
    }

    // MARK: Server

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect to your server").font(.title3.bold())
            FieldBox(icon: "server.rack") {
                TextField("jellyfin.example.com or 192.168.1.10:8096", text: $serverText)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .submitLabel(.go)
                    .onSubmit { Task { await connect() } }
            }
            PrimaryButton(title: "Connect", busy: busy, disabled: serverText.isEmpty) {
                Task { await connect() }
            }
            if !found.isEmpty || searching {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("On your network").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if searching { ProgressView().controlSize(.mini) }
                    }
                    ForEach(found) { srv in
                        Button {
                            serverText = srv.address
                            Task { await connect() }
                        } label: {
                            HStack {
                                Image(systemName: "server.rack").foregroundStyle(Color.cineraAccent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(srv.name).font(.subheadline.weight(.semibold))
                                    Text(srv.address).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Tip: Cinera remembers your server in iCloud, so your other devices are ready to go.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onAppear { if !adding { focus = .server } }
    }

    private func connect() async {
        busy = true
        error = nil
        do {
            let (url, info) = try await session.probe(serverText)
            if session.needsPro(toAdd: url) {
                self.error = "Adding a second server is part of Cinera Pro. Other users on your current server can be added for free."
                busy = false
                return
            }
            server = url
            serverName = info.serverName
            step = .login
            focus = .user
        } catch {
            self.error = "Couldn't find a Jellyfin server there. Check the address and that the server is running."
        }
        busy = false
    }

    // MARK: Login

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button {
                    quickConnectTask?.cancel()
                    quickConnectCode = nil
                    step = .server
                } label: {
                    Image(systemName: "chevron.left").font(.headline)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(serverName ?? "Sign In").font(.title3.bold())
                    Text(server?.host ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let code = quickConnectCode {
                quickConnectPanel(code)
            } else {
                FieldBox(icon: "person.fill") {
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .user)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                FieldBox(icon: "lock.fill") {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { Task { await signIn() } }
                }
                PrimaryButton(title: "Sign In", busy: busy, disabled: username.isEmpty) {
                    Task { await signIn() }
                }
                Button {
                    Task { await startQuickConnect() }
                } label: {
                    Label("Use Quick Connect", systemImage: "qrcode")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(22)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func quickConnectPanel(_ code: String) -> some View {
        VStack(spacing: 14) {
            Text("Enter this code in Jellyfin → Quick Connect on a signed-in device")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(code)
                .font(.system(size: 44, weight: .heavy, design: .monospaced))
                .tracking(6)
                .foregroundStyle(Color.cineraAccent)
                .textSelection(.enabled)
            ProgressView().controlSize(.small)
            Button("Cancel") {
                quickConnectTask?.cancel()
                quickConnectCode = nil
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func signIn() async {
        guard let server else { return }
        busy = true
        error = nil
        do {
            try await session.signIn(server: server, serverName: serverName, username: username, password: password)
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }

    private func startQuickConnect() async {
        guard let server else { return }
        error = nil
        let client = JellyfinClient(baseURL: server, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
        guard (try? await client.quickConnectEnabled()) == true else {
            error = "Quick Connect is turned off on this server."
            return
        }
        do {
            let qc = try await client.quickConnectInitiate()
            quickConnectCode = qc.code
            quickConnectTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    if let s = try? await client.quickConnectState(secret: qc.secret), s.authenticated {
                        do {
                            try await session.signIn(server: server, serverName: serverName, quickConnectSecret: qc.secret)
                        } catch {
                            self.error = error.localizedDescription
                            quickConnectCode = nil
                        }
                        return
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Pieces

struct FieldBox<Content: View>: View {
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            content
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cineraStroke))
    }
}


/// Tells apart accounts offered from Bolera's sign-in.
enum BoleraSource {
    @MainActor static func isBolera(_ a: Account) -> Bool { Session.shared.boleraAccount?.id == a.id && !Session.shared.cloudAccounts.contains(a) }
}
