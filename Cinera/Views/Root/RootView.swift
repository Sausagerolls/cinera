import SwiftUI
import CoreSpotlight
import CineraCore

struct RootView: View {
    @Environment(PlayerPresenter.self) private var presenter
    private var session: Session { Session.shared }

    @State private var onboarding = Onboarding.isNeeded

    var body: some View {
        @Bindable var presenter = presenter
        Group {
            if onboarding {
                OnboardingView(connect: { ConnectView(preset: $0) }, done: { withAnimation { onboarding = false } })
                    .transition(.opacity)
            } else if session.showsLibrary {
                MainTabView()
                    .transition(.opacity)
                    .overlay(alignment: .top) { if session.browsingDownloads { SignedOutBanner() } }
            } else {
                ConnectView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: session.showsLibrary)
        .modifier(HandoffNoticeModifier())
        .preferredColorScheme(Theme.shared.colorScheme)
        .fullScreenCover(item: $presenter.request) { req in
            PlayerScreen(item: req.item, startAt: req.startAt, queue: req.queue, resume: req.resume)
        }
        .onOpenURL { DeepLink.shared.handle(url: $0) }
        .onContinueUserActivity(CSSearchableItemActionType) { DeepLink.shared.handle(activity: $0) }
        .onContinueUserActivity(Handoff.activityType) { DeepLink.shared.handle(handoff: $0) }
        .onChange(of: DeepLink.shared.pendingPlay) { _, item in
            guard let item else { return }
            let start = DeepLink.shared.pendingPlayStart
            DeepLink.shared.pendingPlay = nil
            DeepLink.shared.pendingPlayStart = nil
            presenter.play(item, from: start)
        }
        .task {
            CloudSettings.shared.start()
            SharePlayManager.shared.start()
        }
    }
}

enum AppTab: Hashable {
    case home, films, shows, liveTV, downloads, search, settings
    case library(String)
}

struct MainTabView: View {
    @Environment(PlayerPresenter.self) private var presenter
    @State private var tab: AppTab = .home
    /// Bumped each time the Search tab is chosen, so its field opens ready to type.
    @State private var searchActivation = 0
    @State private var homePath = NavigationPath()
    @Environment(\.horizontalSizeClass) private var hSize
    /// iPad: sidebar/top tabs instead of the bottom tab bar (Appearance).
    @AppStorage("ipad.sidebarLayout") private var sidebarLayout = false
    @State private var drawer = SidebarDrawer()
    private var usesSidebar: Bool { hSize == .regular && sidebarLayout }
    private var library: LibraryStore { LibraryStore.shared }
    private var connectivity: Connectivity { Connectivity.shared }

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { new in
            // Home always opens at the top, even if a title was opened from it.
            if new == .home { homePath = NavigationPath() }
            if new == .search { searchActivation += 1 }
            tab = new
        })) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                TabStack(path: $homePath) { HomeView() }
            }
            Tab("Films", systemImage: "film", value: AppTab.films) {
                TabStack {
                    LibraryView(title: "Films", libraries: library.movieLibraries, types: [.movie])
                        .id(library.movieLibraries.map(\.id))
                }
            }
            Tab("TV Shows", systemImage: "tv", value: AppTab.shows) {
                TabStack {
                    LibraryView(title: "TV Shows", libraries: library.showLibraries, types: [.series])
                        .id(library.showLibraries.map(\.id))
                }
            }
            if LiveTVStore.shared.isAvailable && !connectivity.isOffline {
                Tab("Live TV", systemImage: "dot.radiowaves.left.and.right", value: AppTab.liveTV) {
                    TabStack { LiveTVTab() }
                }
            }
            // iPad: Downloads in the tab bar too (iPhone keeps it in Settings and Home).
            if hSize == .regular {
                Tab("Downloads", systemImage: "arrow.down.circle", value: AppTab.downloads) {
                    TabStack { DownloadsView() }
                }
                .badge(DownloadManager.shared.activeDownloads.count)
            }

            if usesSidebar, !library.visibleLibraries.isEmpty {
                TabSection("Libraries") {
                    ForEach(library.visibleLibraries) { lib in
                        Tab(lib.displayName, systemImage: lib.libraryKind.icon, value: AppTab.library(lib.id)) {
                            TabStack {
                                LibraryView(title: lib.displayName, libraries: [lib],
                                            types: lib.libraryKind.itemTypes)
                            }
                        }
                    }
                }
            }

            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                TabStack { SettingsView() }
            }
            Tab(value: AppTab.search, role: .search) {
                TabStack { SearchView(activation: searchActivation) }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewSidebarHeader {
            AccountSwitcher(size: 34) { tab = .settings }
                .padding(.vertical, 6)
        }
        // iPad: a compact size class gives the TabView the iPhone-style bottom
        // tab bar; each tab's content gets the real size class back (TabStack).
        .environment(\.horizontalSizeClass, usesSidebar ? hSize : .compact)
        // A fresh tab bar when the layout setting flips: UIKit's tab bar
        // controller crashes rebuilding its tabs and style in the same pass.
        .id(usesSidebar)
        .environment(\.realHorizontalSizeClass, hSize)
        .environment(drawer)
        .overlay {
            if drawer.isOpen {
                SidebarDrawerView(drawer: drawer, go: go)
                    .transition(.identity)
            }
        }
        .newPlaylistSheet()
        .onChange(of: WidgetPublisher.key, initial: true) { WidgetPublisher.publish() }
        .onAppear { drawer.enabled = hSize == .regular && !usesSidebar }
        .onChange(of: usesSidebar) { _, side in drawer.enabled = hSize == .regular && !side; if side { drawer.close() } }
        // Small pill above the tab bar instead of a strip over the navigation
        // bar's buttons (as in Bolera). Hidden in Offline Mode, which the user
        // turned on themselves.
        .overlay(alignment: .bottom) {
            if connectivity.showsOfflineNotice {
                OfflinePill(aboveTabBar: !usesSidebar).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: connectivity.showsOfflineNotice)
        .onChange(of: DeepLink.shared.pendingOpen) { _, item in
            guard let item else { return }
            DeepLink.shared.pendingOpen = nil
            tab = .home
            homePath.append(item)
        }
        .onChange(of: Session.shared.current?.id) { _, _ in
            homePath = NavigationPath()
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
        .task { await screenshotScene() }
        #endif
    }
}

#if DEBUG
extension MainTabView {
    /// App Store screenshots: `-shotTab films|shows|search|settings`,
    /// `-shotItem <id>`, `-shotPlay <id>`, `-shotDownloads YES`.
    func screenshotScene() async {
        let d = UserDefaults.standard
        try? await Task.sleep(for: .seconds(1.5))
        switch d.string(forKey: "shotTab") {
        case "films": tab = .films
        case "shows": tab = .shows
        case "search": tab = .search
        case "settings": tab = .settings
        default: break
        }
        if d.bool(forKey: "shotDownloads") { homePath.append(DownloadsRoute()) }
        if d.bool(forKey: "shotDrawer") { drawer.open() }
        if let id = d.string(forKey: "shotItem") { await DeepLink.shared.open(id: id) }
        if let id = d.string(forKey: "shotPlay"), let item = try? await Session.shared.client?.item(id) {
            presenter.play(item, from: d.double(forKey: "shotAt"))
        }
    }
}
#endif

extension MainTabView {
    /// Where a sidebar choice takes you: a tab, or a page pushed on Home.
    func go(_ d: SidebarDrawer.Destination) {
        drawer.close()
        switch d {
        case .home: tab = .home; homePath = NavigationPath()
        case .films: tab = .films
        case .shows: tab = .shows
        case .liveTV: tab = .liveTV
        case .search: tab = .search
        case .settings: tab = .settings
        case .downloads: push(DownloadsRoute())
        case .history: push(HistoryRoute())
        case .server: push(ServerRoute())
        case .playlists: push(PlaylistsRoute())
        case .collections: push(LibraryLink(title: "Collections", libraries: [], types: [.boxSet]))
        case .library(let lib): push(LibraryLink(title: lib.displayName, libraries: [lib], types: lib.libraryKind.itemTypes))
        }
    }

    private func push<V: Hashable>(_ v: V) {
        tab = .home
        homePath = NavigationPath()
        homePath.append(v)
    }
}

/// iPad slide-out sidebar shown over the bottom-tab layout.
@Observable
final class SidebarDrawer {
    enum Destination { case home, films, shows, liveTV, search, settings, downloads, playlists, collections, history, server, library(BaseItem) }
    var isOpen = false
    var enabled = false
    func open() { withAnimation(.spring(duration: 0.35, bounce: 0.1)) { isOpen = true } }
    func close() { withAnimation(.spring(duration: 0.3, bounce: 0)) { isOpen = false } }
    func toggle() { isOpen ? close() : open() }
}

struct SidebarDrawerView: View {
    let drawer: SidebarDrawer
    let go: (SidebarDrawer.Destination) -> Void
    @State private var drag: CGFloat = 0
    @State private var shown = false
    @State private var customising = false
    private let width: CGFloat = 300

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(shown ? 0.4 : 0)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }
            panel
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background(.regularMaterial)
                .overlay(alignment: .trailing) { Rectangle().fill(Color.cineraStroke).frame(width: 0.5) }
                .ignoresSafeArea(edges: .vertical)
                .offset(x: (shown ? 0 : -width) + min(drag, 0))
                .gesture(DragGesture().onChanged { drag = $0.translation.width }.onEnded { v in
                    if v.translation.width < -80 { dismiss() } else { withAnimation(.spring(duration: 0.25)) { drag = 0 } }
                })
        }
        .sheet(isPresented: $customising) {
            NavigationStack {
                SidebarCustomizer(available: SidebarEntry.allCases.filter { $0 != .watchlist && $0 != .stats })
                    .navigationTitle("Customise Sidebar")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { customising = false } } }
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.35, bounce: 0.1)) { shown = true } }
    }

    private func dismiss() {
        withAnimation(.spring(duration: 0.3, bounce: 0)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { drawer.isOpen = false }
    }

    private var panel: some View {
        let library = LibraryStore.shared
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                AccountSwitcher(size: 40) { go(.settings) }
                .padding(.horizontal, 12)
                .padding(.top, 60)
                .padding(.bottom, 18)

                // In the user's order; hidden ones left out (Settings > Appearance).
                ForEach(SidebarLayout.shared.visible) { entry in drawerEntry(entry) }
                Button { customising = true } label: {
                    Label("Customise", systemImage: "slider.horizontal.3").font(.subheadline).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.top, 18)
                Divider().padding(.vertical, 10)
                row("Settings", "gearshape", .settings)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 30)
        }
    }

    @ViewBuilder
    private func drawerEntry(_ e: SidebarEntry) -> some View {
        let library = LibraryStore.shared
        let offline = Connectivity.shared.isOffline
        switch e {
        case .home: row("Home", "house.fill", .home)
        case .films: row("Films", "film", .films)
        case .shows: row("TV Shows", "tv", .shows)
        case .liveTV: if LiveTVStore.shared.isAvailable && !offline { row("Live TV", "dot.radiowaves.left.and.right", .liveTV) }
        case .search: row("Search", "magnifyingglass", .search)
        case .downloads: row("Downloads", "arrow.down.circle", .downloads)
        case .collections: row("Collections", "square.stack", .collections)
        case .playlists: row("Playlists", "music.note.list", .playlists)
        case .history: row("History", "clock.arrow.circlepath", .history)
        case .server: if ServerAdmin.shared.isAdmin && !offline { row("Server", "server.rack", .server) }
        case .libraries:
            if !library.visibleLibraries.isEmpty && !offline {
                Text("Libraries").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 4)
                ForEach(library.visibleLibraries) { lib in
                    row(lib.displayName, lib.libraryKind.icon, .library(lib))
                }
            }
        case .watchlist, .stats: EmptyView()   // on Home and in Settings on iPad
        case .downloadWidget: SidebarDownloadWidget { openFromDrawer(.downloads) }.padding(.horizontal, 12)
        case .storageWidget: SidebarStorageWidget { openFromDrawer(.downloads) }.padding(.horizontal, 12)
        case .elsewhereWidget: if !offline { SidebarElsewhereWidget().padding(.horizontal, 12) }
        case .upNextWidget: SidebarUpNextWidget().padding(.horizontal, 12)
        case .liveTVWidget:
            if LiveTVStore.shared.isAvailable && !offline { SidebarLiveTVWidget { openFromDrawer(.liveTV) }.padding(.horizontal, 12) }
        case .serverWidget:
            if ServerAdmin.shared.isAdmin && !offline { SidebarServerWidget { openFromDrawer(.server) }.padding(.horizontal, 12) }
        }
    }

    private func openFromDrawer(_ d: SidebarDrawer.Destination) {
        withAnimation(.spring(duration: 0.3, bounce: 0)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { go(d) }
    }

    private func row(_ title: String, _ icon: String, _ d: SidebarDrawer.Destination) -> some View {
        Button {
            withAnimation(.spring(duration: 0.3, bounce: 0)) { shown = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { go(d) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(Color.cineraAccent)
                Text(title).foregroundStyle(.primary)
                Spacer()
            }
            .font(.body)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A tab's navigation stack with the shared background and item routing.
struct TabStack<Content: View>: View {
    var path: Binding<NavigationPath>?
    @ViewBuilder var content: Content
    @Namespace private var zoom
    @State private var localPath = NavigationPath()
    @Environment(\.realHorizontalSizeClass) private var realSizeClass
    @Environment(SidebarDrawer.self) private var drawer: SidebarDrawer?

    private var currentPath: NavigationPath { path?.wrappedValue ?? localPath }

    init(path: Binding<NavigationPath>? = nil, @ViewBuilder content: () -> Content) {
        self.path = path
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: path ?? $localPath) {
            content
                .contentMargins(.bottom, Connectivity.shared.showsOfflineNotice ? 44 : 0, for: .scrollContent)
                .background(CineraBackground())
                .navigationDestination(for: BaseItem.self) { item in
                    ItemDetailView(item: item)
                        .zoomDestination(item.id, zoom)
                }
                .toolbar {
                    if let drawer, drawer.enabled {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { drawer.toggle() } label: { Image(systemName: "sidebar.left") }
                                .accessibilityLabel("Show Sidebar")
                        }
                    }
                }
                .navigationDestination(for: DownloadsRoute.self) { _ in
                    DownloadsView().background(CineraBackground())
                }
                .navigationDestination(for: KindGroupRoute.self) { r in
                    KindGroupView(route: r).background(CineraBackground())
                }
                .navigationDestination(for: SeriesDownloadsRoute.self) { r in
                    SeriesDownloadsView(series: r.series).background(CineraBackground())
                }
                .navigationDestination(for: PlaylistsRoute.self) { _ in
                    PlaylistsView().background(CineraBackground())
                }
                .navigationDestination(for: HistoryRoute.self) { _ in
                    HistoryPage().background(CineraBackground())
                }
                .navigationDestination(for: ServerRoute.self) { _ in
                    ServerDashboardView().scrollContentBackground(.hidden).background(CineraBackground())
                }
                .navigationDestination(for: LibraryLink.self) { link in
                    LibraryView(title: link.title, libraries: link.libraries, types: link.types, sort: link.sort)
                        .background(CineraBackground())
                }
        }
        .environment(\.zoomNamespace, zoom)
        .environment(\.horizontalSizeClass, realSizeClass)
        // Swipe in from the left edge opens the sidebar, on a tab's main page
        // only, so deeper pages keep the usual swipe back.
        .overlay(alignment: .leading) {
            if let drawer, drawer.enabled, currentPath.isEmpty, !drawer.isOpen {
                Color.clear
                    .frame(width: 18)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                        if v.translation.width > 50 { drawer.open() }
                    })
                    .ignoresSafeArea()
            }
        }
    }
}

struct DownloadsRoute: Hashable {}
struct SeriesDownloadsRoute: Hashable { let series: BaseItem }
struct HistoryRoute: Hashable {}
struct ServerRoute: Hashable {}

/// Watch history, playing through the app's player.
struct HistoryPage: View {
    @Environment(PlayerPresenter.self) private var presenter
    var body: some View {
        WatchHistoryView { item, start in presenter.play(item, from: start) }
    }
}

/// Navigation value for "see all" links.
struct LibraryLink: Hashable {
    let title: String
    let libraries: [BaseItem]
    let types: [ItemKind]
    /// Opening order, e.g. date added for a "Latest" row's header.
    var sort: CineraCore.SortOrder? = nil
}

/// Offline notice: a compact pill floating above the tab bar, so it never
/// covers navigation or toolbar buttons.
private struct OfflinePill: View {
    var aboveTabBar = true
    var body: some View {
        Button { Connectivity.shared.recheck() } label: {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                Text("Offline · Tap to Reconnect").lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.9), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Offline. Tap to reconnect.")
        .padding(.bottom, aboveTabBar ? 68 : 12)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

/// The device's real horizontal size class, kept while the tab bar is forced
/// compact on iPad.
private struct RealSizeClassKey: EnvironmentKey {
    static let defaultValue: UserInterfaceSizeClass? = nil
}

extension EnvironmentValues {
    var realHorizontalSizeClass: UserInterfaceSizeClass? {
        get { self[RealSizeClassKey.self] }
        set { self[RealSizeClassKey.self] = newValue }
    }
}

/// Live TV in a tab, playing through the app's player.
struct LiveTVTab: View {
    @Environment(PlayerPresenter.self) private var presenter
    var body: some View {
        LiveTVView { presenter.play($0) }
    }
}

/// The signed-in user's avatar and name; tap for "Who's Watching?" to
/// switch user or server (the same screen as the Home avatar button).
struct AccountSwitcher: View {
    var size: CGFloat = 40
    let manage: () -> Void
    @State private var showing = false

    var body: some View {
        let s = Session.shared
        Button { showing = true } label: {
            HStack(spacing: 12) {
                UserAvatar(s.current, size: size)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.userName ?? "").font(.headline).foregroundStyle(.primary)
                    Text(s.serverName ?? s.serverURL?.host ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Account: \(s.userName ?? ""), \(s.serverName ?? ""). Switch user")
        .sheet(isPresented: $showing) { AccountSwitcherSheet() }
    }
}
