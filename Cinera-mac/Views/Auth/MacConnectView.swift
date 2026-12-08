import SwiftUI
import CineraCore

struct MacConnectView: View {
    var adding = false
    /// A server already chosen (e.g. found during setup): go straight to sign-in.
    var preset: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var serverText = ""
    @State private var server: URL?
    @State private var serverName: String?
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var code: String?
    @State private var qcTask: Task<Void, Never>?
    @State private var known: [Account] = []
    @State private var showKnown = true
    @State private var found: [DiscoveredServer] = []
    @State private var searching = false

    private var session: Session { Session.shared }

    var body: some View {
        ZStack {
            CineraBackground()
            HStack(spacing: 60) {
                VStack(alignment: .leading, spacing: 16) {
                    AppGlyph(size: 96)
                    Text("Cinera").font(.system(size: 54, weight: .heavy, design: .rounded))
                    Text("Your Jellyfin films and shows,\nbeautifully on your Mac.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 340, alignment: .leading)

                VStack(alignment: .leading, spacing: 16) {
                    if !known.isEmpty && showKnown && server == nil {
                        knownPanel
                    } else if server == nil {
                        serverPanel
                    } else if let code {
                        quickConnect(code)
                    } else {
                        loginPanel
                    }
                    if let error {
                        Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    WatchDownloadsButton()
                }
                .padding(28)
                .frame(width: 400)
                .cineraGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .animation(.spring(duration: 0.4), value: server)
                .animation(.spring(duration: 0.4), value: code)
            }
            .padding(40)
        }
        .onAppear {
            known = session.cloudAccounts + [session.boleraAccount].compactMap { $0 }
            if session.sessionExpired, let a = session.expiredAccount, let url = a.url {
                server = url
                serverName = a.serverName
                username = a.userName
                error = "Your session ended. Sign in again."
            }
        }
        .onDisappear { qcTask?.cancel() }
        .task {
            if let preset, server == nil {
                serverText = preset
                await connect()
            }
        }
        .task {
            searching = true
            found = await ServerDiscovery.discover()
            searching = false
        }
        .onChange(of: session.accounts.count) { old, new in if adding && new > old { dismiss() } }
        .overlay(alignment: .topTrailing) {
            if adding { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).padding(16) }
        }
    }

    private var knownPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Welcome back", systemImage: "person.crop.circle.badge.checkmark").font(.title2.bold())
            ForEach(known) { a in
                let fromBolera = session.boleraAccount?.id == a.id
                Button {
                    Task {
                        busy = true; error = nil
                        do { try await session.restore(a) } catch { self.error = error.localizedDescription }
                        busy = false
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: fromBolera ? "music.note" : "icloud.fill").foregroundStyle(Color.cineraAccent).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.userName).font(.headline)
                            Text(a.displayServer + (fromBolera ? " · from Bolera" : "")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if busy { ProgressView().controlSize(.small) } else { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                    }
                    .padding(12)
                    .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            Button("Use a Different Server") { showKnown = false }.buttonStyle(.link)
        }
    }

    private var serverPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to your server").font(.title2.bold())
            TextField("Server address", text: $serverText, prompt: Text("jellyfin.example.com or 192.168.1.10:8096"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit { Task { await connect() } }
            PrimaryButton(title: "Connect", busy: busy, disabled: serverText.isEmpty) { Task { await connect() } }
            if searching || !found.isEmpty {
                HStack(spacing: 6) {
                    Text("On your network").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if searching { ProgressView().controlSize(.mini) }
                }
                ForEach(found) { srv in
                    Button { serverText = srv.address; Task { await connect() } } label: {
                        HStack {
                            Image(systemName: "server.rack").foregroundStyle(Color.cineraAccent)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(srv.name).font(.callout.weight(.semibold))
                                Text(srv.address).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Cinera remembers your server in iCloud, so your iPhone and iPad are ready too.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var loginPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { server = nil } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                VStack(alignment: .leading) {
                    Text(serverName ?? "Sign In").font(.title2.bold())
                    Text(server?.host ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField("Username", text: $username).textFieldStyle(.roundedBorder).controlSize(.large)
                .textContentType(.username)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder).controlSize(.large)
                .textContentType(.password)
                .onSubmit { Task { await signIn() } }
            PrimaryButton(title: "Sign In", busy: busy, disabled: username.isEmpty) { Task { await signIn() } }
            Button { Task { await startQuickConnect() } } label: {
                Label("Use Quick Connect", systemImage: "qrcode").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
    }

    private func quickConnect(_ code: String) -> some View {
        VStack(spacing: 14) {
            Text("Enter this code in Jellyfin → Quick Connect on a signed-in device")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text(code).font(.system(size: 46, weight: .heavy, design: .monospaced)).tracking(6)
                .foregroundStyle(Color.cineraAccent).textSelection(.enabled)
            ProgressView().controlSize(.small)
            Button("Cancel") { qcTask?.cancel(); self.code = nil }
        }
        .frame(maxWidth: .infinity)
    }

    private func connect() async {
        busy = true; error = nil
        do {
            let (url, info) = try await session.probe(serverText)
            if session.needsPro(toAdd: url) {
                error = "Adding a second server is part of Cinera Pro. Other users on your current server can be added for free."
                busy = false
                return
            }
            serverName = info.serverName
            server = url
        } catch {
            self.error = "Couldn't find a Jellyfin server there. Check the address and that the server is running."
        }
        busy = false
    }

    private func signIn() async {
        guard let server else { return }
        busy = true; error = nil
        do { try await session.signIn(server: server, serverName: serverName, username: username, password: password) }
        catch { self.error = error.localizedDescription }
        busy = false
    }

    private func startQuickConnect() async {
        guard let server else { return }
        error = nil
        let client = JellyfinClient(baseURL: server, token: nil, userId: nil, deviceName: AppIdentity.deviceName)
        guard (try? await client.quickConnectEnabled()) == true else { error = "Quick Connect is turned off on this server."; return }
        do {
            let qc = try await client.quickConnectInitiate()
            code = qc.code
            qcTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    if let s = try? await client.quickConnectState(secret: qc.secret), s.authenticated {
                        do { try await session.signIn(server: server, serverName: serverName, quickConnectSecret: qc.secret) }
                        catch { self.error = error.localizedDescription; code = nil }
                        return
                    }
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}
