import SwiftUI
import CoreSpotlight
import CineraCore

struct MacRootView: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage("mac.separatePlayerWindow") private var separateWindow = false
    @State private var onboarding = Onboarding.isNeeded
    @State private var inline: PlayRequest?

    var body: some View {
        Group {
            if onboarding {
                OnboardingView(connect: { MacConnectView(preset: $0) }, done: { withAnimation { onboarding = false } })
                    .frame(minWidth: 760, minHeight: 560)
                    .transition(.opacity)
            } else if Session.shared.showsLibrary {
                ZStack {
                    MainWindow()
                        .overlay(alignment: .bottom) { if Session.shared.browsingDownloads { SignedOutBanner().padding(.bottom, 16) } }
                    if let req = inline {
                        MacPlayerWindow(request: req) {
                            withAnimation(.easeInOut(duration: 0.25)) { inline = nil }
                        }
                        .environment(\.colorScheme, .dark)   // the player stays dark in light mode
                        .id(req.nonce)
                        .transition(.opacity)
                        .zIndex(1)
                    }
                }
                .toolbar(inline == nil ? .automatic : .hidden, for: .windowToolbar)
                // Full screen keeps the title, sidebar button and toolbar
                // controls on screen, except while a video plays: then the
                // bar would sit over the picture.
                .windowToolbarFullScreenVisibility(inline == nil ? .visible : .onHover)
                .onChange(of: inline?.nonce) { _, n in
                    guard n != nil else { MacWindowButtons.restore(); return }
                    for delay in [0.05, 0.3, 0.8] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            if let w = NSApp.keyWindow ?? NSApp.mainWindow { MacWindowButtons.show(in: w) }
                        }
                    }
                }
            } else {
                MacConnectView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: Session.shared.showsLibrary)
        .modifier(HandoffNoticeModifier())
        .tint(Theme.shared.accent)   // read here so accent changes redraw live
        .environment(\.play, PlayAction { req in open(req) })
        .onOpenURL { DeepLink.shared.handle(url: $0) }
        // Links and Spotlight results go to the open window instead of a new one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onContinueUserActivity(CSSearchableItemActionType) { DeepLink.shared.handle(activity: $0) }
        .onChange(of: DeepLink.shared.pendingPlay) { _, item in
            guard let item else { return }
            let start = DeepLink.shared.pendingPlayStart
            DeepLink.shared.pendingPlay = nil
            DeepLink.shared.pendingPlayStart = nil
            open(PlayRequest(item: item, startAt: start))
        }
        .task {
            CloudSettings.shared.start()
            SharePlayManager.shared.start()
            #if DEBUG
            await screenshotSignIn()
            #endif
        }
    }
}

#if DEBUG
extension MacRootView {
    /// App Store screenshots (separate test copy only): `-shotServer <url>`
    /// signs in to a demo server; `-shotPlay <id>` opens the player.
    func screenshotSignIn() async {
        let d = UserDefaults.standard
        let current = Session.shared.current.flatMap { URL(string: $0.serverURL) }
        if let server = d.string(forKey: "shotServer"), let url = URL(string: server),
           current?.host != url.host || current?.port != url.port || current?.path != url.path {
            try? await Session.shared.signIn(server: url, serverName: nil, username: d.string(forKey: "shotUser") ?? "demo", password: "")
        }
        if d.bool(forKey: "selfTest") {
            try? await Task.sleep(for: .seconds(2))
            await SelfTest.run()
        }
        if let name = d.string(forKey: "syncTest") {
            try? await Task.sleep(for: .seconds(2))
            do { try await SyncPlayManager.shared.create(name: name) }
            catch { DebugLog.write("[SelfTest] FAIL syncplay create \(error)") }
            let after = d.double(forKey: "syncPauseAfter")
            if after > 0 {
                try? await Task.sleep(for: .seconds(after))
                SyncPlayManager.shared.debugPressPause()
            }
        }
        if let id = d.string(forKey: "watchQueueTest") {
            try? await Task.sleep(for: .seconds(3))
            await SelfTest.runWatchQueue(id)
        }
        if let id = d.string(forKey: "retryTest") {
            try? await Task.sleep(for: .seconds(3))
            await SelfTest.runRetry(id)
        }
        if d.bool(forKey: "handoffTest") {
            try? await Task.sleep(for: .seconds(4))
            await SelfTest.runHandoff()
        }
        if d.bool(forKey: "audioTest") {
            try? await Task.sleep(for: .seconds(2))
            await SelfTest.runAudio()
        }
        if d.bool(forKey: "batchTest") {
            try? await Task.sleep(for: .seconds(2))
            await SelfTest.runBatch()
        }
        if let id = d.string(forKey: "subsTest") {
            try? await Task.sleep(for: .seconds(2))
            await SelfTest.runSubtitles(id)
        }
        if d.bool(forKey: "liveTest") {
            try? await Task.sleep(for: .seconds(2))
            await SelfTest.runLive()
        }
        if d.string(forKey: "shotFile") != nil {
            try? await Task.sleep(for: .seconds(2))
            open(PlayRequest(item: BaseItem(id: "cinera-localfile", name: "Banding test", type: .movie), startAt: 1))
        }
        if let id = d.string(forKey: "shotPlay") {
            try? await Task.sleep(for: .seconds(2))
            if let item = try? await Session.shared.client?.item(id) {
                open(PlayRequest(item: item, startAt: d.double(forKey: "shotAt")))
            }
        }
    }
}
#endif

extension MacRootView {
    /// Plays in the main window by default; a separate window when the user
    /// has chosen that in Settings.
    fileprivate func open(_ req: PlayRequest) {
        if separateWindow {
            openWindow(id: "player", value: req)
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { inline = req }
        }
    }
}

/// Sidebar search box without the system focus ring (which macOS draws in
/// the built-in accent, on top of everything).
struct SidebarSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .focused(focused)
                .focusEffectDisabled()
                .onAppear {
                    // macOS gives the first text field focus when the window
                    // opens; don't let the search box grab typing until clicked.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        focused.wrappedValue = false
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                }
                .onExitCommand { text = ""; focused.wrappedValue = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(focused.wrappedValue ? Color.cineraAccent.opacity(0.7) : .clear, lineWidth: 1))
        .background {
            // ⌘F focuses the search box.
            Button("") { focused.wrappedValue = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
    }
}

/// One sidebar entry, highlighted in the theme accent when selected.
struct SidebarRow: View {
    let title: String
    let icon: String
    let item: SidebarItem
    @Binding var selection: SidebarItem?
    var shortcut: KeyEquivalent?
    var badge = 0
    @State private var hover = false

    init(_ title: String, _ icon: String, _ item: SidebarItem, _ selection: Binding<SidebarItem?>,
         shortcut: KeyEquivalent? = nil, badge: Int = 0) {
        self.title = title; self.icon = icon; self.item = item
        self._selection = selection; self.shortcut = shortcut; self.badge = badge
    }

    private var selected: Bool { selection == item }

    var body: some View {
        let theme = Theme.shared
        Button { selection = item } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(selected ? theme.onAccent : Color.cineraAccent)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(selected ? theme.onAccent.opacity(0.2) : Color.cineraAccent.opacity(0.25), in: Capsule())
                }
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? theme.onAccent : .primary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? theme.accent : (hover ? Color.white.opacity(0.07) : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: selected)
        .animation(.easeOut(duration: 0.1), value: hover)
        .modifier(OptionalShortcut(key: shortcut))
    }
}

private struct OptionalShortcut: ViewModifier {
    let key: KeyEquivalent?
    func body(content: Content) -> some View {
        if let key { content.keyboardShortcut(key, modifiers: .command) } else { content }
    }
}

enum SidebarItem: Hashable {
    case home, films, shows, liveTV, collections, playlists, watchlist, history, downloads, stats, server, search
    case library(String)
}

struct MainWindow: View {
    @State private var customisingSidebar = false
    @State private var selection: SidebarItem? = .home
    @State private var path = NavigationPath()

    /// Sidebar selection that also goes back to the top of a section when
    /// its row is clicked again (e.g. Home after opening a title from it).
    private var reselecting: Binding<SidebarItem?> {
        Binding(get: { selection }, set: { new in
            if new == selection { path = NavigationPath() } else { selection = new }
        })
    }
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private var library: LibraryStore { LibraryStore.shared }

    @ViewBuilder
    private func macSidebarEntry(_ e: SidebarEntry) -> some View {
        let offline = Connectivity.shared.isOffline
        switch e {
        case .home: SidebarRow("Home", "house", .home, reselecting, shortcut: "1")
        case .films: SidebarRow("Films", "film", .films, reselecting, shortcut: "2")
        case .shows: SidebarRow("TV Shows", "tv", .shows, reselecting, shortcut: "3")
        case .liveTV:
            if LiveTVStore.shared.isAvailable && !offline {
                SidebarRow("Live TV", "dot.radiowaves.left.and.right", .liveTV, reselecting)
            }
        case .collections: SidebarRow("Collections", "square.stack", .collections, reselecting, shortcut: "4")
        case .playlists: SidebarRow("Playlists", "music.note.list", .playlists, reselecting, shortcut: "5")
        case .watchlist: SidebarRow("Watchlist", "bookmark", .watchlist, reselecting, shortcut: "6")
        case .history: SidebarRow("History", "clock.arrow.circlepath", .history, reselecting)
        case .downloads:
            SidebarRow("Downloads", "arrow.down.circle", .downloads, reselecting, shortcut: "7",
                       badge: DownloadManager.shared.activeDownloads.count)
        case .stats: SidebarRow("Stats", "chart.bar.xaxis", .stats, reselecting, shortcut: "8")
        case .server:
            if ServerAdmin.shared.isAdmin && !offline {
                SidebarRow("Server", "server.rack", .server, reselecting)
            }
        case .libraries:
            if !library.visibleLibraries.isEmpty && !offline {
                Text("Libraries")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                ForEach(library.visibleLibraries) { lib in
                    SidebarRow(lib.displayName, lib.libraryKind.icon, .library(lib.id), reselecting)
                }
            }
        case .search: EmptyView()   // the search field sits above the list on the Mac
        case .downloadWidget: SidebarDownloadWidget { reselecting.wrappedValue = .downloads }
        case .storageWidget: SidebarStorageWidget { reselecting.wrappedValue = .downloads }
        case .elsewhereWidget: if !offline { SidebarElsewhereWidget() }
        case .upNextWidget: SidebarUpNextWidget()
        case .liveTVWidget:
            if LiveTVStore.shared.isAvailable && !offline { SidebarLiveTVWidget { reselecting.wrappedValue = .liveTV } }
        case .serverWidget:
            if ServerAdmin.shared.isAdmin && !offline { SidebarServerWidget { reselecting.wrappedValue = .server } }
        }
    }

    var body: some View {
        NavigationSplitView {
            // Custom sidebar: the system list highlight always uses the
            // asset-catalog accent, so selection is drawn here in the
            // user's chosen accent colour instead.
            SidebarSearchField(text: $query, focused: $searchFocused)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    // In the user's order; hidden ones left out (Settings > Appearance,
                    // or right-click the sidebar).
                    ForEach(SidebarLayout.shared.visible) { entry in macSidebarEntry(entry) }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .contextMenu {
                Button("Customise Sidebar\u{2026}") { customisingSidebar = true }
            }
            #if DEBUG
            .task { if UserDefaults.standard.bool(forKey: "shotCustomiseSidebar") { try? await Task.sleep(for: .seconds(3)); customisingSidebar = true } }
            #endif
            .sheet(isPresented: $customisingSidebar) {
                NavigationStack {
                    SidebarCustomizer(available: SidebarEntry.allCases.filter { $0 != .search })
                        .navigationTitle("Customise Sidebar")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { customisingSidebar = false } } }
                }
                .frame(width: 400, height: 560)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            NavigationStack(path: $path) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CineraBackground())
                    .navigationDestination(for: BaseItem.self) { item in
                        MacItemDetail(item: item).background(CineraBackground())
                    }
                    .navigationDestination(for: MacLibraryLink.self) { link in
                        MacLibraryView(title: link.title, libraries: link.libraries, types: link.types, sort: link.sort)
                            .background(CineraBackground())
                    }
            }
            .background(CineraBackground())
        }
        .newPlaylistSheet()
        .onChange(of: WidgetPublisher.key, initial: true) { WidgetPublisher.publish() }
        .onChange(of: query) { _, q in
            if !q.isEmpty { selection = .search }
            else if selection == .search { selection = .home }
        }
        .onChange(of: selection) { _, new in
            path = NavigationPath()
            if new != .search { searchFocused = false }
        }

        // Small pill floating at the bottom of the content (as in Bolera)
        // instead of a strip across the top. Hidden in Offline Mode.
        .overlay(alignment: .bottom) {
            if Connectivity.shared.showsOfflineNotice {
                Button { Connectivity.shared.recheck() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi.slash")
                        Text("Offline · Click to Reconnect").lineLimit(1)
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.orange.opacity(0.9), in: Capsule())
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: Connectivity.shared.showsOfflineNotice)
        .onChange(of: DeepLink.shared.pendingOpen) { _, item in
            guard let item else { return }
            DeepLink.shared.pendingOpen = nil
            selection = .home
            DispatchQueue.main.async { path.append(item) }
        }
        .onChange(of: Session.shared.current?.id) { _, _ in
            selection = .home
            path = NavigationPath()
            Task {
                await library.loadLibraries()
                await library.loadHome(force: true)
            }
        }
        .task {
            await Session.shared.refreshProfile()
            await library.loadLibraries()
            HomeLayout.shared.syncLibraries(library.libraries)
            await DownloadManager.shared.applyRules()
        }
        #if DEBUG
        .task {
            // App Store screenshots: `-shotTab films|shows`, `-shotItem <id>`.
            let d = UserDefaults.standard
            try? await Task.sleep(for: .seconds(2.5))
            switch d.string(forKey: "shotTab") {
            case "films": selection = .films
            case "shows": selection = .shows
            case "history": selection = .history
            case "downloads": selection = .downloads
            case "playlists": selection = .playlists
            case "server":
                await ServerAdmin.shared.checkAdmin()
                selection = .server
            case "liveTV":
                await LiveTVStore.shared.checkAvailability()
                selection = .liveTV
            default: break
            }
            if let id = d.string(forKey: "shotItem") { await DeepLink.shared.open(id: id) }
        }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch selection ?? .home {
        case .home:
            MacHomeView()
        case .films:
            MacLibraryView(title: "Films", libraries: library.movieLibraries, types: [.movie])
                .id("films" + library.movieLibraries.map(\.id).joined())
        case .shows:
            MacLibraryView(title: "TV Shows", libraries: library.showLibraries, types: [.series])
                .id("shows" + library.showLibraries.map(\.id).joined())
        case .liveTV:
            MacLiveTV()
        case .collections:
            MacLibraryView(title: "Collections", libraries: [], types: [.boxSet])
        case .watchlist:
            MacWatchlistView()
        case .history:
            MacHistory()
        case .playlists:
            MacPlaylistsView()
        case .downloads:
            MacDownloadsView()
        case .stats:
            MacStatsView()
        case .server:
            ServerDashboardView().frame(maxWidth: 820)
        case .search:
            MacSearchView(query: query) { query = $0 }
        case .library(let id):
            if let lib = library.libraries.first(where: { $0.id == id }) {
                MacLibraryView(title: lib.displayName, libraries: [lib], types: lib.libraryKind.itemTypes)
                    .id(id)
            }
        }
    }
}

struct MacLibraryLink: Hashable {
    let title: String
    let libraries: [BaseItem]
    let types: [ItemKind]
    /// Opening order, e.g. date added for a "Latest" row's header.
    var sort: CineraCore.SortOrder? = nil
}

private struct SidebarFooter: View {
    @Environment(\.openSettings) private var openSettings
    @State private var switching = false
    @State private var adding = false
    var body: some View {
        let s = Session.shared
        HStack(spacing: 10) {
            // A button, not a menu: macOS menus can't draw the profile picture.
            Button { switching = true } label: {
                HStack(spacing: 10) {
                    UserAvatar(s.current, size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(s.userName ?? "").font(.callout.weight(.semibold)).lineLimit(1)
                        Text(s.serverName ?? s.serverURL?.host ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Switch user or server")
            #if DEBUG
            .task { if UserDefaults.standard.bool(forKey: "shotSwitcher") { try? await Task.sleep(for: .seconds(4)); switching = true } }
            #endif
            .sheet(isPresented: $switching) {
                AccountSwitcherView { adding = true }
                    .sheet(isPresented: $adding) { MacConnectView(adding: true).frame(width: 900, height: 560) }
            }
            Spacer()
            Button { openSettings() } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Settings")
        }
        .padding(12)
    }
}

/// Live TV, playing in a player window.
struct MacLiveTV: View {
    @Environment(\.play) private var play
    var body: some View {
        LiveTVView { play($0) }
    }
}

/// Watch history, playing in a player window.
struct MacHistory: View {
    @Environment(\.play) private var play
    var body: some View {
        WatchHistoryView { item, start in play(item, from: start) }
            .frame(maxWidth: 900)
    }
}
