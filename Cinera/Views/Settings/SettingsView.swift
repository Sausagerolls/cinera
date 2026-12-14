import SwiftUI
import CineraCore

struct SettingsView: View {
    @State private var showPaywall = false
    @State private var confirmSignOut = false
    @State private var editingHome = false
    @State private var addingAccount = false
    @State private var pinFor: Account?
    @State private var pinSettingsFor: Account?
    private var session: Session { Session.shared }
    private var pro: ProStore { ProStore.shared }

    var body: some View {
        if ParentalControls.shared.isLocked {
            ParentalUnlockView()
                .background(CineraBackground())
                .navigationTitle("Settings")
        } else {
            settingsList
        }
    }

    private var settingsList: some View {
        List {
            if !pro.isPro {
                Section {
                    Button { showPaywall = true } label: { ProBanner() }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                ForEach(session.accounts) { a in
                    Button {
                        if a.id != session.current?.id, ProfileLock.shared.hasPin(a) { pinFor = a } else { session.switchTo(a) }
                    } label: {
                        HStack(spacing: 12) {
                            UserAvatar(a, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.userName).foregroundStyle(.primary)
                                Text(a.displayServer).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if a.id == session.current?.id {
                                Image(systemName: "checkmark").foregroundStyle(Color.cineraAccent)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { session.remove(a) }
                        Button { pinSettingsFor = a } label: { Label("PIN", systemImage: "lock") }.tint(.indigo)
                    }
                }
                Button { addingAccount = true } label: {
                    Label("Add User or Server", systemImage: "plus.circle")
                }
                Button("Sign Out", role: .destructive) { confirmSignOut = true }
            } header: { Text("Accounts") } footer: {
                Text("Add other users on your server for free. A second server needs Cinera Pro.")
            }

            // Things to browse and watch.
            Section {
                // Value links: mixing view links into the tab's path-based
                // stack made opening a title from these pages pop back.
                NavigationLink(value: DownloadsRoute()) {
                    HStack {
                        SettingsRow(icon: "arrow.down.circle.fill", tint: .green, title: "Downloads")
                        let active = DownloadManager.shared.activeDownloads.count
                        if active > 0 {
                            Text("\(active)").font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.cineraAccent, in: Capsule()).foregroundStyle(Color.onCineraAccent)
                        }
                    }
                }
                if !Connectivity.shared.isOffline {
                    NavigationLink(value: PlaylistsRoute()) {
                        SettingsRow(icon: "music.note.list", tint: .pink, title: "Playlists")
                    }
                    NavigationLink(value: LibraryLink(title: "Collections", libraries: [], types: [.boxSet])) {
                        SettingsRow(icon: "square.stack.fill", tint: .purple, title: "Collections")
                    }
                }
                NavigationLink { HistoryPage().background(CineraBackground()) } label: {
                    SettingsRow(icon: "clock.arrow.circlepath", tint: .orange, title: "Watch History")
                }
                NavigationLink { StatsView() } label: {
                    SettingsRow(icon: "chart.bar.xaxis", tint: .indigo, title: "Watch Stats", pro: !pro.isPro)
                }
                Toggle(isOn: Binding(get: { Connectivity.shared.offlineMode }, set: { Connectivity.shared.offlineMode = $0 })) {
                    SettingsRow(icon: "airplane", tint: .orange, title: "Offline Mode")
                }
            } header: { Text("Library") } footer: {
                Text("Offline Mode shows only what's downloaded and stops talking to your server. Downloads also appear in Films and TV Shows automatically when you lose your connection.")
            }

            Section("Playback") {
                NavigationLink { PlaybackSettingsView() } label: {
                    SettingsRow(icon: "play.rectangle", tint: .blue, title: "Quality & Playback")
                }
                NavigationLink { SubtitleSettingsView() } label: {
                    SettingsRow(icon: "captions.bubble", tint: .teal, title: "Subtitles & Audio")
                }
                NavigationLink { DownloadSettingsView() } label: {
                    SettingsRow(icon: "arrow.down.to.line", tint: .mint, title: "Download Settings")
                }
            }

            Section("Personalise") {
                Button { editingHome = true } label: {
                    SettingsRow(icon: "house", tint: .orange, title: "Customise Home")
                }
                .buttonStyle(.plain)
                NavigationLink { LibrariesSettingsView() } label: {
                    SettingsRow(icon: "rectangle.stack", tint: .purple, title: "Libraries & Spoilers")
                }
                NavigationLink { AppearanceSettingsView() } label: {
                    SettingsRow(icon: "paintpalette", tint: .pink, title: "Appearance")
                }
                NavigationLink { AccessibilitySettingsView() } label: {
                    SettingsRow(icon: "accessibility", tint: .blue, title: "Accessibility")
                }
            }

            Section("Server") {
                NavigationLink { QuickConnectApproveView() } label: {
                    SettingsRow(icon: "qrcode", tint: .teal, title: "Approve a Quick Connect Code")
                }
                if ServerAdmin.shared.isAdmin && !Connectivity.shared.isOffline {
                    NavigationLink { ServerDashboardView().scrollContentBackground(.hidden).background(CineraBackground()) } label: {
                        SettingsRow(icon: "server.rack", tint: .blue, title: "Server Dashboard")
                    }
                }
            }

            Section {
                NavigationLink { AdvancedSettingsView() } label: {
                    SettingsRow(icon: "wrench.and.screwdriver", tint: .gray, title: "Advanced")
                }
            }

            Section {
                if pro.isPro {
                    Label("Cinera Pro — thank you!", systemImage: "checkmark.seal.fill").foregroundStyle(Color.cineraAccent)
                } else {
                    Button("Restore Purchases") { Task { await pro.restore() } }
                }
                #if DEBUG
                @Bindable var pro = pro
                Toggle("Simulate Pro (Debug)", isOn: $pro.simulatePro)
                Toggle("Simulate Bolera Pro Owner (Debug)", isOn: $pro.simulateBoleraOwner)
                #endif
                LabeledContent("Version", value: AppIdentity.displayVersion)
            } header: { Text("About") }

            Section {
                BoleraPromoRow()
            } header: { Text("More from Giant Mushroom") }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Settings")
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: $editingHome) { HomeEditView() }
        .sheet(isPresented: $addingAccount) { NavigationStack { ConnectView(adding: true) } }
        .sheet(item: $pinFor) { a in ProfilePinPrompt(account: a) { session.switchTo(a) }.presentationDetents([.medium]) }
        .sheet(item: $pinSettingsFor) { a in ProfilePinSettings(account: a) }
        .confirmationDialog("Sign out of \(session.serverName ?? "this server")?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { session.signOut() }
        } message: {
            Text("Downloads stay on this device.")
        }
    }
}

struct SettingsRow: View {
    let icon: String
    let tint: Color
    let title: String
    var pro = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
            if pro { ProBadge() }
            Spacer()
        }
    }
}

struct ProBanner: View {
    var body: some View {
        HStack(spacing: 14) {
            AppGlyph(size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cinera Pro").font(.headline)
                Text("Smart Sync, hidden libraries and more. One purchase, forever.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .padding(16)
        .background(
            LinearGradient(colors: [Color.cineraAccent.opacity(0.28), Color.cineraAccent.opacity(0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.cineraAccent.opacity(0.35)))
    }
}

// MARK: - Playback

struct PlaybackSettingsView: View {
    @State private var showPaywall = false
    /// Pro-gated: without Pro, picking a model opens the paywall.
    private var upscaler: Binding<AIUpscaler> {
        Binding(get: { PlayerPreferences.shared.upscaler },
                set: { v in if v == .off || ProStore.shared.isPro { PlayerPreferences.shared.upscaler = v } else { showPaywall = true } })
    }
    var body: some View {
        @Bindable var s = PlaybackSettings.shared
        let caps = DeviceCapabilities.current
        Form {
            Section {
                Picker("Wi-Fi Quality", selection: $s.wifiBitrate) {
                    ForEach(Bitrate.allCases) { b in Text(b == .max ? b.label : "\(b.label) · \(b.hint)").tag(b) }
                }
                Picker("Cellular Quality", selection: $s.cellularBitrate) {
                    ForEach(Bitrate.allCases) { b in Text(b == .max ? b.label : "\(b.label) · \(b.hint)").tag(b) }
                }
            } header: { Text("Streaming Quality") } footer: {
                Text("When a file is above this bitrate, your server converts it on the fly. Maximum plays the original file whenever this device supports it.")
            }

            Section {
                Picker("Player", selection: $s.engine) {
                    ForEach(EngineMode.allCases) { Text($0.label).tag($0) }
                }
            } header: { Text("Player Engine") } footer: { Text(s.engine.detail) }

            Section {
                Picker("Conversion Format", selection: $s.preferredCodec) {
                    ForEach(PreferredCodec.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Always Convert", isOn: $s.forceTranscode)
            } footer: {
                Text("Always Convert makes the server transcode every file. Use it if a file plays with glitches.")
            }

            Section {
                Toggle("Play HDR", isOn: $s.allowHDR).disabled(!caps.hdrDisplay)
            } header: { Text("HDR") } footer: {
                Text(caps.hdrDisplay
                     ? "HDR10, HLG and Dolby Vision play in full on this display. Turn off to have the server convert HDR to SDR."
                     : "This display doesn't support HDR. Your server converts HDR titles to SDR.")
            }

            Section {
                Picker("AI Upscaling", selection: upscaler) {
                    ForEach(AIUpscaler.allCases) { Text($0.label).tag($0) }
                }
                if PlayerPreferences.shared.upscaler != .off {
                    Picker("Detail Boost", selection: Binding(get: { PlayerPreferences.shared.detailBoost },
                                                         set: { PlayerPreferences.shared.detailBoost = $0 })) {
                        ForEach(DetailBoost.allCases) { Text($0.label).tag($0) }
                    }
                }
            } header: {
                HStack { Text("AI Upscaling"); if !ProStore.shared.isPro { ProBadge() } }
            } footer: {
                Text(PlayerPreferences.shared.upscaler.detail + " Sharpens video shown larger than its own size. Uses more battery. Choose Off to turn it off everywhere; you can also change it from the player.")
            }

            Section("Hardware Support on This Device") {
                ForEach(caps.details, id: \.name) { row in
                    LabeledContent {
                        Image(systemName: row.ok ? "checkmark.circle.fill" : "minus.circle")
                            .foregroundStyle(row.ok ? Color.green : .secondary)
                    } label: {
                        Text(row.name)
                        if !row.ok { Text(row.fallback).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }

            Section("Episodes") {
                Toggle("Auto-Play Next Episode", isOn: $s.autoPlayNext)
                Picker("Intros", selection: $s.skipIntros) {
                    ForEach(SkipMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Credits", selection: $s.skipCredits) {
                    ForEach(SkipMode.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("Skip Buttons") {
                Picker("Skip Back", selection: $s.skipBackSeconds) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Picker("Skip Forward", selection: $s.skipForwardSeconds) {
                    ForEach([10, 15, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .navigationTitle("Quality & Playback")
    }
}

struct SubtitleSettingsView: View {
    var body: some View {
        @Bindable var s = PlaybackSettings.shared
        Form {
            Section {
                Toggle("Show Subtitles by Default", isOn: $s.subtitlesOn)
                Picker("Subtitle Language", selection: $s.preferredSubtitleLanguage) {
                    Text("Automatic").tag("")
                    ForEach(LanguageList.common, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Audio Language", selection: $s.preferredAudioLanguage) {
                    Text("Original").tag("")
                    ForEach(LanguageList.common, id: \.code) { Text($0.name).tag($0.code) }
                }
            } footer: {
                Text("Forced subtitles for foreign-language scenes always show.")
            }
            SubtitleStyleSection()
            Section("Subtitle Size") {
                Slider(value: $s.subtitleScale, in: 0.7...1.6, step: 0.1) {
                    Text("Size")
                } minimumValueLabel: { Text("A").font(.caption) } maximumValueLabel: { Text("A").font(.title3) }
                SubtitleOverlay(text: "The quick brown fox jumps over the lazy dog.", raised: false)
                    .frame(height: 120)
                    .background(LinearGradient(colors: [Color(white: 0.25), .black], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Subtitles & Audio")
    }
}

enum LanguageList {
    /// ISO 639-2 codes, the form Jellyfin reports.
    static let common: [(code: String, name: String)] = [
        "eng", "spa", "fra", "deu", "ita", "por", "nld", "swe", "nor", "dan", "fin", "pol",
        "rus", "jpn", "kor", "chi", "hin", "ara", "tur", "gre", "heb",
    ].map { ($0, Locale.current.localizedString(forLanguageCode: $0) ?? $0) }
        .sorted { $0.1 < $1.1 }
}

struct DownloadSettingsView: View {
    @AppStorage(DownloadActivityController.enabledKey) private var liveActivity = true
    @AppStorage(DownloadActivityController.keepRunningKey) private var keepRunning = true

    var body: some View {
        @Bindable var dl = DownloadManager.shared
        Form {
            Section {
                Picker("Default Quality", selection: $dl.defaultQuality) {
                    ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) }
                }
                Picker("Simultaneous Downloads", selection: $dl.maxConcurrent) {
                    ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Download on Cellular", isOn: $dl.allowCellular)
                Toggle(isOn: $liveActivity) {
                    Text("Progress on Lock Screen")
                    Text("Shows download progress on the Lock Screen and in the Dynamic Island.")
                }
                .onChange(of: liveActivity) { _, on in DownloadActivityController.isEnabled = on }
                if DownloadActivityController.canKeepRunning {
                    Toggle(isOn: $keepRunning) {
                        Text("Keep Cinera Running")
                        Text("Asks iOS to let Cinera keep working until a batch of downloads finishes, so progress, artwork and subtitles stay up to date. iOS shows its own progress for this and may stop it early; downloads carry on either way.")
                    }
                    .onChange(of: keepRunning) { _, on in DownloadActivityController.keepRunning = on }
                }
            } footer: {
                Text("Downloads continue in the background, even when Cinera is closed.")
            }
            Section("Smart Sync") {
                Toggle(isOn: Binding(get: { dl.syncOnlyWhenCharging }, set: { dl.syncOnlyWhenCharging = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Only While Charging on Wi-Fi")
                        Text("Smart Sync runs overnight or whenever you plug in").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!ProStore.shared.isPro)
                if dl.rules.isEmpty && dl.playlistRules.isEmpty {
                    Text("Turn on Smart Sync from a show's or playlist's download options to keep its next episodes ready.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(Array(dl.rules.values)) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.seriesName)
                        Text(rule.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("Stop", role: .destructive) { dl.removeRule(seriesId: rule.seriesId) } }
                }
                ForEach(Array(dl.playlistRules.values)) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(rule.name, systemImage: "music.note.list")
                        Text(rule.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("Stop", role: .destructive) { dl.removePlaylistRule(rule.playlistId) } }
                }
            }
            Section {
                StorageSummary()
                Picker("Maximum Space", selection: $dl.storageLimitGB) {
                    ForEach(DownloadManager.storageLimitChoices, id: \.self) { Text(DownloadManager.storageLimitLabel($0)).tag($0) }
                }
                Button("Remove Watched Downloads") { dl.deleteWatched() }
                Button("Remove All Downloads", role: .destructive) { dl.deleteAll() }
            } header: { Text("Storage") } footer: {
                let held = dl.heldForSpace.count
                if held > 0 {
                    Text("\(held) download\(held == 1 ? " is" : "s are") waiting: the space limit is reached. Delete downloads or raise the limit.")
                        .foregroundStyle(.orange)
                } else {
                    Text("Downloads that would go over the maximum space wait until there's room.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Downloads")
    }
}

struct LibrariesSettingsView: View {
    @State private var showPaywall = false
    var body: some View {
        let pro = ProStore.shared.isPro
        Form {
            Section {
                ForEach(LibraryStore.shared.libraries) { lib in
                    Toggle(isOn: Binding(
                        get: { !LibraryVisibility.shared.hiddenIds.contains(lib.id) },
                        set: { v in if pro { LibraryVisibility.shared.setVisible(lib.id, v) } else { showPaywall = true } })) {
                        Label(lib.displayName, systemImage: lib.libraryKind.icon)
                    }
                }
            } footer: {
                Text(pro ? "Hidden libraries don't appear on Home, in Films or TV Shows, or in search rows."
                         : "Hiding libraries is part of Cinera Pro.")
            }
            Section {
                Toggle("Hide Spoilers", isOn: Binding(get: { DisplayPreferences.shared.hideSpoilers },
                                                      set: { DisplayPreferences.shared.hideSpoilers = $0 }))
            } header: { Text("Spoilers") } footer: {
                Text("Blurs the picture and synopsis of episodes you haven't watched yet. They're clear again once watched.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Libraries")
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

struct AppearanceSettingsView: View {
    @State private var showPaywall = false
    @AppStorage("ipad.sidebarLayout") private var sidebarLayout = false
    var body: some View {
        let theme = Theme.shared
        Form {
            Section {
                Picker("Appearance", selection: Binding(get: { theme.appearance }, set: { theme.appearance = $0 })) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: Binding(get: { PlayerPreferences.shared.trueBlack && ProStore.shared.isPro },
                                     set: { v in if ProStore.shared.isPro { PlayerPreferences.shared.trueBlack = v } else { showPaywall = true } })) {
                    HStack { Text("True Black Background"); if !ProStore.shared.isPro { ProBadge() } }
                }
                .disabled(theme.appearance != .dark)
            } footer: {
                Text(theme.appearance == .dark ? "True black: pure black behind everything, great on OLED screens. The player always stays dark."
                                                : "True black is available in Dark appearance. The player always stays dark.")
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 18) {
                    ForEach(AccentChoice.allCases) { c in
                        Button {
                            if c == .gold || ProStore.shared.isPro { theme.accentChoice = c } else { showPaywall = true }
                        } label: {
                            VStack(spacing: 6) {
                                Circle().fill(c.color)
                                    .frame(width: 44, height: 44)
                                    .overlay {
                                        if theme.effective == c {
                                            Image(systemName: "checkmark").font(.headline).foregroundStyle(c.onColor)
                                        } else if c != .gold && !ProStore.shared.isPro {
                                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(c.onColor.opacity(0.7))
                                        }
                                    }
                                Text(c.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 8)
            } header: { Text("Accent Colour") }

            if UIDevice.current.userInterfaceIdiom == .pad {
                Section {
                    Toggle("Sidebar Navigation", isOn: $sidebarLayout)
                } footer: {
                    Text("Off: tabs along the bottom like iPhone. On: a sidebar with every library, better on larger iPads.")
                }
            }


            Section {
                AppIconPicker(showPaywall: $showPaywall)
            } header: {
                HStack { Text("App Icon"); if !ProStore.shared.isPro { ProBadge() } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Appearance")
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}

struct AppIconPicker: View {
    @Binding var showPaywall: Bool
    @State private var current = AppIconChoice(alternateName: UIApplication.shared.alternateIconName)
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 14)], spacing: 16) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button { select(choice) } label: {
                        VStack(spacing: 6) {
                            Image(choice.previewAsset)
                                .resizable()
                                .aspectRatio(1, contentMode: .fit)
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 14.5, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14.5, style: .continuous)
                                        .stroke(current == choice ? Color.cineraAccent : Color.cineraStroke, lineWidth: current == choice ? 3 : 0.5)
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if choice.requiresPro && !ProStore.shared.isPro {
                                        Image(systemName: "lock.fill").font(.caption2).padding(4)
                                            .background(.black.opacity(0.6), in: Circle()).foregroundStyle(.white).offset(x: 4, y: 4)
                                    }
                                }
                            Text(choice.title).font(.caption2).foregroundStyle(current == choice ? .primary : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .padding(.vertical, 6)
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current else { return }
        if choice.requiresPro && !ProStore.shared.isPro { showPaywall = true; return }
        guard UIApplication.shared.supportsAlternateIcons else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(choice.alternateName)
                current = choice
                AppIconChoice.saved = choice
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct SubtitleStyleSection: View {
    @State private var showPaywall = false
    var body: some View {
        @Bindable var px = PlayerPreferences.shared
        let pro = ProStore.shared.isPro
        Section {
            Picker("Font", selection: gate($px.subtitleFont)) { ForEach(SubtitleFont.allCases) { Text($0.label).tag($0) } }
            Picker("Colour", selection: gate($px.subtitleColour)) { ForEach(SubtitleColour.allCases) { Text($0.label).tag($0) } }
            Picker("Background", selection: gate($px.subtitleBackdrop)) { ForEach(SubtitleBackdrop.allCases) { Text($0.label).tag($0) } }
            Toggle("Bold", isOn: gate($px.subtitleBold))
            VStack(alignment: .leading) {
                Text("Position")
                Slider(value: gate($px.subtitlePosition), in: 0...1) { Text("Position") } minimumValueLabel: { Text("Low").font(.caption) } maximumValueLabel: { Text("High").font(.caption) }
            }
        } header: {
            HStack { Text("Subtitle Style"); if !pro { ProBadge() } }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private func gate<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { v in if ProStore.shared.isPro { b.wrappedValue = v } else { showPaywall = true } })
    }
}

struct QuickConnectApproveView: View {
    @State private var code = ""
    @State private var status: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                TextField("6-digit code", text: $code)
                    .keyboardType(.numberPad)
                    .font(.title2.monospacedDigit())
                Button(busy ? "Approving…" : "Approve") {
                    Task {
                        busy = true
                        do {
                            try await Session.shared.client?.quickConnectAuthorize(code: code.trimmingCharacters(in: .whitespaces))
                            status = "Approved. The other device will sign in as \(Session.shared.userName ?? "you")."
                            code = ""
                        } catch { status = "That code didn't work. Check it hasn't expired." }
                        busy = false
                    }
                }
                .disabled(code.count < 6 || busy)
            } footer: {
                Text("Sign in on a TV or another device by choosing Quick Connect there and entering its code here.")
            }
            if let status { Section { Text(status) } }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Quick Connect")
    }
}


struct AccessibilitySettingsView: View {
    var body: some View {
        @Bindable var d = DisplayPreferences.shared
        Form {
            Section {
                Picker("Colour Vision", selection: Binding(get: { Theme.shared.colorVision }, set: { Theme.shared.colorVision = $0 })) {
                    ForEach(ColorVision.allCases) { Text($0.label).tag($0) }
                }
            } header: { Text("Colour") } footer: {
                Text("Uses colours that stay easy to tell apart for progress bars, selections and buttons. Replaces the accent colour while on.")
            }
            Section {
                Toggle("Increase Contrast", isOn: $d.increaseContrast)
                Toggle("Reduce Motion", isOn: $d.reduceMotion)
            } header: { Text("Display") } footer: {
                Text("Increase Contrast darkens the shading behind text on artwork and strengthens outlines. Reduce Motion stops the home banner moving on by itself and turns off press effects; it's also on when the system's Reduce Motion is. Text size follows the system's Larger Text setting.")
            }
            Section {
                Toggle("Prefer SDH Subtitles", isOn: $d.preferSDH)
                Toggle("Prefer Audio Description", isOn: $d.preferAudioDescription)
            } header: { Text("Subtitles & Audio") } footer: {
                Text("SDH subtitles include sound descriptions for the deaf and hard of hearing. When a title has these tracks, they're chosen automatically.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Accessibility")
    }
}

struct AdvancedSettingsView: View {
    @AppStorage(CloudServerSync.enabledKey) private var cloudSync = true
    @AppStorage(CloudSettings.enabledKey) private var cloudSettings = true

    var body: some View {
        Form {
            Section("iCloud") {
                Toggle(isOn: $cloudSync) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember Accounts")
                        Text("Sign in automatically on your other devices").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onChange(of: cloudSync) { _, on in if !on { Session.shared.forgetCloudServer() } }
                Toggle(isOn: $cloudSettings) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync Settings")
                        Text("Home layout, playback and appearance").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ParentalControlsSettings()
            Section("Privacy") {
                Toggle("Show in Spotlight Search", isOn: Binding(get: { SpotlightIndex.isEnabled }, set: { SpotlightIndex.isEnabled = $0 }))
            }
            Section("Troubleshooting") {
                Link(destination: ProblemReport.url) { Label("Report a Problem", systemImage: "exclamationmark.bubble") }
                ShareLink(item: DebugLog.exportURL()) { Label("Export Debug Log", systemImage: "ladybug") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CineraBackground())
        .navigationTitle("Advanced")
    }
}
