import SwiftUI

/// Administrators only: the server's live activity and maintenance.
public struct ServerDashboardView: View {
    @State private var confirmRestart = false
    @State private var messageTo: AdminSession?
    @State private var messageText = ""
    private var admin: ServerAdmin { ServerAdmin.shared }

    public init() {}

    public var body: some View {
        Form {
            serverSection
            Section {
                if admin.watching.isEmpty {
                    Text("Nobody is watching right now.").foregroundStyle(.secondary)
                }
                ForEach(admin.watching) { s in SessionRow(session: s, message: { messageTo = s }) }
            } header: {
                Text("Now Playing")
            }
            if !admin.idle.isEmpty {
                Section("Connected") {
                    ForEach(admin.idle) { s in
                        LabeledContent(s.deviceName ?? "Device") {
                            Text([s.userName, s.client].compactMap { $0 }.joined(separator: " \u{00B7} ")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            librarySection
            tasksSection
            activitySection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Server")
        .task {
            await admin.load()
            // Live while open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await admin.load(light: true)
            }
        }
        .refreshable { await admin.load() }
        .alert("Restart the server?", isPresented: $confirmRestart) {
            Button("Restart", role: .destructive) { Task { await admin.restart() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Anyone watching will be interrupted until it's back.") }
        .alert("Send a Message", isPresented: Binding(get: { messageTo != nil }, set: { if !$0 { messageTo = nil } })) {
            TextField("Message", text: $messageText)
            Button("Send") {
                if let s = messageTo { let t = messageText; Task { await admin.sendMessage(s, t) } }
                messageText = ""
            }
            Button("Cancel", role: .cancel) { messageText = "" }
        } message: { Text("Shown on \(messageTo?.deviceName ?? "the device").") }
    }

    @ViewBuilder
    private var serverSection: some View {
        Section {
            if let i = admin.info {
                LabeledContent("Name", value: i.serverName ?? "\u{2014}")
                LabeledContent("Version", value: i.version ?? "\u{2014}")
                if let os = i.operatingSystemDisplayName { LabeledContent("System", value: os) }
                if i.hasUpdateAvailable == true {
                    Label("An update is available", systemImage: "arrow.down.circle").foregroundStyle(.orange)
                }
                if i.hasPendingRestart == true {
                    Label("Needs a restart to finish an update or plugin change", systemImage: "exclamationmark.arrow.circlepath").foregroundStyle(.orange)
                }
            } else {
                ProgressView()
            }
            Button("Restart Server\u{2026}", role: .destructive) { confirmRestart = true }
            if let m = admin.message { Text(m).foregroundStyle(.secondary) }
        } header: {
            Text("Server")
        }
    }

    private var librarySection: some View {
        Section("Libraries") {
            if let scan = admin.scanTask, scan.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scanning libraries\u{2026}")
                    ProgressView(value: (scan.currentProgressPercentage ?? 0) / 100)
                }
            } else {
                Button { Task { await admin.scanLibraries() } } label: { Label("Scan All Libraries", systemImage: "arrow.triangle.2.circlepath") }
                if let last = admin.scanTask?.lastExecutionResult?.endTimeUtc {
                    Text("Last scanned \(last.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var tasksSection: some View {
        Section("Scheduled Tasks") {
            ForEach(otherTasks) { t in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.name)
                        if t.isRunning {
                            ProgressView(value: (t.currentProgressPercentage ?? 0) / 100)
                        } else if let r = t.lastExecutionResult {
                            Text([r.status.map { $0 == "Completed" ? "Done" : $0 }, r.endTimeUtc?.formatted(.relative(presentation: .named))].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                .font(.caption)
                                .foregroundStyle(r.status == "Failed" ? Color.red : Color.secondary)
                        }
                    }
                    Spacer()
                    Button { Task { await admin.toggle(t) } } label: {
                        Image(systemName: t.isRunning ? "stop.circle" : "play.circle").font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(t.isRunning ? "Stop \(t.name)" : "Run \(t.name)")
                }
            }
        }
    }

    private var otherTasks: [ServerTask] {
        let list = admin.tasks.filter { $0.key != "RefreshLibrary" }
        return list.sorted { a, b in
            if a.isRunning != b.isRunning { return a.isRunning }
            return a.name < b.name
        }
    }

    private var activitySection: some View {
        Section("Recent Activity") {
            ForEach(Array(admin.activity.prefix(25))) { a in ActivityRow(entry: a) }
        }
    }
}

/// Someone watching: what, where, how it's being sent, and controls.
private struct SessionRow: View {
    let session: AdminSession
    let message: () -> Void
    private var admin: ServerAdmin { ServerAdmin.shared }

    var body: some View {
        let item = session.nowPlayingItem
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                ArtworkImage(item.flatMap { $0.isEpisode ? $0.episodeStillURL(width: 300) : $0.imageURL(.thumb, width: 300) ?? $0.imageURL(.backdrop, width: 300) },
                             placeholderIcon: "play.rectangle", maxPixel: 300)
                    .frame(width: 96, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.map { Fmt.title($0) } ?? "").font(.headline).lineLimit(1)
                    if let it = item, let sub = Fmt.subtitle(it) { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Text([session.userName, session.deviceName, session.client].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Menu {
                    if session.playState?.isPaused == true {
                        Button { Task { await admin.control(session, "Unpause") } } label: { Label("Resume", systemImage: "play.fill") }
                    } else {
                        Button { Task { await admin.control(session, "Pause") } } label: { Label("Pause", systemImage: "pause.fill") }
                    }
                    Button(role: .destructive) { Task { await admin.control(session, "Stop") } } label: { Label("Stop", systemImage: "stop.fill") }
                    Button(action: message) { Label("Send Message\u{2026}", systemImage: "text.bubble") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Control \(session.deviceName ?? "session")")
            }
            if let it = item, let total = it.runTimeTicks, total > 0 {
                ProgressView(value: Double(session.playState?.positionTicks ?? 0) / Double(total))
            }
            Text(method).font(.caption).foregroundStyle(session.transcodingInfo?.isVideoDirect == false ? Color.orange : Color.secondary)
        }
        .padding(.vertical, 2)
    }

    private var method: String {
        var parts: [String] = []
        if session.playState?.isPaused == true { parts.append("Paused") }
        switch session.playState?.playMethod {
        case "DirectPlay": parts.append("Direct Play")
        case "DirectStream": parts.append("Direct Stream")
        case "Transcode":
            var s = "Converting"
            if let t = session.transcodingInfo {
                if let v = t.videoCodec, t.isVideoDirect != true { s += " to \(v.uppercased())" }
                if let b = t.bitrate { s += String(format: " %.1f Mbps", Double(b) / 1_000_000) }
                if let f = t.framerate { s += String(format: ", %.0f fps", f) }
                if let hw = t.hardwareAccelerationType, !hw.isEmpty, hw.lowercased() != "none" { s += " (\(hw))" }
                if let r = t.transcodeReasons, !r.isEmpty { s += " \u{2014} " + r.map(PlayerController.reasonText).joined(separator: ", ") }
            }
            parts.append(s)
        default: break
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

private struct ActivityRow: View {
    let entry: ServerActivity
    private var colour: Color {
        switch entry.severity {
        case "Error": return .red
        case "Warning": return .orange
        default: return .primary
        }
    }
    private var detail: String {
        var parts: [String] = []
        if let o = entry.shortOverview { parts.append(o) }
        if let d = entry.date { parts.append(d.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " \u{00B7} ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name ?? "").font(.subheadline).foregroundStyle(colour)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}
