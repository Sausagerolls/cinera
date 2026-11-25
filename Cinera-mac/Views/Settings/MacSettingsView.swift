import SwiftUI
import CineraCore

struct MacSettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralPane() }
            Tab("Playback", systemImage: "play.rectangle") { PlaybackPane() }
            Tab("Subtitles", systemImage: "captions.bubble") { SubtitlesPane() }
            Tab("Downloads", systemImage: "arrow.down.circle") { DownloadsPane() }
            Tab("Libraries", systemImage: "rectangle.stack") { LibrariesPane() }
            Tab("Trakt", systemImage: "checkmark.seal") { TraktPane() }
            Tab("Advanced", systemImage: "wrench.and.screwdriver") { AdvancedPane() }
            Tab("Pro", systemImage: "star.circle") { ProPane() }
        }
        .frame(width: 560)
        .scenePadding()
    }
}

private struct GeneralPane: View {
    @State private var iconChoice = AppIconChoice.saved
    @AppStorage(CloudServerSync.enabledKey) private var cloudSync = true
    @AppStorage(CloudSettings.enabledKey) private var cloudSettings = true
    @State private var adding = false
    @State private var confirm = false
    @State private var paywall = false
    var body: some View {
        let s = Session.shared
        let theme = Theme.shared
        Form {
            Section("Accounts") {
                ForEach(s.accounts) { a in
                    HStack {
                        UserAvatar(a, size: 30)
                            .overlay(alignment: .bottomTrailing) {
                                if a.id == s.current?.id {
                                    Image(systemName: "checkmark.circle.fill").font(.caption)
                                        .foregroundStyle(Color.onCineraAccent, Color.cineraAccent).offset(x: 3, y: 3)
                                }
                            }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(a.userName)
                            Text(a.displayServer).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if a.id != s.current?.id { Button("Switch") { s.switchTo(a) } }
                        Button(role: .destructive) { s.remove(a) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help("Remove account")
                    }
                }
                HStack {
                    Button("Add User or Server…") { adding = true }
                    Spacer()
                    if s.isAuthenticated { Button("Sign Out…", role: .destructive) { confirm = true } }
                }
            }
            Section {
                Toggle("Offline Mode", isOn: Binding(get: { Connectivity.shared.offlineMode }, set: { Connectivity.shared.offlineMode = $0 }))
            } footer: {
                Text("Show only downloads and stop talking to your server.").foregroundStyle(.secondary)
            }
            Section("iCloud") {
                Toggle("Remember accounts on my other devices", isOn: $cloudSync)
                    .onChange(of: cloudSync) { _, on in if !on { s.forgetCloudServer() } }
                Toggle("Sync settings and home layout", isOn: $cloudSettings)
            }
            Section {
                Toggle(isOn: Binding(get: { PlayerPreferences.shared.trueBlack && ProStore.shared.isPro },
                                     set: { v in if ProStore.shared.isPro { PlayerPreferences.shared.trueBlack = v } else { paywall = true } })) {
                    HStack { Text("True black background"); if !ProStore.shared.isPro { ProBadge() } }
                }
            }
            Section("Accent Colour") {
                HStack(spacing: 12) {
                    ForEach(AccentChoice.allCases) { c in
                        Button {
                            if c == .gold || ProStore.shared.isPro { theme.accentChoice = c } else { paywall = true }
                        } label: {
                            Circle().fill(c.color).frame(width: 26, height: 26)
                                .overlay { if theme.effective == c { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(c.onColor) } }
                        }
                        .buttonStyle(.plain)
                        .help(c.name + (c == .gold || ProStore.shared.isPro ? "" : " (Pro)"))
                    }
                }
            }
            Section {
                HStack(spacing: 16) {
                    ForEach(AppIconChoice.allCases) { choice in
                        Button {
                            if choice.requiresPro && !ProStore.shared.isPro { paywall = true; return }
                            AppIconChoice.saved = choice
                            iconChoice = choice
                            MacAppIcon.apply()
                        } label: {
                            VStack(spacing: 4) {
                                Image(choice.dockAsset).resizable().frame(width: 52, height: 52)
                                    .overlay(alignment: .bottomTrailing) {
                                        if choice.requiresPro && !ProStore.shared.isPro {
                                            Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                Text(choice.title).font(.caption)
                                    .foregroundStyle(iconChoice == choice ? Color.cineraAccent : .secondary)
                            }
                            .padding(4)
                            .background(iconChoice == choice ? Color.cineraAccent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack { Text("App Icon"); if !ProStore.shared.isPro { ProBadge() } }
            } footer: {
                Text("Changes the Dock icon while Cinera is open.").foregroundStyle(.secondary)
            }
            Section { LabeledContent("Version", value: AppIdentity.displayVersion) }
        }
        .formStyle(.grouped)
        .confirmationDialog("Sign out?", isPresented: $confirm) {
            Button("Sign Out", role: .destructive) { s.signOut() }
        } message: { Text("Downloads stay on this Mac.") }
        .sheet(isPresented: $paywall) { MacPaywall() }
        .sheet(isPresented: $adding) { MacConnectView(adding: true).frame(width: 900, height: 560) }
    }
}

private struct PlaybackPane: View {
    @AppStorage("mac.separatePlayerWindow") private var separateWindow = false
    var body: some View {
        @Bindable var s = PlaybackSettings.shared
        let caps = DeviceCapabilities.current
        Form {
            Section {
                Picker("Player", selection: $s.engine) {
                    ForEach(EngineMode.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Open videos in a separate window", isOn: $separateWindow)
            } header: { Text("Player") } footer: { Text(s.engine.detail).foregroundStyle(.secondary) }
            Section {
                Picker("Streaming quality", selection: $s.wifiBitrate) {
                    ForEach(Bitrate.allCases) { b in Text(b == .max ? b.label : "\(b.label) · \(b.hint)").tag(b) }
                }
                Picker("On metered networks", selection: $s.cellularBitrate) {
                    ForEach(Bitrate.allCases) { b in Text(b == .max ? b.label : "\(b.label) · \(b.hint)").tag(b) }
                }
                Picker("Conversion format", selection: $s.preferredCodec) {
                    ForEach(PreferredCodec.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Always convert (force transcoding)", isOn: $s.forceTranscode)
            } header: { Text("Quality") } footer: {
                Text("Files above the chosen bitrate are converted by your server.").foregroundStyle(.secondary)
            }
            Section("HDR") {
                Toggle("Play HDR and Dolby Vision", isOn: $s.allowHDR).disabled(!caps.hdrDisplay)
            }
            Section {
                ForEach(caps.details, id: \.name) { row in
                    LabeledContent {
                        Image(systemName: row.ok ? "checkmark.circle.fill" : "minus.circle")
                            .foregroundStyle(row.ok ? .green : .secondary)
                    } label: {
                        Text(row.name)
                        if !row.ok { Text(row.fallback).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: { Text("Hardware Support on This Mac") }
            Section("Episodes") {
                Toggle("Auto-play next episode", isOn: $s.autoPlayNext)
                Picker("Intros", selection: $s.skipIntros) { ForEach(SkipMode.allCases) { Text($0.label).tag($0) } }
                Picker("Credits", selection: $s.skipCredits) { ForEach(SkipMode.allCases) { Text($0.label).tag($0) } }
                Picker("Skip back", selection: $s.skipBackSeconds) { ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) s").tag($0) } }
                Picker("Skip forward", selection: $s.skipForwardSeconds) { ForEach([10, 15, 30, 60], id: \.self) { Text("\($0) s").tag($0) } }
            }
        }
        .formStyle(.grouped)
    }
}

private struct SubtitlesPane: View {
    var body: some View {
        @Bindable var s = PlaybackSettings.shared
        @Bindable var px = PlayerPreferences.shared
        let langs: [(String, String)] = ["eng", "spa", "fra", "deu", "ita", "por", "nld", "swe", "nor", "dan", "fin", "pol", "rus", "jpn", "kor", "chi"]
            .map { ($0, Locale.current.localizedString(forLanguageCode: $0) ?? $0) }.sorted { $0.1 < $1.1 }
        Form {
            Toggle("Show subtitles by default", isOn: $s.subtitlesOn)
            Picker("Subtitle language", selection: $s.preferredSubtitleLanguage) {
                Text("Automatic").tag("")
                ForEach(langs, id: \.0) { Text($0.1).tag($0.0) }
            }
            Picker("Audio language", selection: $s.preferredAudioLanguage) {
                Text("Original").tag("")
                ForEach(langs, id: \.0) { Text($0.1).tag($0.0) }
            }
            Slider(value: $s.subtitleScale, in: 0.7...1.6, step: 0.1) { Text("Subtitle size") }
            Section {
                Picker("Font", selection: gate($px.subtitleFont)) { ForEach(SubtitleFont.allCases) { Text($0.label).tag($0) } }
                Picker("Colour", selection: gate($px.subtitleColour)) { ForEach(SubtitleColour.allCases) { Text($0.label).tag($0) } }
                Picker("Background", selection: gate($px.subtitleBackdrop)) { ForEach(SubtitleBackdrop.allCases) { Text($0.label).tag($0) } }
                Toggle("Bold", isOn: gate($px.subtitleBold))
                Slider(value: gate($px.subtitlePosition), in: 0...1) { Text("Position") }
            } header: {
                HStack { Text("Style"); if !ProStore.shared.isPro { ProBadge() } }
            }
            SubtitleOverlay(text: "The quick brown fox jumps over the lazy dog.", raised: false)
                .frame(height: 110)
                .background(LinearGradient(colors: [Color(white: 0.25), .black], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }

    @State private var paywall = false
    private func gate<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { v in if ProStore.shared.isPro { b.wrappedValue = v } else { paywall = true } })
    }
}

private struct DownloadsPane: View {
    @State private var paywall = false
    @State private var folderError: String?

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        if panel.runModal() == .OK, let url = panel.url { move(url) }
    }

    private func move(_ url: URL?) {
        do { try DownloadManager.shared.moveDownloads(to: url); folderError = nil }
        catch { folderError = error.localizedDescription }
    }

    var body: some View {
        @Bindable var dl = DownloadManager.shared
        Form {
            Picker("Default quality", selection: $dl.defaultQuality) { ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) } }
            Toggle("Download on metered networks", isOn: $dl.allowCellular)
            Section("Smart Sync") {
                Toggle("Only while plugged in and not on a metered network", isOn: $dl.syncOnlyWhenCharging)
                    .disabled(!ProStore.shared.isPro)
                if dl.rules.isEmpty { Text("No shows are set to sync automatically.").foregroundStyle(.secondary) }
                ForEach(Array(dl.rules.values)) { r in
                    HStack {
                        VStack(alignment: .leading) { Text(r.seriesName); Text(r.summary).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Stop") { dl.removeRule(seriesId: r.seriesId) }
                    }
                }
            }
            Section {
                LabeledContent("Location") {
                    Text(DownloadManager.usesCustomFolder ? DownloadManager.directory.path : "Inside Cinera")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                HStack {
                    Button("Choose Folder…") { if ProStore.shared.isPro { chooseFolder() } else { paywall = true } }
                    if !ProStore.shared.isPro { ProBadge() }
                    if DownloadManager.usesCustomFolder { Button("Use Default") { move(nil) } }
                }
                if let folderError { Text(folderError).foregroundStyle(.red).font(.caption) }
            } header: { Text("Download Folder") } footer: {
                Text("Keep downloads on an external drive. Existing downloads move with them.").foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Used by Cinera", value: dl.totalBytes.byteString)
                LabeledContent("Available", value: DownloadManager.availableBytes?.byteString ?? "—")
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.open(DownloadManager.directory) }
                    Button("Remove Watched") { dl.deleteWatched() }
                    Button("Remove All", role: .destructive) { dl.deleteAll() }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}

private struct TraktPane: View {
    @State private var paywall = false
    var body: some View {
        @Bindable var t = TraktService.shared
        Form {
            if !t.isConfigured {
                Text("Trakt isn't set up in this build. Add your Trakt API keys to TraktSecrets.swift.").foregroundStyle(.secondary)
            } else if t.isSignedIn {
                LabeledContent("Signed in as", value: t.userName ?? "Trakt user")
                Toggle("Scrobble what I watch", isOn: $t.enabled)
                Button("Sign Out", role: .destructive) { t.signOut() }
            } else if let code = t.pendingCode {
                Text(code).font(.system(size: 36, weight: .heavy, design: .monospaced)).textSelection(.enabled)
                if let url = t.verificationURL { Link("Open \(url.host ?? "trakt.tv")", destination: url) }
                Text("Enter this code on Trakt. Cinera finishes signing in automatically.").foregroundStyle(.secondary)
                Button("Cancel") { t.cancelSignIn() }
            } else {
                HStack {
                    Button("Connect Trakt…") { if ProStore.shared.isPro { Task { await t.beginSignIn() } } else { paywall = true } }
                    if !ProStore.shared.isPro { ProBadge() }
                }
                Text("Films and episodes you watch in Cinera are added to your Trakt history.").foregroundStyle(.secondary)
            }
            if let e = t.lastError { Text(e).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}

private struct AdvancedPane: View {
    @State private var code = ""
    @State private var qcStatus: String?
    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Quick Connect code", text: $code).frame(width: 180)
                    Button("Approve") {
                        Task {
                            do {
                                try await Session.shared.client?.quickConnectAuthorize(code: code.trimmingCharacters(in: .whitespaces))
                                qcStatus = "Approved."
                                code = ""
                            } catch { qcStatus = "That code didn't work." }
                        }
                    }
                    .disabled(code.count < 6)
                }
                if let qcStatus { Text(qcStatus).foregroundStyle(.secondary) }
            } header: { Text("Quick Connect") } footer: {
                Text("Sign in a TV or other device by entering its Quick Connect code here.").foregroundStyle(.secondary)
            }
            Section("Troubleshooting") {
                HStack {
                    ShareLink("Export Debug Log…", item: DebugLog.exportURL())
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([DebugLog.exportURL()]) }
                    Button("Clear Log") { DebugLog.clear() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct LibrariesPane: View {
    @State private var paywall = false
    var body: some View {
        let pro = ProStore.shared.isPro
        Form {
            Section {
                ForEach(LibraryStore.shared.libraries) { lib in
                    Toggle(isOn: Binding(get: { !LibraryVisibility.shared.hiddenIds.contains(lib.id) },
                                         set: { v in if pro { LibraryVisibility.shared.setVisible(lib.id, v) } else { paywall = true } })) {
                        Label(lib.displayName, systemImage: lib.libraryKind.icon)
                    }
                }
            } header: {
                HStack { Text("Show these libraries"); if !pro { ProBadge() } }
            } footer: {
                Text(pro ? "Hidden libraries disappear from Home, Films, TV Shows and the sidebar." : "Hiding libraries is part of Cinera Pro.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}

private struct ProPane: View {
    @State private var paywall = false
    var body: some View {
        let pro = ProStore.shared
        Form {
            if pro.isPro {
                Label("Cinera Pro is unlocked. Thank you!", systemImage: "checkmark.seal.fill").foregroundStyle(Color.cineraAccent)
            } else {
                Button("Unlock Cinera Pro…") { paywall = true }
                Button("Restore Purchases") { Task { await pro.restore() } }
            }
            #if DEBUG
            @Bindable var p = pro
            Toggle("Simulate Pro (Debug)", isOn: $p.simulatePro)
            #endif
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}
