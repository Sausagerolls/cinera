import SwiftUI
import CineraCore

struct MacSettingsView: View {
    var body: some View {
        if ParentalControls.shared.isLocked {
            ParentalUnlockView().frame(width: 560, height: 360)
        } else {
            tabs
        }
    }

    /// Which pane is open (set before opening Settings to jump to one).
    @AppStorage("mac.settingsTab") private var selectedTab = "general"

    private var tabs: some View {
        // Everyday settings first; look-and-feel, accessibility and the
        // technical ones towards the end.
        TabView(selection: $selectedTab) {
            Tab("General", systemImage: "gearshape", value: "general") { GeneralPane() }
            Tab("Libraries", systemImage: "rectangle.stack", value: "libraries") { LibrariesPane() }
            Tab("Playback", systemImage: "play.rectangle", value: "playback") { PlaybackPane() }
            Tab("Subtitles", systemImage: "captions.bubble", value: "subtitles") { SubtitlesPane() }
            Tab("Downloads", systemImage: "arrow.down.circle", value: "downloads") { DownloadsPane() }
            Tab("Appearance", systemImage: "paintpalette", value: "appearance") { AppearancePane() }
            Tab("Accessibility", systemImage: "accessibility", value: "accessibility") { AccessibilityPane() }
            Tab("Advanced", systemImage: "wrench.and.screwdriver", value: "advanced") { AdvancedPane() }
            Tab("Pro", systemImage: "star.circle", value: "pro") { ProPane() }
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
    @State private var pinFor: Account?
    @State private var pinSettingsFor: Account?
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
                        Button { pinSettingsFor = a } label: {
                            Image(systemName: ProfileLock.shared.hasPin(a) ? "lock.fill" : "lock.open")
                        }
                        .buttonStyle(.borderless)
                        .help(ProfileLock.shared.hasPin(a) ? "Change or remove this user's PIN" : "Set a PIN for this user")
                        if a.id != s.current?.id {
                            Button("Switch") { if ProfileLock.shared.hasPin(a) { pinFor = a } else { s.switchTo(a) } }
                        }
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
            Section("Privacy") {
                Toggle("Show films and shows in Spotlight", isOn: Binding(get: { SpotlightIndex.isEnabled }, set: { SpotlightIndex.isEnabled = $0 }))
            }
            Section { LabeledContent("Version", value: AppIdentity.displayVersion) }
            Section("More from Giant Mushroom") { BoleraPromoRow() }
        }
        .formStyle(.grouped)
        .sheet(item: $pinFor) { a in ProfilePinPrompt(account: a) { Session.shared.switchTo(a) } }
        .sheet(item: $pinSettingsFor) { a in ProfilePinSettings(account: a) }
        .confirmationDialog("Sign out?", isPresented: $confirm) {
            Button("Sign Out", role: .destructive) { s.signOut() }
        } message: { Text("Downloads stay on this Mac.") }
        .sheet(isPresented: $paywall) { MacPaywall() }
        .sheet(isPresented: $adding) { MacConnectView(adding: true).frame(width: 900, height: 560) }
    }
}

private struct AppearancePane: View {
    @State private var iconChoice = AppIconChoice.saved
    @State private var paywall = false
    @State private var sidebar = false
    var body: some View {
        let theme = Theme.shared
        Form {
            Section("Sidebar") {
                LabeledContent("Order and items") {
                    Button("Customise\u{2026}") { sidebar = true }
                }
            }
            Section {
                Picker("Appearance", selection: Binding(get: { theme.appearance }, set: { theme.appearance = $0 })) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: Binding(get: { PlayerPreferences.shared.trueBlack && ProStore.shared.isPro },
                                     set: { v in if ProStore.shared.isPro { PlayerPreferences.shared.trueBlack = v } else { paywall = true } })) {
                    HStack { Text("True black background"); if !ProStore.shared.isPro { ProBadge() } }
                }
                .disabled(theme.appearance != .dark)
            } footer: {
                Text(theme.appearance == .dark ? "The player always stays dark." : "True black is available in Dark appearance. The player always stays dark.")
                    .foregroundStyle(.secondary)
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
        }
        .formStyle(.grouped)
        .sheet(isPresented: $sidebar) {
            NavigationStack {
                SidebarCustomizer(available: SidebarEntry.allCases.filter { $0 != .search })
                    .navigationTitle("Customise Sidebar")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sidebar = false } } }
            }
            .frame(width: 400, height: 560)
        }
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}

private struct AccessibilityPane: View {
    var body: some View {
        let theme = Theme.shared
        @Bindable var d = DisplayPreferences.shared
        Form {
            Section {
                Picker("Colour vision", selection: Binding(get: { theme.colorVision }, set: { theme.colorVision = $0 })) {
                    ForEach(ColorVision.allCases) { Text($0.label).tag($0) }
                }
            } header: { Text("Colour") } footer: {
                Text("Uses colours that stay easy to tell apart for progress bars, selections and buttons. Replaces the accent colour while on.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Increase contrast", isOn: $d.increaseContrast)
                Toggle("Reduce motion", isOn: $d.reduceMotion)
            } header: { Text("Display") } footer: {
                Text("Increase contrast darkens the shading behind text on artwork and strengthens outlines. Reduce motion stops the home banner moving on by itself and turns off zoom effects; it's also on when macOS's own Reduce Motion is.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Prefer subtitles for the deaf and hard of hearing (SDH)", isOn: $d.preferSDH)
                Toggle("Prefer audio description", isOn: $d.preferAudioDescription)
            } header: { Text("Subtitles & Audio") } footer: {
                Text("When a title has them, these tracks are chosen automatically. Subtitle size and style are in the Subtitles tab.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PlaybackPane: View {
    @AppStorage("mac.separatePlayerWindow") private var separateWindow = false
    @State private var paywall = false
    private var upscaler: Binding<AIUpscaler> {
        Binding(get: { PlayerPreferences.shared.upscaler },
                set: { v in if v == .off || ProStore.shared.isPro { PlayerPreferences.shared.upscaler = v } else { paywall = true } })
    }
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
                Picker("AI upscaling", selection: upscaler) {
                    ForEach(AIUpscaler.allCases) { Text($0.label).tag($0) }
                }
                if PlayerPreferences.shared.upscaler != .off {
                    Picker("Detail boost", selection: Binding(get: { PlayerPreferences.shared.detailBoost },
                                                         set: { PlayerPreferences.shared.detailBoost = $0 })) {
                        ForEach(DetailBoost.allCases) { Text($0.label).tag($0) }
                    }
                }
            } header: {
                HStack { Text("AI Upscaling"); if !ProStore.shared.isPro { ProBadge() } }
            } footer: {
                Text(PlayerPreferences.shared.upscaler.detail + " Sharpens video shown larger than its own size. Choose Off to turn it off everywhere.").foregroundStyle(.secondary)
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
        .sheet(isPresented: $paywall) { MacPaywall() }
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
    @State private var pairingCode = MediaShare.pairingCode()
    @State private var folderError: String?

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Add Folder"
        if panel.runModal() == .OK, let url = panel.url {
            do { try DownloadManager.shared.addFolder(url); folderError = nil }
            catch { folderError = error.localizedDescription }
        }
    }

    var body: some View {
        @Bindable var dl = DownloadManager.shared
        Form {
            Picker("Default quality", selection: $dl.defaultQuality) { ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) } }
            Picker("Simultaneous downloads", selection: $dl.maxConcurrent) {
                ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
            }
            Toggle("Download on metered networks", isOn: $dl.allowCellular)
            Section("Smart Sync") {
                Toggle("Only while plugged in and not on a metered network", isOn: $dl.syncOnlyWhenCharging)
                    .disabled(!ProStore.shared.isPro)
                if dl.rules.isEmpty && dl.playlistRules.isEmpty { Text("No shows or playlists are set to sync automatically.").foregroundStyle(.secondary) }
                ForEach(Array(dl.playlistRules.values)) { r in
                    HStack {
                        Image(systemName: "music.note.list").foregroundStyle(Color.cineraAccent)
                        VStack(alignment: .leading) { Text(r.name); Text(r.summary).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Stop") { dl.removePlaylistRule(r.playlistId) }
                    }
                }
                ForEach(Array(dl.rules.values)) { r in
                    HStack {
                        VStack(alignment: .leading) { Text(r.seriesName); Text(r.summary).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Stop") { dl.removeRule(seriesId: r.seriesId) }
                    }
                }
            }
            Section {
                FolderRow(id: DownloadFolder.appId, name: "Inside Cinera", url: DownloadManager.appDirectory, removable: false)
                ForEach(dl.folders) { f in
                    FolderRow(id: f.id, name: f.name, url: dl.url(ofFolder: f.id), removable: true)
                }
                HStack {
                    Button("Add Folder…") { if ProStore.shared.isPro { chooseFolder() } else { paywall = true } }
                    if !ProStore.shared.isPro { ProBadge() }
                }
                if let folderError { Text(folderError).foregroundStyle(.red).font(.caption) }
            } header: { Text("Download Folders") } footer: {
                Text("New downloads go to the folder marked as default. Downloads stay where they were saved; a folder can be removed once it's empty.")
                    .foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Used by Cinera", value: dl.totalBytes.byteString)
                LabeledContent("Available", value: DownloadManager.availableBytes?.byteString ?? "—")
                Picker("Maximum space for downloads", selection: $dl.storageLimitGB) {
                    ForEach(DownloadManager.storageLimitChoices, id: \.self) { Text(DownloadManager.storageLimitLabel($0)).tag($0) }
                }
                if !dl.heldForSpace.isEmpty {
                    Label("\(dl.heldForSpace.count) download\(dl.heldForSpace.count == 1 ? " is" : "s are") waiting: the space limit is reached. Delete downloads or raise the limit.",
                          systemImage: "externaldrive.badge.exclamationmark")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.open(DownloadManager.shared.url(ofFolder: DownloadManager.shared.defaultFolderId ?? DownloadFolder.appId) ?? DownloadManager.appDirectory) }
                    Button("Remove Watched") { dl.deleteWatched() }
                    Button("Remove All", role: .destructive) { dl.deleteAll() }
                }
            }
            Section {
                let server = ShareServer.shared
                Toggle("Share downloads with iPhone and iPad", isOn: Binding(get: { server.enabled }, set: { server.enabled = $0 }))
                    .disabled(!ProStore.shared.isPro)
                if ProStore.shared.isPro && server.enabled {
                    LabeledContent("Status") {
                        if let e = server.lastError { Text(e).foregroundStyle(.orange) }
                        else if server.isRunning {
                            Text(server.recentClients > 0 ? "Sharing with \(server.recentClients) device\(server.recentClients == 1 ? "" : "s")" : "Sharing on your network")
                                .foregroundStyle(.green)
                        } else { Text("Starting…").foregroundStyle(.secondary) }
                    }
                    LabeledContent("Titles shared", value: "\(DownloadManager.shared.shareSnapshot().titles.count)")
                    LabeledContent("Pairing code") {
                        HStack {
                            Text(MediaShare.formatted(pairingCode)).font(.system(.body, design: .monospaced).weight(.semibold))
                                .textSelection(.enabled)
                            Button("New Code") { pairingCode = MediaShare.newPairingCode() }
                                .help("Devices using the old code will need the new one")
                        }
                    }
                    Button("Reset iCloud Pairing…") { MediaShare.resetKey(); ShareServer.shared.refresh() }
                }
            } header: {
                HStack { Text("iPhone & iPad Sharing"); if !ProStore.shared.isPro { ProBadge() } }
            } footer: {
                Text("Your iPhone and iPad can play anything downloaded here when they're on the same network — no Jellyfin server needed, even in Offline Mode. Devices signed in to your Apple Account pair automatically through iCloud. For family members' devices on their own Apple Accounts, enter the pairing code on their iPhone or iPad under Downloads › Your Mac.")
                    .foregroundStyle(.secondary)
            }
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
            ParentalControlsSettings()
            Section("Troubleshooting") {
                Link("Report a Problem…", destination: ProblemReport.url)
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
            Section {
                Toggle("Hide spoilers", isOn: Binding(get: { DisplayPreferences.shared.hideSpoilers },
                                                      set: { DisplayPreferences.shared.hideSpoilers = $0 }))
            } header: { Text("Spoilers") } footer: {
                Text("Blurs the picture and synopsis of episodes you haven't watched yet. They're clear again once watched.")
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
            Toggle("Simulate Bolera Pro owner (Debug)", isOn: $p.simulateBoleraOwner)
            #endif
        }
        .formStyle(.grouped)
        .sheet(isPresented: $paywall) { MacPaywall() }
    }
}

/// One download folder: default choice, usage, Finder, remove.
private struct FolderRow: View {
    let id: String
    let name: String
    let url: URL?
    let removable: Bool

    var body: some View {
        let dl = DownloadManager.shared
        let isDefault = (dl.defaultFolderId ?? DownloadFolder.appId) == id
        let count = dl.downloadCount(inFolder: id)
        HStack(spacing: 10) {
            Button { dl.defaultFolderId = id == DownloadFolder.appId ? nil : id } label: {
                Image(systemName: isDefault ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isDefault ? Color.cineraAccent : .secondary)
            }
            .buttonStyle(.plain)
            .help("Use for new downloads")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name)
                    if isDefault { Text("Default").font(.caption2.weight(.semibold)).foregroundStyle(Color.cineraAccent) }
                }
                Text(url == nil ? "Not available. Is the drive connected?"
                     : "\(count) download\(count == 1 ? "" : "s") · \(dl.bytes(inFolder: id).byteString)")
                    .font(.caption).foregroundStyle(url == nil ? .orange : .secondary)
            }
            Spacer()
            if let url {
                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Show in Finder")
            }
            if removable {
                Button(role: .destructive) { dl.removeFolder(id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .disabled(count > 0)
                    .help(count > 0 ? "Remove or move its downloads first" : "Remove folder")
            }
        }
    }
}
